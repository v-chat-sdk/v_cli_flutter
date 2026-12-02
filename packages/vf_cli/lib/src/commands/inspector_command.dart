import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/extension_bundle.dart';
import '../project/external_provider_registry.dart';
import '../project/generation_plan.dart';
import '../project/project_provider_resolution.dart';
import 'config_command.dart';
import 'plan_command.dart';

/// Discovers installed diagnostic inspectors and previews changes.
final class InspectorCommand extends Command<CommandResult> {
  InspectorCommand(this.context) : _action = null {
    for (final action in const ['list', 'info', 'add', 'remove']) {
      addSubcommand(InspectorCommand._action(context, action));
    }
  }

  InspectorCommand._action(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action == 'add' || _action == 'remove') {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview the reviewed inspector plan without writes.',
      );
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'inspector';

  @override
  String get description => switch (_action) {
    'list' => 'List installed diagnostic inspectors.',
    'info' => 'Describe an installed diagnostic inspector.',
    'add' => 'Preview installing a local diagnostic inspector bundle.',
    'remove' => 'Preview removing an installed diagnostic inspector.',
    _ => 'Inspect and plan changes to diagnostic inspectors.',
  };

  @override
  String get invocation => switch (_action) {
    'list' => 'vf inspector list [--project <dir>] [--json]',
    'info' => 'vf inspector info <id> [--project <dir>] [--json]',
    'add' => 'vf inspector add <source> [--project <dir>] [--dry-run] [--json]',
    'remove' =>
      'vf inspector remove <id> [--project <dir>] [--dry-run] [--json]',
    _ => 'vf inspector <command>',
  };

  @override
  CommandResult run() {
    final args = argResults!;
    final json =
        context.machineOutput ||
        args.flag('json') ||
        (globalResults?.flag('json') ?? false);
    final arity = _action == 'list' ? 0 : 1;
    if (args.rest.length != arity) {
      return generationFailure(
        arity == 0
            ? 'Use named options for vf inspector list. Usage: $invocation'
            : 'Supply exactly one argument. Usage: $invocation',
        json: json,
        exitCode: 64,
      );
    }
    final root = resolveProjectDirectory(
      context.workingDirectory,
      args.option('project'),
    );
    try {
      return switch (_action) {
        'list' => _runList(root, json: json),
        'info' => _runInfo(root, args.rest.single, json: json),
        'add' => _runAdd(root, args.rest.single, json: json),
        'remove' => _previewInspectorPlan(
          () => GenerationPlan.extension(
            root,
            kind: ExtensionKind.inspector,
            action: 'remove',
            id: args.rest.single,
          ),
          json: json,
        ),
        _ => generationFailure('Unsupported action.', json: json, exitCode: 64),
      };
    } on FormatException catch (error) {
      return projectSettingsFailure(error.message, json: json);
    } on FileSystemException {
      return projectSettingsFailure(
        'Choose an accessible generated project with --project.',
        json: json,
      );
    }
  }

  CommandResult _runList(Directory root, {required bool json}) {
    final state = readProjectSettings(root);
    final runtime = state.runtimeExtensions;
    final resolution = ProjectProviderResolution.read(state);
    final bundles = runtime.installed.values.where(_isInspector).toList()
      ..sort((left, right) => left.id.compareTo(right.id));
    final inspectors = [
      for (final bundle in bundles)
        _inspectorEntry(bundle, state.targets, runtime, resolution),
    ];
    final text = [
      if (inspectors.isEmpty)
        'No diagnostic inspectors installed.'
      else
        for (final entry in inspectors)
          '${entry['id']} (${entry['kind']}, ${entry['status']}, ${entry['resolution']})'
              '${(entry['unsupportedTargets']! as List).isEmpty ? '' : ' — unsupported on ${(entry['unsupportedTargets']! as List).join(', ')}'}',
      resolution.describe(),
    ].join('\n');
    return projectSettingsResult('inspector list', json, {
      'targets': state.targets,
      'inspectors': inspectors,
      'providerResolution': resolution.toJson(),
    }, text);
  }

