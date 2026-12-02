part of 'config_validator.dart';

/// Immutable, validated runtime configuration ready for service startup.
final class VfValidatedConfig {
  VfValidatedConfig._({
    required this.appConfig,
    required this.activeEnvironment,
    required this.environmentRole,
    required this.target,
    required this.effectiveNamespace,
    required this.apiBaseUrl,
    required this.effectiveValues,
    required this.effectiveInspectionEnabled,
    required this.effectiveMcpEnabled,
  });

  final VfAppConfig appConfig;
  final VfEnvironmentConfig activeEnvironment;
  final VfEnvironmentRole environmentRole;

  /// Canonical target when supplied by configuration or the runtime.
  final VfTarget? target;
  final String effectiveNamespace;
  final Uri apiBaseUrl;
  final Map<String, Object?> effectiveValues;
  final bool effectiveInspectionEnabled;
  final bool effectiveMcpEnabled;

  VfValidatedConfig _withEffectiveValues(Map<String, Object?> values) =>
      VfValidatedConfig._(
        appConfig: appConfig,
        activeEnvironment: activeEnvironment,
        environmentRole: environmentRole,
        target: target,
        effectiveNamespace: effectiveNamespace,
        apiBaseUrl: apiBaseUrl,
        effectiveValues: values,
        effectiveInspectionEnabled: effectiveInspectionEnabled,
        effectiveMcpEnabled: effectiveMcpEnabled,
      );

  /// Reads a public value by type. Absent and null values return null.
  ///
  /// A present value with a different type produces a [VfFailure]. Nested
  /// values use the snapshot types `List<Object?>` and `Map<String, Object?>`.
  T? value<T extends Object>(String key) {
    final value = effectiveValues[key];
    if (value == null) return null;
    if (value is T) return value;
    throw const VfFailure(
      code: VfConfigErrorCodes.invalidValue,
      operation: VfConfigValidator._operation,
      message: 'Read the public configuration value using its configured type.',
      context: {'field': 'effectiveValues'},
    );
  }

  /// Returns known safe diagnostic metadata only, omitting arbitrary
  /// [effectiveValues] and URL secrets.
  Map<String, Object?> toRedactedSnapshot() =>
      Map<String, Object?>.unmodifiable({
        ...appConfig.toRedactedSnapshot(),
        'environmentRole': environmentRole.name,
        if (target case final target?) 'target': target.id,
        'effectiveInspectionEnabled': effectiveInspectionEnabled,
        'effectiveMcpEnabled': effectiveMcpEnabled,
      });
}
