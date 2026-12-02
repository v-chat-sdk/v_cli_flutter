import 'dart:convert';
import 'dart:math' as math;

enum VfDiagnosticFieldKind {
  identifier,
  enumeration,
  counter,
  boolean,
  object,
  identifiers,
  rows,
}

/// Declare identifiers only for public labels or locally issued opaque IDs.
typedef VfDiagnosticFieldRule = ({
  VfDiagnosticFieldKind kind,
  Set<String> values,
  VfDiagnosticFieldPolicy? fields,
});

/// A bounded field schema declared by an application or provider.
final class VfDiagnosticFieldPolicy {
  VfDiagnosticFieldPolicy(Map<String, VfDiagnosticFieldRule> fields) {
    if (fields.length > 128) {
      throw ArgumentError('Too many diagnostic field declarations.');
    }
    for (final entry in fields.entries) {
      if (!isVfDiagnosticFieldName(entry.key)) {
        throw ArgumentError('Invalid diagnostic field name.');
      }
      final name = normalizeVfDiagnosticFieldName(entry.key);
      final rule = entry.value;
      if (_fields.containsKey(name)) {
        throw ArgumentError('Duplicate diagnostic field name.');
      }
      final builtInKind = _builtInKinds[name];
      if (builtInKind != null && rule.kind != builtInKind) {
        throw ArgumentError('A built-in diagnostic field has a fixed kind.');
      }
      final structured =
          rule.kind == VfDiagnosticFieldKind.object ||
          rule.kind == VfDiagnosticFieldKind.rows;
      if ((rule.fields != null) != structured ||
          (rule.kind == VfDiagnosticFieldKind.enumeration) !=
              rule.values.isNotEmpty ||
          rule.values.length > 64 ||
          !rule.values.every(isVfDiagnosticId)) {
        throw ArgumentError('Invalid diagnostic field rule.');
      }
      _fields[name] = (
        name: entry.key,
        rule: (
          kind: rule.kind,
          values: Set.unmodifiable(rule.values),
          fields: rule.fields,
        ),
      );
    }
  }

  final _fields = <String, ({String name, VfDiagnosticFieldRule rule})>{};

  Set<String> get fieldNames =>
      Set.unmodifiable(_fields.values.map((field) => field.name));

  bool declaresRows(String fieldName) =>
      isVfDiagnosticFieldName(fieldName) &&
      _fields[normalizeVfDiagnosticFieldName(fieldName)]?.rule.kind ==
          VfDiagnosticFieldKind.rows;

  /// Creates a declaration using a closed value grammar.
  static VfDiagnosticFieldRule rule(
    VfDiagnosticFieldKind kind, {
    Set<String> values = const {},
    VfDiagnosticFieldPolicy? fields,
  }) => (kind: kind, values: values, fields: fields);
}

final _identifierPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
final _fieldNamePattern = RegExp(r'^[A-Za-z][A-Za-z0-9_]*$');
final _acronymBoundary = RegExp(r'([A-Z])([A-Z][a-z])');
final _camelBoundary = RegExp(r'([a-z0-9])([A-Z])');
final _fieldSeparators = RegExp(r'[-.\s_]+');
final _credentialPattern = RegExp(
  r'(?:eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+|'
  r'gh[pousr]_[A-Za-z0-9]+|github_pat_[A-Za-z0-9_]+|'
  r'(?:sk|rk)_(?:live|test)_[A-Za-z0-9]+|(?:AKIA|ASIA)[A-Z0-9]{16})',
);

bool isVfDiagnosticId(String value, {int maxLength = 128}) =>
    value.isNotEmpty &&
    value.length <= math.min(maxLength, 128) &&
    _identifierPattern.stringMatch(value) == value &&
    !_credentialPattern.hasMatch(value);

/// Normalizes field spellings for comparison. The wire spelling is declared by
/// the schema. This also makes redaction insensitive to common aliases.
String normalizeVfDiagnosticFieldName(String value) => value
    .replaceAllMapped(_acronymBoundary, (match) => '${match[1]}_${match[2]}')
    .replaceAllMapped(_camelBoundary, (match) => '${match[1]}_${match[2]}')
    .replaceAll(_fieldSeparators, '_')
    .toLowerCase();

const _sensitiveFieldWords = {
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
  'bearer',
  'body',
  'header',
  'headers',
  'private',
  'pii',
  'ssn',
  'cvv',
  'tokens',
  'passwords',
  'secrets',
  'bodies',
};
const _sensitiveFieldNames = {
  'secure_storage',
  'vm_service_uri',
  'service_uri',
  'user_content',
};

