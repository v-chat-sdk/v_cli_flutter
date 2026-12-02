import 'package:material_ui/material_ui.dart';

import '../features/catalog/catalog_module.dart';
import '../features/session/session_module.dart';

final class VfCommerceApp extends StatelessWidget {
  const VfCommerceApp({super.key, required this.session, required this.config});

  final CommerceSession session;
  final RouterConfig<Object> config;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.appearance,
    builder: (_, _) => MaterialApp.router(
      title: 'VF Commerce',
      routerConfig: config,
      locale: Locale(session.locale),
      supportedLocales: commerceTranslations.supportedLocales,
      localizationsDelegates: [
        ...GlobalMaterialLocalizations.delegates,
        commerceTranslations.delegate,
      ],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        fontFamilyFallback: const ['CommerceArabic'],
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
        fontFamilyFallback: const ['CommerceArabic'],
      ),
      themeMode: session.isDark ? ThemeMode.dark : ThemeMode.light,
    ),
  );
}
