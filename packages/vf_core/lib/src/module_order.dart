part of '../vf_core.dart';

typedef _CapabilitySelection = ({
  String moduleId,
  VfCapabilityKey<Object>? key,
  VfKey<Object>? binding,
  VfCapabilityAvailability availability,
});

typedef _ModulePlan = ({
  List<VfModule> ordered,
  Map<VfCapabilityKey<Object>, _CapabilitySelection> typed,
  Map<String, Set<VfKey<Object>>> capabilityDependencies,
});

_ModulePlan _planModules(
  VfRuntime runtime,
  Iterable<VfModule> modules,
  Set<String> disabled,
  Set<VfCapabilityKey<Object>> requiredCapabilities,
  List<({VfCapabilityKey<Object> trigger, VfCapabilityKey<Object> companion})>
  sameOwnerCapabilities,
  String? targetId,
) {
  final byId = <String, VfModule>{};
  final declarations = <String, Map<String, _CapabilitySelection>>{};
  for (final module in modules) {
    if (module.id.isEmpty || byId.containsKey(module.id)) {
      throw runtime._failure(
        'module_duplicate',
        'startup',
        'Use a distinct nonempty ID for each module.',
        {'moduleId': module.id},
      );
    }
    byId[module.id] = module;
    declarations[module.id] = _moduleCapabilities(
      runtime,
      module,
      targetId,
      disabled: disabled.contains(module.id),
    );
  }
  for (final id in disabled) {
    if (!byId.containsKey(id)) {
      throw runtime._failure(
        'module_missing',
        'startup',
        'Disable only a declared module.',
        {'moduleId': id},
      );
    }
  }
  if (byId.isEmpty &&
      requiredCapabilities.isEmpty &&
      sameOwnerCapabilities.isEmpty) {
    return (
      ordered: const [],
      typed: const {},
      capabilityDependencies: const {},
    );
  }

  final displaced = _validateReplacements(
    runtime,
    byId,
    declarations,
    disabled,
  );
  final providers = <String, _CapabilitySelection>{};
  final typed = <VfCapabilityKey<Object>, _CapabilitySelection>{};
  final active = <String, VfModule>{};
  final excluded = <String, VfCapabilityAvailability>{};
  final bindingIds = <String, String>{};
  final routeIds = <String, String>{};
  for (final module in byId.values) {
    if (displaced.contains(module.id)) continue;
    final claims = declarations[module.id]!;
    if (disabled.contains(module.id)) {
      for (final claim in claims.values) {
        if (claim.key case final key?) typed.putIfAbsent(key, () => claim);
      }
      excluded[module.id] = VfCapabilityAvailability.disabled;
      continue;
    }
    for (final MapEntry(:key, :value) in claims.entries) {
      final first = providers[key];
      if (first != null) {
        throw runtime._failure(
          'capability_conflict',
          'startup',
          'Select one provider or declare an explicit replacement.',
          {
            'capability': key,
            'modules': [first.moduleId, module.id],
          },
        );
      }
      providers[key] = value;
    }
    if (module._canonical && !_supportsTarget(module, runtime.target)) {
      excluded[module.id] = VfCapabilityAvailability.unsupported;
      continue;
    }
    active[module.id] = module;
    _indexContributions(
      runtime,
      module.id,
      'bindingIds',
      module.registrations.map((item) => item.bindingId).nonNulls,
      bindingIds,
    );
    _indexContributions(
      runtime,
      module.id,
      'routeIds',
      module.routeIds,
      routeIds,
    );
  }
  for (final claim in providers.values) {
    if (claim.key case final key?) typed[key] = claim;
  }
  for (final key in requiredCapabilities) {
    _requireCapability(runtime, key.id, typed[key], 'startup');
  }

  for (final (trigger: trigger, companion: companion)
      in sameOwnerCapabilities) {
    final first = typed[trigger];
    if (first == null ||
        first.availability != VfCapabilityAvailability.available) {
      continue;
    }
    final second = _requireCapability(
      runtime,
      companion.id,
      typed[companion],
      'startup',
    );
    if (first.moduleId != second.moduleId) {
      throw runtime._failure(
        'capability_conflict',
        'startup',
        'Select the trigger and its companion from the same provider.',
        {
          'capability': trigger.id,
          'companion': companion.id,
          'modules': [first.moduleId, second.moduleId],
        },
      );
    }
  }

  final edges = <String, Set<String>>{};
  final capabilityDependencies = <String, Set<VfKey<Object>>>{};
  for (final module in active.values) {
    final dependencies = {...module.dependencies};
    final keys = <VfKey<Object>>{};
    for (final id in module.requiresCapabilities) {
      final provider = _requireCapability(
        runtime,
        id,
        providers[id],
        'startup',
        moduleId: module.id,
      );
      if (provider.moduleId != module.id) dependencies.add(provider.moduleId);
      if (provider.binding case final key?) keys.add(key);
    }
    for (final key in module.requiredCapabilities) {
      final provider = _requireCapability(
        runtime,
        key.id,
        typed[key],
        'startup',
        moduleId: module.id,
      );
      if (provider.moduleId != module.id) dependencies.add(provider.moduleId);
      keys.add(provider.binding!);
    }
    for (final id in dependencies) {
      if (active.containsKey(id)) continue;
      if (excluded[id] == VfCapabilityAvailability.unsupported) {
        throw runtime._failure(
          'capability_unsupported',
          'startup',
          'Select a module dependency supported on the runtime target.',
          {'moduleId': module.id, 'dependencyId': id, 'target': targetId},
        );
      }
      throw runtime._failure(
        'module_missing',
        'startup',
        'Enable the declared module dependency or depend on a replaceable capability.',
        {'moduleId': module.id, 'dependencyId': id},
      );
    }
    edges[module.id] = dependencies;
    capabilityDependencies[module.id] = keys;
  }

  return (
    ordered: _sortModules(runtime, active, edges),
    typed: typed,
    capabilityDependencies: capabilityDependencies,
  );
}

