import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'storage_error_codes.dart';

/// Deterministic, bounded serializer for stable VF storage values.
///
/// Supports `null`, `bool`, `int`, finite `double`, `String`, `List`, and
/// `Map<String, Object?>` containing supported values.
final class VfStorageSerializer implements VfStorageCodec {
  VfStorageSerializer({
    this.maxPayloadBytes = defaultMaxPayloadBytes,
    this.maxNestingDepth = defaultMaxNestingDepth,
    this.maxCollectionEntries = defaultMaxCollectionEntries,
  }) {
    if (maxPayloadBytes < 1) {
      throw ArgumentError.value(
        maxPayloadBytes,
        'maxPayloadBytes',
        'Must be positive.',
      );
    }
    if (maxNestingDepth < 1) {
      throw ArgumentError.value(
        maxNestingDepth,
        'maxNestingDepth',
        'Must be positive.',
      );
    }
    if (maxCollectionEntries < 1) {
      throw ArgumentError.value(
        maxCollectionEntries,
        'maxCollectionEntries',
        'Must be positive.',
      );
    }
  }

  static const int envelopeVersion = 1;
  static const int defaultMaxPayloadBytes = 65536;
  static const int defaultMaxNestingDepth = 8;
  static const int defaultMaxCollectionEntries = 256;

  final int maxPayloadBytes;
  final int maxNestingDepth;
  final int maxCollectionEntries;

  /// Encodes [value] into a versioned JSON envelope with size and depth guards.
  @override
  String encode(Object? value) {
    final active = Set<Object>.identity();
    final normalized = _normalizeForEncode(value, depth: 0, active: active);
    final envelope = <String, Object?>{
      'v': envelopeVersion,
      't': _typeTag(value),
      'd': normalized,
    };
    final encoded = jsonEncode(envelope);
    final byteLength = utf8.encode(encoded).length;
    if (byteLength > maxPayloadBytes) {
      throw VfFailure(
        code: VfStorageErrorCodes.valueTooLarge,
        operation: 'storage.serialize',
        message: 'Encoded storage value exceeds configured byte limit.',
        context: {'byteLength': byteLength, 'maxBytes': maxPayloadBytes},
      );
    }
    return encoded;
  }

