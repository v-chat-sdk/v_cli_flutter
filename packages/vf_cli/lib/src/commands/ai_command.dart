import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/generated_file_transaction.dart';
import '../project/generation_plan.dart';
import 'plan_command.dart';

/// Previews and checks project-owned AI guidance.
final class AiCommand extends Command<CommandResult> {
  AiCommand(this.context, {this.aiCommandSchema}) : _action = null {
    addSubcommand(AiCommand._(context, aiCommandSchema, 'init'));
    addSubcommand(AiCommand._(context, aiCommandSchema, 'check'));
  }

  AiCommand._(this.context, this.aiCommandSchema, this._action) {
    if (_action == 'init') {
      argParser
        ..addOption(
          'profile',
          valueHelp: 'id',
          help: 'Select a guidance profile.',
        )
        ..addFlag('llms', negatable: false, help: 'Include the llms.txt index.')
        ..addFlag(
          'dry-run',
          negatable: false,
          help: 'Preview without writing files.',
        );
    }
    argParser.addFlag('json', negatable: false, help: 'Print one JSON result.');
  }

  final CommandContext context;
  final List<Map<String, Object?>> Function()? aiCommandSchema;
  final String? _action;

  @override
  String get name => _action ?? 'ai';

  @override
  String get description => switch (_action) {
    'init' => 'Preview a reviewed project guidance plan.',
    'check' => 'Check managed project guidance without writing.',
    _ => 'Preview and inspect project AI guidance.',
  };

  @override
  String get invocation => switch (_action) {
    'init' => 'vf ai init [--profile <id>] [--llms] [--dry-run] [--json]',
    'check' => 'vf ai check [--json]',
    _ => 'vf ai <command>',
  };

  @override
  CommandResult run() {
    final args = argResults!;
    final json =
        context.machineOutput ||
        args.flag('json') ||
        (globalResults?.flag('json') ?? false);
    if (args.rest.isNotEmpty) {
      return generationFailure(
        'Unexpected arguments. Usage: $invocation',
        json: json,
        exitCode: 64,
      );
    }
    final supplier = aiCommandSchema;
    if (supplier == null) {
      return generationFailure(
        'Command discovery is unavailable. Run this command through vf.',
        json: json,
      );
    }
    try {
      final root = Directory(context.workingDirectory);
      if (_action == 'init') {
        final plan = GenerationPlan.aiGuidance(
          root,
          commandSchema: supplier(),
          profile: args.option('profile') ?? 'default',
          llms: args.wasParsed('llms') ? args.flag('llms') : null,
        );
        return CommandResult.success(
          json
              ? jsonEncode(plan.toJson())
              : '${plan.describe()}\nSave the JSON preview and run vf plan apply with --approve ${plan.id}.',
        );
      }
      final report = inspectAiGuidance(root, commandSchema: supplier());
      if (json) {
        return CommandResult.success(jsonEncode({'status': 'ok', ...report}));
      }
      final outputs = report['outputs'] as List;
      return CommandResult.success(
        [
          'Guidance ${report['current'] == true ? 'is current' : 'needs attention'}.',
          for (final output in outputs)
            '${(output as Map)['path']}: ${output['status']}',
        ].join('\n'),
      );
    } on FormatException catch (error) {
      return generationFailure(error.message, json: json);
    } on TransactionException catch (error) {
      return generationFailure(
        error.message,
        json: json,
        details: {
          'conflicts': [
            for (final conflict in error.conflicts)
              {'path': conflict.relativePath, 'reason': conflict.reason},
          ],
        },
      );
    } on FileSystemException {
      return generationFailure(
        'Choose an accessible generated project and retry.',
        json: json,
      );
    }
  }
}
