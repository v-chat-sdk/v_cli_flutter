import 'environment_config.dart';
import 'platform_identity.dart';

/// Current supported configuration schema version.
const int vfConfigSchemaVersion = 1;

/// Immutable top-level runtime configuration for a VF application.
final class VfAppConfig {
  VfAppConfig({
    this.schemaVersion = vfConfigSchemaVersion,
    required this.appId,
    required this.selectedEnvironment,
    this.buildMode = VfBuildMode.debug,
    required Map<String, VfEnvironmentConfig> environments,
    this.actualPlatformIdentity,
    Map<String, Object?> defaults = const {},
    Map<String, Object?> overrides = const {},
  }) : environments = Map<String, VfEnvironmentConfig>.unmodifiable(
         environments,
       ),
       defaults = Map<String, Object?>.unmodifiable(defaults),
       overrides = Map<String, Object?>.unmodifiable(overrides);

  final int schemaVersion;
  final String appId;
  final String selectedEnvironment;
  final VfBuildMode buildMode;
  final Map<String, VfEnvironmentConfig> environments;
  final VfPlatformIdentity? actualPlatformIdentity;
  final Map<String, Object?> defaults;
  final Map<String, Object?> overrides;

  /// Normalized selected environment name used consistently across lookup,
  /// precedence, validation, and isolation.
  String get normalizedSelectedEnvironment => selectedEnvironment.trim();

  /// Returns the selected environment definition using [normalizedSelectedEnvironment],
  /// or `null` if undeclared.
  VfEnvironmentConfig? get activeEnvironment =>
      _environmentFor(normalizedSelectedEnvironment);

  VfEnvironmentConfig? _environmentFor(String normalizedName) {
    final direct = environments[normalizedName];
    if (direct != null) {
      return direct;
    }
    for (final entry in environments.entries) {
      if (entry.key.trim() == normalizedName) {
        return entry.value;
      }
    }
    return null;
  }

  /// Computes the effective storage namespace for [environmentName].
  String effectiveNamespaceFor(String environmentName) {
    final normalizedName = environmentName.trim();
    final env = _environmentFor(normalizedName);
    final explicit = env?.storageNamespace?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return '${appId.trim()}.$normalizedName';
  }

  /// Resolves effective public values with precedence:
  /// `defaults` < `activeEnvironment.values` < `overrides`.
  Map<String, Object?> resolveEffectiveValues() {
    final merged = <String, Object?>{
      ...defaults,
      ...?activeEnvironment?.values,
      ...overrides,
    };
    return Map<String, Object?>.unmodifiable(merged);
  }

  VfAppConfig copyWith({
    int? schemaVersion,
    String? appId,
    String? selectedEnvironment,
    VfBuildMode? buildMode,
    Map<String, VfEnvironmentConfig>? environments,
    VfPlatformIdentity? actualPlatformIdentity,
    Map<String, Object?>? defaults,
    Map<String, Object?>? overrides,
  }) => VfAppConfig(
    schemaVersion: schemaVersion ?? this.schemaVersion,
    appId: appId ?? this.appId,
    selectedEnvironment: selectedEnvironment ?? this.selectedEnvironment,
    buildMode: buildMode ?? this.buildMode,
    environments: environments ?? this.environments,
    actualPlatformIdentity:
        actualPlatformIdentity ?? this.actualPlatformIdentity,
    defaults: defaults ?? this.defaults,
    overrides: overrides ?? this.overrides,
  );

  /// Returns known safe metadata only, omitting arbitrary effective values
  /// and URL secrets (userinfo, path, query, fragment).
  Map<String, Object?> toRedactedSnapshot() {
    final selected = normalizedSelectedEnvironment;
    final active = activeEnvironment;
    final apiOrigin = active?.apiBaseUrl == null
        ? null
        : safeUriOrigin(active!.apiBaseUrl!);
    final role = active?.resolvedRole;
    return Map<String, Object?>.unmodifiable({
      'schemaVersion': schemaVersion,
      'appId': appId.trim(),
      'selectedEnvironment': selected,
      if (role != null) 'environmentRole': role.name,
      'buildMode': buildMode.name,
      if (active != null) 'effectiveNamespace': effectiveNamespaceFor(selected),
      'apiOrigin': ?apiOrigin,
      if (active?.platformIdentity != null)
        'expectedPlatformIdentity': active!.platformIdentity!.toSafeMap(),
      if (actualPlatformIdentity != null)
        'actualPlatformIdentity': actualPlatformIdentity!.toSafeMap(),
    });
  }
}
