import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appFlavor;
import 'package:material_ui/material_ui.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

import '../utils/app_preferences_menu.dart';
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
        modules ??
        VfOfficialModuleSet(routes: _routes(config), catalog: _catalog()),
    additionalModules: additionalModules,
    logSinks: config.consoleLogging ? const [VfConsoleLogSink()] : const [],
    eventSinks: config.eventExportEnabled ? eventSinks : const [],
    requireRouterMount: true,
  );
}

List<VfRouteDefinition> _routes(VfStarterConfig config) => [
  VfRouteDefinition(
    path: '/',
    name: 'home',
    builder: (_, _) => VfStarterApp(config: config),
  ),
  ...vfGeneratedRoutes(),
];

TranslationCatalog _catalog() =>
    TranslationCatalog(fallbackLocale: 'en', translations: appTranslations);

class VfStarterApp extends StatefulWidget {
  const VfStarterApp({super.key, required this.config});

  final VfStarterConfig config;

  @override
  State<VfStarterApp> createState() => _VfStarterAppState();
}

class _VfStarterAppState extends State<VfStarterApp> {
  int _counter = 0;

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final localization = Localizations.of<VfLocalization>(
      context,
      VfLocalization,
    );
    String label(String key) {
      final translated = localization?.translate(key);
      return translated == null || translated == key
          ? appDefaultLabel(key)
          : translated;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(config.appName),
        actions: [AppPreferencesMenu(label: label)],
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('${label('starter.environment')}: ${config.environment}'),
            Text('API: ${config.apiUrl}'),
            Text(
              '${label('starter.storageNamespace')}: ${config.storageNamespace}',
            ),
            const SizedBox(height: 16),
            Text(
              '$_counter',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => setState(() => _counter++),
        tooltip: label('increment'),
        child: const Icon(Icons.add),
      ),
    );
  }
}
