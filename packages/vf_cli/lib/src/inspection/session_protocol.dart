import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:yaml/yaml.dart';

import '../flutter/flutter_launch_plan.dart';
import '../flutter/flutter_machine_output.dart';
import '../project/environment_manifest.dart';
import 'inspection_exception.dart';

const String vfSessionExtension = 'ext.vf.session';
const String vfSnapshotExtension = 'ext.vf.snapshot';
const String vfEventsExtension = 'ext.vf.events';
const int vfDefaultEventsAfter = 0;
const int vfDefaultEventsLimit = 50;
const int vfMaxEventsLimit = 100;
const int vfMaxIsolateScanCount = 32;
const int vfMaxYamlBytes = 64 * 1024;

final _authPathToken = RegExp(r'^[A-Za-z0-9_-]{8,}={0,2}$');
final _safeErrorCode = RegExp(r'^[a-z0-9_.-]{1,64}$');
final _decimalDigits = RegExp(r'^[0-9]+$');
final _logicalAppIdPattern = RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$');

/// Parses optional decimal string `after` and `limit` bounds for `ext.vf.events`.
({int after, int limit}) parseBoundedEventsQuery({
  String? after,
  String? limit,
}) {
  final parsedAfter = after == null
      ? vfDefaultEventsAfter
      : _parseBoundedNonNegativeDecimal(after, 'after');
  final parsedLimit = limit == null
      ? vfDefaultEventsLimit
      : _parseBoundedNonNegativeDecimal(limit, 'limit');
  if (parsedLimit < 1 || parsedLimit > vfMaxEventsLimit) {
    throw const InspectionException(
      InspectionErrorCode.invalidArguments,
      'limit must be an integer between 1 and 100.',
    );
  }
  return (after: parsedAfter, limit: parsedLimit);
}

int _parseBoundedNonNegativeDecimal(String raw, String field) {
  if (!_decimalDigits.hasMatch(raw)) {
    throw InspectionException(
      InspectionErrorCode.invalidArguments,
      '$field must be a non-negative base-10 integer.',
    );
  }
  final value = int.tryParse(raw, radix: 10);
  if (value == null || value < 0) {
    throw InspectionException(
      InspectionErrorCode.invalidArguments,
      '$field is out of range.',
    );
  }
  return value;
}

/// Caller role passed to VF runtime inspection extensions.
enum SessionClientRole {
  cli,
  devtools,
  mcp,
  automaticCapture;

  String get wireName => name;
  VfDiagnosticClient get diagnosticClient =>
      VfDiagnosticClient.values.byName(name);
}

/// Verified v2 claims. Authorization still requires trusted local policy.
final class VfSessionHandshake {
  const VfSessionHandshake._(this.claims);

  factory VfSessionHandshake.fromJson(Map<String, Object?> json) {
    try {
      return VfSessionHandshake._(VfDiagnosticHandshake.fromJson(json));
    } on FormatException {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime returned an invalid or unsupported session handshake.',
      );
    }
  }

  final VfDiagnosticHandshake claims;
  String get projectId => claims.projectId;
  VfDiagnosticIdentity get identity => claims.identity;
  bool get mcpAllowed =>
      claims.mcpEnabled && identity.role != VfDiagnosticRole.production;
}

/// Verified response from `ext.vf.events`.
final class VfEventsResponse {
  VfEventsResponse({
    required this.identity,
    required this.status,
    required this.nextSequence,
    required List<VfDiagnosticEvent> events,
  }) : events = List.unmodifiable(events);

