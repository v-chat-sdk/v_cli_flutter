import 'dart:async';

import 'package:signals_flutter/signals_flutter.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'linked_cancellation.dart';
import 'vf_controller.dart';
import 'vf_signal.dart';

/// A controller-owned mutation that admits one submission at a time.
final class VfOwnedAction<Input> {
  VfOwnedAction._(this._owner, this._task)
    : _busy = _owner.ownSignal(vfSignal(false));

  final VfController _owner;
  final Future<void> Function(Input input, VfCancellationSignal cancellation)
  _task;
  final FlutterSignal<bool> _busy;
  bool _running = false;

  /// Reactive submission state for the active owner.
  ReadonlySignal<bool> get busy => _busy;

  /// Runs the mutation once and returns whether it succeeded while active.
  ///
  /// Duplicate submissions and inactive or retired runs return false. An
  /// active failure propagates to the caller and leaves admission available for
  /// another explicit submission.
  Future<bool> run(Input input) async {
    if (_running || !_owner.isActive) return false;
    _running = true;

    final operation = linkCancellation([
      _owner.cancellation,
      if (_owner.scope case final scope?) scope.cancellation,
    ]);
    final token = operation.token;
    final retired = Completer<bool>();
    final retirement = token.onCancel(() => retired.complete(false));

    try {
      _owner.writeIfActive(_busy, true);
      // A synchronous busy observer can retire the owner before the task starts.
      if (!_owner.isActive || token.isCancelled) return false;

      // The race observes producer errors even after retirement has settled run.
      final completed = await Future.any([
        retired.future,
        Future<void>.sync(() => _task(input, token)).then((_) => true),
      ]);
      return completed && _owner.isActive && !token.isCancelled;
    } catch (_) {
      if (!_owner.isActive || token.isCancelled) return false;
      rethrow;
    } finally {
      // Admission can close before the linked notification has been delivered.
      if (!_owner.isActive) token.cancel();
      unawaited(retirement.cancel());
      unawaited(operation.detach());
      _running = false;
      _owner.writeIfActive(_busy, false);
    }
  }
}

/// Submission helpers for controller-owned mutations.
extension VfOwnedActionOwnership on VfController {
  /// Creates a mutation with a fresh cooperative cancellation signal per run.
  VfOwnedAction<Input> ownedAction<Input>(
    Future<void> Function(Input input, VfCancellationSignal cancellation) task,
  ) => VfOwnedAction<Input>._(this, task);
}
