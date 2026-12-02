import 'dart:collection';
import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'redaction_policy.dart';

typedef _BufferedEvent = ({VfDiagnosticEvent event, int encodedBytes});

/// Bounded in-memory ring buffer for redacted, allowlisted diagnostic events.
final class VfEventBuffer {
  VfEventBuffer({
    required this.identity,
    this.maxEvents = defaultMaxEvents,
    this.maxBufferBytes = defaultMaxBufferBytes,
    this.maxPageSize = defaultMaxPageSize,
    this.maxEnvelopeFieldLength = defaultMaxEnvelopeFieldLength,
    Set<String>? allowedDataKeys,
    VfDiagnosticFieldPolicy? fieldPolicy,
    VfRedactionPolicy? retentionPolicy,
    VfRedactionPolicy? exportPolicy,
    DateTime Function()? clock,
  }) : _allowedDataKeys = Set<String>.unmodifiable(
         allowedDataKeys ?? fieldPolicy?.fieldNames ?? const <String>{},
       ),
       _fieldPolicy = fieldPolicy,
       _retentionPolicy = retentionPolicy ?? VfRedactionPolicy(),
       _exportPolicy = exportPolicy ?? retentionPolicy ?? VfRedactionPolicy(),
       _clock = clock ?? DateTime.now {
    _requirePositive(maxEvents, 'maxEvents');
    _requirePositive(maxBufferBytes, 'maxBufferBytes');
    _requirePositive(maxPageSize, 'maxPageSize');
    _requirePositive(maxEnvelopeFieldLength, 'maxEnvelopeFieldLength');
    if ((identity.role != null || identity.buildMode != null) &&
        (!identity.isRoleAware || !identity.hasSafeIdentifiers)) {
      throw ArgumentError(
        'A diagnostic identity requires safe IDs, role and mode.',
      );
    }
  }

  static const int defaultMaxEvents = 200;
  static const int defaultMaxBufferBytes = 262144;
  static const int defaultMaxPageSize = vfDiagnosticDefaultPageSize;
  static const int defaultMaxEnvelopeFieldLength = 128;

  static final RegExp _metadataName = RegExp(r'^[A-Za-z0-9_.-]+$');

  final VfDiagnosticIdentity identity;
  final int maxEvents;
  final int maxBufferBytes;
  final int maxPageSize;
  final int maxEnvelopeFieldLength;
  final Set<String> _allowedDataKeys;
  final VfDiagnosticFieldPolicy? _fieldPolicy;
  final VfRedactionPolicy _retentionPolicy;
  final VfRedactionPolicy _exportPolicy;
  final DateTime Function() _clock;

  final ListQueue<_BufferedEvent> _entries = ListQueue<_BufferedEvent>();
  int _nextSequence = 1;
  int _lastEvictedSequence = 0;
  int _retainedBytes = 0;
  int _totalRecordedCount = 0;
  int _evictedEventCount = 0;

  int get currentSequence => _nextSequence - 1;
  int get retainedEventCount => _entries.length;
  int get retainedBytes => _retainedBytes;
  int get totalRecordedCount => _totalRecordedCount;
  int get evictedEventCount => _evictedEventCount;

  /// Records a redacted, allowlisted, deeply frozen event bounded by full
  /// encoded record bytes.
  VfDiagnosticEvent record({
    bool retain = true,
    Set<String>? allowedKeys,
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const <String, Object?>{},
  }) {
    _validateEnvelopeField(category, 'category');
    _validateEnvelopeField(severity, 'severity');
    _validateEnvelopeField(operation, 'operation');
    if (scopeId != null) {
      _validateEnvelopeField(scopeId, 'scopeId');
    }
    if (moduleId != null) {
      _validateEnvelopeField(moduleId, 'moduleId');
    }
    if (traceId != null) {
      _validateEnvelopeField(traceId, 'traceId');
    }

    final timestamp = _clock().toUtc();
    final baseEvent = VfDiagnosticEvent(
      identity: identity,
      sequence: _nextSequence,
      time: timestamp,
      category: category,
      severity: severity,
      operation: operation,
      scopeId: scopeId,
      moduleId: moduleId,
      traceId: traceId,
    );
    final baseBytes = _encodedBytes(baseEvent.toJson());
    if (baseBytes > maxBufferBytes) {
      throw ArgumentError.value(
        baseBytes,
        'event',
        'Encoded event metadata ($baseBytes bytes) exceeds maxBufferBytes ($maxBufferBytes).',
      );
    }

    final payloadBudget = maxBufferBytes - baseBytes + 2;
    final sanitizedData = _sanitizeData(
      _retentionPolicy,
      data,
      maxBytes: payloadBudget,
      allowedKeys: allowedKeys,
    );
    // The envelope always includes an empty JSON object for data. Only that
    // value changes, so count its replacement without encoding the envelope
    // and timestamp a second time.
    final fullBytes = sanitizedData.isEmpty
        ? baseBytes
        : baseBytes - 2 + _encodedBytes(sanitizedData);
    final retainData = sanitizedData.isNotEmpty && fullBytes <= maxBufferBytes;
    final event = retainData ? _withData(baseEvent, sanitizedData) : baseEvent;
    final encodedBytes = retainData ? fullBytes : baseBytes;

    _nextSequence++;
    _totalRecordedCount++;
    if (!retain) return event;
    _entries.addLast((event: event, encodedBytes: encodedBytes));
    _retainedBytes += encodedBytes;
    _enforceBounds();
    return event;
  }

