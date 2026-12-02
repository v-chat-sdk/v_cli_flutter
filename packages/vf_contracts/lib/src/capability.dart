import 'capability_key.dart';
import 'vf_failure.dart';

/// An optional adapter capability and the targets where it applies.
final class VfCapability {
  const VfCapability(this.id, {this.targets = const {}});

  final String id;
  final Set<String> targets;

  bool supports(String target) => targets.isEmpty || targets.contains(target);
}

/// Canonical application target IDs shared by provider and host declarations.
enum VfTarget {
  android,
  ios,
  web,
  macos,
  windows,
  linux;

  String get id => name;

  /// Accepts exactly the canonical lowercase ID.
  static VfTarget? tryParse(String id) {
    for (final target in values) {
      if (target.id == id) return target;
    }
    return null;
  }
}

/// Stable provider preflight codes for [VfFailure.code].
enum VfProviderErrorCode {
  providerDescriptorInvalid('provider_descriptor_invalid'),
  capabilityUnsupported('capability_unsupported'),
  capabilityMissing('capability_missing'),
  capabilityConflict('capability_conflict'),
  providerReplacementIncomplete('provider_replacement_incomplete');

  const VfProviderErrorCode(this.code);

  final String code;
}

/// Availability at a target, independent of whether a service has activated.
enum VfCapabilityAvailability {
  available(null),
  missing(VfProviderErrorCode.capabilityMissing),
  disabled(VfProviderErrorCode.capabilityMissing),
  unsupported(VfProviderErrorCode.capabilityUnsupported);

  const VfCapabilityAvailability(this.errorCode);

  /// Failure returned when this capability is required, if unavailable.
  final VfProviderErrorCode? errorCode;
}

/// Metadata a caller can read without activating a provider.
///
/// The provider ID is null when no provider is known.
typedef VfCapabilityObservation<T extends Object> = ({
  VfCapabilityKey<T> key,
  VfTarget target,
  VfCapabilityAvailability availability,
  String? providerId,
});

/// Declares a registration's activation mode before any factory can run.
enum VfActivationKind { value, lazy, lazyAsync }
