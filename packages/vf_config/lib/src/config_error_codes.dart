part of 'config_validator.dart';

/// Stable error codes emitted by [VfConfigValidator].
abstract final class VfConfigErrorCodes {
  static const String unsupportedSchemaVersion =
      'vf.config.unsupported_schema_version';
  static const String missingRequiredValue = 'vf.config.missing_required_value';
  static const String invalidValue = 'vf.config.invalid_value';
  static const String unknownEnvironment = 'vf.config.unknown_environment';
  static const String identityMismatch = 'vf.config.identity_mismatch';
  static const String namespaceConflict = 'vf.config.namespace_conflict';
  static const String duplicatePlatformIdentity =
      'vf.config.duplicate_platform_identity';
  static const String policyViolation = 'vf.config.policy_violation';
}
