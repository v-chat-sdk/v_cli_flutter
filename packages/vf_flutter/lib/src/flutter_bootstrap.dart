part of '../vf_flutter.dart';

/// The foundation services and runtime started from validated Flutter config.
final class VfFlutterBootstrap {
  VfFlutterBootstrap._(
    this.runtime,
    this.config,
    this.diagnostics,
    this.logger,
    this._writer,
  );

  final VfRuntime runtime;
  final VfValidatedConfig config;
  final VfDiagnostics diagnostics;
  final VfLogger logger;
  final _FlutterDiagnosticWriter _writer;

  VfEventEmitter events(String namespace, {String? scopeId}) {
    final registry = diagnostics;
    return registry is VfEventEmitterFactory
        ? (registry as VfEventEmitterFactory).emitter(
            namespace,
            scopeId: scopeId,
          )
        : const VfEventEmitter.noop();
  }

  /// Validates config against Flutter's app target and compiled build mode
  /// before starting modules.
  ///
  /// The returned runtime owns its diagnostics registry. The optional
  /// externally owned [observer] can receive safe failures after root close.
  /// Set [requireRouterMount] when the app needs router-backed Flutter UI.
  /// This starts an independent runtime. Use [VF.initialize] to publish a
  /// default. [register] declares bindings synchronously during root setup.
  /// [declareModules] runs once with the validated configuration and the
  /// runtime diagnostics. Its declarations are appended to [modules] and
  /// preflighted together before any module activates.
  /// The validated environment log level is the fallback for [observability].
  static Future<VfFlutterBootstrap> start({
    required VfAppConfig config,
    Iterable<VfRegistration<Object>> registrations = const [],
    Iterable<VfModule> modules = const [],
    Iterable<VfModule> Function(
      VfValidatedConfig config,
      VfDiagnostics diagnostics,
      VfDiagnosticsConfig policy,
    )?
    declareModules,
    Set<String> disabledModules = const {},
    bool requireRouterMount = false,
    void Function(VfBindingBuilder)? register,
    VfDiagnosticsConfig? diagnosticsConfig,
    VfDiagnosticWriter? observer,
    Iterable<VfLogSink> logSinks = const [VfConsoleLogSink()],
    Iterable<VfEventSink> eventSinks = const [],
    VfObservabilityPolicy? observability,
    Set<String> declaredLogLabels = const {},
  }) async {
    final diagnosticPolicy =
        diagnosticsConfig ??
        VfDiagnosticsConfig(
          allowedEventDataKeys: {
            'code',
            'state',
            'cleanupFailures',
            'ownership',
            'bindingId',
            'registrationScopeId',
            'effectiveScopeId',
            'scopePath',
            'message',
            'logName',
            'ownerId',
            'operationId',
            'parentOperationId',
            'routeEntryId',
            'controllerId',
            'durationMs',
            'statusCode',
            'method',
            'outcome',
            'errorCode',
            'requestId',
            'attempt',
            'retryCount',
            'testRunId',
            'testCaseId',
          },
          approvedEvents: const {
            '${VfHttpTracePolicy.namespace}/${VfHttpTracePolicy.requestEvent}':
                VfHttpTracePolicy.requestKeys,
            '${VfHttpTracePolicy.namespace}/${VfHttpTracePolicy.responseEvent}':
                VfHttpTracePolicy.responseKeys,
          },
        );
    final writer = _FlutterDiagnosticWriter(diagnosticPolicy, observer);
    final VfTarget target;
    final VfValidatedConfig validated;
    final VfLogLevel minimumLogLevel;
    try {
      target = _appTarget();
      final buildMode = kReleaseMode
          ? VfBuildMode.release
          : kProfileMode
          ? VfBuildMode.profile
          : VfBuildMode.debug;
      validated = const VfConfigValidator().validate(
        config.copyWith(buildMode: buildMode),
        runtimeTarget: target,
      );
      minimumLogLevel = _resolveLogLevel(validated);
    } on VfFailure catch (failure) {
      writer.failure('configuration_failed', failure.code);
      rethrow;
    }

    WidgetsFlutterBinding.ensureInitialized();
    final random = Random.secure();
    final identity = VfDiagnosticIdentity(
      appId: validated.appConfig.appId.trim(),
      environment: validated.appConfig.normalizedSelectedEnvironment,
      instanceId: _newId(random),
      sessionId: _newId(random),
      role: VfDiagnosticRole.values.byName(validated.environmentRole.name),
      buildMode: VfDiagnosticBuildMode.values.byName(
        validated.appConfig.buildMode.name,
      ),
    );
    final canonicalSinks = List<VfEventSink>.of(eventSinks);
    final retainEvents = validated.effectiveInspectionEnabled;
    final policy =
        observability ?? VfObservabilityPolicy(minimum: minimumLogLevel);
    late final void Function(VfDiagnosticEvent, VfLogLevel) publish;
    final logger = VfLogger(
      enabled: policy.enabled,
      minimum: minimumLogLevel,
      identity: identity,
      sinks: [...logSinks, ...canonicalSinks],
      eventWriter: writer,
      bindPublisher: (callback) => publish = callback,
      declaredLabels: declaredLogLabels,
      sanitizeText: writer._sanitizeLogText,
      onError: (_, _) => writer.failure('log_sink_failed', 'log_sink_failed'),
    );
    final diagnostics = VfDiagnosticRegistry(
      identity: identity,
      config: diagnosticPolicy,
      retainEvents: retainEvents,
      observability: policy,
      fallbackMinimum: minimumLogLevel,
      canAdmit: () => !logger.isDispatching,
      onEvent: (event) => publish(event, switch (event.severity) {
        'debug' => VfLogLevel.debug,
        'warning' => VfLogLevel.warning,
        'error' => VfLogLevel.error,
        _ => VfLogLevel.info,
      }),
    );
    writer._registry = diagnostics;
    VfRuntime? runtime;
    try {
      runtime = await VfRuntime.start(
        registrations: [
          VfRegistration<VfDiagnostics>.value(
            const VfKey<VfDiagnostics>(),
            diagnostics,
            ownership: VfOwnership.scope,
            dispose: (registry) => registry.dispose(),
          ),
          VfRegistration.value(const VfKey<VfValidatedConfig>(), validated),
          VfRegistration<VfLogger>.value(
            const VfKey<VfLogger>(),
            logger,
            ownership: VfOwnership.scope,
            dispose: (logger) => logger.dispose(),
          ),
          VfRegistration<VfScopeInspection>.singleton(
            const VfKey<VfScopeInspection>(),
            (context) => VfScopeInspection.register(
              root: context.scope,
              diagnostics: diagnostics,
              policy: diagnosticPolicy,
            ),
          ),
          ...registrations,
        ],
        modules: [
          ...modules,
          ...?declareModules?.call(validated, diagnostics, diagnosticPolicy),
        ],
        disabledModules: disabledModules,
        target: target.id,
        register: register,
        requiredCapabilities: {
          if (requireRouterMount) VfFlutterCapabilities.routerMount,
        },
        sameOwnerCapabilities: const [
          (
            trigger: VfFlutterCapabilities.routerMount,
            companion: VfFlutterCapabilities.router,
          ),
        ],
        diagnostics:
            (policy.enabled && (retainEvents || canonicalSinks.isNotEmpty)) ||
                observer != null
            ? writer
            : null,
        snapshotLimit: diagnostics.isEnabled ? null : 0,
      );
      _registerInspector(
        diagnostics,
        diagnosticPolicy,
        validated,
        runtime.root,
      );
      if (diagnostics.isEnabled) {
        await runtime.root.resolve(const VfKey<VfScopeInspection>());
      }
      if (kDebugMode) {
        registerDebugInspection(
          config: validated,
          root: runtime.root,
          diagnostics: diagnostics,
        );
      }
      return VfFlutterBootstrap._(
        runtime,
        validated,
        diagnostics,
        logger,
        writer,
      );
    } catch (error, stack) {
      if (runtime != null) {
        writer.failure(
          'bootstrap_failed',
          'inspection_setup_failed',
          runtime.root,
        );
      }
      try {
        await runtime?.close();
      } on Object {
        writer.failure('shutdown_failed', 'cleanup_failed', runtime?.root);
      } finally {
        diagnostics.dispose();
        logger.dispose();
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> close() => runtime.close();

  static VfTarget _appTarget() {
    if (kIsWeb) return VfTarget.web;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => VfTarget.android,
      TargetPlatform.iOS => VfTarget.ios,
      TargetPlatform.macOS => VfTarget.macos,
      TargetPlatform.windows => VfTarget.windows,
      TargetPlatform.linux => VfTarget.linux,
      TargetPlatform.fuchsia => throw const VfFailure(
        code: 'capability_unsupported',
        operation: 'vf_flutter.bootstrap',
        message: 'Run VF on a supported Flutter application target.',
        context: {'target': 'fuchsia'},
      ),
    };
  }

  static VfLogLevel _resolveLogLevel(VfValidatedConfig config) {
    final configured = config.effectiveValues['logLevel'];
    if (configured == null) {
      return switch (config.environmentRole) {
        VfEnvironmentRole.development => VfLogLevel.debug,
        VfEnvironmentRole.staging => VfLogLevel.info,
        VfEnvironmentRole.production => VfLogLevel.warning,
      };
    }
    return VfLogLevel.values.firstWhere(
      (level) => level.name == configured,
      orElse: () => throw const VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: 'vf_flutter.bootstrap',
        message: 'Set logLevel to debug, info, warning, or error.',
        context: {'field': 'logLevel'},
      ),
    );
  }

  static String _newId(Random random) => List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  /// Adds an allowlisted snapshot of a provider binding to its readiness.
  ///
  /// The runtime still validates the original module and owns the binding.
  /// The module owns the inspector handle, and its snapshot only reads the
  /// instance resolved during readiness.
  static VfModule withModuleInspector<T extends Object>(
    VfModule module, {
    required VfKey<T> key,
    required VfDiagnostics diagnostics,
    required VfDiagnosticsConfig policy,
    required String namespace,
    required Set<String> allowedKeys,
    required Map<String, Object?> Function(T instance) snapshot,
  }) {
    final snapshotKeys = Set<String>.unmodifiable(allowedKeys);
    return VfModule(
      module.id,
      dependencies: module.dependencies,
      registrations: module.registrations,
      capabilities: module.capabilities,
      requiresCapabilities: module.requiresCapabilities,
      replaces: module.replaces,
      providedCapabilities: module.providedCapabilities,
      requiredCapabilities: module.requiredCapabilities,
      targets: module.targets,
      routeIds: module.routeIds,
      descriptor: module.descriptor,
      initialize: (context) async {
        await module.initialize?.call(context);
        final instance = await context.resolve(key);
        if (!_canRegisterInspector(diagnostics, policy, namespace)) return;
        try {
          final handle = diagnostics.registerInspector(
            namespace: namespace,
            ownerId: context.scopeId,
            allowedKeys: snapshotKeys,
            inspector: () => snapshot(instance),
          );
          try {
            context.own(handle, dispose: (inspector) => inspector.dispose());
          } on Object {
            handle.dispose();
          }
        } on Object {
          // Optional inspection cannot veto provider activation.
        }
      },
    );
  }

  static bool _canRegisterInspector(
    VfDiagnostics diagnostics,
    VfDiagnosticsConfig policy,
    String namespace,
  ) =>
      diagnostics.isEnabled &&
      policy.allowedNamespaces?.contains(namespace) != false &&
      (diagnostics is! VfDiagnosticRegistry ||
          diagnostics.inspectorCount < policy.maxInspectors);

  static void _registerInspector(
    VfDiagnostics diagnostics,
    VfDiagnosticsConfig policy,
    VfValidatedConfig config,
    VfScope root,
  ) {
    const namespace = 'vf.flutter';
    if (!_canRegisterInspector(diagnostics, policy, namespace)) return;
    diagnostics.registerInspector(
      namespace: namespace,
      ownerId: root.id,
      allowedKeys: const {
        'schemaVersion',
        'environmentRole',
        'buildMode',
        'effectiveInspectionEnabled',
        'effectiveMcpEnabled',
        'scopeId',
        'scopeState',
        'activeResourceCount',
        'pendingCreations',
      },
      inspector: () {
        final scope = root.snapshot();
        return {
          'schemaVersion': config.appConfig.schemaVersion,
          'environmentRole': config.environmentRole.name,
          'buildMode': config.appConfig.buildMode.name,
          'effectiveInspectionEnabled': config.effectiveInspectionEnabled,
          'effectiveMcpEnabled': config.effectiveMcpEnabled,
          'scopeId': scope.scopeId,
          'scopeState': scope.state,
          'activeResourceCount': scope.activeResourceCount,
          'pendingCreations': scope.pendingCreations,
        };
      },
    );
  }
}
