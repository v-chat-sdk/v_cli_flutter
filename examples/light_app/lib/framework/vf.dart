import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appFlavor;
import 'package:vf_dio/vf_dio.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_router/vf_router.dart';
import 'package:vf_state/vf_state.dart';

import '../features/day_pack/day_pack_home.dart';
import 'generated_routes.dart';

export 'package:vf_dio/vf_dio.dart'
    show
        VfCancellationSignal,
        VfDioHttpClient,
        VfHttpClient,
        VfHttpModule,
        VfHttpResponse;
export 'package:vf_flutter/vf_flutter.dart' hide vfFlutterPackageName;
export 'package:vf_router/vf_router.dart'
    show
        VfGoRouterAdapter,
        VfGuardAction,
        VfNavigationEvent,
        VfNavigationGuard,
        VfNavigationPhase,
        VfRoute,
        VfRouteDefinition,
        VfRouter,
        VfRouterModule;
export 'package:vf_state/vf_state.dart'
    show
        FlutterComputed,
        FlutterSignal,
        ReadonlySignal,
        VfAsyncWriteGuard,
        VfController,
        VfControllerFactory,
        VfControllerLifecycle,
        VfObsExtension,
        VfSignalUpdateExtension,
        VfStateModule,
        VfWatch,
        vfComputed,
        vfSignal;
export 'package:vf_flutter/navigation_adapter.dart'
    show
        VfFlutterCapabilities,
        VfFlutterRouterMount,
        VfRouteMemoryCodec,
        VfRouteUrlCodec,
        VfRouteVisibility;

part 'starter_config.dart';

/// Starts one independent runtime. Mount it with VfApp or close it explicitly.
Future<VfFlutterBootstrap> startVf({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
  Iterable<VfEventSink> eventSinks = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfFlutterBootstrap.start(
    config: config.toAppConfig(),
    logSinks: config.consoleLogging ? const [VfConsoleLogSink()] : const [],
    eventSinks: config.eventExportEnabled ? eventSinks : const [],
    declareModules: (validated, diagnostics, policy) => [
      VfStateModule.declare(
        resolveObserver: diagnostics.isEnabled
            ? (scope, cancellation) async {
                final inspection = await scope.root.findAsync(
                  const VfKey<VfScopeInspection>(),
                  cancellation: cancellation,
                );
                return inspection.observeController;
              }
            : null,
      ),
      VfFlutterBootstrap.withModuleInspector(
        VfRouterModule.declare(routes: _routes(), diagnostics: diagnostics),
        key: VfRouterModule.routerKey,
        diagnostics: diagnostics,
        policy: policy,
        namespace: 'vf.router',
        allowedKeys: const {'routeCount', 'truncated', 'routes'},
        snapshot: (router) =>
            (router as VfGoRouterAdapter).diagnosticSnapshot(),
      ),
      VfHttpModule.declare(
        baseUri: validated.apiBaseUrl,
        diagnostics: diagnostics,
      ),
      ...additionalModules,
    ],
    requireRouterMount: true,
  );
}

List<VfRouteDefinition> _routes() => [
  VfRouteDefinition(
    path: '/',
    name: 'home',
    builder: (_, _) => const DayPackHome(),
  ),
  ...vfGeneratedRoutes(),
];
