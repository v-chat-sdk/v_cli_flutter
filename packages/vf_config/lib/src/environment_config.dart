import 'platform_identity.dart';

/// Build mode independent of environment selection.
enum VfBuildMode { debug, profile, release }

/// Canonical environment role independent of user-chosen display or CLI names.
enum VfEnvironmentRole { development, staging, production }

/// Immutable public configuration for a single environment.
final class VfEnvironmentConfig {
  const VfEnvironmentConfig({
    required this.name,
    this.role,
    this.apiBaseUrl,
    this.storageNamespace,
    this.platformIdentity,
    this.inspectionEnabled,
    this.mcpEnabled = false,
    this.values = const {},
  });

  static const String dev = 'dev';
  static const String staging = 'staging';
  static const String prod = 'prod';

  final String name;

  /// Canonical role for policy enforcement.
  ///
  /// When omitted, built-in names (`dev`, `staging`, `prod`) infer their
  /// corresponding role; custom names must specify a role explicitly.
  final VfEnvironmentRole? role;

  final Uri? apiBaseUrl;
  final String? storageNamespace;
  final VfPlatformIdentity? platformIdentity;

  /// Optional explicit override for debug-mode inspection.
  ///
  /// When `null`, debug inspection defaults to `true` for development/staging
  /// and `false` for production. Non-debug modes always disable inspection.
  final bool? inspectionEnabled;

  /// Whether read-only MCP access is requested in debug mode.
  ///
  /// Production-role environments always reject `mcpEnabled == true`.
  final bool mcpEnabled;

  final Map<String, Object?> values;

  /// Resolves the canonical role from [role] or built-in environment names.
  ///
  /// Returns `null` for custom names that did not declare an explicit [role].
  VfEnvironmentRole? get resolvedRole => role ?? defaultRole;

  VfEnvironmentRole? get defaultRole => switch (name.trim()) {
    dev => VfEnvironmentRole.development,
    staging => VfEnvironmentRole.staging,
    prod => VfEnvironmentRole.production,
    _ => null,
  };

  VfEnvironmentConfig copyWith({
    String? name,
    VfEnvironmentRole? role,
    Uri? apiBaseUrl,
    String? storageNamespace,
    VfPlatformIdentity? platformIdentity,
    bool? inspectionEnabled,
    bool? mcpEnabled,
    Map<String, Object?>? values,
  }) => VfEnvironmentConfig(
    name: name ?? this.name,
    role: role ?? this.role,
    apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
    storageNamespace: storageNamespace ?? this.storageNamespace,
    platformIdentity: platformIdentity ?? this.platformIdentity,
    inspectionEnabled: inspectionEnabled ?? this.inspectionEnabled,
    mcpEnabled: mcpEnabled ?? this.mcpEnabled,
    values: values ?? this.values,
  );

  /// Returns known safe metadata only, omitting arbitrary [values] and URL secrets.
  Map<String, Object?> toSafeMap() {
    final origin = apiBaseUrl == null ? null : safeUriOrigin(apiBaseUrl!);
    final effectiveRole = resolvedRole;
    return Map<String, Object?>.unmodifiable({
      'name': name.trim(),
      if (effectiveRole != null) 'role': effectiveRole.name,
      'apiOrigin': ?origin,
      if (storageNamespace != null)
        'storageNamespace': storageNamespace!.trim(),
      if (platformIdentity != null)
        'platformIdentity': platformIdentity!.toSafeMap(),
      if (inspectionEnabled != null) 'inspectionEnabled': inspectionEnabled,
      'mcpEnabled': mcpEnabled,
    });
  }
}
