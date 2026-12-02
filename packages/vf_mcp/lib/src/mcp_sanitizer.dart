import 'package:vf_contracts/vf_contracts.dart';

/// Defense-in-depth redactor and sanitizer for MCP inspection outputs.
final class VfMcpSanitizer {
  /// Creates a sanitizer with bounded collection, nesting, and string limits.
  const VfMcpSanitizer({
    this.maxNestingDepth = 6,
    this.maxEntriesPerCollection = 128,
    this.maxStringLength = 1024,
    this.maxErrorMessageLength = 256,
  });

  /// Placeholder substituted for redacted secrets and transport URIs.
  static const String redactedPlaceholder = '[REDACTED]';

  /// Placeholder substituted for truncated values.
  static const String truncatedPlaceholder = '[TRUNCATED]';

  /// Placeholder substituted for non-JSON values.
  static const String unsupportedPlaceholder = '[UNSUPPORTED]';

  static const Set<String> _sensitiveKeyTokens = {
    'authorization',
    'auth',
    'token',
    'secret',
    'password',
    'passwd',
    'pwd',
    'credential',
    'credentials',
    'cookie',
    'cookies',
    'apikey',
    'bearer',
    'body',
    'header',
    'headers',
    'private',
    'pii',
    'ssn',
    'cvv',
  };

  static const Set<String> _sensitiveNormalizedKeys = {
    'api_key',
    'access_token',
    'refresh_token',
    'id_token',
    'session_token',
    'set_cookie',
    'private_key',
    'private_data',
    'request_body',
    'response_body',
    'payload_body',
    'raw_body',
    'secure_storage',
    'user_content',
    'credit_card',
    'card_number',
    'vm_service_uri',
    'service_uri',
    'debug_uri',
    'endpoint',
  };

  static final RegExp _camelBoundary = RegExp(r'([a-z0-9])([A-Z])');
  static final RegExp _separatorPattern = RegExp(r'[-.\s]+');
  static final RegExp _safeErrorCodePattern = RegExp(r'^[a-z0-9_.-]{1,64}$');
  static final RegExp _ansiEscapePattern = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');
  static final RegExp _controlCharsPattern = RegExp(r'[\x00-\x1F\x7F]');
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

  /// Maximum nested collection depth retained in sanitized output.
  final int maxNestingDepth;

  /// Maximum entries retained per map or list.
  final int maxEntriesPerCollection;

  /// Maximum length retained for ordinary strings.
  final int maxStringLength;

  /// Maximum length retained for error messages.
  final int maxErrorMessageLength;

  /// Returns true when [environment] identifies a production environment.
  bool isProductionEnvironment(String environment) {
    final normalized = environment.trim().toLowerCase();
    return normalized == 'prod' || normalized == 'production';
  }

  /// Sanitizes a [VfDiagnosticIdentity] without mutating valid identifiers.
  VfDiagnosticIdentity sanitizeIdentity(VfDiagnosticIdentity identity) =>
      VfDiagnosticIdentity(
        appId: sanitizeString(identity.appId),
        environment: sanitizeString(identity.environment),
        instanceId: sanitizeString(identity.instanceId),
        sessionId: sanitizeString(identity.sessionId),
      );

  /// Sanitizes a diagnostic map recursively, redacting sensitive keys/values.
  Map<String, Object?> sanitizeMap(Map<String, Object?> input) =>
      _sanitizeMap(input, depth: 0);

  /// Sanitizes a diagnostic event's identity, metadata, and payload map.
  VfDiagnosticEvent sanitizeEvent(VfDiagnosticEvent event) => VfDiagnosticEvent(
    identity: sanitizeIdentity(event.identity),
    sequence: event.sequence,
    time: event.time.toUtc(),
    category: sanitizeString(event.category),
    severity: sanitizeString(event.severity),
    operation: sanitizeString(event.operation),
    scopeId: event.scopeId == null ? null : sanitizeString(event.scopeId!),
    moduleId: event.moduleId == null ? null : sanitizeString(event.moduleId!),
    traceId: event.traceId == null ? null : sanitizeString(event.traceId!),
    data: sanitizeMap(event.data),
  );

