/// Minimal persistence port for native secure storage backends.
abstract interface class VfSecureStorageBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<Set<String>> readKeys();
}
