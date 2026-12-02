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
    r'^([a-zA-Z]{2,8})(?:[-_]([a-zA-Z]{4}))?(?:[-_]([a-zA-Z]{2}|[0-9]{3}))?$',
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
      return Future<void>.error(
        StateError('AppPreferences has been disposed.'),
      );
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
