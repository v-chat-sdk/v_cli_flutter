import 'dart:async';

/// A cooperative cancellation signal with a synchronous fence for new work.
final class VfCancellationSignal {
  final Completer<void> _completion = Completer<void>();
  StreamController<void>? _listeners;

  bool get isCancelled => _completion.isCompleted;
  Future<void> get cancelled => _completion.future;

  /// Observes cancellation once and lets settled work detach its listener.
  ///
  /// The callback runs asynchronously. [isCancelled] fences new work
  /// immediately, including when subscribing after cancellation.
  StreamSubscription<void> onCancel(void Function() callback) {
    final stream = isCancelled
        ? Stream<void>.value(null)
        : (_listeners ??= StreamController<void>.broadcast()).stream;
    return stream.listen((_) => callback());
  }

  void cancel() {
    if (isCancelled) return;
    _completion.complete();
    final listeners = _listeners;
    _listeners = null;
    if (listeners != null) {
      listeners.add(null);
      unawaited(listeners.close());
    }
  }
}