  /// Reads a bounded page of events, applying export redaction before return.
  VfDiagnosticPage readEvents({
    required String sessionId,
    int after = 0,
    int limit = 50,
  }) {
    if (after < 0) {
      throw RangeError.value(after, 'after', 'Must be nonnegative.');
    }
    if (limit <= 0) {
      throw RangeError.value(limit, 'limit', 'Must be positive.');
    }
    if (sessionId != identity.sessionId || after > currentSequence) {
      return (
        events: const <VfDiagnosticEvent>[],
        status: VfCursorStatus.staleSession,
        nextSequence: null,
      );
    }

    final effectiveLimit = _pageSize(limit);
    final hasGap = after < _lastEvictedSequence;
    final events = <VfDiagnosticEvent>[];

    for (final entry in _entries) {
      if (entry.event.sequence <= after) {
        continue;
      }
      events.add(_export(entry.event));
      if (events.length >= effectiveLimit) {
        break;
      }
    }

    final nextSequence = events.isNotEmpty
        ? events.last.sequence
        : (hasGap ? currentSequence : after);

    return (
      events: List<VfDiagnosticEvent>.unmodifiable(events),
      status: hasGap ? VfCursorStatus.retentionGap : VfCursorStatus.current,
      nextSequence: nextSequence,
    );
  }

