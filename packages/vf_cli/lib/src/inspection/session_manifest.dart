import 'package:vf_contracts/vf_contracts.dart';

import '../flutter/flutter_launch_plan.dart';

enum JsonlCaptureState { disconnected, connected, interrupted, closed }

enum JsonlCaptureFailure {
  transport,
  staleSession,
  invalidPage,
  authorizationDenied,
  storageLimit,
  storageUnavailable,
  writer,
}

enum JsonlGapReason { runtimeRetention, sequenceDiscontinuity, recordTooLarge }

typedef JsonlGap = ({int after, int through, JsonlGapReason reason});
typedef JsonlSegment = ({
  String file,
  int bytes,
  int firstSequence,
  int lastSequence,
});

/// Bounded, token-free committed capture index. Version 2 records the local
/// project binding and role-aware identity checked when capture was admitted.
final class SessionManifest {
  SessionManifest({
    required this.projectId,
    required this.automaticCaptureEligible,
    required this.identity,
    required this.target,
    required this.state,
    required this.startedAt,
    required this.updatedAt,
    required this.cursor,
    required this.lastPersistedSequence,
    required this.evictedThroughSequence,
    required this.gapCount,
    required this.lastGap,
    required this.interruptionCount,
    required this.lastInterruption,
    required List<JsonlSegment> segments,
    this.isWriterActive = false,
  }) : segments = List.unmodifiable(segments);

  factory SessionManifest.fromJson(Map<String, Object?> json) {
    if (json['version'] != 2 || json['automaticCaptureEligible'] != true) {
      throw const FormatException('Unsupported capture manifest.');
    }
    final projectId = _wireString(json, 'projectId');
    final identity = VfDiagnosticIdentity.fromJson(_wireMap(json, 'identity'));
    if (!isVfDiagnosticId(projectId) ||
        projectId != identity.appId ||
        !identity.isRoleAware ||
        !identity.hasSafeIdentifiers ||
        identity.role == VfDiagnosticRole.production ||
        identity.buildMode != VfDiagnosticBuildMode.debug) {
      throw const FormatException('Invalid capture authorization evidence.');
    }
    final cursor = _number(json, 'cursor');
    final gapCount = _number(json, 'gapCount');
    final interruptionCount = _number(json, 'interruptionCount');
    final lastPersisted = _optionalNumber(json, 'lastPersistedSequence');
    final evicted = _optionalNumber(json, 'evictedThroughSequence');
    final rawSegments = json['segments'];
    if (rawSegments is! List ||
        rawSegments.length > 64 ||
        (lastPersisted != null && lastPersisted > cursor) ||
        (evicted != null && evicted > cursor)) {
      throw const FormatException('Invalid capture index.');
    }
    final segments = <JsonlSegment>[];
    var previous = evicted ?? 0;
    for (final raw in rawSegments) {
      if (raw is! Map || !raw.keys.every((key) => key is String)) {
        throw const FormatException('Invalid segment.');
      }
      final value = Map<String, Object?>.from(raw);
      final file = _wireString(value, 'file');
      final bytes = _number(value, 'bytes');
      final first = _number(value, 'firstSequence');
      final last = _number(value, 'lastSequence');
      if (!RegExp(r'^events-[0-9]{19}\.jsonl$').hasMatch(file) ||
          file != 'events-${first.toString().padLeft(19, '0')}.jsonl' ||
          bytes < 1 ||
          bytes > 1024 * 1024 ||
          first <= previous ||
          last < first ||
          last > cursor) {
        throw const FormatException('Invalid capture segment index.');
      }
      segments.add((
        file: file,
        bytes: bytes,
        firstSequence: first,
        lastSequence: last,
      ));
      previous = last;
    }
    if ((segments.isEmpty &&
            lastPersisted != null &&
            (evicted == null || lastPersisted > evicted)) ||
        (segments.isNotEmpty && lastPersisted != segments.last.lastSequence)) {
      throw const FormatException('Invalid capture persisted cursor.');
    }
    JsonlGap? gap;
    final gapRaw = json['lastGap'];
    if (gapRaw != null) {
      if (gapRaw is! Map || !gapRaw.keys.every((key) => key is String)) {
        throw const FormatException('Invalid gap.');
      }
      final value = Map<String, Object?>.from(gapRaw);
      final after = _number(value, 'after');
      final through = _number(value, 'through');
      if (through <= after || through > cursor) {
        throw const FormatException('Invalid gap range.');
      }
      gap = (
        after: after,
        through: through,
        reason: JsonlGapReason.values.byName(_wireString(value, 'reason')),
      );
    }
    if ((gapCount == 0) != (gap == null)) {
      throw const FormatException('Invalid gap count.');
    }
    final failureRaw = json['lastInterruption'];
    final failure = failureRaw == null
        ? null
        : JsonlCaptureFailure.values.byName(failureRaw as String);
    if ((interruptionCount == 0) != (failure == null)) {
      throw const FormatException('Invalid interruption count.');
    }
    final start = DateTime.parse(_wireString(json, 'startedAt')).toUtc();
    final updated = DateTime.parse(_wireString(json, 'updatedAt')).toUtc();
    if (updated.isBefore(start)) {
      throw const FormatException('Invalid capture times.');
    }
    return SessionManifest(
      projectId: projectId,
      automaticCaptureEligible: true,
      identity: identity,
      target: FlutterLaunchTarget.values.byName(_wireString(json, 'target')),
      state: JsonlCaptureState.values.byName(_wireString(json, 'state')),
      startedAt: start,
      updatedAt: updated,
      cursor: cursor,
      lastPersistedSequence: lastPersisted,
      evictedThroughSequence: evicted,
      gapCount: gapCount,
      lastGap: gap,
      interruptionCount: interruptionCount,
      lastInterruption: failure,
      segments: segments,
    );
  }

