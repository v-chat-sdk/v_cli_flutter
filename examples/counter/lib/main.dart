import 'package:material_ui/material_ui.dart';

import 'counter_home.dart';
import 'framework/generated_routes.dart';
import 'framework/vf.dart';

void main() => runApp(createApp());

/// Starts a full VF runtime with the example landing page and generated tally.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfEventSink> eventSinks = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  late final VfRouter router;
  return VfApp.prepared(
    start: () => startVf(
      settings: config,
      modules: VfOfficialModuleSet(
        routes: [
          VfRouteDefinition(
            path: '/',
            name: 'home',
            builder: (_, _) => CounterHome(router: router),
          ),
          ...vfGeneratedRoutes(),
        ],
        catalog: TranslationCatalog(
          fallbackLocale: 'en',
          translations: const {'en': {}},
        ),
      ),
      eventSinks: eventSinks,
    ),
    prepare: (app) async {
      router = await app.runtime.require(VfFlutterCapabilities.router);
      final mount = await app.runtime.require(
        VfFlutterCapabilities.routerMount,
      );
      final localization = await VfLocalizationModule.resolveMount(app.runtime);
      return (_) => MaterialApp.router(
        title: config.appName,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        routerConfig: mount.routerConfig,
        localizationsDelegates: localization.localizationsDelegates,
        supportedLocales: localization.supportedLocales,
        localeListResolutionCallback: localization.localeListResolutionCallback,
      );
    },
  );
}

ThemeData _theme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF006A61),
    brightness: brightness,
  ),
);
