import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

/// Redacts, bounds, and deeply freezes diagnostic payloads before retention
/// and again at export.
final class VfRedactionPolicy {
  VfRedactionPolicy({
    this.maxBytes = defaultMaxBytes,
    this.maxNestingDepth = defaultMaxNestingDepth,
    this.maxEntriesPerCollection = defaultMaxEntriesPerCollection,
    this.maxStringLength = defaultMaxStringLength,
    Set<String> additionalRedactedKeys = const <String>{},
    Set<String>? allowedKeys,
  }) : _additionalRedactedKeys = Set<String>.unmodifiable(
         additionalRedactedKeys.map(normalizeVfDiagnosticFieldName),
       ),
       _allowedKeys = allowedKeys == null
           ? null
           : Set<String>.unmodifiable(allowedKeys) {
    _requirePositive(maxBytes, 'maxBytes');
    _requirePositive(maxNestingDepth, 'maxNestingDepth');
    _requirePositive(maxEntriesPerCollection, 'maxEntriesPerCollection');
    _requirePositive(maxStringLength, 'maxStringLength');
  }

  static const int defaultMaxBytes = 4096;
  static const int defaultMaxNestingDepth = 4;
  static const int defaultMaxEntriesPerCollection = 32;
  static const int defaultMaxStringLength = 256;

  static const String redactedPlaceholder = '[REDACTED]';
  static const String truncatedPlaceholder = '[TRUNCATED]';
  static const String unsupportedPlaceholder = '[UNSUPPORTED]';

  static final RegExp _jwtFullPattern = RegExp(
    r'^eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
  );
  static final RegExp _jwtEmbeddedPattern = RegExp(
    r'eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
  );
  static final RegExp _authSchemePattern = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _inlineSecretPattern = RegExp(
    r'\b(token|access_token|refresh_token|api_key|apikey|password|passwd|secret|authorization|cookie)\s*=\s*[^\s&;]+',
    caseSensitive: false,
  );
  static final RegExp _urlPattern = RegExp(
    r'\b(?:https?|wss?|ftp)://[^\s]+',
    caseSensitive: false,
  );

  final int maxBytes;
  final int maxNestingDepth;
  final int maxEntriesPerCollection;
  final int maxStringLength;
  final Set<String> _additionalRedactedKeys;
  final Set<String>? _allowedKeys;

  /// Projects role-aware diagnostic data onto the portable safe grammar.
  Map<String, Object?> sanitizeFields(
    Map<String, Object?> input, {
    required Set<String> allowedKeys,
    VfDiagnosticFieldPolicy? fieldPolicy,
    int? maxBytesOverride,
  }) {
    return projectFields(
      input,
      allowedKeys: allowedKeys,
      fieldPolicy: fieldPolicy,
      maxBytesOverride: maxBytesOverride,
    ).data;
  }

  /// Projects role-aware fields and reports when a bound omits content.
  ({Map<String, Object?> data, bool truncated}) projectFields(
    Map<String, Object?> input, {
    required Set<String> allowedKeys,
    VfDiagnosticFieldPolicy? fieldPolicy,
    int? maxBytesOverride,
  }) {
    final configuredKeys = _allowedKeys
        ?.where((key) => key.length <= 64)
        .map(normalizeVfDiagnosticFieldName);
    final admittedKeys = allowedKeys
        .where((key) => key.length <= 64)
        .map(normalizeVfDiagnosticFieldName)
        .toSet();
    return projectVfDiagnosticFields(
      input,
      policy: fieldPolicy,
      allowedKeys: configuredKeys == null
          ? admittedKeys
          : admittedKeys.intersection(configuredKeys.toSet()),
      maxBytes: maxBytesOverride != null && maxBytesOverride < maxBytes
          ? maxBytesOverride
          : maxBytes,
      maxEntries: maxEntriesPerCollection,
      maxDepth: maxNestingDepth,
      maxStringLength: maxStringLength,
      deniedKeys: _additionalRedactedKeys,
    );
  }

  /// Returns a redacted, allowlist-projected, bounded, deeply unmodifiable map.
  Map<String, Object?> sanitize(
    Map<String, Object?> input, {
    Set<String>? allowedKeys,
    int? maxBytesOverride,
  }) {
    final effectiveAllowedKeys = _mergeAllowedKeys(allowedKeys);
    final effectiveMaxBytes =
        maxBytesOverride != null && maxBytesOverride < maxBytes
        ? maxBytesOverride
        : maxBytes;
    if (effectiveMaxBytes <= 0) {
      return const <String, Object?>{};
    }
    var remainingEntries = effectiveMaxBytes;
    final sanitized = _sanitizeMap(
      input,
      depth: 0,
      allowedTopLevelKeys: effectiveAllowedKeys,
      reserve: () => remainingEntries-- > 0,
    );
    return _enforceByteLimit(sanitized, effectiveMaxBytes);
  }

  Set<String>? _mergeAllowedKeys(Set<String>? override) {
    if (_allowedKeys == null) {
      return override;
    }
    if (override == null) {
      return _allowedKeys;
    }
    return _allowedKeys.intersection(override);
  }

