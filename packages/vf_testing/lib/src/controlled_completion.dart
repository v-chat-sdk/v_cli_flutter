import 'dart:async';

/// Deterministic async gate for controlling completion and failure ordering.
final class ControlledCompletion<T> {
  final Completer<T> _result = Completer<T>();
  final Completer<void> _started = Completer<void>();
  int _startCount = 0;

  Future<T> get future => _result.future;
  Future<void> get started => _started.future;
  bool get isStarted => _startCount > 0;
  bool get isCompleted => _result.isCompleted;
  int get startCount => _startCount;

  /// Marks an operation as started and returns its controlled [future].
  Future<T> start() {
    _startCount++;
    if (!_started.isCompleted) {
      _started.complete();
    }
    return _result.future;
  }

  /// Completes [future] with [value].
  void complete([FutureOr<T>? value]) {
    if (_result.isCompleted) {
      throw StateError('ControlledCompletion has already completed.');
    }
    _result.complete(value);
  }

  /// Completes [future] with [error].
  void completeError(Object error, [StackTrace? stackTrace]) {
    if (_result.isCompleted) {
      throw StateError('ControlledCompletion has already completed.');
    }
    _result.completeError(error, stackTrace);
  }
}
