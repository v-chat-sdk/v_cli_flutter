import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'console_log_sink.dart';
import 'event_sink.dart';

typedef _PendingLog = ({VfLogRecord record, bool reportFailure});

/// Projects safe structured records and admits them to independent sink queues.
///
/// Awaiting a write waits for admission. Queues drain in bounded turns to give
/// other sinks and the event queue a chance to run. A sink owns asynchronous
/// work and must keep the synchronous portion of [VfLogSink.write] short.
final class VfLogger {
  VfLogger({
    this.enabled = true,
    this.minimum = VfLogLevel.info,
    this.identity,
    Iterable<VfLogSink> sinks = const [VfConsoleLogSink()],
    this.clock = DateTime.now,
    this.sanitizeFields,
    this.sanitizeText,
    this.onError,
    this.fieldPolicy,
    this.consoleText = false,
    Set<String>? allowedCategories,
    Set<String> declaredLabels = const {},
    this.maxPendingPerSink = 32,
    this.eventWriter,
    void Function(void Function(VfDiagnosticEvent, VfLogLevel))? bindPublisher,
  }) : _root = null,
       _category = null,
       _ownerId = null,
       _operationId = null,
       _traceId = null,
       _mailboxes = Map.identity(),
       _allowedCategories = allowedCategories == null
           ? null
           : Set.unmodifiable(allowedCategories),
       _declaredLabels = Set.unmodifiable(
         declaredLabels.where(isVfDiagnosticId),
       ) {
    RangeError.checkValueInInterval(
      maxPendingPerSink,
      0,
      128,
      'maxPendingPerSink',
    );
    var sinkCount = 0;
    for (final sink in sinks) {
      if (++sinkCount > 32) {
        throw ArgumentError('A logger accepts at most 32 sink declarations.');
      }
      _mailboxes.putIfAbsent(sink, Queue.new);
    }
    bindPublisher?.call(_publishEvent);
  }

  VfLogger._scoped(
    VfLogger parent, {
    required String this._category,
    String? owner,
    String? operation,
    String? traceId,
  }) : _root = parent._root ?? parent,
       _ownerId = owner ?? parent._ownerId,
       _operationId = operation ?? parent._operationId,
       _traceId = traceId ?? parent._traceId,
       _mailboxes = const {},
       _allowedCategories = parent._allowedCategories,
       _declaredLabels = parent._declaredLabels,
       enabled = parent.enabled,
       minimum = parent.minimum,
       identity = parent.identity,
       clock = parent.clock,
       sanitizeFields = parent.sanitizeFields,
       sanitizeText = parent.sanitizeText,
       onError = parent.onError,
       fieldPolicy = parent.fieldPolicy,
       consoleText = parent.consoleText,
       eventWriter = parent.eventWriter,
       maxPendingPerSink = parent.maxPendingPerSink;

  final bool enabled;
  final VfLogLevel minimum;
  final VfDiagnosticIdentity? identity;
  final DateTime Function() clock;
  final Map<String, Object?> Function(Map<String, Object?> fields)?
  sanitizeFields;
  final String Function(String value)? sanitizeText;

  /// Receives the original failure locally, outside the structured sink chain.
  final FutureOr<void> Function(Object error, StackTrace stack)? onError;
  final VfDiagnosticFieldPolicy? fieldPolicy;

  /// Uses a human-readable line for built-in console sinks. Custom sinks
  /// continue to receive the same admitted records.
  final bool consoleText;

  /// Maximum waiting records per sink, in addition to its single active write.
  final int maxPendingPerSink;

  /// Routes application logs through the runtime's shared admission path.
  final VfDiagnosticWriter? eventWriter;

  static final _sinkWriteOriginZoneKey = Object();
  static const _maxWritesPerTurn = 16;
  static const _maxDropCount = 0x7fffffff;
  static const _fallbackLabel = 'log';
  // Fixed legacy platform labels have bounded content at the export boundary.
  static const _builtInLabels = {'failure', 'fallback', 'operation failed'};
  static const _maxFieldBytes = 4096;
  static const _maxFields = 32;
  static const _metadataKeys = {'ownerId', 'operationId'};

  final VfLogger? _root;
  final String? _category;
  final String? _ownerId;
  final String? _operationId;
  final String? _traceId;
  final Map<VfLogSink, Queue<_PendingLog>> _mailboxes;
  final Set<String>? _allowedCategories;
  final Set<String> _declaredLabels;

  bool _reporting = false;
  bool _disposed = false;
  int _droppedWrites = 0;
  final _sinkLoss = Map<VfLogSink, int>.identity();
  final _sinkFiltered = Map<VfLogSink, int>.identity();

  int lostFor(VfLogSink sink) => (_root ?? this)._sinkLoss[sink] ?? 0;
  int filteredFor(VfLogSink sink) => (_root ?? this)._sinkFiltered[sink] ?? 0;

  /// True within a sink's dispatch context, including awaited transport work.
  bool get isDispatching => Zone.current[_sinkWriteOriginZoneKey] != null;