  Map<String, Object?> _sanitizeMap(
    Map<Object?, Object?> input, {
    required int depth,
    required bool Function() reserve,
    Set<String>? allowedTopLevelKeys,
  }) {
    final result = <String, Object?>{};
    var count = 0;

    final entries = allowedTopLevelKeys == null
        ? input.entries
        : allowedTopLevelKeys
              .where(input.containsKey)
              .map((key) => MapEntry(key, input[key]));
    for (final entry in entries) {
      if (count++ >= maxEntriesPerCollection || !reserve()) {
        break;
      }
      final rawKey = entry.key;
      if (rawKey is! String || rawKey.length > maxStringLength) {
        continue;
      }

      if (_isSensitiveKey(rawKey)) {
        result[rawKey] = redactedPlaceholder;
      } else {
        result[rawKey] = _sanitizeValue(
          entry.value,
          depth: depth + 1,
          reserve: reserve,
        );
      }
    }

    return Map<String, Object?>.unmodifiable(result);
  }

  Object? _sanitizeValue(
    Object? value, {
    required int depth,
    required bool Function() reserve,
  }) {
    if (value == null || value is bool || value is int) {
      return value;
    }
    if (value is double) {
      return value.isFinite ? value : unsupportedPlaceholder;
    }
    if (value is String) {
      return _sanitizeString(value);
    }
    if (value is Map) {
      if (depth > maxNestingDepth) {
        return truncatedPlaceholder;
      }
      return _sanitizeMap(value, depth: depth, reserve: reserve);
    }
    if (value is List) {
      if (depth > maxNestingDepth) {
        return truncatedPlaceholder;
      }
      final items = <Object?>[];
      final limit = value.length < maxEntriesPerCollection
          ? value.length
          : maxEntriesPerCollection;
      for (var i = 0; i < limit && reserve(); i++) {
        items.add(_sanitizeValue(value[i], depth: depth + 1, reserve: reserve));
      }
      return List<Object?>.unmodifiable(items);
    }
    return unsupportedPlaceholder;
  }

  bool _isSensitiveKey(String key) =>
      _additionalRedactedKeys.contains(normalizeVfDiagnosticFieldName(key)) ||
      isVfSensitiveDiagnosticFieldName(key);

  String _sanitizeString(String value) {
    if (value.length > maxStringLength * 4) {
      return _boundedString(truncatedPlaceholder);
    }
    var sanitized = value;
    if (_jwtFullPattern.hasMatch(sanitized.trim())) {
      return redactedPlaceholder;
    }

    sanitized = _sanitizeUrl(sanitized);
    sanitized = sanitized.replaceAll(_jwtEmbeddedPattern, redactedPlaceholder);
    sanitized = sanitized.replaceAllMapped(
      _authSchemePattern,
      (match) => '${match.group(1)} $redactedPlaceholder',
    );
    sanitized = sanitized.replaceAllMapped(
      _inlineSecretPattern,
      (match) => '${match.group(1)}=$redactedPlaceholder',
    );

    return _boundedString(sanitized);
  }

  String _boundedString(String sanitized) {
    if (sanitized.length > maxStringLength) {
      if (maxStringLength <= truncatedPlaceholder.length) {
        return sanitized.substring(0, maxStringLength);
      }
      final prefixLength = maxStringLength - truncatedPlaceholder.length;
      return '${sanitized.substring(0, prefixLength)}$truncatedPlaceholder';
    }
    return sanitized;
  }

  String _sanitizeUrl(String value) {
    if (!value.contains('://')) {
      return value;
    }
    return value.replaceAllMapped(_urlPattern, (match) {
      final raw = match.group(0)!;
      final uri = Uri.tryParse(raw);
      if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) {
        return redactedPlaceholder;
      }
      final scheme = uri.scheme.toLowerCase();
      if (scheme == 'ws' || scheme == 'wss' || _isLoopbackHost(uri.host)) {
        return redactedPlaceholder;
      }
      return Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
      ).toString();
    });
  }

  static bool _isLoopbackHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == 'localhost' ||
        normalized.endsWith('.localhost') ||
        normalized == '127.0.0.1' ||
        normalized == '::1' ||
        normalized == '0.0.0.0' ||
        normalized.startsWith('127.');
  }

  Map<String, Object?> _enforceByteLimit(
    Map<String, Object?> map,
    int byteLimit,
  ) {
    if (utf8.encode(jsonEncode(map)).length <= byteLimit) {
      return map;
    }

    final trimmed = <String, Object?>{};
    for (final entry in map.entries) {
      final candidate = <String, Object?>{
        ...trimmed,
        entry.key: entry.value,
        '_truncated': true,
      };
      if (utf8.encode(jsonEncode(candidate)).length <= byteLimit) {
        trimmed[entry.key] = entry.value;
      } else {
        break;
      }
    }

    final withMarker = <String, Object?>{...trimmed, '_truncated': true};
    if (utf8.encode(jsonEncode(withMarker)).length <= byteLimit) {
      return Map<String, Object?>.unmodifiable(withMarker);
    }
    if (trimmed.isNotEmpty &&
        utf8.encode(jsonEncode(trimmed)).length <= byteLimit) {
      return Map<String, Object?>.unmodifiable(trimmed);
    }
    return const <String, Object?>{};
  }

  static void _requirePositive(int value, String name) {
    if (value <= 0) {
      throw RangeError.value(value, name, 'Must be positive.');
    }
  }
}
