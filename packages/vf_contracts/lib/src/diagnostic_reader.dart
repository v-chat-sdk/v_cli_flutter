import 'dart:async';

import 'cancellation_signal.dart';
import 'diagnostic_authorization.dart';
import 'diagnostic_event.dart';
import 'diagnostic_field_policy.dart';
import 'diagnostic_identity.dart';
import 'diagnostic_snapshot.dart';

enum VfCursorStatus { current, retentionGap, staleSession }

typedef VfDiagnosticPage = ({
  List<VfDiagnosticEvent> events,
  VfCursorStatus status,
  int? nextSequence,
});

abstract interface class VfDiagnosticReader {
  FutureOr<VfDiagnosticSnapshot> snapshot();

  FutureOr<VfDiagnosticPage> readEvents({
    required String sessionId,
    int after = 0,
    int limit = 50,
  });
}

const int vfDiagnosticDefaultPageSize = 50;
const int vfDiagnosticMaxPageSize = 100;
const int vfDiagnosticMaxPageBytes = 256 * 1024;

enum VfDiagnosticPageStatus {
  current,
  retentionGap,
  staleCursor,
  interrupted,
  busy,
}

enum VfDiagnosticSectionStatus {
  populated,
  empty,
  excluded,
  unsupported,
  unavailable,
}

/// An exact selection. Null fields impose no restriction.
final class VfDiagnosticEventFilter {
  const VfDiagnosticEventFilter({
    this.category,
    this.severity,
    this.operation,
    this.scopeId,
    this.moduleId,
    this.traceId,
  });

  factory VfDiagnosticEventFilter.fromJson(Map<String, Object?> json) {
    if (json.keys.any((key) => !_fieldNames.contains(key))) {
      throw const FormatException('Unknown diagnostic event filter field.');
    }
    return VfDiagnosticEventFilter(
      category: _filterId(json, 'category'),
      severity: _filterId(json, 'severity'),
      operation: _filterId(json, 'operation'),
      scopeId: _filterId(json, 'scopeId'),
      moduleId: _filterId(json, 'moduleId'),
      traceId: _filterId(json, 'traceId'),
    );
  }

  static const _fieldNames = {
    'category',
    'severity',
    'operation',
    'scopeId',
    'moduleId',
    'traceId',
  };

  final String? category;
  final String? severity;
  final String? operation;
  final String? scopeId;
  final String? moduleId;
  final String? traceId;

  bool get isSafe =>
      _values.every((value) => value == null || isVfDiagnosticId(value));

  bool matches(VfDiagnosticEvent event) =>
      (category == null || category == event.category) &&
      (severity == null || severity == event.severity) &&
      (operation == null || operation == event.operation) &&
      (scopeId == null || scopeId == event.scopeId) &&
      (moduleId == null || moduleId == event.moduleId) &&
      (traceId == null || traceId == event.traceId);

  @override
  bool operator ==(Object other) =>
      other is VfDiagnosticEventFilter &&
      category == other.category &&
      severity == other.severity &&
      operation == other.operation &&
      scopeId == other.scopeId &&
      moduleId == other.moduleId &&
      traceId == other.traceId;

  @override
  int get hashCode => Object.hashAll(_values);

  Iterable<String?> get _values => [
    category,
    severity,
    operation,
    scopeId,
    moduleId,
    traceId,
  ];

  Map<String, Object?> toJson() => {
    'category': ?category,
    'severity': ?severity,
    'operation': ?operation,
    'scopeId': ?scopeId,
    'moduleId': ?moduleId,
    'traceId': ?traceId,
  };
}

/// The after value is the last returned match or a proven scanned nonmatch.
typedef VfDiagnosticCursor = ({
  VfDiagnosticIdentity identity,
  VfDiagnosticEventFilter filter,
  int after,
});

/// Both sequence boundaries are inclusive.
typedef VfDiagnosticGap = ({int first, int last});

typedef VfDiagnosticEventPage = ({
  VfDiagnosticIdentity identity,
  DateTime time,
  List<VfDiagnosticEvent> events,
  VfDiagnosticPageStatus status,
  VfDiagnosticGap? gap,
  VfDiagnosticCursor? nextCursor,
  bool oversized,
  int droppedCount,
});

typedef VfDiagnosticSnapshotFilter = ({String? namespace, String? ownerId});
const VfDiagnosticSnapshotFilter vfDiagnosticAllSnapshotSections = (
  namespace: null,
  ownerId: null,
);

/// The after value counts previously delivered rows in the frozen revision.
typedef VfDiagnosticSnapshotCursor = ({
  VfDiagnosticIdentity identity,
  VfDiagnosticSnapshotFilter filter,
  int revision,
  int after,
});

/// Truncated sections omit part of their observation at a projection bound.
/// The flag stays attached to every row in the same frozen section.
typedef VfDiagnosticSnapshotSection = ({
  String namespace,
  String? ownerId,
  VfDiagnosticSectionStatus status,
  String? reason,
  Map<String, Object?> data,
  bool truncated,
});

