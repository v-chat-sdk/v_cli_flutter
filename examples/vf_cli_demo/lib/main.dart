import 'package:material_ui/material_ui.dart';

import 'framework/vf.dart';
import 'utils/app_preferences.dart';
import 'utils/app_theme.dart';

void main() => runApp(createApp());

/// Creates the starter widget with optional application modules.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
  Iterable<VfEventSink> eventSinks = const [],
  bool persistPreferences = true,
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfApp.prepared(
    start: () => startVf(
      settings: config,
      additionalModules: [AppPreferences.module(), ...additionalModules],
      eventSinks: eventSinks,
    ),
    prepare: (app) async {
      final mount = await app.runtime.require(
        VfFlutterCapabilities.routerMount,
      );
      final localization = await VfLocalizationModule.resolveMount(app.runtime);
      final preferences = app.runtime.root.find(AppPreferences.key);
      preferences.configureLocales(localization.supportedLocales);
      if (persistPreferences) {
        final storage = await app.runtime.require(
          VfPreferencesModule.capability,
        );
        await preferences.restore(
          read: (key) async => storage.read(key),
          write: (key, value) async => storage.write(key, value),
        );
      }
      return (_) => MyApp(
        config: config,
        router: mount.routerConfig,
        localization: localization,
        preferences: preferences,
      );
    },
  );
}

/// Root widget for the generated VF CLI Demo application.
class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    required this.config,
    required this.router,
    required this.localization,
    required this.preferences,
  });

  final VfStarterConfig config;
  final RouterConfig<Object> router;
  final VfLocalizationMount localization;
  final AppPreferences preferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (_, _) => MaterialApp.router(
      title: config.appName,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: preferences.themeMode,
      routerConfig: router,
      locale: preferences.locale,
      localizationsDelegates: [
        ...localization.localizationsDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: localization.supportedLocales,
      localeListResolutionCallback: localization.localeListResolutionCallback,
    ),
  );
}
