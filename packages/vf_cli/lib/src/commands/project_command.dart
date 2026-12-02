import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/generated_file_transaction.dart';
import '../project/generation_plan.dart';
import '../project/reference_impact.dart';
import 'plan_command.dart';

/// Inspects project references and previews or recovers reviewed changes.
final class ProjectCommand extends Command<CommandResult> {
  ProjectCommand(this.context) : _action = null {
    for (final action in ['impact', 'rename', 'remove', 'recover']) {
      addSubcommand(ProjectCommand._(context, action));
    }
  }

  ProjectCommand._(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select the project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    switch (_action) {
      case 'impact':
        argParser.addOption('new-name', help: 'Inspect a proposed new name.');
      case 'rename' || 'remove':
        argParser.addFlag(
          'dry-run',
          negatable: false,
          help: 'Preview the reviewed plan without writes.',
        );
      case 'recover':
        argParser
          ..addFlag('resume', negatable: false, help: 'Resume one recovery.')
          ..addOption('transaction', help: 'Select the exact transaction ID.');
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'project';

  @override
  String get description => switch (_action) {
    'impact' => 'Inspect references and maintenance safety.',
    'rename' => 'Preview a reviewed project rename.',
    'remove' => 'Preview a reviewed project removal.',
    'recover' => 'Inspect or explicitly resume transaction recovery.',
    _ => 'Inspect and maintain a generated project.',
  };

  @override
  String get invocation => switch (_action) {
    'impact' => 'vf project impact <page|feature> <id> [--new-name <name>] [--project <path>] [--json]',
    'rename' => 'vf project rename <page|feature> <id> <new-name> [--project <path>] [--dry-run] [--json]',
    'remove' => 'vf project remove <page|feature> <id> [--project <path>] [--dry-run] [--json]',
    'recover' => 'vf project recover [--resume] [--transaction <id>] [--project <path>] [--json]',
    _ => 'vf project <command>',
  };

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = context.machineOutput;
    final operation = 'project $_action';
    final root = resolveProjectDirectory(
      context.workingDirectory,
      args.option('project'),
    );
    if (_action == 'recover') return _recover(root, json: json);

    final expected = _action == 'rename' ? 3 : 2;
    if (args.rest.length != expected ||
        !['page', 'feature'].contains(args.rest.firstOrNull)) {
      return _failure(
        'Supply a page or feature and the required arguments. Usage: $invocation',
        json: json,
        operation: operation,
        exitCode: 64,
      );
    }
    final kind = args.rest[0];
    final id = args.rest[1];
    final newName = _action == 'rename'
        ? args.rest[2]
        : _action == 'impact'
        ? args.option('new-name')
        : null;
    try {
      final impact = inspectProjectImpact(
        root,
        kind: kind,
        id: id,
        newName: newName,
      );
      if (_action == 'impact') {
        return _success(json, {
          ...impact.toJson(),
          'schemaVersion': 1,
          'status': 'ok',
          'operation': operation,
        }, 'Impact for $kind $id:\n${jsonEncode(impact.toJson())}');
      }
      if (!impact.canApply) {
        final message =
            'Maintenance requires editor changes:\n${impact.editorPaths.join('\n')}';
        return _failure(
          message,
          json: json,
          operation: operation,
          details: {
            ...impact.toJson(),
            'fileOutcome': 'rejected',
            'canApply': false,
            'editorPaths': impact.editorPaths,
            'error': {
              'code': 'maintenance_requires_editor',
              'message': message,
            },
          },
        );
      }
      final plan = GenerationPlan.maintenance(
        root,
        action: _action!,
        kind: kind,
        id: id,
        newName: newName,
      );
      return CommandResult.success(
        json
            ? jsonEncode(plan.toJson())
            : '${plan.describe()}\nSave the JSON preview and run vf plan apply with --approve ${plan.id}.',
      );
    } on FormatException catch (error) {
      return _failure(error.message, json: json, operation: operation);
    } on TransactionException catch (error) {
      return _failure(
        error.message,
        json: json,
        operation: operation,
        details: {'conflicts': _conflicts(error)},
      );
    } on FileSystemException catch (error) {
      return _failure(error.message, json: json, operation: operation);
    }
  }

  Future<CommandResult> _recover(
    Directory directory, {
    required bool json,
  }) async {
    const operation = 'project recover';
    final args = argResults!;
    final resume = args.flag('resume');
    final requested = args.option('transaction');
    if (args.rest.isNotEmpty ||
        (requested != null &&
            (!resume || !RegExp(r'^[0-9a-f]{64}$').hasMatch(requested)))) {
      return _failure(
        'Use --transaction with --resume and an exact lowercase SHA-256 ID. Usage: $invocation',
        json: json,
        operation: operation,
        exitCode: 64,
      );
    }

    String? selected;
    List<String> pending = [];
    try {
      final transaction = GeneratedFileTransaction(
        rootDirectory: canonicalGenerationRoot(directory).path,
      );
      pending = await transaction.pendingReviewedTransactions();
      Map<String, Object?> state() => {
        'mode': resume ? 'resume' : 'status',
        'resumed': false,
        'fileOutcome': pending.isEmpty ? 'clean' : 'recovery_pending',
        'pendingTransactionIds': pending,
        'requiresTransactionSelection': pending.length > 1,
      };
      if (!resume) {
        return _success(
          json,
          {
            'schemaVersion': 1,
            'status': 'ok',
            'operation': operation,
            ...state(),
          },
          pending.isEmpty
              ? 'No pending transactions.'
              : 'Pending transactions:\n${pending.join('\n')}',
        );
      }
      if (requested != null && !pending.contains(requested)) {
        return _failure(
          'No pending transaction matches $requested.',
          json: json,
          operation: operation,
          details: {
            ...state(),
            'transactionId': requested,
            'fileOutcome': 'rejected',
          },
        );
      }
      if (pending.isEmpty) {
        return _success(json, {
          'schemaVersion': 1,
          'status': 'ok',
          'operation': operation,
          ...state(),
          'recoveryAction': 'none',
        }, 'No pending transactions.');
      }
      if (requested == null && pending.length > 1) {
        return _failure(
          'Select one pending transaction with --transaction.',
          json: json,
          operation: operation,
          exitCode: 64,
          details: state(),
        );
      }
      selected = requested ?? pending.single;
      final result = await transaction.recoverReviewed(transactionId: selected);
      final discarded = result.discardedEmptyStage;
      final committed =
          result.writtenPaths.isNotEmpty || result.removedPaths.isNotEmpty;
      final action = discarded
          ? 'discarded_empty_stage'
          : committed
          ? 'postcommit_cleanup'
          : 'prepared_rollback';
      final outcome = discarded
          ? 'clean'
          : committed
          ? 'committed'
          : 'rolled_back';
      try {
        pending = await transaction.pendingReviewedTransactions();
      } catch (error) {
        if (error is! TransactionException && error is! FileSystemException) {
          rethrow;
        }
        final message = switch (error) {
          TransactionException() => error.message,
          FileSystemException() => error.message,
          _ => '',
        };
        return _failure(
          'Recovery completed, but pending transaction status could not be verified: $message',
          json: json,
          operation: operation,
          details: {
            'resumed': true,
            'transactionId': selected,
            'recoveryAction': action,
            'fileOutcome': outcome,
            'pendingStatus': 'unconfirmed',
            if (error is TransactionException) ...{
              'conflicts': _conflicts(error),
              'outstandingPaths': [
                for (final conflict in error.conflicts) conflict.relativePath,
              ],
            },
            if (error is FileSystemException && error.path != null)
              'outstandingPaths': [error.path],
            'writtenPaths': result.writtenPaths,
            'removedPaths': result.removedPaths,
          },
        );
      }
      return _success(
        json,
        {
          'schemaVersion': 1,
          'status': 'ok',
          'operation': operation,
          ...state(),
          'resumed': true,
          'transactionId': selected,
          'recoveryAction': action,
          'fileOutcome': outcome,
          'rolledBack': !discarded && !committed,
          'writtenPaths': result.writtenPaths,
          'removedPaths': result.removedPaths,
        },
        'Recovery $action completed for $selected.${pending.isEmpty ? '' : '\nPending transactions:\n${pending.join('\n')}'}',
      );
    } on TransactionException catch (error) {
      final conflicts = _conflicts(error);
      return _failure(
        error.message,
        json: json,
        operation: operation,
        details: {
          'transactionId': ?selected,
          'fileOutcome': selected == null ? 'rejected' : 'recovery_pending',
          'recoveryAction': 'recovery_blocked',
          'rolledBack': error.rolledBack,
          'conflicts': conflicts,
          'outstandingPaths': [
            for (final conflict in error.conflicts) conflict.relativePath,
          ],
          'pendingTransactionIds': pending,
        },
      );
    } on FormatException catch (error) {
      return _failure(error.message, json: json, operation: operation);
    } on FileSystemException catch (error) {
      return _failure(
        error.message,
        json: json,
        operation: operation,
        details: {
          'transactionId': ?selected,
          if (error.path != null) 'outstandingPaths': [error.path],
          'pendingTransactionIds': pending,
        },
      );
    }
  }
}

List<Map<String, String>> _conflicts(TransactionException error) => [
  for (final conflict in error.conflicts)
    {'path': conflict.relativePath, 'reason': conflict.reason},
];

CommandResult _success(bool json, Map<String, Object?> data, String text) =>
    CommandResult.success(json ? jsonEncode(data) : text);

CommandResult _failure(
  String message, {
  required bool json,
  required String operation,
  int exitCode = 1,
  Map<String, Object?> details = const {},
}) => generationFailure(
  message,
  json: json,
  exitCode: exitCode,
  details: {
    ...details,
    'schemaVersion': 1,
    'status': 'error',
    'operation': operation,
  },
);
