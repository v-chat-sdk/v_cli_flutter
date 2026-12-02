import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/dependency_resolution.dart';
import '../project/generated_file_transaction.dart';
import '../project/generation_plan.dart';

/// Dispatches explicit approval of a saved inert generation preview.
final class PlanCommand extends Command<CommandResult> {
  PlanCommand(this.context, {this.aiCommandSchema}) : _apply = false {
    addSubcommand(PlanCommand._apply(context, aiCommandSchema));
  }

  PlanCommand._apply(this.context, this.aiCommandSchema) : _apply = true {
    argParser
      ..addOption('approve', help: 'Full plan ID returned by dry run.')
      ..addFlag(
        'resolve-dependencies',
        negatable: false,
        help: 'Resolve the approved dependency effects after publishing files.',
      )
      ..addFlag(
        'offline',
        negatable: false,
        help: 'Use cached packages while resolving dependencies.',
      )
      ..addOption(
        'flutter',
        help:
            'Installed Flutter SDK executable used for dependency resolution.',
      )
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
  }

  final CommandContext context;
  final List<Map<String, Object?>> Function()? aiCommandSchema;
  final bool _apply;

  @override
  String get name => _apply ? 'apply' : 'plan';

  @override
  String get description => _apply
      ? 'Revalidate and apply an explicitly approved plan.'
      : 'Review and apply deterministic generation plans.';

  @override
  String get invocation => _apply
      ? 'vf plan apply <plan.json> --approve <plan-id> [--resolve-dependencies] [--offline] [--flutter <path>] [--json]'
      : 'vf plan <command>';

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = args.flag('json') || (globalResults?.flag('json') ?? false);
    final approval = args.option('approve');
    final resolve = args.flag('resolve-dependencies');
    if (!resolve && (args.option('flutter') != null || args.flag('offline'))) {
      return generationFailure(
        '--flutter and --offline require --resolve-dependencies.',
        json: json,
        exitCode: 64,
      );
    }
    if (args.rest.length != 1 || approval == null) {
      return generationFailure(
        'Supply one plan file and its approval ID. Usage: $invocation',
        json: json,
        exitCode: 64,
      );
    }
    final root = Directory(context.workingDirectory);
    try {
      final pending = await pendingGenerationFailure(root, json: json);
      if (pending != null) return pending;
      final plan = GenerationPlan.reviewed(
        root,
        args.rest.single,
        approval,
        aiCommandSchema: aiCommandSchema,
      );
      final resolver = resolve
          ? await DependencyResolution.prepare(
              plan,
              context,
              args.option('flutter'),
              offline: args.flag('offline'),
            )
          : null;
      return await commitGenerationPlan(plan, json: json, resolver: resolver);
    } on FormatException catch (error) {
      return generationFailure(error.message, json: json);
    } on FileSystemException catch (error) {
      return generationFailure(error.toString(), json: json);
    }
  }
}

Future<CommandResult> commitGenerationPlan(
  GenerationPlan plan, {
  required bool json,
  DependencyResolution? resolver,
}) async {
  final (result, failure) = await commitReviewedFiles(
    root: plan.root,
    id: plan.id,
    writes: plan.writes,
    expectedSha256: plan.expectedSha256,
    expectedRemovalSha256: plan.expectedRemovalSha256,
    expectedWitnessSha256: plan.expectedWitnessSha256,
    recheckWorkspaceResolution: plan.recheckWorkspaceResolution,
    json: json,
  );
  if (failure != null) return failure;
  final paths = result!.writtenPaths;
  final removed = result.removedPaths;
  if (resolver != null) {
    final dependency = await resolver.run();
    final success = dependency.outcome == 'resolved';
    final result = {
      'schemaVersion': 1,
      'status': success ? 'ok' : 'error',
      'planId': plan.id,
      'transactionId': plan.id,
      'fileOutcome': dependency.fileOutcome,
      'dependencyOutcome': dependency.outcome,
      'readiness': success
          ? 'dependencies_ready'
          : 'pending_dependency_resolution',
      'generatedFiles': paths,
      if (removed.isNotEmpty) 'removedPaths': removed,
      'message': dependency.message,
    };
    if (json) {
      return CommandResult(
        exitCode: success ? 0 : 1,
        stdout: jsonEncode(result),
      );
    }
    final message = [
      'Applied plan ${plan.id}.',
      ...paths,
      for (final path in removed) 'Removed $path.',
      dependency.message,
    ].join('\n');
    return success
        ? CommandResult.success(message)
        : CommandResult(exitCode: 1, stderr: message);
  }
  return CommandResult.success(
    json
        ? jsonEncode({
            'schemaVersion': 1,
            'status': 'ok',
            'planId': plan.id,
            'transactionId': plan.id,
            'fileOutcome': 'committed',
            'readiness': plan.requiresDependencyResolution
                ? 'pending_dependency_resolution'
                : 'files_ready',
            'generatedFiles': paths,
            if (removed.isNotEmpty) 'removedPaths': removed,
          })
        : [
            'Applied plan ${plan.id}.',
            ...paths,
            for (final path in removed) 'Removed $path.',
            if (plan.requiresDependencyResolution) 'Dependency resolution is pending. Review the proposed packages and build hooks before resolving.',
          ].join('\n'),
  );
}

