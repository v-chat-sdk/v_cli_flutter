part of '../vf_core.dart';

/// Static composition data and an optional asynchronous readiness callback.
final class VfModule {
  VfModule(
    this.id, {
    Set<String> dependencies = const {},
    Iterable<VfRegistration<Object>> registrations = const [],
    Iterable<VfCapability> capabilities = const [],
    Set<String> requiresCapabilities = const {},
    Map<String, String> replaces = const {},
    Map<VfCapabilityKey<Object>, VfKey<Object>> providedCapabilities = const {},
    Set<VfCapabilityKey<Object>> requiredCapabilities = const {},
    Set<VfTarget>? targets,
    Set<String> routeIds = const {},
    this.descriptor,
    this.initialize,
  }) : dependencies = Set.unmodifiable(dependencies),
       registrations = List.unmodifiable(registrations),
       capabilities = List.unmodifiable(capabilities),
       requiresCapabilities = Set.unmodifiable(requiresCapabilities),
       replaces = Map.unmodifiable(replaces),
       providedCapabilities = Map.unmodifiable(providedCapabilities),
       requiredCapabilities = Set.unmodifiable(requiredCapabilities),
       targets = targets == null ? null : Set.unmodifiable(targets),
       routeIds = Set.unmodifiable(routeIds);

  final String id;
  final Set<String> dependencies;
  final List<VfRegistration<Object>> registrations;
  final List<VfCapability> capabilities;
  final Set<String> requiresCapabilities;

  /// Maps each capability to the exact public DI key in this activation unit.
  ///
  /// The matching singleton/value registration must declare a stable binding ID.
  final Map<VfCapabilityKey<Object>, VfKey<Object>> providedCapabilities;

  /// Required typed capabilities whose selected providers must start first.
  final Set<VfCapabilityKey<Object>> requiredCapabilities;

  /// App targets where the entire activation unit is eligible.
  ///
  /// A typed declaration with no explicit set supports all canonical targets.
  final Set<VfTarget>? targets;
  final Set<String> routeIds;

  /// Optional versioned host projection to verify against the compiled facts.
  final VfProviderDescriptor? descriptor;

  bool get _canonical =>
      descriptor != null ||
      targets != null ||
      providedCapabilities.isNotEmpty ||
      requiredCapabilities.isNotEmpty ||
      routeIds.isNotEmpty;

  /// Projects this compiled declaration into the versioned inert host format.
  VfProviderDescriptor projectDescriptor() {
    final provided = <VfProvidedCapability>[];
    for (final MapEntry(key: capability, value: key)
        in providedCapabilities.entries) {
      final matching = registrations.where(
        (registration) => registration.key == key,
      );
      final registration = matching.length == 1 ? matching.single : null;
      if (registration == null ||
          registration.bindingId == null ||
          registration._registeredType != key.type ||
          registration.modulePrivate ||
          registration._factory ||
          capability.type != key.type) {
        throw VfFailure(
          code: VfProviderErrorCode.providerDescriptorInvalid.code,
          operation: 'provider_descriptor.validate',
          message: 'Bind each capability to one public value or singleton of the exact type with a stable binding ID.',
          context: {'moduleId': id, 'capability': capability.id},
        );
      }
      provided.add((id: capability.id, bindingId: registration.bindingId!));
    }
    return VfProviderDescriptor(
      providerId: id,
      targets: targets ?? VfTarget.values,
      provides: provided,
      requiresCapabilities: {
        ...requiresCapabilities,
        ...requiredCapabilities.map((key) => key.id),
      },
      moduleDependencies: dependencies,
      routeIds: routeIds,
      bindingIds: registrations.map((item) => item.bindingId).nonNulls,
    );
  }

  /// Maps each replacement capability to the displaced module's ID.
  final Map<String, String> replaces;

  final FutureOr<void> Function(VfResolution context)? initialize;
}