  factory VfEventsResponse.fromJson(
    Map<String, Object?> json, {
    required VfDiagnosticIdentity expectedIdentity,
    required int maxEvents,
    String? privateToken,
  }) {
    _requireVersion(json);
    final identityRaw = json['identity'];
    final statusRaw = json['status'];
    final nextSequenceRaw = json['nextSequence'];
    final eventsRaw = json['events'];
    if (identityRaw is! Map ||
        !identityRaw.keys.every((key) => key is String) ||
        statusRaw is! String ||
        (nextSequenceRaw != null &&
            (nextSequenceRaw is! int || nextSequenceRaw < 0)) ||
        eventsRaw is! List<Object?>) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime returned an invalid events payload.',
      );
    }
    if (eventsRaw.length > maxEvents) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime returned more diagnostic events than the requested limit.',
      );
    }
    final VfDiagnosticIdentity identity;
    final VfCursorStatus status;
    try {
      identity = VfDiagnosticIdentity.fromJson(
        Map<String, Object?>.from(identityRaw),
      );
      status = VfCursorStatus.values.byName(statusRaw);
    } on Object {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime returned an invalid events identity or cursor status.',
      );
    }
    if (!identitiesMatch(identity, expectedIdentity)) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'Runtime events identity did not match the selected session.',
      );
    }
    final parsedEvents = <VfDiagnosticEvent>[];
    for (final raw in eventsRaw) {
      if (raw is! Map || !raw.keys.every((key) => key is String)) {
        throw const InspectionException(
          InspectionErrorCode.protocolError,
          'Runtime returned a malformed diagnostic event entry.',
        );
      }
      final VfDiagnosticEvent event;
      try {
        event = VfDiagnosticEvent.fromJson(Map<String, Object?>.from(raw));
      } on FormatException {
        throw const InspectionException(
          InspectionErrorCode.protocolError,
          'Runtime returned an unreadable diagnostic event.',
        );
      }
      if (!identitiesMatch(event.identity, expectedIdentity)) {
        throw const InspectionException(
          InspectionErrorCode.staleSession,
          'Diagnostic event identity did not match the selected session.',
        );
      }
      parsedEvents.add(
        projectInspectionEvent(event, privateToken: privateToken),
      );
    }
    return VfEventsResponse(
      identity: identity,
      status: status,
      nextSequence: nextSequenceRaw as int?,
      events: parsedEvents,
    );
  }

  final VfDiagnosticIdentity identity;
  final VfCursorStatus status;
  final int? nextSequence;
  final List<VfDiagnosticEvent> events;

  VfDiagnosticPage toPage() =>
      (events: events, status: status, nextSequence: nextSequence);
}

bool identitiesMatch(VfDiagnosticIdentity left, VfDiagnosticIdentity right) =>
    left == right;

bool isProductionEnvironment(String environment) {
  final normalized = environment.trim().toLowerCase();
  return normalized == 'prod' || normalized == 'production';
}

bool isValidLogicalAppId(String appId) => _logicalAppIdPattern.hasMatch(appId);

/// Validates an authenticated loopback VM Service or DWDS WebSocket URI.
Uri validateAuthenticatedLoopbackEndpoint(Uri? uri) {
  if (uri == null ||
      uri.scheme != 'ws' ||
      !isLoopbackHost(uri.host) ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const InspectionException(
      InspectionErrorCode.invalidEndpoint,
      'Inspection requires an authenticated loopback ws:// debug endpoint.',
    );
  }
  final segments = uri.pathSegments;
  if (segments.isEmpty || !_authPathToken.hasMatch(segments.first)) {
    throw const InspectionException(
      InspectionErrorCode.invalidEndpoint,
      'Inspection requires a debug endpoint with a valid authentication token.',
    );
  }
  final isDirectDwds = segments.length == 1;
  final isVmService = segments.length == 2 && segments.last == 'ws';
  if (!isDirectDwds && !isVmService) {
    throw const InspectionException(
      InspectionErrorCode.invalidEndpoint,
      'Inspection endpoint path must be /<token> or /<token>/ws.',
    );
  }
  return uri;
}

/// Extracts a safe remote error code from `{version: 1, error: <code>}`.
String? extractProtocolErrorCode(Map<String, Object?>? data) {
  if (data == null) return null;
  final error = data['error'];
  if (error is String && _safeErrorCode.hasMatch(error)) {
    return error;
  }
  return null;
}