/// Look for interruption before a partial publication can make replay stale.
Future<CommandResult?> pendingGenerationFailure(
  Directory root, {
  required bool json,
}) async {
  try {
    final ids = await GeneratedFileTransaction(
      rootDirectory: canonicalGenerationRoot(root).path,
    ).pendingReviewedTransactions();
    if (ids.isEmpty) return null;
    return generationFailure(
      _recoveryMessage(ids),
      json: json,
      details: {
        'fileOutcome': 'recovery_pending',
        'pendingTransactionIds': ids,
      },
    );
  } on TransactionException catch (error) {
    return generationFailure(
      error.message,
      json: json,
      details: {
        'fileOutcome': 'rejected',
        'conflicts': _transactionConflicts(error),
      },
    );
  }
}

String _recoveryMessage(List<String> ids) =>
    'Pause project mutations and inspect the recovery record for ${ids.join(', ')} before retrying.';

List<Map<String, String>> _transactionConflicts(TransactionException error) => [
  for (final conflict in error.conflicts)
    {'path': conflict.relativePath, 'reason': conflict.reason},
];

/// Both explicit installation and approved plan apply share the file executor.
Future<(TransactionResult?, CommandResult?)> commitReviewedFiles({
  required Directory root,
  required String id,
  required List<PlannedFileWrite> writes,
  required Map<String, String?> expectedSha256,
  Map<String, String?> expectedWitnessSha256 = const {},
  Map<String, String> expectedRemovalSha256 = const {},
  void Function()? recheckWorkspaceResolution,
  required bool json,
}) async {
  final transaction = GeneratedFileTransaction(rootDirectory: root.path);
  try {
    final result = await transaction.applyReviewed(
      writes,
      transactionId: id,
      expectedSha256: expectedSha256,
      expectedRemovalSha256: expectedRemovalSha256,
      expectedWitnessSha256: expectedWitnessSha256,
      recheckWorkspaceResolution: recheckWorkspaceResolution,
    );
    return (result, null);
  } on TransactionException catch (error) {
    List<String>? pending;
    try {
      pending = await transaction.pendingReviewedTransactions();
    } on TransactionException {
      // Preserve the original host or executor failure.
    } on FileSystemException {
      // Preserve the original host or executor failure.
    }
    final recoveryIds = pending ?? const <String>[];
    final outcome = switch (error) {
      _ when recoveryIds.isNotEmpty => 'recovery_pending',
      _ when error.rolledBack => 'rolled_back',
      _ when pending != null => 'rejected',
      _ => 'unconfirmed',
    };
    return (
      null,
      generationFailure(
        [
          error.message,
          if (recoveryIds.isNotEmpty) _recoveryMessage(recoveryIds),
        ].join('\n'),
        json: json,
        details: {
          'transactionId': id,
          'fileOutcome': outcome,
          'rolledBack': error.rolledBack,
          'conflicts': _transactionConflicts(error),
          if (recoveryIds.isNotEmpty) 'pendingTransactionIds': recoveryIds,
        },
      ),
    );
  }
}

CommandResult generationFailure(
  String message, {
  required bool json,
  int exitCode = 1,
  Map<String, Object?> details = const {},
}) => json
    ? CommandResult(
        exitCode: exitCode,
        stdout: jsonEncode({
          'schemaVersion': 1,
          'status': 'error',
          'message': message,
          ...details,
        }),
      )
    : CommandResult(exitCode: exitCode, stderr: message);
