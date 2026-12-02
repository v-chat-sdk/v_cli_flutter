import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'secure_storage_backend.dart';

/// [VfSecureStorageBackend] backed by `flutter_secure_storage` with
/// non-shared Keychain defaults and scoped key deletion.
/// The plugin exposes no recovery proof for submitted writes, so this
/// backend is available only through the raw storage contract.
final class VfFlutterSecureStorageBackend implements VfSecureStorageBackend {
  VfFlutterSecureStorageBackend({FlutterSecureStorage? client})
    : nativeClient = client ?? createDefaultClient();

  /// Developer escape hatch to the underlying [FlutterSecureStorage] client.
  final FlutterSecureStorage nativeClient;

  /// Creates a [FlutterSecureStorage] client without Keychain access-group
  /// sharing or iCloud synchronization.
  static FlutterSecureStorage createDefaultClient({
    String accountName = AppleOptions.defaultAccountName,
  }) => FlutterSecureStorage(
    iOptions: IOSOptions(
      accountName: accountName,
      groupId: null,
      synchronizable: false,
    ),
    mOptions: MacOsOptions(
      accountName: accountName,
      groupId: null,
      synchronizable: false,
    ),
    aOptions: const AndroidOptions(resetOnError: false),
  );

  @override
  Future<String?> read(String key) => nativeClient.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      nativeClient.write(key: key, value: value);

  @override
  Future<void> delete(String key) => nativeClient.delete(key: key);

  @override
  Future<Set<String>> readKeys() async {
    final entries = await nativeClient.readAll();
    return entries.keys.toSet();
  }
}
