import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/extension_bundle.dart';
import '../project/external_provider_registry.dart';
import '../project/generation_plan.dart';
import '../project/module_selection.dart';
import '../project/project_generator.dart';
import '../project/project_provider_resolution.dart';
import 'config_command.dart';
import 'plan_command.dart';

/// Discovers official and external adapters and previews adapter selection changes.
final class AdapterCommand extends Command<CommandResult> {
  AdapterCommand(this.context) : _action = null {
    for (final action in const ['list', 'info', 'select', 'remove']) {
      addSubcommand(AdapterCommand._action(context, action));
    }
  }

  AdapterCommand._action(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action == 'list') {
      argParser
        ..addOption(
          'for',
          valueHelp: 'capability',
          help: 'Filter adapters by declared capability.',
        )
        ..addOption(
          'target',
          allowed: ProjectGenerator.acceptedPlatforms,
          help: 'Check compatibility for one declared platform.',
        );
    } else if (_action == 'info') {
      argParser.addOption(
        'target',
        allowed: ProjectGenerator.acceptedPlatforms,
        help: 'Check compatibility for one declared platform.',
      );
    } else if (_action == 'select') {
      argParser
        ..addOption(
          'source',
          valueHelp: 'path',
          help: 'Stage an external adapter bundle or pinned local artifact.',
        )
        ..addFlag(
          'dry-run',
          negatable: false,
          help: 'Preview the reviewed adapter selection plan without writes.',
        );
    } else if (_action == 'remove') {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview the reviewed adapter removal plan without writes.',
      );
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'adapter';

  @override
  String get description => switch (_action) {
    'list' => 'List official and installed external adapters and active state.',
    'info' => 'Describe an official provider or installed external adapter.',
    'select' => 'Preview selecting an adapter for a capability.',
    'remove' => 'Preview removing an installed external adapter.',
    _ => 'Inspect and plan changes to capability adapters.',
  };

  @override
  String get invocation => switch (_action) {
    'list' => 'vf adapter list [--for <capability>] [--target <platform>] [--project <dir>] [--json]',
    'info' =>
      'vf adapter info <id> [--target <platform>] [--project <dir>] [--json]',
    'select' => 'vf adapter select <capability> <provider> [--source <source>] [--project <dir>] [--dry-run] [--json]',
    'remove' =>
      'vf adapter remove <provider> [--project <dir>] [--dry-run] [--json]',
    _ => 'vf adapter <command>',
  };