final _sensitiveCompactAuthField = RegExp(
  r'^(?:auth|authorization)(?:ids?|headers?|tokens?|credentials?|keys?|codes?)$',
);
final _sensitiveCompactCredentialField = RegExp(
  r'^(?:(?:access|api|bearer|id|refresh|session)tokens?'
  r'|(?:access|api|apiaccess|session|sessionapi)keys?'
  r'|(?:api|apiclient|client|session)secrets?)$',
);
final _sensitivePaymentField = RegExp(
  r'(?:^|_)(?:credit_?card|card_?number)(?:_|$)',
);

/// Recognizes sensitive fields across case, camel case, and separators.
bool isVfSensitiveDiagnosticFieldName(String value) =>
    _isSensitiveField(normalizeVfDiagnosticFieldName(value));

bool _isSensitiveField(String normalized) =>
    _sensitiveFieldNames.contains(normalized) ||
    _sensitivePaymentField.hasMatch(normalized) ||
    // Case boundary normalization can split a mixed-case alias inside a word.
    _sensitiveCompactCredentialField.hasMatch(normalized.replaceAll('_', '')) ||
    normalized
        .split('_')
        .any(
          (word) =>
              _sensitiveFieldWords.contains(word) ||
              _sensitiveCompactAuthField.hasMatch(word) ||
              _sensitiveCompactCredentialField.hasMatch(word),
        );

const _privateFieldWords = {
  'email',
  'phone',
  'url',
  'uri',
  'endpoint',
  'query',
  'stack',
  'address',
  'payload',
  'message',
  'text',
  'cached',
  'content',
  'overlay',
  'emails',
  'phones',
  'endpoints',
};
const _privateFieldNames = {
  'user_id',
  'account_id',
  'customer_id',
  'request_data',
  'response_data',
  'value',
  'target_url',
  'stacktrace',
  'stack_trace',
  'overlay_text',
};

bool isVfDiagnosticFieldName(String value) {
  if (!isVfDiagnosticId(value, maxLength: 64) ||
      _fieldNamePattern.stringMatch(value) != value) {
    return false;
  }
  final normalized = normalizeVfDiagnosticFieldName(value);
  final words = normalized.split('_');
  final privateIdentity =
      words.any({'user', 'account', 'customer', 'person'}.contains) &&
      words.any(
        {'id', 'ids', 'uid', 'uuid', 'identifier', 'identifiers'}.contains,
      );
  return !privateIdentity &&
      !_isSensitiveField(normalized) &&
      !_privateFieldNames.contains(normalized) &&
      !words.any(_privateFieldWords.contains);
}

/// Projects only declared fields onto an immutable, bounded JSON record.
/// The selected keys narrow the policy at the root. Nested data always uses
/// the rule's own schema. No application object is converted to a string.
Map<String, Object?> sanitizeVfDiagnosticFields(
  Map<String, Object?> input, {
  VfDiagnosticFieldPolicy? policy,
  Set<String>? allowedKeys,
  int maxBytes = 4096,
  int maxEntries = 32,
  int maxDepth = 4,
  int maxStringLength = 128,
  Set<String> deniedKeys = const {},
}) {
  return projectVfDiagnosticFields(
    input,
    policy: policy,
    allowedKeys: allowedKeys,
    maxBytes: maxBytes,
    maxEntries: maxEntries,
    maxDepth: maxDepth,
    maxStringLength: maxStringLength,
    deniedKeys: deniedKeys,
  ).data;
}