  /// Live lock observation, never written to the durable manifest.
  final bool isWriterActive;

  SessionManifest withWriterActivity(bool active) => SessionManifest(
    projectId: projectId,
    automaticCaptureEligible: automaticCaptureEligible,
    identity: identity,
    target: target,
    state:
        !active &&
            (state == JsonlCaptureState.connected ||
                state == JsonlCaptureState.disconnected)
        ? JsonlCaptureState.interrupted
        : state,
    startedAt: startedAt,
    updatedAt: updatedAt,
    cursor: cursor,
    lastPersistedSequence: lastPersistedSequence,
    evictedThroughSequence: evictedThroughSequence,
    gapCount: gapCount,
    lastGap: lastGap,
    interruptionCount: interruptionCount,
    lastInterruption: lastInterruption,
    segments: segments,
    isWriterActive: active,
  );

  final String projectId;
  final bool automaticCaptureEligible;
  final VfDiagnosticIdentity identity;
  final FlutterLaunchTarget target;
  final JsonlCaptureState state;
  final DateTime startedAt;
  final DateTime updatedAt;
  final int cursor;
  final int? lastPersistedSequence;
  final int? evictedThroughSequence;
  final int gapCount;
  final JsonlGap? lastGap;
  final int interruptionCount;
  final JsonlCaptureFailure? lastInterruption;
  final List<JsonlSegment> segments;

  Map<String, Object?> toJson() => {
    'version': 2,
    'projectId': projectId,
    'automaticCaptureEligible': automaticCaptureEligible,
    'identity': identity.toJson(),
    'target': target.name,
    'state': state.name,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'cursor': cursor,
    'lastPersistedSequence': lastPersistedSequence,
    'evictedThroughSequence': evictedThroughSequence,
    'gapCount': gapCount,
    'lastGap': switch (lastGap) {
      final gap? => {
        'after': gap.after,
        'through': gap.through,
        'reason': gap.reason.name,
      },
      null => null,
    },
    'interruptionCount': interruptionCount,
    'lastInterruption': lastInterruption?.name,
    'segments': [
      for (final segment in segments)
        {
          'file': segment.file,
          'bytes': segment.bytes,
          'firstSequence': segment.firstSequence,
          'lastSequence': segment.lastSequence,
        },
    ],
  };
}

int _number(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is int && value >= 0 && value <= 9007199254740991) return value;
  throw FormatException('Invalid capture $field.');
}

int? _optionalNumber(Map<String, Object?> json, String field) =>
    json[field] == null ? null : _number(json, field);

String _wireString(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('Invalid capture $field.');
}

Map<String, Object?> _wireMap(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, Object?>.from(value);
  }
  throw FormatException('Invalid capture $field.');
}
