import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'events_page.dart';
import 'inspection_error.dart';

VfDiagnosticSnapshot readRoleSnapshot(
  Map<String, Object?> json,
  VfDiagnosticIdentity expected,
) {
  _checkPage(json, expected);
  final status = _status(json);
  final sections = json['sections'];
  final oversized = json['oversized'];
  if (sections is! List<Object?> ||
      sections.length > vfDiagnosticDefaultPageSize ||
      oversized is! bool ||
      (oversized && sections.isNotEmpty) ||
      status == VfDiagnosticPageStatus.retentionGap ||
      ((status == VfDiagnosticPageStatus.staleCursor ||
              status == VfDiagnosticPageStatus.interrupted) &&
          (sections.isNotEmpty || json['nextCursor'] != null))) {
    throw _invalid;
  }
  final revision = _number(json['revision']);
  final sequence = _number(json['sequence']);
  final rawCursor = json['nextCursor'];
  if (rawCursor != null) {
    final cursor = vfDiagnosticSnapshotCursorFromJson(_map(rawCursor));
    if (cursor.identity != expected ||
        cursor.revision != revision ||
        cursor.filter != vfDiagnosticAllSnapshotSections ||
        cursor.after != sections.length) {
      throw _invalid;
    }
  }
  var partial =
      status != VfDiagnosticPageStatus.current ||
      oversized ||
      rawCursor != null;
  final groups = <String, List<Map<String, Object?>>>{};
  for (final raw in sections) {
    final section = _map(raw);
    final namespace = section['namespace'];
    final ownerId = section['ownerId'];
    final rowStatus = VfDiagnosticSectionStatus.values
        .asNameMap()[section['status']];
    if (namespace is! String ||
        !isVfDiagnosticId(namespace) ||
        (ownerId != null &&
            (ownerId is! String || !isVfDiagnosticId(ownerId))) ||
        rowStatus == null ||
        (section.containsKey('truncated') && section['truncated'] is! bool)) {
      throw _invalid;
    }
    partial = partial || section['truncated'] == true;
    final data = sanitizeVfDiagnosticFields(_map(section['data']));
    if (rowStatus != VfDiagnosticSectionStatus.populated &&
        rowStatus != VfDiagnosticSectionStatus.empty &&
        data.isNotEmpty) {
      throw _invalid;
    }
    final reason = section['reason'];
    (groups[namespace] ??= []).add({
      ...data,
      'ownerId': ?ownerId,
      'status': rowStatus.name,
      if (const {
        'inspector_timeout',
        'inspector_unsupported',
        'inspector_failed',
        'inspector_busy',
        'inspector_empty',
      }.contains(reason))
        'reason': reason,
    });
  }
  return VfDiagnosticSnapshot(
    identity: expected,
    time: _time(json),
    sequence: sequence,
    partial: partial,
    sections: {
      for (final MapEntry(:key, :value) in groups.entries)
        key: {'items': value},
    },
  );
}

VfEventsPage readRoleEvents(
  Map<String, Object?> json,
  VfDiagnosticIdentity expected, {
  required int after,
  required int limit,
}) {
  _checkPage(json, expected);
  final status = _status(json);
  final rows = json['events'];
  final oversized = json['oversized'];
  if (rows is! List<Object?> ||
      rows.length > limit ||
      oversized is! bool ||
      (oversized && rows.isNotEmpty) ||
      status == VfDiagnosticPageStatus.busy ||
      (status == VfDiagnosticPageStatus.staleCursor &&
          (rows.isNotEmpty || json['nextCursor'] != null))) {
    throw _invalid;
  }
  final dropped = _number(json['droppedCount']);
  final rawGap = json['gap'];
  final rawCursor = json['nextCursor'];
  final cursor = rawCursor == null
      ? null
      : vfDiagnosticEventCursorFromJson(_map(rawCursor));
  if (cursor != null &&
      (cursor.identity != expected ||
          cursor.filter != const VfDiagnosticEventFilter() ||
          cursor.after < after ||
          (oversized && cursor.after != after))) {
    throw _invalid;
  }
  VfDiagnosticGap? gap;
  if (rawGap != null) {
    final shape = _map(rawGap);
    final first = _number(shape['first']);
    final last = _number(shape['last']);
    if (first != after + 1 ||
        last < first ||
        dropped < last - first + 1 ||
        cursor == null ||
        (!oversized && cursor.after < last)) {
      throw _invalid;
    }
    gap = (first: first, last: last);
  }
  if ((status == VfDiagnosticPageStatus.retentionGap) != (gap != null)) {
    throw _invalid;
  }
  var sequence = gap?.last ?? after;
  final events = <VfDiagnosticEvent>[];
  for (final raw in rows) {
    final event = VfDiagnosticEvent.fromJson(_map(raw));
    if (event.identity != expected ||
        cursor == null ||
        event.sequence <= sequence ||
        event.sequence > cursor.after ||
        !isVfDiagnosticId(event.operation) ||
        !isVfDiagnosticId(event.category) ||
        !isVfDiagnosticId(event.severity) ||
        [
          event.scopeId,
          event.moduleId,
          event.traceId,
        ].any((id) => id != null && !isVfDiagnosticId(id))) {
      throw _invalid;
    }
    sequence = event.sequence;
    events.add(
      VfDiagnosticEvent(
        identity: expected,
        sequence: event.sequence,
        time: event.time,
        category: event.category,
        severity: event.severity,
        operation: event.operation,
        scopeId: event.scopeId,
        moduleId: event.moduleId,
        traceId: event.traceId,
        data: sanitizeVfDiagnosticFields(event.data),
      ),
    );
  }
  return VfEventsPage(
    identity: expected,
    status: switch (status) {
      VfDiagnosticPageStatus.current => VfCursorStatus.current,
      VfDiagnosticPageStatus.retentionGap => VfCursorStatus.retentionGap,
      _ => VfCursorStatus.staleSession,
    },
    nextSequence: cursor?.after,
    events: events,
    gap: gap,
    oversized: oversized,
  );
}

void _checkPage(Map<String, Object?> json, VfDiagnosticIdentity expected) {
  if (json['version'] != vfDiagnosticHandshakeVersion ||
      utf8.encode(jsonEncode(json)).length > vfDiagnosticMaxPageBytes) {
    throw _invalid;
  }
  if (VfDiagnosticIdentity.fromJson(_map(json['identity'])) != expected) {
    throw const VfDevtoolsException(
      VfDevtoolsErrorCode.staleSession,
      'Diagnostics belong to another runtime.',
    );
  }
  _time(json);
}

DateTime _time(Map<String, Object?> json) {
  final value = json['time'];
  final time = value is String && value.length <= 64
      ? DateTime.tryParse(value)
      : null;
  if (time == null) throw _invalid;
  return time.toUtc();
}

VfDiagnosticPageStatus _status(Map<String, Object?> json) =>
    VfDiagnosticPageStatus.values.asNameMap()[json['status']] ??
    (throw _invalid);

int _number(Object? value) {
  if (value is! int || value < 0 || value > 9007199254740991) throw _invalid;
  return value;
}

Map<String, Object?> _map(Object? value) {
  if (value is! Map<String, Object?>) throw _invalid;
  return value;
}

const _invalid = VfDevtoolsException(
  VfDevtoolsErrorCode.protocolError,
  'Invalid bounded diagnostic page.',
);