/// Maps a safe remote error code to a host [InspectionException].
InspectionException mapRemoteErrorCode(String remoteCode) {
  final normalized = remoteCode.toLowerCase();
  if (normalized == 'unauthorized' ||
      normalized == 'authorization_denied' ||
      normalized == 'production_denied' ||
      normalized == 'client_disabled') {
    return InspectionException(
      InspectionErrorCode.authorizationDenied,
      'The runtime denied inspection for this client.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'capture_unavailable') {
    return InspectionException(
      InspectionErrorCode.captureUnavailable,
      'Diagnostic capture is unavailable.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'mcp_denied' ||
      normalized == 'mcp_disabled' ||
      normalized == 'production_mcp_denied') {
    return InspectionException(
      InspectionErrorCode.mcpDenied,
      'The runtime denied MCP inspection for this session.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'stale_session' ||
      normalized == 'identity_mismatch' ||
      normalized == 'session_mismatch') {
    return InspectionException(
      InspectionErrorCode.staleSession,
      'The runtime rejected the session identity as stale or mismatched.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'session_not_found' || normalized == 'not_found') {
    return InspectionException(
      InspectionErrorCode.sessionNotFound,
      'The runtime did not match an active VF diagnostic session.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'invalid_arguments' || normalized == 'invalid_params') {
    return InspectionException(
      InspectionErrorCode.invalidArguments,
      'The runtime rejected the inspection query arguments.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'ambiguous_session') {
    return const InspectionException(
      InspectionErrorCode.ambiguousSession,
      'More than one active runtime matched the requested app and environment.',
    );
  }
  return const InspectionException(
    InspectionErrorCode.protocolError,
    'The runtime returned an unrecognized inspection error.',
  );
}

/// Strips transport URLs, terminal control sequences, and known secret tokens.
String sanitizeInspectionText(
  String text, {
  Iterable<String> secrets = const [],
}) {
  var result = redactFlutterOutput(text);
  for (final secret in secrets) {
    if (secret.isEmpty) continue;
    result = result
        .replaceAll(secret, '[redacted]')
        .replaceAll(Uri.encodeComponent(secret), '[redacted]');
  }
  return result;
}

/// Loads the logical app ID (`<app.org>.<app.name>`) from `vf.yaml`.
Future<String> loadProjectAppId(String projectRoot) async {
  final canonicalRoot = await Directory(projectRoot).resolveSymbolicLinks();
  final separator = Platform.pathSeparator;
  final rootPrefix = canonicalRoot.endsWith(separator)
      ? canonicalRoot
      : '$canonicalRoot$separator';
  final filePath = '${rootPrefix}vf.yaml';
  final entityType = await FileSystemEntity.type(filePath, followLinks: false);
  if (entityType == FileSystemEntityType.link) {
    throw const InspectionException(
      InspectionErrorCode.symlinkRejected,
      'vf.yaml must not be a symbolic link.',
    );
  }
  if (entityType != FileSystemEntityType.file) {
    throw const InspectionException(
      InspectionErrorCode.malformedDescriptor,
      'Could not find vf.yaml in the project root.',
    );
  }
  final handle = await File(filePath).open();
  final String content;
  try {
    final bytes = await handle.read(vfMaxYamlBytes + 1);
    if (bytes.length > vfMaxYamlBytes) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'vf.yaml exceeds the 64 KiB manifest limit.',
      );
    }
    content = utf8.decode(bytes);
  } on FormatException {
    throw const InspectionException(
      InspectionErrorCode.malformedDescriptor,
      'vf.yaml must be valid UTF-8.',
    );
  } finally {
    await handle.close();
  }
  final Object? document;
  try {
    document = loadYaml(content);
  } on YamlException {
    throw const InspectionException(
      InspectionErrorCode.malformedDescriptor,
      'vf.yaml contains invalid YAML.',
    );
  }
  if (document is! YamlMap || document['schema_version'] != 1) {
    throw const InspectionException(
      InspectionErrorCode.malformedDescriptor,
      'vf.yaml must declare schema_version: 1.',
    );
  }
  final app = document['app'];
  if (app is! YamlMap) {
    throw const InspectionException(
      InspectionErrorCode.malformedDescriptor,
      'vf.yaml must declare an app section with org and name.',
    );
  }
  final org = app['org'];
  final name = app['name'];
  if (org is! String ||
      name is! String ||
      EnvironmentManifest.validateOrganization(org).isNotEmpty ||
      EnvironmentManifest.validateProjectName(name).isNotEmpty) {
    throw const InspectionException(
      InspectionErrorCode.malformedDescriptor,
      'vf.yaml must declare valid app.org and app.name values.',
    );
  }
  return '$org.$name';
}

void _requireVersion(Map<String, Object?> json) {
  if (json['version'] is! int ||
      json['version'] != vfDiagnosticProtocolVersion) {
    throw const InspectionException(
      InspectionErrorCode.protocolError,
      'Unsupported VF inspection protocol version.',
    );
  }
}

/// Decodes the bounded v2 page while binding even empty pages and cursors.
VfDiagnosticEventPage parseRoleEventPage(
  Map<String, Object?> json, {
  required VfDiagnosticIdentity identity,
  required VfDiagnosticEventFilter filter,
  required int after,
  required int limit,
  String? privateToken,
}) {
  try {
    if (json['version'] != vfDiagnosticHandshakeVersion) {
      throw const FormatException();
    }
    final actual = VfDiagnosticIdentity.fromJson(_pageMap(json, 'identity'));
    if (actual != identity) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'Event page identity did not match the selected session.',
      );
    }
    _rejectPrivateIdentity(actual, privateToken);
    if (filter.toJson().values.any(
      (value) => _hasPrivateToken(value, privateToken),
    )) {
      throw const FormatException();
    }
    final time = _pageTime(json);
    final status = VfDiagnosticPageStatus.values.byName(
      _pageString(json, 'status'),
    );
    final rawEvents = json['events'];
    final oversized = json['oversized'];
    final dropped = json['droppedCount'];
    if (rawEvents is! List ||
        rawEvents.length > limit ||
        oversized is! bool ||
        dropped is! int ||
        dropped < 0) {
      throw const FormatException();
    }
    final events = <VfDiagnosticEvent>[];
    var previous = after;
    for (final raw in rawEvents) {
      if (raw is! Map || !raw.keys.every((key) => key is String)) {
        throw const FormatException();
      }
      final event = VfDiagnosticEvent.fromJson(Map<String, Object?>.from(raw));
      if (event.identity != identity) {
        throw const InspectionException(
          InspectionErrorCode.staleSession,
          'Event identity did not match the selected session.',
        );
      }
      if (event.sequence <= previous || !filter.matches(event)) {
        throw const FormatException();
      }
      previous = event.sequence;
      events.add(projectInspectionEvent(event, privateToken: privateToken));
    }
    VfDiagnosticCursor? next;
    if (json.containsKey('nextCursor')) {
      next = vfDiagnosticEventCursorFromJson(_pageMap(json, 'nextCursor'));
      if (next.identity != identity ||
          next.filter != filter ||
          next.after < previous ||
          next.after < after) {
        throw const FormatException();
      }
    }
    if (oversized &&
        (events.isNotEmpty ||
            next == null ||
            next.after != after ||
            (status != VfDiagnosticPageStatus.current &&
                status != VfDiagnosticPageStatus.retentionGap))) {
      throw const FormatException();
    }
    VfDiagnosticGap? gap;
    if (json.containsKey('gap')) {
      final raw = _pageMap(json, 'gap');
      final first = raw['first'];
      final last = raw['last'];
      if (first is! int || last is! int || first < 0 || last < first) {
        throw const FormatException();
      }
      gap = (first: first, last: last);
    }
    if ((status == VfDiagnosticPageStatus.retentionGap) != (gap != null)) {
      throw const FormatException();
    }
    if (gap != null &&
        (gap.first != after + 1 ||
            next == null ||
            (gap.last > next.after &&
                !(oversized && events.isEmpty && next.after == after)) ||
            events.any((event) => event.sequence <= gap!.last))) {
      throw const FormatException();
    }
    final page = (
      identity: actual,
      time: time,
      events: List<VfDiagnosticEvent>.unmodifiable(events),
      status: status,
      gap: gap,
      nextCursor: next,
      oversized: oversized,
      droppedCount: dropped,
    );
    rejectInspectionPrivateToken(
      vfDiagnosticEventPageToJson(page),
      privateToken,
    );
    return page;
  } on InspectionException {
    rethrow;
  } on Object {
    throw const InspectionException(
      InspectionErrorCode.protocolError,
      'Runtime returned an invalid diagnostic event page.',
    );
  }
}

/// Decodes a bounded v2 snapshot page and its exact continuation.
VfDiagnosticSnapshotPage parseRoleSnapshotPage(
  Map<String, Object?> json, {
  required VfDiagnosticIdentity identity,
  required VfDiagnosticSnapshotFilter filter,
  required VfDiagnosticSnapshotCursor? cursor,
  required int limit,
  String? privateToken,
}) {
  try {
    if (json['version'] != vfDiagnosticHandshakeVersion) {
      throw const FormatException();
    }
    final actual = VfDiagnosticIdentity.fromJson(_pageMap(json, 'identity'));
    if (actual != identity) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'Snapshot page identity did not match the selected session.',
      );
    }
    _rejectPrivateIdentity(actual, privateToken);
    if (_hasPrivateToken(filter.namespace, privateToken) ||
        _hasPrivateToken(filter.ownerId, privateToken)) {
      throw const FormatException();
    }
    final time = _pageTime(json);
    final sequence = _pageSequence(json);
    final revision = json['revision'];
    final status = VfDiagnosticPageStatus.values.byName(
      _pageString(json, 'status'),
    );
    final oversized = json['oversized'];
    final rawSections = json['sections'];
    if (revision is! int ||
        revision < 0 ||
        oversized is! bool ||
        rawSections is! List ||
        rawSections.length > limit) {
      throw const FormatException();
    }
    final sections = <VfDiagnosticSnapshotSection>[];
    for (final raw in rawSections) {
      if (raw is! Map || !raw.keys.every((key) => key is String)) {
        throw const FormatException();
      }
      final row = Map<String, Object?>.from(raw);
      final namespace = _pageString(row, 'namespace');
      final owner = row['ownerId'];
      final reason = row['reason'];
      final truncated = row['truncated'] ?? false;
      vfDiagnosticSnapshotFilterFromJson({
        'namespace': namespace,
        'ownerId': ?owner,
      });
      if (_hasPrivateToken(namespace, privateToken) ||
          _hasPrivateToken(owner, privateToken)) {
        throw const FormatException();
      }
      if ((owner != null && owner is! String) ||
          (reason != null && reason is! String) ||
          truncated is! bool ||
          (filter.namespace != null && filter.namespace != namespace) ||
          (filter.ownerId != null && filter.ownerId != owner)) {
        throw const FormatException();
      }
      final projected = projectVfDiagnosticFields(_pageMap(row, 'data'));
      sections.add((
        namespace: namespace,
        ownerId: owner as String?,
        status: VfDiagnosticSectionStatus.values.byName(
          _pageString(row, 'status'),
        ),
        reason:
            reason is String &&
                _safeSnapshotReasons.contains(reason) &&
                !_hasPrivateToken(reason, privateToken)
            ? reason
            : null,
        data: _stripPrivateFields(projected.data, privateToken),
        truncated: truncated || projected.truncated,
      ));
    }
    VfDiagnosticSnapshotCursor? next;
    if (json.containsKey('nextCursor')) {
      next = vfDiagnosticSnapshotCursorFromJson(_pageMap(json, 'nextCursor'));
      if (next.identity != identity ||
          next.filter != filter ||
          next.revision != revision ||
          next.after != (cursor?.after ?? 0) + sections.length ||
          (sections.isEmpty && !oversized)) {
        throw const FormatException();
      }
    }
    final emptyTerminal =
        status == VfDiagnosticPageStatus.staleCursor ||
        status == VfDiagnosticPageStatus.interrupted;
    if (emptyTerminal && (sections.isNotEmpty || next != null || oversized)) {
      throw const FormatException();
    }
    if (cursor != null && revision != cursor.revision && !emptyTerminal) {
      throw const FormatException();
    }
    if (oversized) {
      final initialBusy =
          status == VfDiagnosticPageStatus.busy &&
          cursor == null &&
          next == null;
      final currentAtStart =
          status == VfDiagnosticPageStatus.current &&
          next != null &&
          next.after == (cursor?.after ?? 0);
      if (sections.isNotEmpty || !(initialBusy || currentAtStart)) {
        throw const FormatException();
      }
    }
    final page = (
      identity: actual,
      time: time,
      sequence: sequence,
      revision: revision,
      sections: List<VfDiagnosticSnapshotSection>.unmodifiable(sections),
      status: status,
      nextCursor: next,
      oversized: oversized,
    );
    rejectInspectionPrivateToken(
      vfDiagnosticSnapshotPageToJson(page),
      privateToken,
    );
    return page;
  } on InspectionException {
    rethrow;
  } on Object {
    throw const InspectionException(
      InspectionErrorCode.protocolError,
      'Runtime returned an invalid diagnostic snapshot page.',
    );
  }
}