/// Projects safe fields and reports omissions caused by a configured bound.
/// Invalid or unclassified fields are filtered independently of truncation.
({Map<String, Object?> data, bool truncated}) projectVfDiagnosticFields(
  Map<String, Object?> input, {
  VfDiagnosticFieldPolicy? policy,
  Set<String>? allowedKeys,
  int maxBytes = 4096,
  int maxEntries = 32,
  int maxDepth = 4,
  int maxStringLength = 128,
  Set<String> deniedKeys = const {},
}) {
  final byteLimit = math.min(maxBytes, 4096);
  final entryLimit = math.min(maxEntries, 128);
  if (byteLimit < 2 ||
      entryLimit <= 0 ||
      maxDepth <= 0 ||
      maxStringLength <= 0) {
    return (data: const {}, truncated: input.isNotEmpty);
  }
  final selected = allowedKeys == null ? null : _normalizeKeys(allowedKeys);
  final denied = _normalizeKeys(deniedKeys);
  final depthLimit = math.min(maxDepth, 8);
  var workRemaining = 512;
  var truncated = false;

  Map<String, Object?> project(
    Map<Object?, Object?> source,
    VfDiagnosticFieldPolicy schema,
    int depth,
  ) {
    // Admit the canonical spelling only when the whole bounded object has
    // been checked for conflicting aliases.
    if (source.length > 128 || source.length > workRemaining) {
      truncated = true;
      return const {};
    }
    workRemaining -= source.length;
    final candidates = <String, Object?>{};
    final ambiguous = <String>{};
    for (final MapEntry(:key, :value) in source.entries) {
      if (key is! String || key.length > 64) continue;
      final normalized = normalizeVfDiagnosticFieldName(key);
      if (_isSensitiveField(normalized) ||
          !schema._fields.containsKey(normalized) ||
          denied.contains(normalized) ||
          (depth == 1 && selected?.contains(normalized) == false)) {
        continue;
      }
      if (candidates.containsKey(normalized)) ambiguous.add(normalized);
      candidates[normalized] = value;
    }
    final result = <String, Object?>{};
    var encodedBytes = 2;
    for (final MapEntry(key: name, value: field) in schema._fields.entries) {
      if (!candidates.containsKey(name) || ambiguous.contains(name)) continue;
      if (result.length >= entryLimit) {
        truncated = true;
        break;
      }
      final fieldOverhead =
          _encodedBytes(field.name) + 1 + (result.isEmpty ? 0 : 1);
      final fieldBudget = byteLimit - encodedBytes - fieldOverhead;
      final value = candidates[name];
      final rule = field.rule;
      Object? projected;
      switch (rule.kind) {
        case VfDiagnosticFieldKind.identifier:
          if (value is String) {
            if (isVfDiagnosticId(value, maxLength: maxStringLength)) {
              projected = value;
            } else if (value.length > math.min(maxStringLength, 128)) {
              truncated = true;
            }
          }
        case VfDiagnosticFieldKind.enumeration:
          if (value is String &&
              value.length <= maxStringLength &&
              rule.values.contains(value)) {
            projected = value;
          }
        case VfDiagnosticFieldKind.counter:
          if (value is int && value >= 0 && value <= 9007199254740991) {
            projected = value;
          }
        case VfDiagnosticFieldKind.boolean:
          if (value is bool) projected = value;
        case VfDiagnosticFieldKind.object:
          if (value is Map<Object?, Object?>) {
            if (depth < depthLimit) {
              projected = project(value, rule.fields!, depth + 1);
            } else if (value.isNotEmpty) {
              truncated = true;
            }
          }
        case VfDiagnosticFieldKind.identifiers:
          if (depth < depthLimit && value is List<Object?>) {
            if (value.length > entryLimit) truncated = true;
            projected = List<String>.unmodifiable(
              value
                  .take(entryLimit)
                  .whereType<String>()
                  .where(
                    (item) =>
                        isVfDiagnosticId(item, maxLength: maxStringLength),
                  ),
            );
          } else if (value is List<Object?> && value.isNotEmpty) {
            truncated = true;
          }
        case VfDiagnosticFieldKind.rows:
          if (value is! List<Object?>) break;
          if (depth + 1 >= depthLimit || fieldBudget < 2) {
            if (value.isNotEmpty) truncated = true;
            break;
          }
          final rows = <Map<String, Object?>>[];
          final rowLimit = math.min(value.length, entryLimit);
          var rowBytes = 2;
          var index = 0;
          for (; index < rowLimit && workRemaining > 0; index++) {
            workRemaining--;
            final item = value[index];
            if (item is! Map<Object?, Object?>) continue;
            if (item.length > workRemaining) break;
            final row = project(item, rule.fields!, depth + 2);
            final size = _encodedBytes(row) + (rows.isEmpty ? 0 : 1);
            if (rowBytes + size > fieldBudget) break;
            rows.add(row);
            rowBytes += size;
          }
          if (index < value.length) truncated = true;
          projected = List<Map<String, Object?>>.unmodifiable(rows);
      }
      if (projected == null) continue;
      final valueBytes = _encodedBytes(projected);
      if (valueBytes > fieldBudget) {
        truncated = true;
        continue;
      }
      result[field.name] = projected;
      encodedBytes += fieldOverhead + valueBytes;
    }
    return Map<String, Object?>.unmodifiable(result);
  }

  final data = project(input, policy ?? _defaultFields, 1);
  return (data: data, truncated: truncated);
}

Set<String> _normalizeKeys(Set<String> keys) => keys
    .where((key) => key.length <= 64)
    .map(normalizeVfDiagnosticFieldName)
    .toSet();

int _encodedBytes(Object value) => utf8.encode(jsonEncode(value)).length;

