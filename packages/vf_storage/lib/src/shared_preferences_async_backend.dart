import 'package:shared_preferences/shared_preferences.dart';

import 'preferences_backend.dart';

/// [VfPreferencesBackend] backed by `shared_preferences`'s
/// [SharedPreferencesAsync] without global mutable state.
final class VfSharedPreferencesAsyncBackend implements VfPreferencesBackend {
  VfSharedPreferencesAsyncBackend({
    this._client,
    this._options = const SharedPreferencesOptions(),
  });

  final SharedPreferencesOptions _options;
  SharedPreferencesAsync? _client;

  /// Developer escape hatch to the underlying [SharedPreferencesAsync] client.
  SharedPreferencesAsync get nativeClient =>
      _client ??= SharedPreferencesAsync(options: _options);

  @override
  Future<String?> readString(String key) => nativeClient.getString(key);

  @override
  Future<void> writeString(String key, String value) =>
      nativeClient.setString(key, value);

  @override
  Future<void> remove(String key) => nativeClient.remove(key);

  @override
  Future<Set<String>> getKeys() => nativeClient.getKeys();

  @override
  Future<void> clearKeys(Set<String> keys) async {
    if (keys.isEmpty) {
      return;
    }
    await nativeClient.clear(allowList: Set<String>.unmodifiable(keys));
  }
}
