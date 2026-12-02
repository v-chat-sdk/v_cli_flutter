import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/generation_plan.dart';
import 'config_command.dart';

/// Inspects public environment mappings and previews supported setting changes.
final class EnvCommand extends Command<CommandResult> {
  EnvCommand(this.context) : _action = null {
    for (final action in ['list', 'add', 'set', 'remove']) {
      addSubcommand(EnvCommand._(context, action));
    }
  }

  EnvCommand._(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action != 'list') {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview without writes.',
      );
    }
    if (_action == 'add') {
      argParser
        ..addOption(
          'from',
          help: 'Copy public values from a declared environment.',
        )
        ..addOption(
          'role',
          allowed: ['development', 'staging', 'production'],
          defaultsTo: 'development',
        )
        ..addMultiOption(
          'set',
          splitCommas: false,
          help: 'Supply a public field as field=JSON.',
        );
    } else if (_action == 'remove') {
      argParser.addOption(
        'default',
        help: 'Select a replacement default environment.',
      );
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'env';

  @override
  String get description => switch (_action) {
    'list' => 'List validated environments and their launch mappings.',
    'set' => 'Preview a reviewed change to one public environment field.',
    'add' => 'Preview the addition of a managed environment.',
    'remove' => 'Preview the removal of a managed environment.',
    _ => 'Inspect public Flutter environments.',
  };

  @override
  String get invocation => switch (_action) {
    'list' => 'vf env list [options]',
    'set' => 'vf env set <name> <key> <value> [options]',
    'add' || 'remove' => 'vf env $name <name> [options]',
    _ => 'vf env <command>',
  };

  Map<String, Object?> _parseAddValues(List<String> entries) {
    final values = <String, Object?>{};
    for (final entry in entries) {
      final separator = entry.indexOf('=');
      if (separator <= 0) usageException('Supply --set as field=JSON.');
      final key = entry.substring(0, separator);
      if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(key)) {
        usageException('Use a public field name in --set.');
      }
      if (values.containsKey(key)) {
        usageException('Supply $key only once in --set.');
      }
      final Object? value;
      try {
        value = jsonDecode(entry.substring(separator + 1));
      } on FormatException {
        usageException('Supply a JSON value for $key in --set.');
      }
      if (value is! String && value is! int && value is! bool) {
        usageException('Supply a JSON string, integer or boolean for $key.');
      }
      values[key] = value;
    }
    return values;
  }

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final root = resolveProjectDirectory(
      context.workingDirectory,
      args.option('project'),
    );
    final arity = switch (_action) {
      'list' => 0,
      'set' => 3,
      _ => 1,
    };
    if (args.rest.length != arity) {
      usageException('Expected $arity positional argument(s).');
    }
    if (_action == 'set') {
      final [env, key, value] = args.rest;
      return previewPublicSetting(
        root,
        env,
        key,
        value,
        json: context.machineOutput,
      );
    }
    if (_action == 'add' || _action == 'remove') {
      final environment = args.rest.single;
      final input = _action == 'add'
          ? <String, Object?>{
              'name': environment,
              'from': args.option('from'),
              'role': args.option('role'),
              'values': _parseAddValues(args.multiOption('set')),
            }
          : <String, Object?>{
              'name': environment,
              'default': args.option('default'),
            };
      return previewEnvironmentPlan(
        () => GenerationPlan.managedEnvironment(root, _action!, input),
        json: context.machineOutput,
      );
    }
    try {
      final state = readProjectSettings(root);
      final environments = await readProjectEnvironments(state);
      return projectSettingsResult(
        'env list',
        context.machineOutput,
        {
          'defaultEnvironment': state.defaultEnvironment,
          'environments': environments,
        },
        [
          for (final env in environments)
            '${env['id']} (${env['role']}${env['default'] == true ? ', default' : ''})',
        ].join('\n'),
      );
    } on FormatException catch (error) {
      return projectSettingsFailure(error.message, json: context.machineOutput);
    } on FileSystemException {
      return projectSettingsFailure(
        'Choose an accessible generated project with --project.',
        json: context.machineOutput,
      );
    }
  }
}
