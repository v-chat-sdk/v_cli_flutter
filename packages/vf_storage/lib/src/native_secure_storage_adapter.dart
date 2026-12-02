import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'flutter_secure_storage_backend.dart';
import 'secure_storage_backend.dart';
import 'storage_diagnostics.dart';
import 'storage_error_codes.dart';
import 'storage_namespace.dart';
import 'storage_serializer.dart';

/// Namespace-isolated native secure storage adapter implementing [VfStorage].
///
/// Supported only on native mobile targets (`android`, `ios`) backed by
/// platform secure storage. Never substitutes browser preferences on Web and
/// never exposes stored values or raw keys in diagnostics or errors.
/// Its raw storage and native escape hatch are outside the fenced
/// session credential contract.
final class VfNativeSecureStorageAdapter implements VfStorage {
  VfNativeSecureStorageAdapter({
    required this.namespace,
    VfSecureStorageBackend? backend,
    FlutterSecureStorage? secureStorage,
    VfStorageSerializer? serializer,
    VfDiagnosticWriter? diagnosticWriter,
    String? scopeId,
    bool? isWeb,
    TargetPlatform? targetPlatform,
  }) : _serializer = serializer ?? VfStorageSerializer(),
       _backend = _resolveBackend(backend, secureStorage),
       _isWeb = isWeb ?? kIsWeb,
       _targetPlatform = targetPlatform ?? defaultTargetPlatform {
    _diagnostics = VfStorageDiagnostics(
      adapterName: adapterName,
      namespace: namespace,
      capabilities: capabilities,
      supported: isSupported,
      writer: diagnosticWriter,
      scopeId: scopeId,
    );
  }

  static const String adapterName = 'native_secure_storage';

  static const VfCapability nativeSecureCapability = VfCapability(
    'storage.native_secure',
    targets: {'android', 'ios'},
  );

  final VfStorageNamespace namespace;
  final VfStorageSerializer _serializer;
  final VfSecureStorageBackend _backend;
  final bool _isWeb;
  final TargetPlatform _targetPlatform;
  late final VfStorageDiagnostics _diagnostics;
  bool _closed = false;

  /// Capabilities declared by this native secure storage adapter.
  Set<VfCapability> get capabilities => const {nativeSecureCapability};

  /// Whether native secure storage is supported on the active target platform.
  ///
  /// Always `false` on Web; browser storage is never substituted for secrets.
  bool get isSupported =>
      !_isWeb &&
      (_targetPlatform == TargetPlatform.android ||
          _targetPlatform == TargetPlatform.iOS);

  /// Whether this adapter has been closed by its owner.
  bool get isClosed => _closed;

  /// Developer escape hatch to the underlying [FlutterSecureStorage] client
  /// when running on a supported native platform, or `null` otherwise.
  FlutterSecureStorage? get nativeClient {
    if (!isSupported) {
      return null;
    }
    return switch (_backend) {
      VfFlutterSecureStorageBackend(:final nativeClient) => nativeClient,
      _ => null,
    };
  }

  @override
  Future<Object?> read(String key) async {
    _requireReady('storage.read');
    final scopedKey = _scopeKey(key, 'storage.read');
    final raw = await _runBackend(
      'storage.read',
      () => _backend.read(scopedKey),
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
    _requireReady('storage.write');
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
      () => _backend.write(scopedKey, encoded),
    );
    _diagnostics.recordWrite();
  }

  @override
  Future<void> remove(String key) async {
    _requireReady('storage.remove');
    final scopedKey = _scopeKey(key, 'storage.remove');
    await _runBackend('storage.remove', () => _backend.delete(scopedKey));
    _diagnostics.recordRemove();
  }

  /// Removes only keys belonging to [namespace] without calling global deleteAll.
  Future<void> clear() async {
    _requireReady('storage.clear');
    final allKeys = await _runBackend('storage.clear', _backend.readKeys);
    final ownedKeys = allKeys.where(namespace.ownsKey).toList(growable: false);
    for (final ownedKey in ownedKeys) {
      await _runBackend('storage.clear', () => _backend.delete(ownedKey));
    }
    _diagnostics.recordClear(clearedCount: ownedKeys.length);
  }

  /// Returns whether [key] currently exists within [namespace].
  Future<bool> containsKey(String key) async {
    _requireReady('storage.contains_key');
    final scopedKey = _scopeKey(key, 'storage.contains_key');
    final allKeys = await _runBackend(
      'storage.contains_key',
      _backend.readKeys,
    );
    return allKeys.contains(scopedKey);
  }

  /// Returns all unscoped keys currently owned by [namespace].
  Future<Set<String>> keys() async {
    _requireReady('storage.keys');
    final allKeys = await _runBackend('storage.keys', _backend.readKeys);
    return Set<String>.unmodifiable({
      for (final rawKey in allKeys) ?namespace.unscopeKey(rawKey),
    });
  }

  /// Returns an immutable, privacy-safe snapshot with zero secret values.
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

  String get _platformLabel => _isWeb ? 'web' : _targetPlatform.name;

  static VfSecureStorageBackend _resolveBackend(
    VfSecureStorageBackend? backend,
    FlutterSecureStorage? secureStorage,
  ) {
    if (backend != null && secureStorage != null) {
      throw ArgumentError('Provide either backend or secureStorage, not both.');
    }
    if (backend != null) {
      return backend;
    }
    return VfFlutterSecureStorageBackend(client: secureStorage);
  }

  void _requireReady(String operation) {
    if (_closed) {
      _diagnostics.recordFailure(
        operation: operation,
        errorCode: VfStorageErrorCodes.closed,
      );
      throw VfFailure(
        code: VfStorageErrorCodes.closed,
        operation: operation,
        message: 'Native secure storage adapter is closed.',
        context: const {'adapter': adapterName},
      );
    }
    if (!isSupported) {
      _diagnostics.recordFailure(
        operation: operation,
        errorCode: VfStorageErrorCodes.unsupportedPlatform,
        unsupported: true,
      );
      throw VfFailure(
        code: VfStorageErrorCodes.unsupportedPlatform,
        operation: operation,
        message:
            'Native secure storage is unavailable on $_platformLabel. '
            'Browser preferences cannot substitute for native secure storage.',
        context: {'adapter': adapterName, 'platform': _platformLabel},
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
        message: 'Native secure storage backend operation failed.',
        context: const {'adapter': adapterName},
      );
    }
    _requireReady(operation);
    return result;
  }
}