  /// Number of writes declined when an individual sink queue was full.
  int get droppedWrites => _root?.droppedWrites ?? _droppedWrites;

  /// Binds safe diagnostic identifiers to a handle sharing this logger's sinks.
  VfLogger scoped({
    required String category,
    String? owner,
    String? operation,
    String? traceId,
  }) => VfLogger._scoped(
    this,
    category: category,
    owner: owner,
    operation: operation,
    traceId: traceId,
  );

  Future<void> debug(
    String label, {
    String? category,
    Map<String, Object?> fields = const {},
  }) => log(VfLogLevel.debug, category ?? 'app', label, fields: fields);

  Future<void> info(
    String label, {
    String? category,
    Map<String, Object?> fields = const {},
  }) => log(VfLogLevel.info, category ?? 'app', label, fields: fields);

  Future<void> warn(
    String label, {
    String? category,
    Map<String, Object?> fields = const {},
  }) => log(VfLogLevel.warning, category ?? 'app', label, fields: fields);

  Future<void> error(
    String label, {
    String? category,
    Map<String, Object?> fields = const {},
  }) => log(VfLogLevel.error, category ?? 'app', label, fields: fields);

  /// Logs a typed failure's safe code and context without exporting its prose.
  Future<void> failure(
    VfFailure failure, {
    String? category,
    String? operation,
  }) => _log(
    VfLogLevel.error,
    category ?? 'app',
    'failure',
    failure.context,
    operationId: operation,
    failureCode: failure.code,
  );

  Future<void> log(
    VfLogLevel level,
    String category,
    String message, {
    String? traceId,
    String? ownerId,
    String? operationId,
    Map<String, Object?> fields = const {},
  }) => _log(
    level,
    category,
    message,
    fields,
    traceId: traceId,
    ownerId: ownerId,
    operationId: operationId,
  );

  Future<void> _log(
    VfLogLevel level,
    String category,
    String message,
    Map<String, Object?> fields, {
    String? traceId,
    String? ownerId,
    String? operationId,
    String? failureCode,
  }) async {
    if (_disposed ||
        !enabled ||
        (eventWriter == null && level.index < minimum.index)) {
      return;
    }
    if (_root case final root?) {
      return root._log(
        level,
        _category ?? category,
        message,
        fields,
        traceId: traceId ?? _traceId,
        ownerId: _ownerId ?? ownerId,
        operationId: operationId ?? _operationId,
        failureCode: failureCode,
      );
    }
    if ((_mailboxes.isEmpty && eventWriter == null) ||
        (_allowedCategories != null &&
            !_allowedCategories.contains(category))) {
      return;
    }
    final reportFailure = Zone.current[this] != true;
    final VfLogRecord record;
    try {
      final safeCategory = _sanitizeId(category);
      if (safeCategory == null ||
          (_allowedCategories != null &&
              !_allowedCategories.contains(safeCategory))) {
        return;
      }
      final label = sanitizeText?.call(message) ?? message;
      final safeLabel =
          _builtInLabels.contains(label) || _declaredLabels.contains(label)
          ? label
          : _fallbackLabel;
      if (eventWriter case final writer?) {
        writer.record(
          category: safeCategory,
          severity: level.name,
          operation: 'log',
          traceId: traceId == null ? null : _sanitizeId(traceId),
          data: {
            for (final entry in fields.entries)
              if (!_metadataKeys.contains(entry.key) &&
                  entry.key != 'logName' &&
                  (failureCode == null || entry.key != 'code'))
                entry.key: entry.value,
            if (safeLabel != _fallbackLabel && isVfDiagnosticId(safeLabel))
              'logName': safeLabel,
            'ownerId': ?ownerId,
            'operationId': ?operationId,
            'code': ?failureCode,
          },
        );
        return;
      }
      final metadata = sanitizeVfDiagnosticFields({
        'ownerId': ?ownerId,
        'operationId': ?operationId,
        'code': ?failureCode,
      });
      // Combining non-empty maps replaces one brace with the joining comma.
      final metadataBytes = metadata.isEmpty
          ? 0
          : utf8.encode(jsonEncode(metadata)).length - 1;
      final safeFields = sanitizeVfDiagnosticFields(
        sanitizeFields?.call(fields) ?? fields,
        policy: fieldPolicy,
        maxBytes: _maxFieldBytes - metadataBytes,
        maxEntries: _maxFields - metadata.length,
        deniedKeys: {..._metadataKeys, if (failureCode != null) 'code'},
      );
      record = VfLogRecord(
        time: clock(),
        level: level,
        category: safeCategory,
        message: safeLabel,
        identity: _safeIdentity,
        traceId: traceId == null ? null : _sanitizeId(traceId),
        fields: {...metadata, ...safeFields},
      );
    } catch (error, stack) {
      if (reportFailure) unawaited(_report(error, stack));
      return;
    }

    _enqueue(record, reportFailure: reportFailure);
  }

