part of '../vf_flutter.dart';

/// App-owned preference for Flutter's native [MaterialApp.themeMode].
///
/// Pass an app-defaults [VfStorage] to persist across launches and account
/// transitions. The app owns this listenable and must dispose it.
final class VfThemePreferences extends ChangeNotifier
    implements ValueListenable<ThemeMode> {
  VfThemePreferences._(this._value, this._defaults, this._key);

  /// Restores a saved mode, or uses [fallback] for missing or unknown values.
  /// Storage failures are reported to the caller.
  static Future<VfThemePreferences> restore({
    VfStorage? defaults,
    ThemeMode fallback = ThemeMode.system,
    String key = 'themeMode',
  }) async {
    final saved = await defaults?.read(key);
    final mode = ThemeMode.values.firstWhere(
      (mode) => mode.name == saved,
      orElse: () => fallback,
    );
    return VfThemePreferences._(mode, defaults, key);
  }

  final VfStorage? _defaults;
  final String _key;
  ThemeMode _value;
  bool _disposed = false;
  Future<void> _pending = Future<void>.value();

  @override
  ThemeMode get value => _value;

  /// Saves each choice in call order and notifies after a successful write.
  ///
  /// A failed save leaves the previous mode active and can be retried.
  /// Saves submitted before disposal finish without further notifications.
  Future<void> setMode(ThemeMode mode) {
    if (_disposed) {
      return Future<void>.error(
        const VfFailure(
          code: 'theme_preferences_disposed',
          operation: 'theme.setMode',
          message: 'Use the theme preferences for the mounted application.',
        ),
      );
    }
    final write = _pending.then((_) async {
      await _defaults?.write(_key, mode.name);
      if (_disposed || _value == mode) return;
      _value = mode;
      notifyListeners();
    });
    _pending = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  @override
  void dispose() {
    super.dispose();
    _disposed = true;
  }
}