  CommandResult _runInfo(Directory root, String id, {required bool json}) {
    final state = readProjectSettings(root);
    final runtime = state.runtimeExtensions;
    final bundle = runtime.installed[id];
    if (bundle == null || !_isInspector(bundle)) {
      throw FormatException(
        'Unknown installed inspector "$id". Run vf inspector list to see installed inspectors.',
      );
    }
    final resolution = ProjectProviderResolution.read(state);
    final entry = _inspectorEntry(bundle, state.targets, runtime, resolution);
    final package = bundle.package!;
    final files = bundle.files.keys.toList()..sort();
    final text = [
      '${bundle.id} (${bundle.kind.name}, ${entry['status']}, ${entry['resolution']})',
      'Package: ${package.name} ${package.version} (${package.library} -> ${package.factory})',
      'Provider ID: ${package.descriptor.providerId}',
      'Targets: ${(entry['targets']! as List).join(', ')}',
      if ((entry['unsupportedTargets']! as List).isNotEmpty)
        'Unsupported targets: ${(entry['unsupportedTargets']! as List).join(', ')}',
    ].join('\n');
    return projectSettingsResult('inspector info', json, {
      'id': bundle.id,
      'kind': bundle.kind.name,
      'provenance': 'local',
      'extensionStatus': entry['status'],
      'installed': true,
      'active': entry['active'],
      'contentVersion': bundle.contentVersion,
      'sha256': entry['sha256'],
      'package': entry['package'],
      'providerId': entry['providerId'],
      'descriptor': package.descriptor.toJson(),
      'provides': entry['provides'],
      'requiresCapabilities': entry['requiresCapabilities'],
      'moduleDependencies': entry['moduleDependencies'],
      'targets': entry['targets'],
      'supportedTargets': entry['supportedTargets'],
      'unsupportedTargets': entry['unsupportedTargets'],
      'files': files,
      'resolution': entry['resolution'],
      'providerResolution': resolution.toJson(),
    }, text);
  }

  CommandResult _runAdd(
    Directory root,
    String sourceSpec, {
    required bool json,
  }) {
    return _previewInspectorPlan(
      () => GenerationPlan.extension(
        root,
        kind: ExtensionKind.inspector,
        action: 'add',
        source: sourceSpec,
      ),
      json: json,
    );
  }
}

bool _isInspector(ExtensionBundle bundle) =>
    bundle.kind == ExtensionKind.inspector;

Map<String, Object?> _inspectorEntry(
  ExtensionBundle bundle,
  List<String> projectTargets,
  ProjectRuntimeExtensions runtime,
  ProjectProviderResolution resolution,
) {
  final package = bundle.package!;
  final descriptor = package.descriptor;
  final declaredTargets = descriptor.targets
      .map((target) => target.id)
      .toList();
  final supportedTargets = projectTargets
      .where(declaredTargets.contains)
      .toList();
  final unsupportedTargets = projectTargets
      .where((target) => !declaredTargets.contains(target))
      .toList();
  final active = runtime.isActive(bundle.id);
  return {
    'id': bundle.id,
    'kind': bundle.kind.name,
    'provenance': 'local',
    'status': active ? 'active' : 'installed',
    'installed': true,
    'active': active,
    'package': {
      'name': package.name,
      'version': package.version,
      'library': package.library,
      'factory': package.factory,
    },
    'providerId': descriptor.providerId,
    'provides': [for (final claim in descriptor.provides) claim.id],
    'requiresCapabilities': descriptor.requiresCapabilities,
    'moduleDependencies': descriptor.moduleDependencies,
    'targets': declaredTargets,
    'supportedTargets': supportedTargets,
    'unsupportedTargets': unsupportedTargets,
    'resolution': resolution.forProvider(bundle.id),
    'sha256': bundle.canonicalSha256,
  };
}

CommandResult _previewInspectorPlan(
  GenerationPlan Function() build, {
  required bool json,
}) {
  final plan = build();
  return CommandResult.success(
    json
        ? jsonEncode(plan.toJson())
        : '${plan.describe()}\nSave the JSON preview and run vf plan apply with --approve ${plan.id}.',
  );
}