const _counts = {
  'count',
  'index',
  'schemaVersion',
  'cleanupFailures',
  'activeResourceCount',
  'pendingCreations',
  'routeCount',
  'signalCount',
  'computedCount',
  'writeCount',
  'entries',
  'hits',
  'misses',
  'evictions',
  'durationMs',
  'statusCode',
  'attempt',
  'retryCount',
  'requestBytes',
  'responseBytes',
  'activeScopes',
  'registrations',
  'activeInstances',
  'queuedCount',
  'failedCount',
  'completedCount',
  'maximum',
  'ageMs',
};
const _flags = {
  'supported',
  'closed',
  'visible',
  'truncated',
  'qualified',
  'active',
  'ready',
  'enabled',
  'effectiveInspectionEnabled',
  'effectiveMcpEnabled',
};
const _ids = {
  'code',
  'errorCode',
  'scopeId',
  'ownerId',
  'ownerScopeId',
  'instanceId',
  'bindingId',
  'overridesBindingId',
  'registrationScopeId',
  'effectiveScopeId',
  'parentScopeId',
  'providerId',
  'moduleId',
  'controllerId',
  'requestId',
  'operationId',
  'parentOperationId',
  'logName',
  'routeEntryId',
  'testRunId',
  'testCaseId',
  'traceId',
  'adapter',
  'capabilityId',
};
const _states = {
  'open',
  'closing',
  'closed',
  'created',
  'initializing',
  'ready',
  'disposing',
  'disposed',
  'pending',
  'syncing',
  'synced',
  'conflict',
  'uncertainDelivery',
  'resolved',
  'unresolved',
  'failed',
  'active',
  'resumed',
  'inactive',
  'paused',
  'detached',
  'hidden',
  'unavailable',
  'empty',
  'populated',
  'excluded',
  'unsupported',
};
final _scalarFields = <String, VfDiagnosticFieldRule>{
  for (final key in _counts)
    key: VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
  for (final key in _flags)
    key: VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.boolean),
  for (final key in _ids)
    key: VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.identifier),
  for (final key in ['state', 'scopeState', 'lifecycle', 'status'])
    key: VfDiagnosticFieldPolicy.rule(
      VfDiagnosticFieldKind.enumeration,
      values: _states,
    ),
  'environmentRole': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {'development', 'staging', 'production'},
  ),
  'buildMode': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {'debug', 'profile', 'release'},
  ),
  'method': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {'GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS'},
  ),
  for (final key in ['requestType', 'responseType'])
    key: VfDiagnosticFieldPolicy.rule(
      VfDiagnosticFieldKind.enumeration,
      values: {'none', 'json', 'form', 'text', 'binary', 'other'},
    ),
  'outcome': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {'ok', 'committed', 'rejected', 'unknown', 'failed', 'cancelled'},
  ),
  'ownership': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {'scope', 'caller', 'external'},
  ),
  'kind': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {'singleton', 'factory', 'value'},
  ),
  'reason': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.enumeration,
    values: {
      'offline',
      'timeout',
      'cancelled',
      'owner_cancelled',
      'caller_cancelled',
      'closed',
      'scope_closed',
      'scope_disposed',
      'request_cancelled',
      'inspector_timeout',
      'inspector_error',
      'inspector_capacity',
      'auth_revalidation_required',
      'unsupported',
      'excluded',
    },
  ),
};
final _builtInKinds = {
  for (final entry in _scalarFields.entries)
    normalizeVfDiagnosticFieldName(entry.key): entry.value.kind,
  'items': VfDiagnosticFieldKind.rows,
  'routes': VfDiagnosticFieldKind.rows,
  'scope_path': VfDiagnosticFieldKind.identifiers,
  'capabilities': VfDiagnosticFieldKind.identifiers,
  'counts': VfDiagnosticFieldKind.object,
  'path_segments': VfDiagnosticFieldKind.identifiers,
  'parameters': VfDiagnosticFieldKind.rows,
  'request_fields': VfDiagnosticFieldKind.rows,
  'response_fields': VfDiagnosticFieldKind.rows,
};

final _rowFields = VfDiagnosticFieldPolicy(_scalarFields);
final _httpTraceFields = VfDiagnosticFieldPolicy({
  'name': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.identifier),
  'label': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.identifier),
  'count': _scalarFields['count']!,
  'enabled': _scalarFields['enabled']!,
});
final _defaultFields = VfDiagnosticFieldPolicy({
  ..._scalarFields,
  for (final key in ['items', 'routes'])
    key: VfDiagnosticFieldPolicy.rule(
      VfDiagnosticFieldKind.rows,
      fields: _rowFields,
    ),
  for (final key in ['parameters', 'requestFields', 'responseFields'])
    key: VfDiagnosticFieldPolicy.rule(
      VfDiagnosticFieldKind.rows,
      fields: _httpTraceFields,
    ),
  for (final key in ['scopePath', 'capabilities', 'pathSegments'])
    key: VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.identifiers),
  'counts': VfDiagnosticFieldPolicy.rule(
    VfDiagnosticFieldKind.object,
    fields: _rowFields,
  ),
});
