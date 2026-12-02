part of '../vf_core.dart';

/// Bounded, metadata-only inspection of one scope at the time of the read.
final class VfScopeSnapshot {
  VfScopeSnapshot._(VfScope scope)
    : scopeId = scope.id,
      parentId = scope.parent?.id,
      state = scope._closed
          ? 'closed'
          : scope.isOpen
          ? 'open'
          : 'closing',
      pendingCreations = scope._pending,
      creations = scope._creations,
      disposals = scope._disposals,
      initializationFailures = scope._initFailures,
      disposalFailures = scope._disposalFailures,
      activeResourceCount = scope._resources.length,
      registrations = List.unmodifiable(scope._bindingMetadata()),
      resources = List.unmodifiable(
        scope._resources
            .take(scope._runtime._snapshotLimit)
            .map((resource) => resource.id),
      ),
      recentResolutions = scope._history == null
          ? const []
          : List.unmodifiable(scope._history!);

  final String scopeId;
  final String? parentId;
  final String state;
  final int pendingCreations;
  final int creations;
  final int disposals;
  final int initializationFailures;
  final int disposalFailures;
  final int activeResourceCount;
  final List<Map<String, Object?>> registrations;
  final List<String> resources;
  final List<Map<String, Object?>> recentResolutions;
}

/// A detached, immutable projection of the attached scope tree. Declarations
/// appear once per owner. A skipped branch makes both projections incomplete.
typedef VfScopeTreeSnapshot = ({
  List<Map<String, Object?>> scopes,
  List<Map<String, Object?>> registrations,
  bool scopesTruncated,
  bool registrationsTruncated,
});

Map<String, Object?> _registrationMetadata(_Binding binding, String state) {
  final definition = binding.definition;
  return Map.unmodifiable({
    ...definition.key._metadata,
    'bindingId': binding.id,
    'ownerScopeId': binding.owner.id,
    'kind': definition._factory ? 'factory' : 'singleton',
    'ownership': definition.ownership.name,
    'modulePrivate': definition.modulePrivate,
    'state': state,
    if (binding.inheritedBindingId != null)
      'overridesBindingId': binding.inheritedBindingId,
  });
}