  void _publishEvent(VfDiagnosticEvent event, VfLogLevel level) {
    if (_disposed || !enabled || isDispatching || _mailboxes.isEmpty) return;
    _enqueue(
      VfLogRecord(
        time: event.time,
        level: level,
        category: event.category,
        message: event.data['logName'] as String? ?? event.operation,
        identity: event.identity,
        traceId: event.traceId,
        fields: event.data,
        event: event,
      ),
      reportFailure: true,
    );
  }

  void _enqueue(VfLogRecord record, {required bool reportFailure}) {
    final event = record.event;
    for (final MapEntry(key: sink, value: mailbox) in _mailboxes.entries) {
      if (event != null && sink is! VfEventSink && event.operation != 'log') {
        continue;
      }
      if (event != null &&
          sink is VfEventSink &&
          !sink.policy.allows(
            record.level,
            event.category,
            event.operation,
            namespace: event.moduleId,
          )) {
        _increment(_sinkFiltered, sink);
        continue;
      }
      final limit = sink is VfEventSink ? sink.maxPending : maxPendingPerSink;
      if (mailbox.length > limit) {
        if (_droppedWrites < _maxDropCount) _droppedWrites++;
        _increment(_sinkLoss, sink);
        continue;
      }
      final start = mailbox.isEmpty;
      mailbox.addLast((record: record, reportFailure: reportFailure));
      if (start) {
        void drain() => unawaited(_drain(sink, mailbox));
        // Reentrant writes can otherwise restart idle mailboxes indefinitely
        // without any individual mailbox reaching its turn limit.
        final origin = Zone.current[_sinkWriteOriginZoneKey] as Zone?;
        if (origin == null) {
          scheduleMicrotask(drain);
        } else {
          // Restart from the dispatch zone instead of nesting sink zones.
          origin.run(() => Timer.run(drain));
        }
      }
    }
  }

  static void _increment(Map<VfLogSink, int> counters, VfLogSink sink) {
    final count = counters[sink] ?? 0;
    if (count < _maxDropCount) counters[sink] = count + 1;
  }

  String? _sanitizeId(String raw) {
    final value = sanitizeText?.call(raw) ?? raw;
    return isVfDiagnosticId(value) ? value : null;
  }

  VfDiagnosticIdentity? get _safeIdentity {
    final value = identity;
    return value != null && value.hasSafeIdentifiers ? value : null;
  }

  Future<void> _drain(VfLogSink sink, Queue<_PendingLog> mailbox) async {
    var remainingWrites = _maxWritesPerTurn;
    while (mailbox.isNotEmpty) {
      final reportFailure = mailbox.first.reportFailure;
      try {
        final result = runZoned(
          () => _write(sink, mailbox.first.record),
          zoneValues: {_sinkWriteOriginZoneKey: Zone.current},
        );
        if (result is Future<void>) await result;
      } catch (error, stack) {
        if (!_disposed) _increment(_sinkLoss, sink);
        if (reportFailure && sink is! VfEventSink) {
          unawaited(_report(error, stack));
        }
      }
      if (_disposed) return;
      mailbox.removeFirst();
      if (--remainingWrites == 0 && mailbox.isNotEmpty) {
        await Future<void>.delayed(Duration.zero);
        remainingWrites = _maxWritesPerTurn;
      }
    }
  }

  FutureOr<void> _write(VfLogSink sink, VfLogRecord record) {
    if (consoleText && sink is VfConsoleLogSink) {
      sink.writeLine(_formatConsoleText(record));
      return null;
    }
    return sink.write(record);
  }

  Future<void> _report(Object error, StackTrace stack) async {
    final reporter = onError;
    if (reporter == null || _reporting || _disposed) return;
    _reporting = true;
    try {
      final result = runZoned(
        () => reporter(error, stack),
        zoneValues: {this: true},
      );
      if (result is Future<void>) await result;
    } catch (_) {
      // The best-effort reporter is separate from the sink chain.
    } finally {
      _reporting = false;
    }
  }

  /// Stops new writes and releases queued records.
  ///
  /// Disposing a scoped handle leaves the shared logger available to its owner.
  /// An already-invoked sink manages the lifetime of its own write.
  void dispose() {
    _disposed = true;
    for (final MapEntry(key: sink, value: mailbox) in _mailboxes.entries) {
      for (var i = 0; i < mailbox.length; i++) {
        _increment(_sinkLoss, sink);
      }
      mailbox.clear();
    }
    if (_root == null) _mailboxes.clear();
  }
}

String _formatConsoleText(VfLogRecord record) {
  final time = record.time.toUtc().toIso8601String();
  final fields = {
    if (record.identity case final identity?) 'identity': identity.toJson(),
    'traceId': ?record.traceId,
    if (record.fields.isNotEmpty) 'fields': record.fields,
  };
  final details = fields.isEmpty ? '' : ' ${jsonEncode(fields)}';
  return '$time ${record.level.name} [${record.category}] '
      '${record.message}$details';
}
