import 'package:vf_contracts/vf_contracts.dart';

import 'events_page.dart';
import 'inspection_error.dart';
import 'session_handshake.dart';

const String vfSessionExtension = 'ext.vf.session';
const String vfSnapshotExtension = 'ext.vf.snapshot';
const String vfEventsExtension = 'ext.vf.events';
const int vfDefaultEventsLimit = 50;
const int vfMaxEventsLimit = 100;
const int vfMaxIsolateScanCount = 32;
const int vfMaxRetainedEvents = 200;
const int vfMaxRenderedNamespaces = 32;

/// Canonical VF runtime snapshot namespaces recognized in primary order.
const List<String> vfCanonicalNamespaces = <String>[
  'vf.flutter',
  'vf.scopes',
  'vf.dependencies',
  'vf.controllers',
  'vf.state',
];

/// Human-readable display labels for canonical VF snapshot namespaces.
const Map<String, String> vfCanonicalNamespaceLabels = <String, String>{
  'vf.flutter': 'Flutter',
  'vf.scopes': 'Scopes',
  'vf.dependencies': 'Dependencies',
  'vf.controllers': 'Controllers',
  'vf.state': 'State',
};

/// Orders canonical VF namespaces first, followed by additional runtime module
/// namespaces in deterministic alphabetical order.
List<String> sortSnapshotNamespaces(Iterable<String> keys) {
  final unique = keys.toSet();
  final ordered = <String>[
    for (final canonical in vfCanonicalNamespaces)
      if (unique.remove(canonical)) canonical,
  ];
  final others = unique.toList(growable: false)..sort();
  ordered.addAll(others);
  return List<String>.unmodifiable(ordered);
}

final RegExp _safeErrorCodePattern = RegExp(r'^[a-z0-9_.-]{1,64}$');
final RegExp _urlPattern = RegExp(
  r'\b(?:ws|wss|http|https)://[^\s"\x27<>]+',
  caseSensitive: false,
);
final RegExp _controlCharsPattern = RegExp(r'[\x00-\x1F\x7F]');

/// Returns true when the full identity, including role and mode, matches.
bool identitiesMatch(VfDiagnosticIdentity left, VfDiagnosticIdentity right) =>
    left == right;

/// Validates the protocol version field on any VF inspection payload.
void requireSupportedProtocolVersion(Map<String, Object?> json) {
  final version = json['version'];
  if (version is! int || version != vfDiagnosticProtocolVersion) {
    throw VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Unsupported VF diagnostic protocol version ($version). '
      'Expected version $vfDiagnosticProtocolVersion.',
    );
  }
}

/// Extracts a safe remote error code from `{version: 1, error: <code>}`.
String? extractRemoteErrorCode(Map<String, Object?>? data) {
  if (data == null) return null;
  final error = data['error'];
  if (error is String && _safeErrorCodePattern.hasMatch(error)) {
    return error;
  }
  return null;
}

