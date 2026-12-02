part of 'vf.dart';

/// Public settings for the selected environment.
final class VfStarterConfig {
  const VfStarterConfig({
    required this.environment,
    required this.appName,
    required this.apiUrl,
    required this.webOrigin,
    required this.storageNamespace,
    required this.logLevel,
    required this.role,
    required this.inspectionEnabled,
    this.mcpEnabled = false,
    bool? consoleLogging,
    this.eventExportEnabled = false,
  }) : consoleLogging = consoleLogging ?? role != VfEnvironmentRole.production;

  static const _defaults = {
    'dev': VfStarterConfig(
      environment: 'dev',
      role: VfEnvironmentRole.development,
      appName: 'First Project DEV',
      apiUrl: 'https://dev-api.example.com',
      webOrigin: 'https://dev.example.com',
      storageNamespace: 'first_project_dev',
      logLevel: 'debug',
      inspectionEnabled: true,
      mcpEnabled: true,
    ),
    'staging': VfStarterConfig(
      environment: 'staging',
      role: VfEnvironmentRole.staging,
      appName: 'First Project STG',
      apiUrl: 'https://staging-api.example.com',
      webOrigin: 'https://staging.example.com',
      storageNamespace: 'first_project_staging',
      logLevel: 'info',
      inspectionEnabled: true,
      mcpEnabled: true,
    ),
    'prod': VfStarterConfig(
      environment: 'prod',
      role: VfEnvironmentRole.production,
      appName: 'First Project',
      apiUrl: 'https://api.example.com',
      webOrigin: 'https://app.example.com',
      storageNamespace: 'first_project_prod',
      logLevel: 'warning',
      inspectionEnabled: false,
      mcpEnabled: false,
    ),
  };

  factory VfStarterConfig.fromEnvironment() {
    const environment = String.fromEnvironment('VF_ENV', defaultValue: 'dev');
    final defaults = _defaults[environment];
    if (defaults == null) {
      throw const VfFailure(
        code: VfConfigErrorCodes.unknownEnvironment,
        operation: 'starter.config',
        message: 'Select a declared VF environment.',
      );
    }
    return VfStarterConfig(
      environment: environment,
      role: defaults.role,
      appName: const bool.hasEnvironment('VF_APP_NAME')
          ? const String.fromEnvironment('VF_APP_NAME')
          : defaults.appName,
      apiUrl: const bool.hasEnvironment('VF_API_URL')
          ? const String.fromEnvironment('VF_API_URL')
          : defaults.apiUrl,
      webOrigin: const bool.hasEnvironment('VF_WEB_ORIGIN')
          ? const String.fromEnvironment('VF_WEB_ORIGIN')
          : defaults.webOrigin,
      storageNamespace: const bool.hasEnvironment('VF_STORAGE_NAMESPACE')
          ? const String.fromEnvironment('VF_STORAGE_NAMESPACE')
          : defaults.storageNamespace,
      logLevel: const bool.hasEnvironment('VF_LOG_LEVEL')
          ? const String.fromEnvironment('VF_LOG_LEVEL')
          : defaults.logLevel,
      inspectionEnabled: const bool.hasEnvironment('VF_DEBUG_INSPECTION')
          ? const bool.fromEnvironment('VF_DEBUG_INSPECTION')
          : defaults.inspectionEnabled,
      mcpEnabled: const bool.hasEnvironment('VF_MCP_ENABLED')
          ? const bool.fromEnvironment('VF_MCP_ENABLED')
          : defaults.mcpEnabled,
      consoleLogging: const bool.hasEnvironment('VF_LOG_CONSOLE')
          ? const bool.fromEnvironment('VF_LOG_CONSOLE')
          : defaults.consoleLogging,
      eventExportEnabled: const bool.hasEnvironment('VF_LOG_EXPORT')
          ? const bool.fromEnvironment('VF_LOG_EXPORT')
          : defaults.eventExportEnabled,
    );
  }

  final String environment;
  final VfEnvironmentRole role;
  final String appName;
  final String apiUrl;
  final String webOrigin;
  final String storageNamespace;
  final String logLevel;
  final bool inspectionEnabled;
  final bool mcpEnabled;
  final bool consoleLogging;
  final bool eventExportEnabled;

  VfAppConfig toAppConfig() {
    const hasLaunchFlavor = bool.hasEnvironment('VF_NATIVE_FLAVOR');
    const launchFlavor = String.fromEnvironment('VF_NATIVE_FLAVOR');
    final expectedFlavor = hasLaunchFlavor ? launchFlavor : environment;
    if (!kIsWeb &&
        (hasLaunchFlavor || appFlavor != null) &&
        appFlavor != expectedFlavor) {
      throw const VfFailure(
        code: VfConfigErrorCodes.identityMismatch,
        operation: 'starter.config',
        message: 'Run with vf or select the native flavor configured for this environment.',
      );
    }
    return VfAppConfig(
      appId: 'com.example.first_project',
      selectedEnvironment: environment,
      actualPlatformIdentity: kIsWeb
          ? VfPlatformIdentity(
              target: VfPlatformTarget.web,
              webOrigin: Uri.base,
            )
          : null,
      environments: {
        for (final entry in _defaults.entries)
          entry.key: (entry.key == environment ? this : entry.value)._typed(),
      },
    );
  }

  VfEnvironmentConfig _typed() => VfEnvironmentConfig(
    name: environment,
    role: role,
    apiBaseUrl: Uri.tryParse(apiUrl),
    storageNamespace: storageNamespace,
    inspectionEnabled: inspectionEnabled,
    mcpEnabled: mcpEnabled,
    platformIdentity: kIsWeb
        ? VfPlatformIdentity(
            target: VfPlatformTarget.web,
            webOrigin: Uri.tryParse(webOrigin),
          )
        : null,
    values: {'appName': appName, 'logLevel': logLevel},
  );
}
