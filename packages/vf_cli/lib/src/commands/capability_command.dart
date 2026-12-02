import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/generation_plan.dart';
import '../project/external_provider_registry.dart';
import '../project/module_selection.dart';
import '../project/project_generator.dart';
import '../project/project_provider_resolution.dart';
import 'config_command.dart';

/// Inspects capabilities and previews reviewed capability composition changes.
final class CapabilityCommand extends Command<CommandResult> {
  CapabilityCommand(this.context) : _action = null {
    for (final action in ['list', 'enable', 'disable']) {
      addSubcommand(CapabilityCommand._(context, action));
    }
  }

  CapabilityCommand._(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action == 'list') {
      argParser.addOption(
        'target',
        allowed: ProjectGenerator.acceptedPlatforms,
        help: 'Check one declared platform.',
      );
    } else {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview the reviewed capability plan without writes.',
      );
      if (_action == 'enable') {
        argParser.addOption(
          'provider',
          help: 'Select an explicit provider ID when enabling.',
        );
      } else if (_action == 'disable') {
        argParser.addFlag(
          'exclude',
          negatable: false,
          help: 'Transition to a custom composition and exclude the provider package.',
        );
      }
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'capability';

  @override
  String get description => switch (_action) {
    'list' => 'List declared providers and supported project targets.',
    'enable' => 'Preview enabling a capability in the generated project.',
    'disable' =>
      'Preview disabling or excluding a capability in the generated project.',
    _ => 'Inspect and plan changes to the project capability selection.',
  };

  @override
  String get invocation => switch (_action) {
    'list' => 'vf capability list [options]',
    'enable' => 'vf capability enable <id> [options]',
    'disable' => 'vf capability disable <id> [options]',
    _ => 'vf capability <command>',
  };

  @override
  CommandResult run() {
    final args = argResults!;
    final root = resolveProjectDirectory(
      context.workingDirectory,
      args.option('project'),
    );
    if (_action == 'enable' || _action == 'disable') {
      if (args.rest.length != 1) {
        usageException('Supply one capability ID.');
      }
      final action = _action == 'enable'
          ? CapabilityAction.enable
          : args.flag('exclude')
          ? CapabilityAction.exclude
          : CapabilityAction.disable;
      final CapabilityChange change = (
        action: action,
        capabilityId: args.rest.single,
        providerId: _action == 'enable' ? args.option('provider') : null,
      );
      return _previewCapabilityPlan(
        () => GenerationPlan.capability(root, change),
        json: context.machineOutput,
      );
    }
    if (args.rest.isNotEmpty) {
      usageException('Use named options for vf capability list.');
    }
    try {
      final state = readProjectSettings(root);
      final target = args.option('target');
      if (target != null && !state.targets.contains(target)) {
        throw FormatException(
          'Choose a declared app.platforms target: ${state.targets.join(', ')}.',
        );
      }
      final selection = state.selection;
      final resolution = ProjectProviderResolution.read(state);
      final official = ModuleSelection().installedProviders;
      final external = state.runtimeExtensions;
      final installed = {
        ...selection.installedProviders,
        ...external.providers,
      };
      final capabilities = [
        for (final entry in {...official, ...installed}.entries)
          _capability(
            selection,
            entry.key,
            installed[entry.key],
            official[entry.key],
            external,
            state.targets,
            target,
            resolution,
          ),
      ];
      return projectSettingsResult(
        'capability list',
        context.machineOutput,
        {
          'composition': selection.composition,
          'disabledModules': selection.disabledModules,
          'targets': target == null ? state.targets : [target],
          'capabilities': capabilities,
          'providerResolution': resolution.toJson(),
        },
        [
          for (final capability in capabilities)
            '${capability['id']}: ${capability['status']}'
                '${capability['provider'] == null ? '' : ' (${capability['provider']}, ${capability['resolution']})'}'
                '${(capability['unsupportedTargets'] as List).isEmpty ? '' : ' — unsupported on ${(capability['unsupportedTargets'] as List).join(', ')}'}',
          if (selection.disabledModules.isNotEmpty)
            'Disabled modules: ${selection.disabledModules.join(', ')}',
          resolution.describe(),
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

CommandResult _previewCapabilityPlan(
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
  } on FormatException catch (error) {
    return projectSettingsFailure(error.message, json: json);
  } on FileSystemException {
    return projectSettingsFailure(
      'Choose an accessible generated project with --project.',
      json: json,
    );
  }
}

Map<String, Object?> _capability(
  ModuleSelection selection,
  String id,
  String? provider,
  String? official,
  ProjectRuntimeExtensions external,
  List<String> targets,
  String? selected,
  ProjectProviderResolution resolution,
) {
  final declared = selected == null ? targets : [selected];
  final supported = declared
      .where(
        (target) => external.providers.containsKey(id)
            ? external.supportsTarget(id, target)
            : selection.supportsPlanningTarget(id, target),
      )
      .toList();
  final disabled =
      provider != null &&
      !external.providers.containsKey(id) &&
      selection.isCapabilityDisabled(id);
  return {
    'id': id,
    'provider': provider,
    'officialProvider': official,
    'status': provider == null
        ? 'excluded'
        : disabled
        ? 'disabled'
        : supported.isEmpty
        ? 'unsupported'
        : 'declared',
    'supportedTargets': provider == null ? const <String>[] : supported,
    'unsupportedTargets': provider == null
        ? const <String>[]
        : declared.where((target) => !supported.contains(target)).toList(),
    'resolution': provider == null
        ? 'not_applicable'
        : resolution.forProvider(provider),
  };
}