Map<String, Object?> _pageMap(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, Object?>.from(value);
  }
  throw const FormatException();
}

String _pageString(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is String && value.isNotEmpty) return value;
  throw const FormatException();
}

DateTime _pageTime(Map<String, Object?> json) {
  final value = DateTime.tryParse(_pageString(json, 'time'));
  if (value == null) throw const FormatException();
  return value.toUtc();
}

int _pageSequence(Map<String, Object?> json) {
  final value = json['sequence'];
  if (value is int && value >= 0) return value;
  throw const FormatException();
}

const _safeSnapshotReasons = {
  'inspector_busy',
  'inspector_capacity',
  'inspector_duplicate',
  'inspector_error',
  'inspector_excluded',
  'inspector_interrupted',
  'inspector_projection_limit',
  'inspector_timeout',
  'inspector_unsupported',
};

bool _hasPrivateToken(Object? value, String? token) =>
    token != null &&
    token.isNotEmpty &&
    value is String &&
    value.contains(token);

void _rejectPrivateIdentity(VfDiagnosticIdentity identity, String? token) {
  if ([
    identity.appId,
    identity.environment,
    identity.instanceId,
    identity.sessionId,
  ].any((value) => _hasPrivateToken(value, token))) {
    throw const InspectionException(
      InspectionErrorCode.protocolError,
      'Diagnostic identity contains private transport material.',
    );
  }
}

