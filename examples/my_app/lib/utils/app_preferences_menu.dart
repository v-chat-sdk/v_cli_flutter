import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_preferences.dart';
import 'app_translations.dart';

/// Example controls for switching the current interface.
class AppPreferencesMenu extends StatelessWidget {
  const AppPreferencesMenu({super.key, this.label});

  final String Function(String key)? label;

  @override
  Widget build(BuildContext context) {
    final preferences = AppPreferences.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<ThemeMode>(
          tooltip: _label(context, 'appearance.theme'),
          icon: const Icon(Icons.brightness_6_outlined),
          onSelected: (mode) =>
              unawaited(_apply(context, () => preferences.setThemeMode(mode))),
          itemBuilder: (itemContext) => [
            PopupMenuItem(
              value: ThemeMode.system,
              child: Text(_label(itemContext, 'appearance.theme.system')),
            ),
            PopupMenuItem(
              value: ThemeMode.light,
              child: Text(_label(itemContext, 'appearance.theme.light')),
            ),
            PopupMenuItem(
              value: ThemeMode.dark,
              child: Text(_label(itemContext, 'appearance.theme.dark')),
            ),
          ],
        ),
        if (preferences.supportedLocales.length > 1)
          PopupMenuButton<Future<void> Function()>(
            tooltip: _label(context, 'appearance.language'),
            icon: const Icon(Icons.language),
            onSelected: (select) => unawaited(_apply(context, select)),
            itemBuilder: (itemContext) => [
              PopupMenuItem(
                value: preferences.useSystemLocale,
                child: Text(_label(itemContext, 'appearance.language.system')),
              ),
              for (final locale in preferences.supportedLocales)
                PopupMenuItem(
                  value: () => preferences.setLocale(locale),
                  child: Text(_languageLabel(locale)),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _apply(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final errorMessage = _label(context, 'appearance.saveError');
    try {
      await action();
    } on Object {
      if (!context.mounted || messenger == null || !messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(errorMessage)));
    }
  }

  String _label(BuildContext context, String key) {
    final translated = label?.call(key);
    if (translated != null && translated != key) return translated;
    return appLocalizedLabel(
      key,
      languageTag: Localizations.maybeLocaleOf(context)?.toLanguageTag(),
    );
  }

  String _languageLabel(Locale locale) => switch (locale.toLanguageTag()) {
    'en' => 'English',
    'ar' => 'العربية',
    final tag => tag,
  };
}
