import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appFlavor;
import 'package:v_cli_flutter/v_cli_flutter.dart';

import '../features/starter/cli_demo_home_page.dart';
import '../utils/app_translations.dart';
import 'generated_routes.dart';

export 'package:v_cli_flutter/v_cli_flutter.dart';

part 'starter_config.dart';

/// Starts one independent runtime. Mount it with VfApp or close it explicitly.
Future<VfFlutterBootstrap> startVf({
  VfStarterConfig? settings,
  VfOfficialModuleSet? modules,
  Iterable<VfModule> additionalModules = const [],
  Iterable<VfEventSink> eventSinks = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfFullApp.start(
    config: config.toAppConfig(),
    modules:
        modules ?? VfOfficialModuleSet(routes: _routes(), catalog: _catalog()),
    additionalModules: additionalModules,
    logSinks: config.consoleLogging ? const [VfConsoleLogSink()] : const [],
    eventSinks: config.eventExportEnabled ? eventSinks : const [],
    requireRouterMount: true,
  );
}

List<VfRouteDefinition> _routes() => [
  VfRouteDefinition(
    path: '/',
    name: 'home',
    builder: (_, _) => const CliDemoHomePage(),
  ),
  ...vfGeneratedRoutes(),
];

TranslationCatalog _catalog() =>
    TranslationCatalog(fallbackLocale: 'en', translations: appTranslations);