Map<String, Object?> _stripPrivateFields(
  Map<String, Object?> fields,
  String? token,
) {
  if (token == null || token.isEmpty) return fields;
  Object? clean(Object? value) {
    if (value is String) return value.contains(token) ? null : value;
    if (value is Map) {
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          if (entry.key is String && !(entry.key as String).contains(token))
            entry.key as String: ?clean(entry.value),
      });
    }
    if (value is List) {
      return List<Object?>.unmodifiable([
        for (final item in value) ?clean(item),
      ]);
    }
    return value;
  }

  return clean(fields)! as Map<String, Object?>;
}

/// Fails closed if the exact selected bearer remains anywhere in exported JSON.
void rejectInspectionPrivateToken(Object? value, String? privateToken) {
  if (privateToken != null &&
      privateToken.isNotEmpty &&
      jsonEncode(value).contains(privateToken)) {
    throw const InspectionException(
      InspectionErrorCode.protocolError,
      'Diagnostic output contains private transport material.',
    );
  }
}

/// Projects fields to the portable policy and removes the selected bearer.
Map<String, Object?> projectInspectionFields(
  Map<String, Object?> fields, {
  String? privateToken,
}) => _stripPrivateFields(sanitizeVfDiagnosticFields(fields), privateToken);

/// Applies the portable host-side field policy before events are exposed or retained.
VfDiagnosticEvent projectInspectionEvent(
  VfDiagnosticEvent event, {
  String? privateToken,
}) {
  _rejectPrivateIdentity(event.identity, privateToken);
  for (final label in [
    event.category,
    event.severity,
    event.operation,
    event.scopeId,
    event.moduleId,
    event.traceId,
  ]) {
    if (label != null &&
        (!isVfDiagnosticId(label) || _hasPrivateToken(label, privateToken))) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Diagnostic event contains an unsafe identifier.',
      );
    }
  }
  final projected = VfDiagnosticEvent(
    identity: event.identity,
    sequence: event.sequence,
    time: event.time,
    category: event.category,
    severity: event.severity,
    operation: event.operation,
    scopeId: event.scopeId,
    moduleId: event.moduleId,
    traceId: event.traceId,
    data: projectInspectionFields(event.data, privateToken: privateToken),
  );
  rejectInspectionPrivateToken(projected.toJson(), privateToken);
  return projected;
}
