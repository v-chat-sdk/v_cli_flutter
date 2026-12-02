part of 'environment_manifest.dart';

/// Canonical wire roles used by the generated runtime's VfEnvironmentRole.
enum EnvironmentRole {
  development,
  staging,
  production;

  static EnvironmentRole? builtIn(String name) => switch (name) {
    'dev' => development,
    'staging' => staging,
    'prod' => production,
    _ => null,
  };
}

/// Environment specification for a generated VF application.
final class EnvironmentSpec {
  const EnvironmentSpec({
    required this.name,
    this.role,
    this.flavor = '',
    this.iosScheme = '',
    this.androidApplicationId = '',
    this.iosBundleId = '',
    this.androidIcon,
    this.iosIcon,
    required this.displayName,
    required this.envFile,
    required this.apiUrl,
    required this.webOrigin,
    this.webHostname,
    this.webPort = 0,
    required this.storageNamespace,
    required this.logLevel,
    this.logConsole,
    this.logExport,
    required this.debugInspectionEnabled,
    required this.mcpEnabled,
  });

  final String name;

  /// An omitted declaration is valid only for historical built-in names.
  final EnvironmentRole? role;
  final String flavor;
  final String iosScheme;
  final String androidApplicationId;
  final String iosBundleId;

  /// Optional `@mipmap/name` or `@drawable/name` resource reference.
  final String? androidIcon;

  /// Optional case-preserved name of an iOS app icon set, without its suffix.
  final String? iosIcon;

  final String displayName;
  final String envFile;
  final String apiUrl;
  final String webOrigin;
  final String? webHostname;
  final int webPort;
  final String storageNamespace;
  final String logLevel;
  final bool? logConsole;
  final bool? logExport;
  final bool debugInspectionEnabled;
  final bool mcpEnabled;

  EnvironmentRole get resolvedRole =>
      role ??
      EnvironmentRole.builtIn(name) ??
      (throw StateError('A custom environment must declare a role.'));

  String get webLoopbackHost => webHostname ?? defaultWebLoopbackHost(name);

  /// Owned manifest fields in canonical rendering order.
  Map<String, Object> toManifestFields() => {
    if (role case final declared?) 'role': declared.name,
    if (flavor.isNotEmpty) 'flavor': flavor,
    if (iosScheme.isNotEmpty) 'ios_scheme': iosScheme,
    if (androidApplicationId.isNotEmpty)
      'android_application_id': androidApplicationId,
    if (iosBundleId.isNotEmpty) 'ios_bundle_id': iosBundleId,
    'android_icon': ?androidIcon,
    'ios_icon': ?iosIcon,
    'display_name': displayName,
    'env_file': envFile,
    'api_url': apiUrl,
    'web_origin': webOrigin,
    'web_hostname': ?webHostname,
    if (webPort != 0) 'web_port': webPort,
    'storage_namespace': storageNamespace,
    'log_level': logLevel,
    'log_console': ?logConsole,
    'log_export': ?logExport,
    'debug_inspection': debugInspectionEnabled,
    'mcp_enabled': mcpEnabled,
  };

  /// Public key-value settings written to `config/.env.<name>`.
  Map<String, String> toPublicEnvMap() => {
    'VF_ENV': name,
    'VF_APP_NAME': displayName,
    'VF_API_URL': apiUrl,
    'VF_WEB_ORIGIN': webOrigin,
    'VF_STORAGE_NAMESPACE': storageNamespace,
    'VF_LOG_LEVEL': logLevel,
    if (logConsole case final enabled?) 'VF_LOG_CONSOLE': enabled.toString(),
    if (logExport case final enabled?) 'VF_LOG_EXPORT': enabled.toString(),
    'VF_DEBUG_INSPECTION': debugInspectionEnabled ? 'true' : 'false',
    'VF_MCP_ENABLED': mcpEnabled ? 'true' : 'false',
  };
}
