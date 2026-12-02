import 'package:material_ui/material_ui.dart';

import 'framework/vf.dart';
import 'utils/app_preferences.dart';
import 'utils/app_theme.dart';

/// Flutter mount for the router and the locally selected appearance.
final class FirstProjectApp extends StatelessWidget {
  const FirstProjectApp({
    super.key,
    required this.router,
    required this.catalog,
    required this.preferences,
  });

  final RouterConfig<Object> router;
  final TranslationCatalog catalog;
  final AppPreferences preferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (_, _) => MaterialApp.router(
      title: 'First Project',
      routerConfig: router,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: preferences.themeMode,
      locale: preferences.locale,
      localizationsDelegates: [catalog.delegate],
      supportedLocales: catalog.supportedLocales,
      localeListResolutionCallback: catalog.localeListResolutionCallback,
    ),
  );
}
