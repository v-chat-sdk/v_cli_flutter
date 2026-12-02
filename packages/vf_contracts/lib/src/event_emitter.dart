import 'cancellation_signal.dart';
import 'diagnostic_writer.dart';
import 'log_record.dart';
import 'operation_context.dart';
import 'vf_failure.dart';

enum VfObservedOutcome { ok, committed, rejected, unknown, failed, cancelled }

/// An optional, scoped bridge to application-approved instrumentation.
final class VfEventEmitter {
  const VfEventEmitter({
    required VfDiagnosticWriter this._writer,
    required String this._namespace,
    required bool Function(String, String, VfLogLevel) this._accepts,
    this._scopeId,
  });

  const VfEventEmitter.noop()
    : _writer = null,
      _namespace = null,
      _scopeId = null,
      _accepts = null;

  final VfDiagnosticWriter? _writer;
  final String? _namespace;
  final String? _scopeId;
  final bool Function(String, String, VfLogLevel)? _accepts;

  bool isEnabledFor(String category, String event, VfLogLevel level) {
    try {
      return _accepts?.call(category, event, level) ?? false;
    } on Object {
      return false;
    }
  }

  void emit({
    required String category,
    required String event,
    VfLogLevel level = VfLogLevel.info,
    Map<String, Object?> Function()? data,
  }) {
    if (!isEnabledFor(category, event, level)) return;
    try {
      _writer?.record(
        category: category,
        severity: level.name,
        operation: event,
        scopeId: _scopeId,
        moduleId: _namespace,
        data: data?.call() ?? const {},
      );
    } on Object {
      // An observational failure must not change an application's result.
    }
  }

  /// Measures a real asynchronous outcome and preserves the original result.
  Future<T> observe<T>({
    required String category,
    required String event,
    required Future<T> Function() action,
    VfCancellationSignal? cancellation,
    VfObservedOutcome Function(T)? outcome,
  }) {
    final success = isEnabledFor(category, event, VfLogLevel.info);
    final failure = isEnabledFor(category, event, VfLogLevel.error);
    if (!success && !failure) return action();
    final context = VfOperationContext.start(
      parent: VfOperationContext.current,
    );
    return context.run(() async {
      final elapsed = Stopwatch()..start();
      final T result;
      try {
        result = await action();
      } on Object catch (error) {
        final cancelled = cancellation?.isCancelled ?? false;
        emit(
          category: category,
          event: event,
          level: VfLogLevel.error,
          data: () => {
            'outcome': cancelled ? 'cancelled' : 'failed',
            'durationMs': elapsed.elapsedMilliseconds,
            if (error is VfFailure) 'errorCode': error.code,
          },
        );
        rethrow;
      }
      try {
        emit(
          category: category,
          event: event,
          data: () => {
            'outcome': (outcome?.call(result) ?? VfObservedOutcome.ok).name,
            'durationMs': elapsed.elapsedMilliseconds,
          },
        );
      } on Object {
        // A provider's optional outcome classifier cannot veto its result.
      }
      return result;
    });
  }
}

/// Builds emitters bound to the runtime's approved event catalog.
abstract interface class VfEventEmitterFactory {
  VfEventEmitter emitter(String namespace, {String? scopeId});
}
