import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dart_style/dart_style.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/project_generator.dart';

void main() {
  final formatter = DartFormatter(
    languageVersion: DartFormatter.latestLanguageVersion,
  );

  test('preserves version 3 starterAppearanceFiles bytes exactly', () {
    expect(starterAppearanceFiles.keys.toList(), [
      'lib/utils/app_theme.dart',
      'lib/utils/app_preferences.dart',
      'lib/utils/app_translations.dart',
      'lib/utils/app_preferences_menu.dart',
    ]);
    expect(
      _sha256(starterAppearanceFiles['lib/utils/app_theme.dart']!),
      'b11d45c753c54051ef30e5154ef900e84d30d22bfab2fb9f31886b3196b9e177',
    );
    expect(
      _sha256(starterAppearanceFiles['lib/utils/app_preferences.dart']!),
      'abd880c42a19925bbd98dae85f880faeb25afd0a5c0b332f31b88bf13f550986',
    );
    expect(
      _sha256(starterAppearanceFiles['lib/utils/app_translations.dart']!),
      'd8e262896118afe0d965fb0bb8c415ccb6206024fe2b9f6e7ddfbe7b875ad3e1',
    );
    expect(
      _sha256(starterAppearanceFiles['lib/utils/app_preferences_menu.dart']!),
      '6ba745077dbc3255df14c0c286937882844135017b14c87477b2ddd592f8d968',
    );
    expect(
      starterAppearanceFiles['lib/utils/app_preferences.dart'],
      isNot(contains('restore(')),
    );
    expect(
      starterAppearanceFiles['lib/utils/app_preferences.dart'],
      contains('void setThemeMode(ThemeMode mode)'),
    );
    expect(
      starterAppearanceFiles['lib/utils/app_preferences_menu.dart'],
      contains("child: Text('System theme')"),
    );
  });

  test(
    'exposes formatted v4 starterPersistentAppearanceFiles with stable paths',
    () {
      expect(
        starterPersistentAppearanceFiles.keys.toList(),
        starterAppearanceFiles.keys.toList(),
      );
      expect(
        starterPersistentAppearanceFiles['lib/utils/app_theme.dart'],
        starterAppearanceFiles['lib/utils/app_theme.dart'],
      );
      for (final MapEntry(:key, :value)
          in starterPersistentAppearanceFiles.entries) {
        expect(formatter.format(value), value, reason: 'Unformatted: $key');
      }
    },
  );

  test('v4 AppPreferences defines persistence, serialization, BCP-47, and safe disposal contracts', () {
    final prefs =
        starterPersistentAppearanceFiles['lib/utils/app_preferences.dart']!;
    expect(
      prefs,
      contains('final class AppPreferences extends ChangeNotifier'),
    );
    expect(prefs, contains('static const key = VfKey<AppPreferences>();'));
    expect(prefs, contains('static AppPreferences of(BuildContext context)'));
    expect(prefs, contains('static VfModule module()'));
    expect(prefs, contains('void configureLocales(Iterable<Locale> locales)'));
    expect(prefs, contains('Future<void> restore({'));
    expect(prefs, contains('required FutureOr<Object?> Function(String) read'));
    expect(
      prefs,
      contains('required FutureOr<void> Function(String, Object?) write'),
    );
    expect(prefs, contains('Future<void> setThemeMode(ThemeMode mode)'));
    expect(prefs, contains('Future<void> setLocale(Locale locale)'));
    expect(prefs, contains('Future<void> useSystemLocale()'));
    expect(prefs, contains("static const themeModeStorageKey ="));
    expect(prefs, contains("static const localeStorageKey ="));
    expect(prefs, contains('_pending'));
    expect(prefs, contains('_disposed'));
    expect(prefs, contains('toLanguageTag()'));
    // Must not introduce package dependencies unavailable in minimal apps.
    expect(prefs, isNot(contains('package:vf_storage/')));
    expect(prefs, isNot(contains('package:vf_i18n/')));
    expect(prefs, isNot(contains('package:vf_contracts/')));
    expect(prefs, isNot(contains('package:v_cli_flutter/')));
  });

  test('v4 translations and menu localize labels and handle failed writes safely without extra deps', () {
    final translations =
        starterPersistentAppearanceFiles['lib/utils/app_translations.dart']!;
    final menu =
        starterPersistentAppearanceFiles['lib/utils/app_preferences_menu.dart']!;

    for (final key in [
      'starter.environment',
      'starter.storageNamespace',
      'increment',
      'appearance.theme',
      'appearance.theme.system',
      'appearance.theme.light',
      'appearance.theme.dark',
      'appearance.language',
      'appearance.language.system',
      'appearance.saveError',
    ]) {
      expect(translations, contains("'$key'"));
    }
    expect(translations, contains('String appDefaultLabel(String key)'));
    expect(translations, contains('String appLocalizedLabel('));
    expect(translations, isNot(contains('import ')));

    expect(
      menu,
      contains('const AppPreferencesMenu({super.key, this.label});'),
    );
    expect(menu, contains('final String Function(String key)? label;'));
    expect(menu, contains('Localizations.maybeLocaleOf(context)'));
    expect(menu, contains('ScaffoldMessenger.maybeOf(context)'));
    expect(menu, contains('SnackBar('));
    expect(menu, contains('context.mounted'));
    expect(menu, contains('unawaited('));
    expect(menu, isNot(contains('package:vf_i18n/')));
    expect(menu, isNot(contains('package:vf_contracts/')));
    expect(menu, isNot(contains('package:v_cli_flutter/')));
    expect(menu, isNot(contains('package:vf_storage/')));
  });
}

String _sha256(String content) =>
    sha256.convert(utf8.encode(content)).toString();
