import 'package:flutter/widgets.dart';

import 'features/auth/services/demo_profile_store_service.dart';
import 'features/startup/splash_route.dart';
import 'first_project_app.dart';
import 'framework/generated_routes.dart';
import 'framework/vf.dart';
import 'utils/app_preferences.dart';

void main() => runApp(createApp());

/// Starts the demo with the CLI-generated routes and a runtime-owned profile.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  final catalog = TranslationCatalog(
    fallbackLocale: 'en',
    translations: const {'en': {}},
  );
  return VfApp.prepared(
    start: () => startVf(
      settings: config,
      modules: VfOfficialModuleSet(
        routes: vfGeneratedRoutes(),
        catalog: catalog,
        initialLocation: SplashRoute.routePath,
      ),
      additionalModules: [
        AppPreferences.module(),
        DemoProfileStoreService.module(),
        ...additionalModules,
      ],
    ),
    prepare: (app) async {
      final mount = await app.runtime.require(
        VfFlutterCapabilities.routerMount,
      );
      final preferences = app.runtime.root.find(AppPreferences.key);
      final storage = await app.runtime.require(VfPreferencesModule.capability);
      preferences.configureLocales(catalog.supportedLocales);
      await preferences.restore(read: storage.read, write: storage.write);
      return (_) => FirstProjectApp(
        router: mount.routerConfig,
        catalog: catalog,
        preferences: preferences,
      );
    },
  );
}