/// Maps a safe remote error code to a sanitized [VfDevtoolsException].
VfDevtoolsException mapRemoteErrorCode(String remoteCode) {
  final normalized = remoteCode.toLowerCase();
  if (normalized == 'unauthorized' ||
      normalized == 'production_denied' ||
      normalized == 'client_disabled' ||
      normalized == 'mcp_denied' ||
      normalized == 'mcp_disabled' ||
      normalized == 'production_mcp_denied') {
    return VfDevtoolsException(
      VfDevtoolsErrorCode.unauthorized,
      'The runtime denied inspection access for this session.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'ambiguous_session') {
    return VfDevtoolsException(
      VfDevtoolsErrorCode.ambiguousSession,
      'Multiple live VF runtimes matched this app and environment.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'stale_session' ||
      normalized == 'identity_mismatch' ||
      normalized == 'session_mismatch') {
    return VfDevtoolsException(
      VfDevtoolsErrorCode.staleSession,
      'The selected VF session is stale or no longer matches the runtime.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'session_not_found' || normalized == 'not_found') {
    return VfDevtoolsException(
      VfDevtoolsErrorCode.sessionNotFound,
      'No active VF diagnostic session matched the selected app and environment.',
      remoteErrorCode: remoteCode,
    );
  }
  if (normalized == 'invalid_arguments' || normalized == 'invalid_params') {
    return VfDevtoolsException(
      VfDevtoolsErrorCode.invalidArguments,
      'The runtime rejected the inspection request parameters.',
      remoteErrorCode: remoteCode,
    );
  }
  return VfDevtoolsException(
    VfDevtoolsErrorCode.protocolError,
    'The runtime reported an inspection failure ($remoteCode).',
    remoteErrorCode: remoteCode,
  );
}

/// Parses and validates an `ext.vf.session` payload.
VfSessionHandshake parseSessionHandshake(
  Map<String, Object?> json, {
  required String isolateId,
  required String expectedAppId,
  required String expectedEnvironment,
}) {
  requireSupportedProtocolVersion(json);
  final identityRaw = json['identity'];
  final mcpAllowed = json['mcpAllowed'];
  if (identityRaw is! Map ||
      !identityRaw.keys.every((key) => key is String) ||
      mcpAllowed is! bool) {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Runtime returned a malformed session handshake payload.',
    );
  }
  final VfDiagnosticIdentity identity;
  try {
    identity = VfDiagnosticIdentity.fromJson(
      Map<String, Object?>.from(identityRaw),
    );
  } on FormatException {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Runtime returned an invalid diagnostic identity.',
    );
  }
  if (identity.appId != expectedAppId ||
      identity.environment != expectedEnvironment) {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.staleSession,
      'Runtime session identity did not match the requested app and environment.',
    );
  }
  return VfSessionHandshake(
    identity: identity,
    mcpAllowed: mcpAllowed,
    isolateId: isolateId,
  );
}

/// Parses and validates an `ext.vf.snapshot` payload.
VfDiagnosticSnapshot parseSnapshotResponse(
  Map<String, Object?> json, {
  required VfDiagnosticIdentity expectedIdentity,
}) {
  requireSupportedProtocolVersion(json);
  final VfDiagnosticSnapshot snapshot;
  try {
    snapshot = VfDiagnosticSnapshot.fromJson(json);
  } on FormatException {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Runtime returned a malformed diagnostic snapshot payload.',
    );
  }
  if (!identitiesMatch(snapshot.identity, expectedIdentity)) {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.staleSession,
      'Snapshot identity did not match the selected session.',
    );
  }
  return snapshot;
}

/// Parses and validates an `ext.vf.events` payload with strict page bounds.
VfEventsPage parseEventsResponse(
  Map<String, Object?> json, {
  required VfDiagnosticIdentity expectedIdentity,
  required int maxEvents,
}) {
  requireSupportedProtocolVersion(json);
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
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Runtime returned a malformed diagnostic events payload.',
    );
  }
  if (eventsRaw.length > maxEvents) {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Runtime returned more diagnostic events than the requested page limit.',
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
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.protocolError,
      'Runtime returned an invalid events identity or cursor status.',
    );
  }
  if (!identitiesMatch(identity, expectedIdentity)) {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.staleSession,
      'Events identity did not match the selected session.',
    );
  }
  final parsedEvents = <VfDiagnosticEvent>[];
  for (final raw in eventsRaw) {
    if (raw is! Map || !raw.keys.every((key) => key is String)) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.protocolError,
        'Runtime returned a malformed diagnostic event entry.',
      );
    }
    final VfDiagnosticEvent event;
    try {
      event = VfDiagnosticEvent.fromJson(Map<String, Object?>.from(raw));
    } on FormatException {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.protocolError,
        'Runtime returned an unreadable diagnostic event.',
      );
    }
    if (!identitiesMatch(event.identity, expectedIdentity)) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.staleSession,
        'Diagnostic event identity did not match the selected session.',
      );
    }
    parsedEvents.add(event);
  }
  return VfEventsPage(
    identity: identity,
    status: status,
    nextSequence: nextSequenceRaw as int?,
    events: parsedEvents,
  );
}

/// Removes URLs, auth paths, and control characters from display messages.
String sanitizeInspectionMessage(String text) {
  final strippedUrls = text.replaceAll(_urlPattern, '[redacted-uri]');
  final strippedControls = strippedUrls.replaceAll(_controlCharsPattern, ' ');
  return strippedControls.trim();
}
