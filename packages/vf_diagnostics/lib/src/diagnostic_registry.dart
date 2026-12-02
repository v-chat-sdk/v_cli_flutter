import 'package:vf_contracts/vf_contracts.dart';

import 'event_buffer.dart';
import 'redaction_policy.dart';
import 'snapshot_registry.dart';

part 'diagnostics.dart';
part 'diagnostics_config.dart';

/// Active bounded diagnostics registry owning events, snapshots, and redaction.
final class VfDiagnosticRegistry
    implements
        VfDiagnostics,
        VfRoleAwareDiagnosticReader,
        VfEventEmitterFactory {
  /// Uses `fallbackMinimum` when the policy has no matching minimum.
  /// The fallback defaults to [VfLogLevel.debug].
  VfDiagnosticRegistry({
    required this.identity,
    VfDiagnosticsConfig? config,
    VfRedactionPolicy? retentionPolicy,
    VfRedactionPolicy? exportPolicy,
    DateTime Function()? clock,
    this.retainEvents = true,
    this.onEvent,
    this.observability = const VfObservabilityPolicy(),
    this._fallbackMinimum = VfLogLevel.debug,
    this.canAdmit,
  }) : _clock = clock ?? DateTime.now {
    final effectiveConfig = config ?? VfDiagnosticsConfig();
    _approvedEvents = effectiveConfig.approvedEvents;
    final effectiveRetention =
        retentionPolicy ?? effectiveConfig.toRedactionPolicy();
    final effectiveExport = exportPolicy ?? effectiveRetention;

    _eventBuffer = VfEventBuffer(
      identity: identity,
      maxEvents: effectiveConfig.maxEvents,
      maxBufferBytes: effectiveConfig.maxBufferBytes,
      maxPageSize: effectiveConfig.maxPageSize,
      maxEnvelopeFieldLength: effectiveConfig.maxEnvelopeFieldLength,
      allowedDataKeys: effectiveConfig.allowedEventDataKeys,
      retentionPolicy: effectiveRetention,
      exportPolicy: effectiveExport,
      clock: _clock,
    );
    _snapshotRegistry = VfSnapshotRegistry(
      maxInspectors: effectiveConfig.maxInspectors,
      inspectorTimeout: effectiveConfig.inspectorTimeout,
      allowedNamespaces: effectiveConfig.allowedNamespaces,
      retentionPolicy: effectiveRetention,
      exportPolicy: effectiveExport,
    );
  }

  final DateTime Function() _clock;
  late final VfEventBuffer _eventBuffer;
  late final VfSnapshotRegistry _snapshotRegistry;
  late final Map<String, Set<String>> _approvedEvents;
  bool _isDisposed = false;

  /// Enables local history and inspector registration.
  final bool retainEvents;

  /// Receives one admitted record. The callback should only enqueue work.
  final void Function(VfDiagnosticEvent event)? onEvent;
  final VfObservabilityPolicy observability;
  final VfLogLevel _fallbackMinimum;
  final bool Function()? canAdmit;
  int _filteredEvents = 0;

  int get filteredEvents => _filteredEvents;

  @override
  final VfDiagnosticIdentity identity;

  @override
  bool get isEnabled => retainEvents;

  bool get isDisposed => _isDisposed;
  int get currentSequence => _eventBuffer.currentSequence;
  int get retainedEventCount => _eventBuffer.retainedEventCount;
  int get retainedBytes => _eventBuffer.retainedBytes;
  int get totalRecordedCount => _eventBuffer.totalRecordedCount;
  int get evictedEventCount => _eventBuffer.evictedEventCount;
  int get inspectorCount => _snapshotRegistry.inspectorCount;

  @override
  VfEventEmitter emitter(String namespace, {String? scopeId}) {
    if (!isVfDiagnosticId(namespace) || !observability.enabled) {
      return const VfEventEmitter.noop();
    }
    return VfEventEmitter(
      writer: this,
      namespace: namespace,
      scopeId: scopeId,
      accepts: (category, event, level) =>
          !_isDisposed &&
          _allowsHttpTrace(namespace, event) &&
          canAdmit?.call() != false &&
          (retainEvents || onEvent != null) &&
          _approvedEvents.containsKey('$namespace/$event') &&
          observability.allows(
            level,
            category,
            event,
            namespace: namespace,
            fallback: _fallbackMinimum,
          ),
    );
  }

  bool _allowsHttpTrace(String? namespace, String event) =>
      namespace != VfHttpTracePolicy.namespace ||
      (identity.role == VfDiagnosticRole.development &&
          identity.buildMode == VfDiagnosticBuildMode.debug &&
          _approvedEvents.containsKey('$namespace/$event'));

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const <String, Object?>{},
  }) {
    if (_isDisposed ||
        !_allowsHttpTrace(moduleId, operation) ||
        (!retainEvents && onEvent == null) ||
        canAdmit?.call() == false) {
      return;
    }
    final level = switch (severity) {
      'debug' => VfLogLevel.debug,
      'info' => VfLogLevel.info,
      'warning' => VfLogLevel.warning,
      'error' => VfLogLevel.error,
      _ => VfLogLevel.info,
    };
    if (!observability.allows(
      level,
      category,
      operation,
      namespace: moduleId,
      fallback: _fallbackMinimum,
    )) {
      _filteredEvents++;
      return;
    }
    final context = VfOperationContext.current;
    final approvedFields = moduleId == null || _approvedEvents.isEmpty
        ? null
        : _approvedEvents['$moduleId/$operation'];
    final event = _eventBuffer.record(
      retain: retainEvents,
      allowedKeys: approvedFields == null
          ? null
          : {
              ...approvedFields,
              if (context != null) ...{
                'operationId',
                'parentOperationId',
                'testRunId',
                'testCaseId',
              },
            },
      category: category,
      severity: severity,
      operation: operation,
      scopeId: scopeId,
      moduleId: moduleId,
      traceId: context?.traceId ?? traceId,
      data: context == null
          ? data
          : {
              ...data,
              'operationId': context.operationId,
              'parentOperationId': context.parentOperationId,
              'testRunId': context.testRunId,
              'testCaseId': context.testCaseId,
            },
    );
    onEvent?.call(event);
  }

  @override
  VfDiagnosticPage readEvents({
    required String sessionId,
    int after = 0,
    int limit = 50,
  }) =>
      _eventBuffer.readEvents(sessionId: sessionId, after: after, limit: limit);

  @override
  Future<VfDiagnosticSnapshot> snapshot() => _snapshotRegistry.capture(
    identity: identity,
    sequence: _eventBuffer.currentSequence,
    time: _clock().toUtc(),
  );

  @override
  VfDiagnosticEventPage readEventPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticEventFilter filter = const VfDiagnosticEventFilter(),
    VfDiagnosticCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) {
    if (_isDisposed || cancellation?.isCancelled == true) {
      throw StateError('Diagnostic event read interrupted.');
    }
    return _eventBuffer.readEventPage(
      identity: identity,
      filter: filter,
      cursor: cursor,
      limit: limit,
      maxBytes: maxBytes,
    );
  }

  @override
  Future<VfDiagnosticSnapshotPage> readSnapshotPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticSnapshotFilter filter = vfDiagnosticAllSnapshotSections,
    VfDiagnosticSnapshotCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) {
    if (_isDisposed || identity != this.identity) {
      throw StateError('Diagnostic session unavailable.');
    }
    return _snapshotRegistry.capturePage(
      identity: identity,
      sequence: currentSequence,
      time: _clock().toUtc(),
      filter: filter,
      cursor: cursor,
      limit: limit,
      maxBytes: maxBytes,
      cancellation: cancellation,
    );
  }

  @override
  VfInspectorRegistration registerInspector({
    required String namespace,
    required String ownerId,
    required VfSnapshotInspector inspector,
    Set<String> allowedKeys = const <String>{},
  }) {
    if (_isDisposed || !retainEvents) {
      return VfInspectorRegistration.noop(
        namespace: namespace,
        ownerId: ownerId,
      );
    }
    return _snapshotRegistry.registerInspector(
      namespace: namespace,
      ownerId: ownerId,
      inspector: inspector,
      allowedKeys: allowedKeys,
    );
  }

  @override
  int unregisterOwner(String ownerId) =>
      _snapshotRegistry.unregisterOwner(ownerId);

  @override
  void dispose() {
    if (_isDisposed) {
      return;
    }
    _isDisposed = true;
    _snapshotRegistry.clear();
    _eventBuffer.clear();
  }
}
