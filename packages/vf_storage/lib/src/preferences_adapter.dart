import 'package:shared_preferences/shared_preferences.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'preferences_backend.dart';
import 'shared_preferences_async_backend.dart';
import 'storage_diagnostics.dart';
import 'storage_error_codes.dart';
import 'storage_namespace.dart';
import 'storage_serializer.dart';

/// Namespace-isolated preferences adapter implementing [VfStorage].
/// Preferences are separate from session credential storage.
///
/// Uses [SharedPreferencesAsync] by default without global mutable state and
/// scopes `clear()` strictly to keys owned by [namespace].
final class VfPreferencesAdapter implements VfStorage {
  VfPreferencesAdapter({
    required this.namespace,
    VfPreferencesBackend? backend,
    SharedPreferencesAsync? sharedPreferences,
    VfStorageSerializer? serializer,
    VfDiagnosticWriter? diagnosticWriter,
    String? scopeId,
  }) : _serializer = serializer ?? VfStorageSerializer(),
       _backend = _resolveBackend(backend, sharedPreferences) {
    _diagnostics = VfStorageDiagnostics(
      adapterName: adapterName,
      namespace: namespace,
      capabilities: capabilities,
      supported: true,
      writer: diagnosticWriter,
      scopeId: scopeId,
    );
  }

  static const String adapterName = 'preferences';

  static const VfCapability preferencesCapability = VfCapability(
    'storage.preferences',
    targets: {'android', 'ios', 'web'},
  );

  final VfStorageNamespace namespace;
  final VfStorageSerializer _serializer;
  final VfPreferencesBackend _backend;
  late final VfStorageDiagnostics _diagnostics;
  bool _closed = false;

  /// Capabilities declared by this preferences adapter.
  Set<VfCapability> get capabilities => const {preferencesCapability};

  /// Whether this adapter has been closed by its owner.
  bool get isClosed => _closed;

  /// Developer escape hatch to the underlying [SharedPreferencesAsync] client,
  /// or `null` when using a custom [VfPreferencesBackend].
  SharedPreferencesAsync? get nativeClient => switch (_backend) {
    VfSharedPreferencesAsyncBackend(:final nativeClient) => nativeClient,
    _ => null,
  };

  @override
  Future<Object?> read(String key) async {
    _requireOpen('storage.read');
    final scopedKey = _scopeKey(key, 'storage.read');
    final raw = await _runBackend(
      'storage.read',
      () => _backend.readString(scopedKey),
    );
    if (raw == null) {
      _diagnostics.recordRead(hit: false);
      return null;
    }
    try {
      final decoded = _serializer.decode(raw);
      _diagnostics.recordRead(hit: true);
      return decoded;
    } on VfFailure catch (failure) {
      _diagnostics.recordFailure(
        operation: 'storage.read',
        errorCode: failure.code,
      );
      rethrow;
    }
  }

  @override
  Future<void> write(String key, Object? value) async {
    _requireOpen('storage.write');
    if (value == null) {
      await remove(key);
      return;
    }
    final scopedKey = _scopeKey(key, 'storage.write');
    final String encoded;
    try {
      encoded = _serializer.encode(value);
    } on VfFailure catch (failure) {
      _diagnostics.recordFailure(
        operation: 'storage.write',
        errorCode: failure.code,
      );
      rethrow;
    }
    await _runBackend(
      'storage.write',
      () => _backend.writeString(scopedKey, encoded),
    );
    _diagnostics.recordWrite();
  }

  @override
  Future<void> remove(String key) async {
    _requireOpen('storage.remove');
    final scopedKey = _scopeKey(key, 'storage.remove');
    await _runBackend('storage.remove', () => _backend.remove(scopedKey));
    _diagnostics.recordRemove();
  }

  /// Removes only keys belonging to [namespace], preserving all other backend keys.
  Future<void> clear() async {
    _requireOpen('storage.clear');
    final allKeys = await _runBackend('storage.clear', _backend.getKeys);
    final ownedKeys = allKeys.where(namespace.ownsKey).toSet();
    if (ownedKeys.isNotEmpty) {
      await _runBackend('storage.clear', () => _backend.clearKeys(ownedKeys));
    }
    _diagnostics.recordClear(clearedCount: ownedKeys.length);
  }

  /// Returns whether [key] currently exists within [namespace].
  Future<bool> containsKey(String key) async {
    _requireOpen('storage.contains_key');
    final scopedKey = _scopeKey(key, 'storage.contains_key');
    final allKeys = await _runBackend('storage.contains_key', _backend.getKeys);
    return allKeys.contains(scopedKey);
  }

  /// Returns all unscoped keys currently owned by [namespace].
  Future<Set<String>> keys() async {
    _requireOpen('storage.keys');
    final allKeys = await _runBackend('storage.keys', _backend.getKeys);
    return Set<String>.unmodifiable({
      for (final rawKey in allKeys) ?namespace.unscopeKey(rawKey),
    });
  }

  /// Returns an immutable, privacy-safe snapshot of adapter metadata and counts.
  Map<String, Object?> diagnosticSnapshot() =>
      _diagnostics.snapshot(closed: _closed);

  /// Marks this adapter closed; idempotent.
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _diagnostics.recordClose();
  }

  static VfPreferencesBackend _resolveBackend(
    VfPreferencesBackend? backend,
    SharedPreferencesAsync? sharedPreferences,
  ) {
    if (backend != null && sharedPreferences != null) {
      throw ArgumentError(
        'Provide either backend or sharedPreferences, not both.',
      );
    }
    if (backend != null) {
      return backend;
    }
    return VfSharedPreferencesAsyncBackend(client: sharedPreferences);
  }

  void _requireOpen(String operation) {
    if (_closed) {
      _diagnostics.recordFailure(
        operation: operation,
        errorCode: VfStorageErrorCodes.closed,
      );
      throw VfFailure(
        code: VfStorageErrorCodes.closed,
        operation: operation,
        message: 'Preferences storage adapter is closed.',
        context: const {'adapter': adapterName},
      );
    }
  }

  String _scopeKey(String key, String operation) {
    try {
      return namespace.scopeKey(key);
    } on VfFailure catch (failure) {
      _diagnostics.recordFailure(operation: operation, errorCode: failure.code);
      rethrow;
    }
  }

  Future<T> _runBackend<T>(
    String operation,
    Future<T> Function() action,
  ) async {
    final T result;
    try {
      result = await action();
    } catch (_) {
      _diagnostics.recordFailure(
        operation: operation,
        errorCode: VfStorageErrorCodes.backendError,
      );
      throw VfFailure(
        code: VfStorageErrorCodes.backendError,
        operation: operation,
        message: 'Preferences backend operation failed.',
        context: const {'adapter': adapterName},
      );
    }
    _requireOpen(operation);
    return result;
  }
}
