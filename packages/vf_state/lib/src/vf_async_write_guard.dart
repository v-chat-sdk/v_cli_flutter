import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

import 'linked_cancellation.dart';
import 'vf_controller.dart';

/// Explicit latest-wins async write guard that cancels superseded work and
/// suppresses stale writes after cancellation or controller disposal.
final class VfAsyncWriteGuard {
  /// Creates a guard optionally bound to a [_controller] and [_cancellation].
  VfAsyncWriteGuard({this._controller, this._cancellation});

  final VfController? _controller;
  final VfCancellationSignal? _cancellation;
  int _epoch = 0;
  LinkedCancellation? _active;

  /// Monotonic counter incremented on every [runLatest] or [invalidate].
  int get epoch => _epoch;

  /// Whether the bound controller and cancellation signal remain active.
  bool get isActive =>
      (_controller?.isActive ?? true) && !(_cancellation?.isCancelled ?? false);

  /// Cancels any currently active operation and invalidates pending writes.
  void invalidate() {
    _epoch++;
    _stopActive();
  }

  /// Starts a latest-wins async [task], cancelling any earlier in-flight task.
  Future<bool> runLatest<T>({
    required Future<T> Function(VfCancellationSignal cancellation) task,
    required void Function(T value) onValue,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) async {
    if (!isActive) {
      return false;
    }
    final runEpoch = ++_epoch;
    _stopActive();
    final controller = _controller;
    final operation = linkCancellation([
      if (controller != null) controller.cancellation,
      if (controller?.scope case final scope?) scope.cancellation,
      ?_cancellation,
    ]);
    final token = operation.token;
    _active = operation;
    try {
      final result = await task(token);
      if (!_isCurrent(runEpoch, token)) {
        return false;
      }
      onValue(result);
      return true;
    } catch (error, stackTrace) {
      if (!_isCurrent(runEpoch, token)) {
        return false;
      }
      if (onError != null) {
        onError(error, stackTrace);
        return false;
      }
      rethrow;
    } finally {
      await operation.detach();
      if (identical(_active?.token, token)) _active = null;
    }
  }

  bool _isCurrent(int runEpoch, VfCancellationSignal token) =>
      isActive && !token.isCancelled && runEpoch == _epoch;

  void _stopActive() {
    final active = _active;
    if (active == null) return;
    _active = null;
    active.token.cancel();
    unawaited(active.detach());
  }
}