  @override
  CommandResult run() {
    final args = argResults!;
    final json =
        context.machineOutput ||
        args.flag('json') ||
        (globalResults?.flag('json') ?? false);
    final arity = switch (_action) {
      'list' => 0,
      'select' => 2,
      _ => 1,
    };
    if (args.rest.length != arity) {
      return generationFailure(
        switch (_action) {
          'list' => 'Use named options for vf adapter list. Usage: $invocation',
          'select' =>
            'Supply one capability ID and one provider ID. Usage: $invocation',
          _ => 'Supply exactly one adapter ID. Usage: $invocation',
        },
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
        'list' => _runList(
          root,
          capability: args.option('for'),
          target: args.option('target'),
          json: json,
        ),
        'info' => _runInfo(
          root,
          args.rest.single,
          target: args.option('target'),
          json: json,
        ),
        'select' => _previewAdapterPlan(
          () => GenerationPlan.extension(
            root,
            kind: ExtensionKind.adapter,
            action: 'select',
            capability: args.rest.first,
            id: args.rest.last,
            source: args.option('source'),
          ),
          json: json,
        ),
        'remove' => _previewAdapterPlan(
          () => GenerationPlan.extension(
            root,
            kind: ExtensionKind.adapter,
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

  CommandResult _runList(
    Directory root, {
    required String? capability,
    required String? target,
    required bool json,
  }) {
    final state = readProjectSettings(root);
    final declaredTargets = _checkedTargets(state.targets, target);
    final runtime = state.runtimeExtensions;
    final resolution = ProjectProviderResolution.read(state);
    final officialUnits = _officialProviderUnits();
    final externalAdapters =
        runtime.installed.values
            .where((bundle) => bundle.kind == ExtensionKind.adapter)
            .toList()
          ..sort((left, right) => left.id.compareTo(right.id));
    final knownCapabilities = <String>{
      ...ModuleSelection.officialCapabilities,
      ...runtime.providers.keys,
      for (final bundle in externalAdapters)
        for (final claim in bundle.package!.descriptor.provides) claim.id,
    };
    if (capability != null && !knownCapabilities.contains(capability)) {
      final choices = knownCapabilities.toList()..sort();
      throw FormatException(
        'Unknown capability "$capability". Choose from ${choices.join(', ')}.',
      );
    }
    final effectiveProviders = _effectiveProviders(
      state.selection,
      runtime,
      knownCapabilities,
    );
    final entries = <Map<String, Object?>>[
      for (final MapEntry(key: providerId, value: capabilities)
          in officialUnits.entries)
        if (capability == null || capabilities.contains(capability))
          _officialAdapterEntry(
            providerId: providerId,
            capabilities: capabilities,
            filterCapability: capability,
            selection: state.selection,
            runtime: runtime,
            effectiveProviders: effectiveProviders,
            checkedTargets: declaredTargets,
            resolution: resolution,
          ),
      for (final bundle in externalAdapters)
        if (capability == null ||
            bundle.package!.descriptor.provides.any(
              (claim) => claim.id == capability,
            ))
          _externalAdapterEntry(
            bundle: bundle,
            filterCapability: capability,
            runtime: runtime,
            checkedTargets: declaredTargets,
            resolution: resolution,
          ),
    ];
    final text = [
      for (final entry in entries)
        '${entry['id']} (${entry['provenance']}, ${entry['status']}, ${entry['resolution']}) — '
            'capabilities: ${(entry['capabilities']! as List).join(', ')}'
            '${(entry['unsupportedTargets']! as List).isEmpty ? '' : ' — unsupported on ${(entry['unsupportedTargets']! as List).join(', ')}'}',
      resolution.describe(),
    ].join('\n');
    return projectSettingsResult('adapter list', json, {
      'composition': state.selection.composition,
      'targets': declaredTargets,
      'capability': ?capability,
      'effectiveProviders': capability == null
          ? effectiveProviders
          : {capability: effectiveProviders[capability]},
      'adapters': entries,
      'providerResolution': resolution.toJson(),
    }, text);
  }

  CommandResult _runInfo(
    Directory root,
    String id, {
    required String? target,
    required bool json,
  }) {
    final state = readProjectSettings(root);
    final declaredTargets = _checkedTargets(state.targets, target);
    final runtime = state.runtimeExtensions;
    final resolution = ProjectProviderResolution.read(state);
    final officialUnits = _officialProviderUnits();
    final externalAdapters =
        runtime.installed.values
            .where((bundle) => bundle.kind == ExtensionKind.adapter)
            .toList()
          ..sort((left, right) => left.id.compareTo(right.id));
    final knownCapabilities = <String>{
      ...ModuleSelection.officialCapabilities,
      ...runtime.providers.keys,
      for (final bundle in externalAdapters)
        for (final claim in bundle.package!.descriptor.provides) claim.id,
    };
    final effectiveProviders = _effectiveProviders(
      state.selection,
      runtime,
      knownCapabilities,
    );
    final external = _findExternalAdapter(externalAdapters, id);
    if (external != null) {
      final entry = _externalAdapterEntry(
        bundle: external,
        filterCapability: null,
        runtime: runtime,
        checkedTargets: declaredTargets,
        resolution: resolution,
      );
      final package = external.package!;
      final files = external.files.keys.toList()..sort();
      final text = [
        '${external.id} (local, ${entry['status']}, ${entry['resolution']})',
        'Package: ${package.name} ${package.version} (${package.library} -> ${package.factory})',
        'Capabilities: ${(entry['capabilities']! as List).join(', ')}',
        'Supported targets: ${(entry['supportedTargets']! as List).join(', ')}',
        if ((entry['unsupportedTargets']! as List).isNotEmpty)
          'Unsupported targets: ${(entry['unsupportedTargets']! as List).join(', ')}',
      ].join('\n');
      return projectSettingsResult('adapter info', json, {
        'id': external.id,
        'kind': external.kind.name,
        'provenance': 'local',
        'adapterStatus': entry['status'],
        'installed': true,
        'active': entry['active'],
        'displaced': false,
        'contentVersion': external.contentVersion,
        'sha256': entry['sha256'],
        'package': entry['package'],
        'providerId': entry['providerId'],
        'descriptor': package.descriptor.toJson(),
        'capabilities': entry['capabilities'],
        'activeCapabilities': entry['activeCapabilities'],
        'replaces': entry['replaces'],
        'targets': entry['targets'],
        'checkedTargets': declaredTargets,
        'supportedTargets': entry['supportedTargets'],
        'unsupportedTargets': entry['unsupportedTargets'],
        'files': files,
        'resolution': entry['resolution'],
        'effectiveProviders': {
          for (final cap in entry['capabilities']! as List<String>)
            cap: effectiveProviders[cap],
        },
        'providerResolution': resolution.toJson(),
      }, text);
    }
    if (officialUnits[id] case final capabilities?) {
      final entry = _officialAdapterEntry(
        providerId: id,
        capabilities: capabilities,
        filterCapability: null,
        selection: state.selection,
        runtime: runtime,
        effectiveProviders: effectiveProviders,
        checkedTargets: declaredTargets,
        resolution: resolution,
      );
      final text = [
        '$id (official, ${entry['status']}, ${entry['resolution']})',
        'Capabilities: ${capabilities.join(', ')}',
        'Supported targets: ${(entry['supportedTargets']! as List).join(', ')}',
        if ((entry['unsupportedTargets']! as List).isNotEmpty)
          'Unsupported targets: ${(entry['unsupportedTargets']! as List).join(', ')}',
      ].join('\n');
      return projectSettingsResult('adapter info', json, {
        'id': id,
        'kind': ExtensionKind.adapter.name,
        'provenance': 'official',
        'adapterStatus': entry['status'],
        'installed': entry['installed'],
        'active': entry['active'],
        'disabled': entry['disabled'],
        'displaced': entry['displaced'],
        'capabilities': capabilities,
        'activeCapabilities': entry['activeCapabilities'],
        'replacedBy': entry['replacedBy'],
        'checkedTargets': declaredTargets,
        'supportedTargets': entry['supportedTargets'],
        'unsupportedTargets': entry['unsupportedTargets'],
        'resolution': entry['resolution'],
        'effectiveProviders': {
          for (final cap in capabilities) cap: effectiveProviders[cap],
        },
        'providerResolution': resolution.toJson(),
      }, text);
    }
    throw FormatException(
      'Unknown adapter "$id". Run vf adapter list to inspect available adapters.',
    );
  }
}

List<String> _checkedTargets(List<String> projectTargets, String? selected) {
  if (selected != null && !projectTargets.contains(selected)) {
    throw FormatException(
      'Choose a declared app.platforms target: ${projectTargets.join(', ')}.',
    );
  }
  return selected == null ? projectTargets : [selected];
}

Map<String, List<String>> _officialProviderUnits() {
  final units = <String, List<String>>{};
  for (final MapEntry(key: capability, value: providerId)
      in ModuleSelection().installedProviders.entries) {
    units.putIfAbsent(providerId, () => <String>[]).add(capability);
  }
  return {
    for (final MapEntry(:key, :value) in units.entries)
      key: List<String>.unmodifiable(value),
  };
}

Map<String, String?> _effectiveProviders(
  ModuleSelection selection,
  ProjectRuntimeExtensions runtime,
  Set<String> capabilities,
) {
  final ordered = capabilities.toList()..sort();
  return {
    for (final capability in ordered)
      capability:
          runtime.providers[capability] ??
          selection.planningProviders[capability],
  };
}

ExtensionBundle? _findExternalAdapter(
  List<ExtensionBundle> adapters,
  String id,
) {
  for (final bundle in adapters) {
    if (bundle.id == id) return bundle;
  }
  final byProviderId = adapters
      .where((bundle) => bundle.package!.descriptor.providerId == id)
      .toList();
  return byProviderId.length == 1 ? byProviderId.single : null;
}

Map<String, Object?> _officialAdapterEntry({
  required String providerId,
  required List<String> capabilities,
  required String? filterCapability,
  required ModuleSelection selection,
  required ProjectRuntimeExtensions runtime,
  required Map<String, String?> effectiveProviders,
  required List<String> checkedTargets,
  required ProjectProviderResolution resolution,
}) {
  final installed = selection.installedProviders.values.contains(providerId);
  final disabled = installed && selection.isModuleDisabled(providerId);
  final activeCapabilities = capabilities
      .where((cap) => effectiveProviders[cap] == providerId)
      .toList();
  final replacedBy = <String, String>{
    for (final cap in capabilities) cap: ?runtime.providers[cap],
  };
  final displaced = replacedBy.isNotEmpty;
  final active = activeCapabilities.isNotEmpty;
  final evaluatedCapabilities = filterCapability == null
      ? capabilities
      : [filterCapability];
  final supportedTargets = checkedTargets
      .where(
        (target) => evaluatedCapabilities.every(
          (cap) => selection.supportsPlanningTarget(cap, target),
        ),
      )
      .toList();
  final unsupportedTargets = checkedTargets
      .where((target) => !supportedTargets.contains(target))
      .toList();
  final status = !installed
      ? 'excluded'
      : displaced
      ? 'replaced'
      : disabled
      ? 'disabled'
      : active
      ? (supportedTargets.isEmpty ? 'unsupported' : 'active')
      : 'installed';
  return {
    'id': providerId,
    'kind': ExtensionKind.adapter.name,
    'provenance': 'official',
    'status': status,
    'installed': installed,
    'active': active,
    'disabled': disabled,
    'displaced': displaced,
    'capabilities': capabilities,
    'activeCapabilities': activeCapabilities,
    'replacedBy': replacedBy,
    'supportedTargets': supportedTargets,
    'unsupportedTargets': unsupportedTargets,
    'resolution': installed
        ? resolution.forProvider(providerId)
        : 'not_applicable',
  };
}

Map<String, Object?> _externalAdapterEntry({
  required ExtensionBundle bundle,
  required String? filterCapability,
  required ProjectRuntimeExtensions runtime,
  required List<String> checkedTargets,
  required ProjectProviderResolution resolution,
}) {
  final package = bundle.package!;
  final descriptor = package.descriptor;
  final capabilities = descriptor.provides.map((claim) => claim.id).toList();
  final activeCapabilities = capabilities
      .where((cap) => runtime.providers[cap] == bundle.id)
      .toList();
  final active = runtime.isActive(bundle.id);
  final declaredTargets = descriptor.targets
      .map((target) => target.id)
      .toList();
  final evaluatedActiveCapabilities =
      filterCapability != null && activeCapabilities.contains(filterCapability)
      ? [filterCapability]
      : activeCapabilities;
  final supportedTargets = checkedTargets
      .where(
        (target) =>
            declaredTargets.contains(target) &&
            evaluatedActiveCapabilities.every(
              (cap) => runtime.supportsTarget(cap, target),
            ),
      )
      .toList();
  final unsupportedTargets = checkedTargets
      .where((target) => !supportedTargets.contains(target))
      .toList();
  final status = active
      ? (supportedTargets.isEmpty ? 'unsupported' : 'active')
      : 'installed';
  return {
    'id': bundle.id,
    'kind': bundle.kind.name,
    'provenance': 'local',
    'status': status,
    'installed': true,
    'active': active,
    'displaced': false,
    'package': {
      'name': package.name,
      'version': package.version,
      'library': package.library,
      'factory': package.factory,
    },
    'providerId': descriptor.providerId,
    'capabilities': capabilities,
    'activeCapabilities': activeCapabilities,
    'replaces': runtime.replacements[bundle.id] ?? const <String, String>{},
    'targets': declaredTargets,
    'supportedTargets': supportedTargets,
    'unsupportedTargets': unsupportedTargets,
    'resolution': resolution.forProvider(bundle.id),
    'sha256': bundle.canonicalSha256,
  };
}

CommandResult _previewAdapterPlan(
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
