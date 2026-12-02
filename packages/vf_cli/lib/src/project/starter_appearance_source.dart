part of 'project_generator.dart';

const starterPreferencesSupportPath =
    'lib/framework/app_preferences_support.dart';

String _renderStarterPreferencesSupport(ModuleSelection selection) {
  final package = selection.full ? 'v_cli_flutter' : 'vf_flutter';
  return _starterDartFormatter.format('''
export 'package:$package/$package.dart'
    show VfKey, VfModule, VfRegistration, VfScopeBinding;
''');
}

// Copied only at create time. Applications own and can edit these utilities.
final starterAppearanceFiles = Map<String, String>.unmodifiable({
  for (final MapEntry(:key, :value) in _starterAppearanceTemplates.entries)
    key: _starterDartFormatter.format(value),
});

const _starterAppearanceTemplates = <String, String>{
  'lib/utils/app_theme.dart': '''
import 'package:material_ui/material_ui.dart';

abstract final class AppTheme {
  static final light = _theme(Brightness.light);
  static final dark = _theme(Brightness.dark);

  static ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.indigo,
      brightness: brightness,
    ),
  );
}
''',
  'lib/utils/app_preferences.dart': '''
import 'package:material_ui/material_ui.dart';

import '../framework/app_preferences_support.dart';

/// The theme and language selected for this app runtime.
final class AppPreferences extends ChangeNotifier {
  static const key = VfKey<AppPreferences>();

  static AppPreferences of(BuildContext context) =>
      VfScopeBinding.of(context).find(key);

  static VfModule module() => VfModule(
    'app.preferences',
    registrations: [
      VfRegistration<AppPreferences>.lazy(
        key,
        (_) => AppPreferences(),
        bindingId: 'app.preferences',
        dispose: (preferences) => preferences.dispose(),
      ),
    ],
  );

  ThemeMode _themeMode = ThemeMode.system;
  Locale? _locale;
  List<Locale> _supportedLocales = const [];

  ThemeMode get themeMode => _themeMode;
  Locale? get locale => _locale;
  List<Locale> get supportedLocales => _supportedLocales;

  /// Sets the installed locales while preparing the root widget.
  void configureLocales(Iterable<Locale> locales) {
    _supportedLocales = List.unmodifiable(locales);
    const english = Locale('en');
    _locale = _supportedLocales.contains(english) ? english : null;
  }

  void setThemeMode(ThemeMode mode) {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
  }

  void setLocale(Locale locale) => _selectLocale(locale);

  void useSystemLocale() => _selectLocale(null);

  void _selectLocale(Locale? locale) {
    if (_locale == locale) return;
    _locale = locale;
    notifyListeners();
  }
}
''',
  'lib/utils/app_translations.dart': '''
const _english = {
  'starter.environment': 'Environment',
  'starter.storageNamespace': 'Namespace',
  'increment': 'Increment',
};

const appTranslations = <String, Map<String, String>>{
  'en': _english,
  'ar': {
    'starter.environment': 'البيئة',
    'starter.storageNamespace': 'مساحة التخزين',
    'increment': 'زيادة',
  },
};

String appDefaultLabel(String key) => _english[key] ?? key;
''',
  'lib/utils/app_preferences_menu.dart': '''
import 'package:material_ui/material_ui.dart';

import 'app_preferences.dart';

/// Example controls for switching the current interface.
class AppPreferencesMenu extends StatelessWidget {
  const AppPreferencesMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = AppPreferences.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<ThemeMode>(
          tooltip: 'Theme',
          icon: const Icon(Icons.brightness_6_outlined),
          onSelected: preferences.setThemeMode,
          itemBuilder: (_) => const [
            PopupMenuItem(value: ThemeMode.system, child: Text('System theme')),
            PopupMenuItem(value: ThemeMode.light, child: Text('Light')),
            PopupMenuItem(value: ThemeMode.dark, child: Text('Dark')),
          ],
        ),
        if (preferences.supportedLocales.length > 1)
          PopupMenuButton<VoidCallback>(
            tooltip: 'Language',
            icon: const Icon(Icons.language),
            onSelected: (select) => select(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: preferences.useSystemLocale,
                child: const Text('System language'),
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

  String _languageLabel(Locale locale) => switch (locale.toLanguageTag()) {
    'en' => 'English',
    'ar' => 'العربية',
    final tag => tag,
  };
}
''',
};