  /// Decodes a versioned JSON envelope into its typed Dart value.
  @override
  Object? decode(String raw) {
    final byteLength = raw.length > maxPayloadBytes
        ? raw.length
        : utf8.encode(raw).length;
    if (byteLength > maxPayloadBytes) {
      throw VfFailure(
        code: VfStorageErrorCodes.valueTooLarge,
        operation: 'storage.deserialize',
        message: 'Stored payload exceeds configured byte limit.',
        context: {'byteLength': byteLength, 'maxBytes': maxPayloadBytes},
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const VfFailure(
        code: VfStorageErrorCodes.deserializationFailed,
        operation: 'storage.deserialize',
        message: 'Stored payload is not valid JSON.',
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw const VfFailure(
        code: VfStorageErrorCodes.deserializationFailed,
        operation: 'storage.deserialize',
        message: 'Stored payload must be a JSON object envelope.',
      );
    }
    final version = decoded['v'];
    if (version != envelopeVersion) {
      throw VfFailure(
        code: VfStorageErrorCodes.deserializationFailed,
        operation: 'storage.deserialize',
        message: 'Unsupported storage envelope version.',
        context: {'version': version is int ? version : null},
      );
    }
    final typeTag = decoded['t'];
    if (typeTag is! String) {
      throw const VfFailure(
        code: VfStorageErrorCodes.deserializationFailed,
        operation: 'storage.deserialize',
        message: 'Storage envelope is missing a valid type tag.',
      );
    }
    if (!decoded.containsKey('d')) {
      throw const VfFailure(
        code: VfStorageErrorCodes.deserializationFailed,
        operation: 'storage.deserialize',
        message: 'Storage envelope is missing its data field.',
      );
    }
    return _decodeTaggedValue(typeTag, decoded['d']);
  }

  String _typeTag(Object? value) {
    if (value == null) return 'null';
    if (value is bool) return 'bool';
    if (value is int) return 'int';
    if (value is double) return 'double';
    if (value is String) return 'string';
    if (value is List) return 'list';
    if (value is Map) return 'map';
    throw VfFailure(
      code: VfStorageErrorCodes.serializationFailed,
      operation: 'storage.serialize',
      message: 'Unsupported storage value type.',
      context: {'type': value.runtimeType.toString()},
    );
  }

  Object? _normalizeForEncode(
    Object? value, {
    required int depth,
    required Set<Object> active,
  }) {
    if (value == null || value is bool || value is int || value is String) {
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw const VfFailure(
          code: VfStorageErrorCodes.serializationFailed,
          operation: 'storage.serialize',
          message: 'Non-finite double values are not supported.',
        );
      }
      return value;
    }
    if (value is List) {
      _checkCollectionGuards(value, value.length, depth, active);
      active.add(value);
      try {
        return [
          for (final item in value)
            _normalizeForEncode(item, depth: depth + 1, active: active),
        ];
      } finally {
        active.remove(value);
      }
    }
    if (value is Map) {
      _checkCollectionGuards(value, value.length, depth, active);
      active.add(value);
      try {
        final result = <String, Object?>{};
        for (final entry in value.entries) {
          final key = entry.key;
          if (key is! String) {
            throw VfFailure(
              code: VfStorageErrorCodes.serializationFailed,
              operation: 'storage.serialize',
              message: 'Map keys in storage values must be strings.',
              context: {'keyType': key.runtimeType.toString()},
            );
          }
          result[key] = _normalizeForEncode(
            entry.value,
            depth: depth + 1,
            active: active,
          );
        }
        return result;
      } finally {
        active.remove(value);
      }
    }
    throw VfFailure(
      code: VfStorageErrorCodes.serializationFailed,
      operation: 'storage.serialize',
      message: 'Unsupported storage value type.',
      context: {'type': value.runtimeType.toString()},
    );
  }

  void _checkCollectionGuards(
    Object collection,
    int length,
    int depth,
    Set<Object> active,
  ) {
    if (depth >= maxNestingDepth) {
      throw VfFailure(
        code: VfStorageErrorCodes.serializationFailed,
        operation: 'storage.serialize',
        message: 'Storage value exceeds maximum nesting depth.',
        context: {'maxDepth': maxNestingDepth},
      );
    }
    if (length > maxCollectionEntries) {
      throw VfFailure(
        code: VfStorageErrorCodes.serializationFailed,
        operation: 'storage.serialize',
        message: 'Storage collection exceeds maximum entry limit.',
        context: {'maxEntries': maxCollectionEntries},
      );
    }
    if (active.contains(collection)) {
      throw const VfFailure(
        code: VfStorageErrorCodes.serializationFailed,
        operation: 'storage.serialize',
        message: 'Cyclic collections cannot be serialized.',
      );
    }
  }

  Object? _decodeTaggedValue(String tag, Object? data) {
    switch (tag) {
      case 'null':
        if (data != null) {
          throw _typeMismatch(tag, data);
        }
        return null;
      case 'bool':
        if (data is! bool) {
          throw _typeMismatch(tag, data);
        }
        return data;
      case 'int':
        if (data is! int) {
          throw _typeMismatch(tag, data);
        }
        return data;
      case 'double':
        if (data is double && data.isFinite) {
          return data;
        }
        if (data is int) {
          return data.toDouble();
        }
        throw _typeMismatch(tag, data);
      case 'string':
        if (data is! String) {
          throw _typeMismatch(tag, data);
        }
        return data;
      case 'list':
        if (data is! List<Object?>) {
          throw _typeMismatch(tag, data);
        }
        return _validateDecoded(data, depth: 0);
      case 'map':
        if (data is! Map<String, Object?>) {
          throw _typeMismatch(tag, data);
        }
        return _validateDecoded(data, depth: 0);
      default:
        throw const VfFailure(
          code: VfStorageErrorCodes.deserializationFailed,
          operation: 'storage.deserialize',
          message: 'Unknown storage value type tag.',
        );
    }
  }

  Object? _validateDecoded(Object? value, {required int depth}) {
    if (value == null || value is bool || value is int || value is String) {
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw const VfFailure(
          code: VfStorageErrorCodes.deserializationFailed,
          operation: 'storage.deserialize',
          message: 'Decoded double value is not finite.',
        );
      }
      return value;
    }
    if (value is List) {
      if (depth >= maxNestingDepth || value.length > maxCollectionEntries) {
        throw const VfFailure(
          code: VfStorageErrorCodes.deserializationFailed,
          operation: 'storage.deserialize',
          message: 'Decoded list exceeds configured structural limits.',
        );
      }
      return List<Object?>.unmodifiable([
        for (final item in value) _validateDecoded(item, depth: depth + 1),
      ]);
    }
    if (value is Map) {
      if (depth >= maxNestingDepth || value.length > maxCollectionEntries) {
        throw const VfFailure(
          code: VfStorageErrorCodes.deserializationFailed,
          operation: 'storage.deserialize',
          message: 'Decoded map exceeds configured structural limits.',
        );
      }
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String) {
          throw const VfFailure(
            code: VfStorageErrorCodes.deserializationFailed,
            operation: 'storage.deserialize',
            message: 'Decoded map contains a non-string key.',
          );
        }
        result[key] = _validateDecoded(entry.value, depth: depth + 1);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    throw const VfFailure(
      code: VfStorageErrorCodes.deserializationFailed,
      operation: 'storage.deserialize',
      message: 'Decoded payload contains an unsupported value.',
    );
  }

  VfFailure _typeMismatch(String expectedTag, Object? actual) => VfFailure(
    code: VfStorageErrorCodes.deserializationFailed,
    operation: 'storage.deserialize',
    message: 'Stored payload does not match its declared type.',
    context: {
      'expectedType': expectedTag,
      'actualType': actual.runtimeType.toString(),
    },
  );
}