Map<String, _CapabilitySelection> _moduleCapabilities(
  VfRuntime runtime,
  VfModule module,
  String? targetId, {
  required bool disabled,
}) {
  final claims = <String, _CapabilitySelection>{};
  if (disabled && !module._canonical) return claims;
  if (module._canonical) {
    if (module.capabilities.isNotEmpty) {
      throw runtime._failure(
        'provider_descriptor_invalid',
        'startup',
        'Declare provider capabilities with typed keys.',
        {'moduleId': module.id},
      );
    }
    final VfProviderDescriptor projected;
    try {
      projected = module.projectDescriptor();
    } on VfFailure catch (failure) {
      throw runtime._failure(failure.code, failure.operation, failure.message, {
        ...failure.context,
        'moduleId': module.id,
      });
    }
    final provided = module.descriptor;
    if (provided != null) {
      final field = _descriptorsDiffer(projected, provided);
      if (field != null) {
        throw runtime._failure(
          'provider_descriptor_invalid',
          'startup',
          'Update the provider descriptor to match its compiled declaration.',
          {'moduleId': module.id, 'field': field},
        );
      }
    }
    if (!disabled && runtime.target == null) {
      throw runtime._failure(
        'capability_unsupported',
        'startup',
        'Pass a canonical application target for typed provider composition.',
        {'moduleId': module.id},
      );
    }
    for (final MapEntry(key: capability, value: binding)
        in module.providedCapabilities.entries) {
      claims[capability.id] = (
        moduleId: module.id,
        key: capability,
        binding: binding,
        availability: disabled
            ? VfCapabilityAvailability.disabled
            : _supportsTarget(module, runtime.target)
            ? VfCapabilityAvailability.available
            : VfCapabilityAvailability.unsupported,
      );
    }
    return claims;
  }

  for (final capability in module.capabilities) {
    if (capability.id.isEmpty) {
      throw runtime._failure(
        'capability_unsupported',
        'startup',
        'Use a nonempty capability ID.',
        {'capability': capability.id, 'moduleId': module.id},
      );
    }
    if (claims.containsKey(capability.id)) {
      throw runtime._failure(
        'capability_conflict',
        'startup',
        'Declare the capability only once per module.',
        {'capability': capability.id, 'moduleId': module.id},
      );
    }
    claims[capability.id] = (
      moduleId: module.id,
      key: null,
      binding: null,
      availability: disabled
          ? VfCapabilityAvailability.disabled
          : capability.targets.isEmpty ||
                (targetId != null && capability.supports(targetId))
          ? VfCapabilityAvailability.available
          : VfCapabilityAvailability.unsupported,
    );
  }
  return claims;
}

bool _supportsTarget(VfModule module, VfTarget? target) =>
    target != null && (module.targets?.contains(target) ?? true);

