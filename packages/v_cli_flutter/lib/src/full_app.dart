part of '../v_cli_flutter.dart';

/// Starts the official feature set through the existing Flutter bootstrap.
abstract final class VfFullApp {
  /// Starts one independent root using the selected official and custom modules.
  ///
  /// Use [VfApp] to mount and own the returned runtime in the widget tree, or
  /// close the bootstrap explicitly if the caller owns it.
  /// Set [requireRouterMount] when the Flutter UI needs a selected mount.
  /// Pass empty [logSinks] for a quiet console while [eventSinks] receive
  /// admitted events.
  static Future<VfFlutterBootstrap> start({
    required VfAppConfig config,
    required VfOfficialModuleSet modules,
    Set<String> disabledModules = const {},
    bool requireRouterMount = false,
    Iterable<VfModule> additionalModules = const [],
    Iterable<VfRegistration<Object>> registrations = const [],
    VfDiagnosticsConfig? diagnosticsConfig,
    VfDiagnosticWriter? observer,
    Iterable<VfLogSink> logSinks = const [VfConsoleLogSink()],
    Iterable<VfEventSink> eventSinks = const [],
    VfObservabilityPolicy? observability,
  }) async {
    final disabled = {
      ...disabledModules,
      if (disabledModules.contains(VfOfficialModuleSet.storageId)) ...[
        VfPreferencesModule.id,
        VfSecureStorageModule.id,
      ],
    }..remove(VfOfficialModuleSet.storageId);
    final additional = List<VfModule>.unmodifiable(additionalModules);
    modules._validateOptions(disabled, additional);
    return VfFlutterBootstrap.start(
      config: config,
      registrations: registrations,
      declareModules: (validated, diagnostics, policy) => [
        ...modules._declarations(
          validated,
          diagnostics,
          policy,
          disabled,
          additional,
        ),
        ...additional,
      ],
      disabledModules: disabled,
      requireRouterMount: requireRouterMount,
      diagnosticsConfig: diagnosticsConfig,
      observer: observer,
      logSinks: logSinks,
      eventSinks: eventSinks,
      observability: observability,
    );
  }
}
