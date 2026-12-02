part of '../vf_flutter.dart';

final class _FlutterDiagnosticWriter
    implements VfDiagnosticWriter, VfEventEmitterFactory {
  _FlutterDiagnosticWriter(VfDiagnosticsConfig config, this._observer)
    : _allowedKeys = config.allowedEventDataKeys,
      _policy = config.toRedactionPolicy();

  final VfDiagnosticWriter? _observer;
  final Set<String> _allowedKeys;
  final VfRedactionPolicy _policy;
  VfDiagnostics? _registry;

  Map<String, Object?> _sanitize(Map<String, Object?> data) =>
      _policy.sanitize(data, allowedKeys: _allowedKeys);

  String _sanitizeLogText(String text) =>
      _policy.sanitize({'text': text})['text'] as String? ?? '[REDACTED]';

  @override
  VfEventEmitter emitter(String namespace, {String? scopeId}) {
    final registry = _registry;
    return registry is VfEventEmitterFactory
        ? (registry as VfEventEmitterFactory).emitter(
            namespace,
            scopeId: scopeId,
          )
        : const VfEventEmitter.noop();
  }

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    final registry = _registry;
    if (registry != null) {
      runZonedGuarded(
        () => registry.record(
          category: category,
          severity: severity,
          operation: operation,
          scopeId: scopeId,
          moduleId: moduleId,
          traceId: traceId,
          data: data,
        ),
        (_, _) {},
      );
    }
    final observer = _observer;
    if (observer != null && severity == 'error') {
      runZonedGuarded(
        () => observer.record(
          category: category,
          severity: severity,
          operation: operation,
          scopeId: scopeId,
          data: _sanitize(data),
        ),
        (_, _) {},
      );
    }
  }

  void failure(String operation, String code, [VfScope? scope]) => record(
    category: 'flutter',
    severity: 'error',
    operation: operation,
    scopeId: scope?.id,
    data: {'code': code},
  );
}

Future<void> _closeFromWidget(
  VfScope scope,
  _FlutterDiagnosticWriter? writer,
) async {
  try {
    await scope.close();
  } on Object {
    _reportAsyncFailure(writer, scope, 'shutdown_failed', 'cleanup_failed');
  }
}

void _reportAsyncFailure(
  _FlutterDiagnosticWriter? writer,
  VfScope scope,
  String operation,
  String code,
) {
  writer?.failure(operation, code, scope);
  FlutterError.reportError(
    FlutterErrorDetails(
      exception: VfFailure(
        code: code,
        operation: operation,
        message: 'A VF lifecycle callback failed. Check its implementation.',
      ),
      library: 'vf_flutter',
    ),
  );
}
