import 'dart:convert';

import 'package:vf_flutter/vf_flutter.dart';

import 'storage_error_codes.dart';

/// Deterministic, collision-resistant storage namespace isolated by app,
/// environment, custom namespace, and optional session.
final class VfStorageNamespace {
  VfStorageNamespace({
    required String appId,
    required String environment,
    String namespace = defaultNamespace,
    String? sessionId,
  }) : appId = _validateSegment(appId, 'appId'),
       environment = _validateSegment(environment, 'environment'),
       namespace = _validateSegment(namespace, 'namespace'),
       sessionId = sessionId == null
           ? null
           : _validateSegment(sessionId, 'sessionId') {
    final base =
        '$_prefixVersion.a.${_encodeSegment(this.appId)}'
        '.e.${_encodeSegment(this.environment)}'
        '.n.${_encodeSegment(this.namespace)}';
    prefix = this.sessionId == null
        ? '$base:'
        : '$base.s.${_encodeSegment(this.sessionId!)}:';
  }

  /// Creates a storage namespace from a validated VF runtime configuration.
  factory VfStorageNamespace.fromConfig(
    VfValidatedConfig config, {
    String? namespace,
    String? sessionId,
  }) => VfStorageNamespace(
    appId: config.appConfig.appId,
    environment: config.activeEnvironment.name,
    namespace: namespace ?? config.effectiveNamespace,
    sessionId: sessionId,
  );

  static const String defaultNamespace = 'default';
  static const int maxSegmentLength = 128;
  static const int maxKeyLength = 256;
  static const String _prefixVersion = 'vf1';

  final String appId;
  final String environment;
  final String namespace;
  final String? sessionId;

  /// Canonical key prefix isolating this app, environment, namespace, and session.
  late final String prefix;

  /// Derives a child namespace isolated to [sessionId].
  VfStorageNamespace forSession(String sessionId) => VfStorageNamespace(
    appId: appId,
    environment: environment,
    namespace: namespace,
    sessionId: sessionId,
  );

  /// Validates [key] and returns its namespace-scoped backend key.
  String scopeKey(String key) {
    _validateKey(key);
    return '$prefix$key';
  }

  /// Returns whether [rawKey] belongs to this exact namespace.
  bool ownsKey(String rawKey) =>
      rawKey.startsWith(prefix) && rawKey.length > prefix.length;

  /// Strips [prefix] from [rawKey] when owned by this namespace.
  String? unscopeKey(String rawKey) =>
      ownsKey(rawKey) ? rawKey.substring(prefix.length) : null;

  /// Returns safe diagnostic metadata without exposing raw session identifiers.
  Map<String, Object?> toSafeMetadata() => Map<String, Object?>.unmodifiable({
    'appId': appId,
    'environment': environment,
    'namespace': namespace,
    'hasSession': sessionId != null,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VfStorageNamespace &&
          appId == other.appId &&
          environment == other.environment &&
          namespace == other.namespace &&
          sessionId == other.sessionId;

  @override
  int get hashCode => Object.hash(appId, environment, namespace, sessionId);

  @override
  String toString() =>
      'VfStorageNamespace(appId: $appId, environment: $environment, '
      'namespace: $namespace, hasSession: ${sessionId != null})';

  static String _validateSegment(String value, String field) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw VfFailure(
        code: VfStorageErrorCodes.invalidNamespace,
        operation: 'storage.namespace',
        message: 'Storage namespace $field must be nonblank.',
        context: {'field': field},
      );
    }
    if (trimmed.length > maxSegmentLength) {
      throw VfFailure(
        code: VfStorageErrorCodes.invalidNamespace,
        operation: 'storage.namespace',
        message: 'Storage namespace $field exceeds maximum length.',
        context: {'field': field, 'maxLength': maxSegmentLength},
      );
    }
    if (_containsControlChars(trimmed)) {
      throw VfFailure(
        code: VfStorageErrorCodes.invalidNamespace,
        operation: 'storage.namespace',
        message: 'Storage namespace $field contains control characters.',
        context: {'field': field},
      );
    }
    return trimmed;
  }

  static void _validateKey(String key) {
    if (key.isEmpty || key.trim().isEmpty) {
      throw const VfFailure(
        code: VfStorageErrorCodes.invalidKey,
        operation: 'storage.key',
        message: 'Storage key must be nonblank.',
      );
    }
    if (key.length > maxKeyLength) {
      throw const VfFailure(
        code: VfStorageErrorCodes.invalidKey,
        operation: 'storage.key',
        message: 'Storage key exceeds maximum length.',
        context: {'maxLength': maxKeyLength},
      );
    }
    if (_containsControlChars(key)) {
      throw const VfFailure(
        code: VfStorageErrorCodes.invalidKey,
        operation: 'storage.key',
        message: 'Storage key contains control characters.',
      );
    }
  }

  static bool _containsControlChars(String value) {
    for (final unit in value.codeUnits) {
      if (unit < 0x20 || unit == 0x7F) {
        return true;
      }
    }
    return false;
  }

  static String _encodeSegment(String value) {
    final bytes = utf8.encode(value);
    final buffer = StringBuffer();
    for (final byte in bytes) {
      final isUnreserved =
          (byte >= 0x30 && byte <= 0x39) ||
          (byte >= 0x41 && byte <= 0x5A) ||
          (byte >= 0x61 && byte <= 0x7A) ||
          byte == 0x2D ||
          byte == 0x5F;
      if (isUnreserved) {
        buffer.writeCharCode(byte);
      } else {
        buffer
          ..write('%')
          ..write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return buffer.toString();
  }
}