Set<String> _validateReplacements(
  VfRuntime runtime,
  Map<String, VfModule> byId,
  Map<String, Map<String, _CapabilitySelection>> declarations,
  Set<String> disabled,
) {
  final owners = <String, String>{};
  final replacedCapabilities = <String, String>{};
  for (final module in byId.values) {
    if (disabled.contains(module.id)) continue;
    final groups = <String, Set<String>>{};
    for (final MapEntry(key: capability, value: originalId)
        in module.replaces.entries) {
      final targets = declarations[originalId];
      final original = targets?[capability];
      final replacement = declarations[module.id]![capability];
      final first = replacedCapabilities[capability];
      if (first != null) {
        throw runtime._failure(
          'capability_conflict',
          'startup',
          'Select one replacement for this capability.',
          {
            'capability': capability,
            'modules': [first, module.id],
          },
        );
      }
      if (original == null ||
          replacement == null ||
          originalId == module.id ||
          disabled.contains(originalId) ||
          (original.key != null && original.key != replacement.key)) {
        throw runtime._failure(
          'invalid_replacement',
          'startup',
          'Name an active original provider and supply the same capability contract.',
          {
            'capability': capability,
            'moduleId': module.id,
            'targetModuleId': originalId,
          },
        );
      }
      replacedCapabilities[capability] = module.id;
      groups.putIfAbsent(originalId, () => {}).add(capability);
    }
    for (final MapEntry(key: originalId, value: covered) in groups.entries) {
      final missing =
          declarations[originalId]!.keys
              .where((capability) => !covered.contains(capability))
              .toList()
            ..sort();
      if (missing.isNotEmpty) {
        throw runtime._failure(
          'provider_replacement_incomplete',
          'startup',
          'Replace every capability in the displaced activation unit together.',
          {
            'moduleId': module.id,
            'targetModuleId': originalId,
            'missingCapabilities': List.unmodifiable(missing),
          },
        );
      }
      owners[originalId] = module.id;
    }
  }
  if (owners.values.any(owners.containsKey)) {
    throw runtime._failure(
      'invalid_replacement',
      'startup',
      'Select replacement providers directly without replacement chains.',
    );
  }
  return owners.keys.toSet();
}

_CapabilitySelection _requireCapability(
  VfRuntime runtime,
  String id,
  _CapabilitySelection? selection,
  String operation, {
  String? moduleId,
}) {
  final availability =
      selection?.availability ?? VfCapabilityAvailability.missing;
  final code = availability.errorCode;
  if (code == null) return selection!;
  final failure = runtime._failure(
    code.code,
    operation,
    'Select an enabled provider for this capability on the runtime target.',
    {
      'capability': id,
      'availability': availability.name,
      'moduleId': ?moduleId,
      'providerId': ?selection?.moduleId,
      'target': ?runtime.target?.id,
    },
  );
  if (operation == 'resolve') runtime.root._recordResolutionIssue(failure);
  throw failure;
}

void _indexContributions(
  VfRuntime runtime,
  String moduleId,
  String field,
  Iterable<String> ids,
  Map<String, String> owners,
) {
  for (final id in ids) {
    final previous = owners.putIfAbsent(id, () => moduleId);
    if (previous != moduleId) {
      throw runtime._failure(
        'provider_descriptor_invalid',
        'startup',
        'Declare each projected ID once in the selected composition.',
        {'moduleId': moduleId, 'conflictingModuleId': previous, 'field': field},
      );
    }
  }
}

String? _descriptorsDiffer(VfProviderDescriptor a, VfProviderDescriptor b) {
  if (a.schemaVersion != b.schemaVersion) return 'schemaVersion';
  if (a.providerId != b.providerId) return 'providerId';
  if (!_sameDescriptorItems(a.targets, b.targets)) return 'targets';
  if (!_sameDescriptorItems(a.provides, b.provides)) return 'provides';
  if (!_sameDescriptorItems(a.requiresCapabilities, b.requiresCapabilities)) {
    return 'requiresCapabilities';
  }
  if (!_sameDescriptorItems(a.moduleDependencies, b.moduleDependencies)) {
    return 'moduleDependencies';
  }
  if (!_sameDescriptorItems(a.routeIds, b.routeIds)) return 'routeIds';
  if (!_sameDescriptorItems(a.bindingIds, b.bindingIds)) return 'bindingIds';
  return null;
}

bool _sameDescriptorItems(List<Object> a, List<Object> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<VfModule> _sortModules(
  VfRuntime runtime,
  Map<String, VfModule> active,
  Map<String, Set<String>> remaining,
) {
  final ordered = <VfModule>[];
  final ready = SplayTreeSet<String>();
  final dependents = <String, List<String>>{};
  for (final MapEntry(key: id, value: dependencies) in remaining.entries) {
    if (dependencies.isEmpty) ready.add(id);
    for (final dependency in dependencies) {
      (dependents[dependency] ??= []).add(id);
    }
  }
  while (ready.isNotEmpty) {
    final id = ready.first;
    ready.remove(id);
    remaining.remove(id);
    ordered.add(active[id]!);
    for (final dependent in dependents[id] ?? const <String>[]) {
      final edges = remaining[dependent]!;
      edges.remove(id);
      if (edges.isEmpty) ready.add(dependent);
    }
  }
  if (remaining.isNotEmpty) {
    throw runtime._failure(
      'module_cycle',
      'startup',
      'Remove the module dependency cycle.',
      {'modules': List<String>.unmodifiable(remaining.keys.toList()..sort())},
    );
  }
  return ordered;
}
