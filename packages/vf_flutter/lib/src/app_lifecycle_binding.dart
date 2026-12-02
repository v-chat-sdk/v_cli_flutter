part of '../vf_flutter.dart';

/// Flutter lifecycle notifications observe an app without owning its scope.
final class _AppLifecycleBinding {
  _AppLifecycleBinding(this.scope, this.writer, this.onStateChange) {
    _listener = AppLifecycleListener(onStateChange: _notify);
  }

  final VfScope scope;
  final _FlutterDiagnosticWriter writer;
  final FutureOr<void> Function(AppLifecycleState) onStateChange;
  late final AppLifecycleListener _listener;

  void dispose() => _listener.dispose();

  void _notify(AppLifecycleState state) {
    if (!scope.isOpen) return;
    writer.record(
      category: 'flutter',
      severity: 'debug',
      operation: 'lifecycle_changed',
      scopeId: scope.id,
      data: {'state': state.name},
    );
    unawaited(_invoke(state));
  }

  Future<void> _invoke(AppLifecycleState state) async {
    try {
      await onStateChange(state);
    } on Object {
      _reportAsyncFailure(
        writer,
        scope,
        'lifecycle_callback_failed',
        'lifecycle_callback_failed',
      );
    }
  }
}