  /// Reads a role-aware, byte-bounded page for an already authorized consumer.
  ///
  /// The cursor records the last sequence proven scanned. A matching row that
  /// won't fit stays available at the next cursor. An oversized first match
  /// leaves the cursor at the requested start for retry with a larger budget.
  VfDiagnosticEventPage readEventPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticEventFilter filter = const VfDiagnosticEventFilter(),
    VfDiagnosticCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
  }) {
    if (!this.identity.isRoleAware) {
      throw StateError(
        'Event paging requires a role-aware diagnostic identity.',
      );
    }
    _requirePositive(limit, 'limit');
    _requirePositive(maxBytes, 'maxBytes');

    final time = _clock().toUtc();
    final droppedCount = evictedEventCount;
    final byteLimit = _smaller(maxBytes, vfDiagnosticMaxPageBytes);
    final after = cursor?.after ?? 0;

    VfDiagnosticEventPage page({
      required VfDiagnosticPageStatus status,
      List<VfDiagnosticEvent> events = const [],
      VfDiagnosticGap? gap,
      int? scannedThrough,
      bool oversized = false,
    }) => (
      identity: this.identity,
      time: time,
      events: events,
      status: status,
      gap: gap,
      nextCursor: scannedThrough == null
          ? null
          : (identity: this.identity, filter: filter, after: scannedThrough),
      oversized: oversized,
      droppedCount: droppedCount,
    );

    if (identity != this.identity ||
        after < 0 ||
        after > currentSequence ||
        (cursor != null &&
            (cursor.identity != identity || cursor.filter != filter))) {
      final stale = page(status: VfDiagnosticPageStatus.staleCursor);
      _requirePageFits(stale, byteLimit);
      return stale;
    }
    if (!filter.isSafe) {
      throw ArgumentError('Event filter values must be safe diagnostic IDs.');
    }

    final VfDiagnosticGap? gap = after < _lastEvictedSequence
        ? (first: after + 1, last: _lastEvictedSequence)
        : null;
    final status = gap == null
        ? VfDiagnosticPageStatus.current
        : VfDiagnosticPageStatus.retentionGap;
    var scannedThrough = gap?.last ?? after;
    _requirePageFits(
      page(status: status, gap: gap, scannedThrough: scannedThrough),
      byteLimit,
    );

    final effectiveLimit = _pageSize(limit);
    final events = <VfDiagnosticEvent>[];
    var eventBytes = 0;
    for (final entry in _entries) {
      final retained = entry.event;
      if (retained.sequence <= scannedThrough) {
        continue;
      }

      final matches = filter.matches(retained);
      if (matches && events.length == effectiveLimit) {
        break;
      }

      // Re-measure the empty envelope because cursor digits can grow across
      // page boundaries. Each serialized row replaces bytes inside its [].
      final candidate = page(
        status: status,
        gap: gap,
        scannedThrough: retained.sequence,
      );
      final envelopeBytes = _pageBytes(candidate);
      final event = matches ? _export(retained) : null;
      final addedBytes = event == null
          ? 0
          : _encodedBytes(event.toJson()) + (events.isEmpty ? 0 : 1);
      if (envelopeBytes + eventBytes + addedBytes > byteLimit) {
        if (events.isEmpty) {
          if (event != null) {
            return page(
              status: status,
              gap: gap,
              scannedThrough: after,
              oversized: true,
            );
          }
          if (scannedThrough == after) {
            // The next cursor itself needs more bytes. A successful empty
            // page here would otherwise offer identical retries forever.
            _requirePageFits(candidate, byteLimit);
          }
        }
        break;
      }
      if (event != null) {
        events.add(event);
        eventBytes += addedBytes;
      }
      scannedThrough = retained.sequence;
    }

    return page(
      status: status,
      events: List<VfDiagnosticEvent>.unmodifiable(events),
      gap: gap,
      scannedThrough: scannedThrough,
    );
  }

  int _pageSize(int limit) =>
      _smaller(_smaller(limit, maxPageSize), vfDiagnosticMaxPageSize);

  VfDiagnosticEvent _export(VfDiagnosticEvent event) =>
      identical(_retentionPolicy, _exportPolicy)
      ? event
      : _withData(event, _sanitizeData(_exportPolicy, event.data));

  Map<String, Object?> _sanitizeData(
    VfRedactionPolicy policy,
    Map<String, Object?> data, {
    int maxBytes = VfRedactionPolicy.defaultMaxBytes,
    Set<String>? allowedKeys,
  }) {
    final budget = _smaller(maxBytes, VfRedactionPolicy.defaultMaxBytes);
    return identity.isRoleAware || _fieldPolicy != null
        ? policy.sanitizeFields(
            data,
            allowedKeys: allowedKeys ?? _allowedDataKeys,
            fieldPolicy: _fieldPolicy,
            maxBytesOverride: budget,
          )
        : policy.sanitize(
            data,
            allowedKeys: allowedKeys ?? _allowedDataKeys,
            maxBytesOverride: budget,
          );
  }

  static VfDiagnosticEvent _withData(
    VfDiagnosticEvent event,
    Map<String, Object?> data,
  ) => VfDiagnosticEvent(
    identity: event.identity,
    sequence: event.sequence,
    time: event.time,
    category: event.category,
    severity: event.severity,
    operation: event.operation,
    scopeId: event.scopeId,
    moduleId: event.moduleId,
    traceId: event.traceId,
    data: data,
  );

  static int _pageBytes(VfDiagnosticEventPage page) =>
      _encodedBytes(vfDiagnosticEventPageToJson(page));

  static int _encodedBytes(Object? value) =>
      utf8.encode(jsonEncode(value)).length;

  static void _requirePageFits(VfDiagnosticEventPage page, int limit) {
    if (_pageBytes(page) > limit) {
      throw ArgumentError('Increase maxBytes to fit the event page metadata.');
    }
  }

  static int _smaller(int a, int b) => a < b ? a : b;

  /// Clears all retained events while preserving session sequence continuity.
  void clear() {
    if (_entries.isNotEmpty) {
      _lastEvictedSequence = currentSequence;
      _evictedEventCount += _entries.length;
      _entries.clear();
      _retainedBytes = 0;
    }
  }

  void _validateEnvelopeField(String value, String name) {
    if (value.length > maxEnvelopeFieldLength) {
      throw ArgumentError.value(
        value.length,
        name,
        'Length exceeds maxEnvelopeFieldLength ($maxEnvelopeFieldLength).',
      );
    }
    if (identity.isRoleAware
        ? !isVfDiagnosticId(value)
        : !_metadataName.hasMatch(value)) {
      throw ArgumentError('Use a safe diagnostic ID.', name);
    }
  }

  void _enforceBounds() {
    while (_entries.isNotEmpty &&
        (_entries.length > maxEvents || _retainedBytes > maxBufferBytes)) {
      final removed = _entries.removeFirst();
      _retainedBytes -= removed.encodedBytes;
      _lastEvictedSequence = removed.event.sequence;
      _evictedEventCount++;
    }
  }

  static void _requirePositive(int value, String name) {
    if (value <= 0) {
      throw RangeError.value(value, name, 'Must be positive.');
    }
  }
}