typedef VfDiagnosticSnapshotPage = ({
  VfDiagnosticIdentity identity,
  DateTime time,
  int sequence,
  int revision,
  List<VfDiagnosticSnapshotSection> sections,
  VfDiagnosticPageStatus status,
  VfDiagnosticSnapshotCursor? nextCursor,
  bool oversized,
});

/// A reader bound to a verified role-aware connection and named client.
/// Implementations reauthorize the selected identity before every read.
abstract interface class VfRoleAwareDiagnosticReader {
  FutureOr<VfDiagnosticEventPage> readEventPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticEventFilter filter = const VfDiagnosticEventFilter(),
    VfDiagnosticCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  });

  FutureOr<VfDiagnosticSnapshotPage> readSnapshotPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticSnapshotFilter filter = vfDiagnosticAllSnapshotSections,
    VfDiagnosticSnapshotCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  });
}

/// Parses the portable cursor envelope. The reader still verifies its identity,
/// filter and scan position against the selected session at use.
VfDiagnosticCursor vfDiagnosticEventCursorFromJson(Map<String, Object?> json) =>
    (
      identity: _cursorIdentity(json),
      filter: VfDiagnosticEventFilter.fromJson(wireMap(json, 'filter')),
      after: _cursorInt(json, 'after'),
    );

VfDiagnosticSnapshotCursor vfDiagnosticSnapshotCursorFromJson(
  Map<String, Object?> json,
) => (
  identity: _cursorIdentity(json),
  filter: vfDiagnosticSnapshotFilterFromJson(wireMap(json, 'filter')),
  revision: _cursorInt(json, 'revision'),
  after: _cursorInt(json, 'after'),
);

VfDiagnosticSnapshotFilter vfDiagnosticSnapshotFilterFromJson(
  Map<String, Object?> json,
) {
  if (json.keys.any((key) => key != 'namespace' && key != 'ownerId')) {
    throw const FormatException('Unknown diagnostic snapshot filter field.');
  }
  final namespace = _filterId(json, 'namespace');
  if (namespace != null && !_snapshotNamespace.hasMatch(namespace)) {
    throw const FormatException('Invalid diagnostic snapshot namespace.');
  }
  return (namespace: namespace, ownerId: _filterId(json, 'ownerId'));
}

final _snapshotNamespace = RegExp(r'^[a-z][a-z0-9._-]{0,63}$');

VfDiagnosticIdentity _cursorIdentity(Map<String, Object?> json) {
  final identity = VfDiagnosticIdentity.fromJson(wireMap(json, 'identity'));
  if (!identity.isRoleAware) {
    throw const FormatException(
      'Diagnostic cursor requires role-aware identity.',
    );
  }
  return identity;
}

int _cursorInt(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is int && value >= 0 && value <= 9007199254740991) return value;
  throw FormatException('Invalid diagnostic cursor field $field.');
}

String? _filterId(Map<String, Object?> json, String field) {
  if (!json.containsKey(field)) return null;
  final value = wireString(json, field);
  if (isVfDiagnosticId(value)) return value;
  throw FormatException('Invalid diagnostic filter field $field.');
}

/// Encodes an admitted page. Ingress must check authorization and apply the
/// shared field policy before exporting payloads from an external source.
Map<String, Object?> vfDiagnosticEventPageToJson(
  VfDiagnosticEventPage page,
) => {
  'version': vfDiagnosticHandshakeVersion,
  'identity': page.identity.toJson(),
  'time': page.time.toUtc().toIso8601String(),
  'status': page.status.name,
  'events': [for (final event in page.events) event.toJson()],
  'droppedCount': page.droppedCount,
  'oversized': page.oversized,
  if (page.gap case final gap?) 'gap': {'first': gap.first, 'last': gap.last},
  if (page.nextCursor case final cursor?)
    'nextCursor': {
      'identity': cursor.identity.toJson(),
      'filter': cursor.filter.toJson(),
      'after': cursor.after,
    },
};

/// Encodes an admitted snapshot page for wire delivery and byte accounting.
Map<String, Object?> vfDiagnosticSnapshotPageToJson(
  VfDiagnosticSnapshotPage page,
) => {
  'version': vfDiagnosticHandshakeVersion,
  'identity': page.identity.toJson(),
  'time': page.time.toUtc().toIso8601String(),
  'revision': page.revision,
  'sequence': page.sequence,
  'status': page.status.name,
  'sections': [
    for (final section in page.sections)
      {
        'namespace': section.namespace,
        'ownerId': ?section.ownerId,
        'status': section.status.name,
        'reason': ?section.reason,
        'data': section.data,
        if (section.truncated) 'truncated': true,
      },
  ],
  'oversized': page.oversized,
  if (page.nextCursor case final cursor?)
    'nextCursor': {
      'identity': cursor.identity.toJson(),
      'filter': {
        'namespace': ?cursor.filter.namespace,
        'ownerId': ?cursor.filter.ownerId,
      },
      'revision': cursor.revision,
      'after': cursor.after,
    },
};
