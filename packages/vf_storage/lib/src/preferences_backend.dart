/// Minimal persistence port for key-value preference backends.
abstract interface class VfPreferencesBackend {
  Future<String?> readString(String key);
  Future<void> writeString(String key, String value);
  Future<void> remove(String key);
  Future<Set<String>> getKeys();
  Future<void> clearKeys(Set<String> keys);
}
