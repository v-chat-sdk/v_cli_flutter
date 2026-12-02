import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/generation_plan.dart';
import '../project/project_generator.dart';
import '../project/project_provider_resolution.dart';
import 'plan_command.dart';

/// Shows or validates public configuration and previews supported changes.
final class ConfigCommand extends Command<CommandResult> {
  ConfigCommand(this.context) : _action = null {
    for (final action in ['show', 'validate', 'set']) {
      addSubcommand(ConfigCommand._(context, action));
    }
  }

  ConfigCommand._(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action == 'validate') {
      argParser
        ..addOption(
          'target',
          allowed: ProjectGenerator.acceptedPlatforms,
          help: 'Check one declared platform.',
        )
        ..addOption('env', help: 'Validate one declared environment.');
    } else if (_action == 'set') {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview the checked plan without writes.',
      );
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'config';

  @override
  String get description => switch (_action) {
    'show' => 'Show public settings and the starter configuration.',
    'validate' => 'Validate declared settings and environment mappings.',
    'set' => 'Preview an update to environments.<env>.api_url or .log_level.',
    _ => 'Inspect and plan updates to public project configuration.',
  };

  @override
  String get invocation => switch (_action) {
    'set' => 'vf config set <key> <value> [options]',
    final action? => 'vf config $action [options]',
    _ => 'vf config <command>',
  };

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final root = resolveProjectDirectory(
      context.workingDirectory,
      args.option('project'),
    );
    if (_action == 'set') {
      if (args.rest.length != 2) {
        usageException('Supply one public key and value.');
      }
      final path = args.rest.first.split('.');
      if (path.length != 3 ||
          path[0] != 'environments' ||
          !const {'api_url', 'log_level'}.contains(path[2])) {
        usageException(
          'Choose environments.<env>.api_url or environments.<env>.log_level.',
        );
      }
      return previewPublicSetting(
        root,
        path[1],
        path[2],
        args.rest.last,
        json: context.machineOutput,
      );
    }
    if (args.rest.isNotEmpty) usageException('Use named options for $name.');
    try {
      final state = readProjectSettings(root);
      if (_action == 'validate') {
        final target = args.option('target');
        if (target != null && !state.targets.contains(target)) {
          throw FormatException(
            'Choose a declared app.platforms target: ${state.targets.join(', ')}.',
          );
        }
        final environments = await readProjectEnvironments(
          state,
          environment: args.option('env'),
          validateFields: true,
        );
        final resolution = ProjectProviderResolution.read(state);
        if (resolution.issues
                .where((issue) => issue.code != 'pending_dependency_resolution')
                .firstOrNull
            case final issue?) {
          return projectSettingsFailure(
            issue.message,
            json: context.machineOutput,
            path: issue.path,
            resolution: resolution,
          );
        }
        return projectSettingsResult(
          'config validate',
          context.machineOutput,
          {
            'targets': target == null ? state.targets : [target],
            'environments': environments,
            'providerResolution': resolution.toJson(),
          },
          'Validated ${environments.length} environment(s) for ${target ?? state.targets.join(', ')}.\n'
              '${resolution.describe()}',
        );
      }
      final environments = await readProjectEnvironments(state);
      final manifest = state.manifest;
      final resolution = ProjectProviderResolution.read(state);
      return projectSettingsResult(
        'config show',
        context.machineOutput,
        {
          'projectName': manifest.projectName,
          'displayName': manifest.displayName,
          'organization': manifest.organization,
          'template': state.template?.id ?? 'vf.feature_first',
          'composition': state.selection.composition,
          'modules': state.selection.modules,
          'providers': {
            ...state.selection.planningProviders,
            ...state.runtimeExtensions.providers,
          },
          'providerEvidence': state.runtimeExtensions.installed.isEmpty
              ? 'starter_selection'
              : 'starter_selection_and_runtime_registry',
          'providerResolution': resolution.toJson(),
          'targets': state.targets,
          'defaultEnvironment': state.defaultEnvironment,
          'environments': environments,
          ...readProjectStructure(state),
        },
        '${manifest.displayName} (${manifest.projectName})\n'
            '${state.selection.composition} · ${state.targets.join(', ')}\n'
            'Default environment: ${state.defaultEnvironment}\n'
            '${resolution.describe()}',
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

CommandResult projectSettingsResult(
  String operation,
  bool json,
  Map<String, Object?> data,
  String text,
) => CommandResult.success(
  json
      ? jsonEncode({
          'schemaVersion': 1,
          'status': 'ok',
          'operation': operation,
          ...data,
        })
      : text,
);

CommandResult projectSettingsFailure(
  String message, {
  required bool json,
  String path = 'vf.yaml',
  ProjectProviderResolution? resolution,
}) => generationFailure(
  message,
  json: json,
  details: {
    if (resolution != null) 'providerResolution': resolution.toJson(),
    'error': {
      'code': 'invalid_project_configuration',
      'message': message,
      'path': path,
      'remedy': resolution == null
          ? 'Correct the reported project setting and run the command again.'
          : 'Correct the reported Pub file and run the command again.',
    },
  },
);

CommandResult previewPublicSetting(
  Directory root,
  String env,
  String key,
  String value, {
  required bool json,
}) {
  return previewEnvironmentPlan(
    () => GenerationPlan.environmentSetting(root, env, key, value),
    json: json,
  );
}

CommandResult previewEnvironmentPlan(
  GenerationPlan Function() build, {
  required bool json,
}) {
  try {
    final plan = build();
    return CommandResult.success(
      json
          ? jsonEncode(plan.toJson())
          : '${plan.describe()}\nSave the JSON preview and run vf plan apply with --approve ${plan.id}.',
    );
  } on ManagedEnvironmentUnavailable catch (error) {
    return generationFailure(
      error.message,
      json: json,
      details: {
        'fileOutcome': 'rejected',
        'error': {
          'code': 'environment_change_unavailable',
          'message': error.message,
          'path': 'vf.yaml',
          'remedy':
              'Use a generated Web-only project with its managed launchers.',
        },
      },
    );
  } on FormatException catch (error) {
    return projectSettingsFailure(error.message, json: json);
  } on FileSystemException {
    return projectSettingsFailure(
      'Choose an accessible generated project with --project.',
      json: json,
    );
  }
}