  /// Sanitizes a machine-readable error code to a bounded safe token.
  String sanitizeErrorCode(String code) {
    final normalized = code.trim().toLowerCase();
    if (_safeErrorCodePattern.hasMatch(normalized)) {
      return normalized;
    }
    return 'inspection_failed';
  }

  /// Sanitizes an error message by stripping secrets, URLs, and control chars.
  String sanitizeErrorMessage(String message) {
    final cleaned = sanitizeString(message, limit: maxErrorMessageLength);
    if (cleaned.trim().isEmpty) {
      return 'Diagnostic inspection failed.';
    }
    return cleaned;
  }

  /// Sanitizes a string by removing ANSI/control characters and redacting
  /// embedded credentials, tokens, and transport URIs.
  String sanitizeString(String value, {int? limit}) {
    final effectiveLimit = limit ?? maxStringLength;
    if (value.length > effectiveLimit * 4) {
      return _boundString(truncatedPlaceholder, effectiveLimit);
    }
    var sanitized = value
        .replaceAll(_ansiEscapePattern, '')
        .replaceAll(_controlCharsPattern, ' ');
    if (_jwtFullPattern.hasMatch(sanitized.trim())) {
      return redactedPlaceholder;
    }
    sanitized = _sanitizeUrls(sanitized);
    sanitized = sanitized.replaceAll(_jwtEmbeddedPattern, redactedPlaceholder);
    sanitized = sanitized.replaceAllMapped(
      _authSchemePattern,
      (match) => '${match.group(1)} $redactedPlaceholder',
    );
    sanitized = sanitized.replaceAllMapped(
      _inlineSecretPattern,
      (match) => '${match.group(1)}=$redactedPlaceholder',
    );
    return _boundString(sanitized, effectiveLimit);
  }

  Map<String, Object?> _sanitizeMap(
    Map<Object?, Object?> input, {
    required int depth,
  }) {
    final result = <String, Object?>{};
    var count = 0;
    for (final entry in input.entries) {
      if (count++ >= maxEntriesPerCollection) {
        break;
      }
      final rawKey = entry.key;
      if (rawKey is! String || rawKey.length > maxStringLength) {
        continue;
      }
      if (_isSensitiveKey(rawKey)) {
        result[rawKey] = redactedPlaceholder;
      } else {
        result[rawKey] = _sanitizeValue(entry.value, depth: depth + 1);
      }
    }
    return Map<String, Object?>.unmodifiable(result);
  }

  Object? _sanitizeValue(Object? value, {required int depth}) {
    if (value == null || value is bool || value is int) {
      return value;
    }
    if (value is double) {
      return value.isFinite ? value : unsupportedPlaceholder;
    }
    if (value is String) {
      return sanitizeString(value);
    }
    if (value is Map) {
      if (depth > maxNestingDepth) {
        return truncatedPlaceholder;
      }
      return _sanitizeMap(value, depth: depth);
    }
    if (value is List) {
      if (depth > maxNestingDepth) {
        return truncatedPlaceholder;
      }
      final limit = value.length < maxEntriesPerCollection
          ? value.length
          : maxEntriesPerCollection;
      final items = <Object?>[
        for (var i = 0; i < limit; i++)
          _sanitizeValue(value[i], depth: depth + 1),
      ];
      return List<Object?>.unmodifiable(items);
    }
    return unsupportedPlaceholder;
  }

  bool _isSensitiveKey(String key) {
    final normalized = _normalizeKey(key);
    if (_sensitiveNormalizedKeys.contains(normalized)) {
      return true;
    }
    for (final token in normalized.split('_')) {
      if (_sensitiveKeyTokens.contains(token)) {
        return true;
      }
    }
    return false;
  }

  String _sanitizeUrls(String value) {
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

  static String _boundString(String value, int limit) {
    if (value.length <= limit) {
      return value;
    }
    if (limit <= truncatedPlaceholder.length) {
      return value.substring(0, limit);
    }
    final prefixLength = limit - truncatedPlaceholder.length;
    return '${value.substring(0, prefixLength)}$truncatedPlaceholder';
  }

  static String _normalizeKey(String key) => key
      .replaceAllMapped(_camelBoundary, (m) => '${m.group(1)}_${m.group(2)}')
      .replaceAll(_separatorPattern, '_')
      .toLowerCase();
}