// Version 4 stock appearance files with persistent preferences and localized
// menu controls. Copied only at create time.
final starterPersistentAppearanceFiles = Map<String, String>.unmodifiable({
  for (final MapEntry(:key, :value)
      in _starterPersistentAppearanceTemplates.entries)
    key: _starterDartFormatter.format(value),
});

final _starterPersistentAppearanceTemplates = <String, String>{
  'lib/utils/app_theme.dart':
      _starterAppearanceTemplates['lib/utils/app_theme.dart']!,
  'lib/utils/app_preferences.dart': '''
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../framework/app_preferences_support.dart';

/// The theme and language selected for this app runtime.
final class AppPreferences extends ChangeNotifier {
  static const key = VfKey<AppPreferences>();
  static const themeModeStorageKey = 'app.preferences.themeMode';
  static const localeStorageKey = 'app.preferences.locale';
  static const _systemLocaleSentinel = 'system';
  static final _localeTagPattern = RegExp(
    r'^([a-zA-Z]{2,8})(?:[-_]([a-zA-Z]{4}))?(?:[-_]([a-zA-Z]{2}|[0-9]{3}))?\$',
  );

  static AppPreferences of(BuildContext context) =>
      VfScopeBinding.of(context).find(key);

  static VfModule module() => VfModule(
    'app.preferences',
    registrations: [
      VfRegistration<AppPreferences>.lazy(
        key,
        (_) => AppPreferences(),
        bindingId: 'app.preferences',
        dispose: (preferences) => preferences.dispose(),
      ),
    ],
  );

  ThemeMode _themeMode = ThemeMode.system;
  Locale? _locale;
  List<Locale> _supportedLocales = const [];
  FutureOr<void> Function(String, Object?)? _write;
  Future<void> _pending = Future<void>.value();
  bool _restored = false;
  bool _disposed = false;

  ThemeMode get themeMode => _themeMode;
  Locale? get locale => _locale;
  List<Locale> get supportedLocales => _supportedLocales;

  /// Sets the installed locales while preparing the root widget.
  void configureLocales(Iterable<Locale> locales) {
    if (_disposed) return;
    _supportedLocales = List.unmodifiable(locales);
    _locale = _defaultLocale();
  }

  /// Restores saved preferences once after [configureLocales] and before mount.
  Future<void> restore({
    required FutureOr<Object?> Function(String) read,
    required FutureOr<void> Function(String, Object?) write,
  }) {
    if (_disposed) return Future<void>.value();
    if (_restored) {
      return Future<void>.error(
        StateError('AppPreferences.restore can only be called once.'),
      );
    }
    _restored = true;
    return _enqueue(() async {
      _write = write;
      final savedTheme = await _readSafely(read, themeModeStorageKey);
      if (_disposed) return;
      final savedLocale = await _readSafely(read, localeStorageKey);
      if (_disposed) return;
      final nextTheme = _parseThemeMode(savedTheme) ?? ThemeMode.system;
      final nextLocale = _resolveRestoredLocale(savedLocale);
      if (_themeMode == nextTheme && _locale == nextLocale) return;
      _themeMode = nextTheme;
      _locale = nextLocale;
      notifyListeners();
    });
  }

  Future<void> setThemeMode(ThemeMode mode) => _enqueue(() async {
    await _write?.call(themeModeStorageKey, mode.name);
    if (_disposed || _themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
  });

  Future<void> setLocale(Locale locale) {
    final target = _matchSupportedLocale(locale.toLanguageTag()) ?? locale;
    return _selectLocale(target, persistedValue: target.toLanguageTag());
  }

  Future<void> useSystemLocale() =>
      _selectLocale(null, persistedValue: _systemLocaleSentinel);

  Future<void> _selectLocale(
    Locale? locale, {
    required String persistedValue,
  }) => _enqueue(() async {
    await _write?.call(localeStorageKey, persistedValue);
    if (_disposed || _locale == locale) return;
    _locale = locale;
    notifyListeners();
  });

  Future<void> _enqueue(Future<void> Function() action) {
    if (_disposed) {
      return Future<void>.error(StateError('AppPreferences has been disposed.'));
    }
    final operation = _pending.then((_) async {
      if (_disposed) return;
      await action();
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Locale? _defaultLocale() {
    const english = Locale('en');
    return _supportedLocales.contains(english) ? english : null;
  }

  Locale? _resolveRestoredLocale(Object? value) {
    if (value == null || value is! String) return _defaultLocale();
    if (value == _systemLocaleSentinel) return null;
    return _matchSupportedLocale(value) ?? _defaultLocale();
  }

  Locale? _matchSupportedLocale(String tag) {
    final normalized = _normalizeLanguageTag(tag);
    if (normalized == null) return null;
    for (final supported in _supportedLocales) {
      if (supported.toLanguageTag().toLowerCase() == normalized) {
        return supported;
      }
    }
    return null;
  }

  static Future<Object?> _readSafely(
    FutureOr<Object?> Function(String) read,
    String key,
  ) async {
    try {
      return await read(key);
    } on Object {
      return null;
    }
  }

  static ThemeMode? _parseThemeMode(Object? value) {
    if (value is! String) return null;
    for (final mode in ThemeMode.values) {
      if (mode.name == value) return mode;
    }
    return null;
  }

  static String? _normalizeLanguageTag(String tag) {
    final match = _localeTagPattern.firstMatch(tag);
    if (match == null) return null;
    final parts = [
      match[1]!.toLowerCase(),
      if (match[2] != null) match[2]!.toLowerCase(),
      if (match[3] != null) match[3]!.toLowerCase(),
    ];
    return parts.join('-');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _write = null;
    super.dispose();
  }
}
''',
  'lib/utils/app_translations.dart': '''
const _english = {
  'starter.environment': 'Environment',
  'starter.storageNamespace': 'Namespace',
  'increment': 'Increment',
  'appearance.theme': 'Theme',
  'appearance.theme.system': 'System theme',
  'appearance.theme.light': 'Light',
  'appearance.theme.dark': 'Dark',
  'appearance.language': 'Language',
  'appearance.language.system': 'System language',
  'appearance.saveError': 'Could not save preference.',
};

const appTranslations = <String, Map<String, String>>{
  'en': _english,
  'ar': {
    'starter.environment': 'البيئة',
    'starter.storageNamespace': 'مساحة التخزين',
    'increment': 'زيادة',
    'appearance.theme': 'المظهر',
    'appearance.theme.system': 'مظهر النظام',
    'appearance.theme.light': 'فاتح',
    'appearance.theme.dark': 'داكن',
    'appearance.language': 'اللغة',
    'appearance.language.system': 'لغة النظام',
    'appearance.saveError': 'تعذر حفظ التفضيل.',
  },
};

String appDefaultLabel(String key) => _english[key] ?? key;

String appLocalizedLabel(String key, {String? languageTag}) {
  if (languageTag != null && languageTag.isNotEmpty) {
    final normalized = languageTag.replaceAll('_', '-').toLowerCase();
    final parts = normalized.split('-');
    for (var length = parts.length; length > 0; length--) {
      final candidate = parts.sublist(0, length).join('-');
      for (final entry in appTranslations.entries) {
        if (entry.key.replaceAll('_', '-').toLowerCase() == candidate) {
          final translated = entry.value[key];
          if (translated != null) return translated;
        }
      }
    }
  }
  return appDefaultLabel(key);
}
''',
  'lib/utils/app_preferences_menu.dart': '''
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
''',
};
