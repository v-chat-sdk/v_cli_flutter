import 'dart:async';

import 'package:signals_flutter/signals_flutter.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'vf_async_write_guard.dart';
import 'vf_controller.dart';
import 'vf_signal.dart';

/// Loads a value with cooperative cancellation.
typedef VfAsyncTask<T> = Future<T> Function(VfCancellationSignal cancellation);

/// Signals async state that only publishes the latest admitted attempt.
final class VfOwnedAsyncState<T> {
  VfOwnedAsyncState._(this._owner)
    : _state = _owner.ownSignal(
        vfSignal(
          AsyncState<T>.loading(),
          // Native async values can compare equal across different phases.
          equals: (previous, next) =>
              previous.runtimeType == next.runtimeType && previous == next,
        ),
      ),
      _guard = VfAsyncWriteGuard(controller: _owner) {
    _owner.ownDisposer(() {
      _last = null;
      _guard.invalidate();
    });
  }

  final VfController _owner;
  final FlutterSignal<AsyncState<T>> _state;
  final VfAsyncWriteGuard _guard;
  (VfAsyncTask<T>, Duration?)? _last;

  /// The current native loading, data, refreshing or error state.
  ReadonlySignal<AsyncState<T>> get state => _state;

  /// Starts [task] and supersedes any previous attempt. While refreshing,
  /// the previous data or error remains readable. An optional [timeout]
  /// cancels the producer's token and publishes a [TimeoutException] while
  /// the attempt is active.
  ///
  /// Returns whether this attempt published data. A retired or superseded
  /// attempt settles even if its producer does not cooperate with cancellation.
  Future<bool> runLatest(VfAsyncTask<T> task, {Duration? timeout}) {
    if (!_owner.isActive) return Future.value(false);
    if (timeout?.isNegative ?? false) {
      throw ArgumentError.value(timeout, 'timeout');
    }
    _last = (task, timeout);

    var publishedData = false;
    return _guard
        .runLatest<AsyncState<T>>(
          task: (token) async {
            final current = _state.peek();
            final loading = switch (current) {
              AsyncData(:final value) => AsyncState<T>.dataRefreshing(value),
              AsyncError(:final error, :final stackTrace) =>
                AsyncState<T>.errorRefreshing(error, stackTrace),
              _ => AsyncState<T>.loading(),
            };
            _owner.writeIfActive(_state, loading, cancellation: token);
            // A synchronous loading observer may start a newer attempt or retire
            // the owner before the producer has begun.
            if (!_owner.isActive || token.isCancelled) {
              throw StateError(
                'The async attempt was cancelled before starting.',
              );
            }
            try {
              return AsyncState<T>.data(await _awaitTask(task, token, timeout));
            } catch (error, stackTrace) {
              return AsyncState<T>.error(error, stackTrace);
            }
          },
          onValue: (outcome) {
            final wrote = _owner.writeIfActive(_state, outcome);
            publishedData = wrote && outcome.hasValue;
          },
        )
        .then((admitted) => admitted && publishedData);
  }

  /// Repeats the most recent task with its original timeout.
  Future<bool> retry() {
    final last = _last;
    if (last == null) return Future.value(false);
    return runLatest(last.$1, timeout: last.$2);
  }
}

/// Ownership helpers for native Signals async state.
extension VfAsyncStateOwnership on VfController {
  /// Creates a loading state owned by this controller.
  VfOwnedAsyncState<T> ownedAsyncState<T>() => VfOwnedAsyncState<T>._(this);
}

Future<T> _awaitTask<T>(
  VfAsyncTask<T> task,
  VfCancellationSignal token,
  Duration? timeout,
) async {
  final result = Completer<T>();
  final producerToken = timeout == null ? token : VfCancellationSignal();
  final cancellation = token.onCancel(() {
    if (!result.isCompleted) {
      producerToken.cancel();
      result.completeError(StateError('The async attempt was cancelled.'));
    }
  });
  final timer = timeout == null
      ? null
      : Timer(timeout, () {
          if (!result.isCompleted) {
            producerToken.cancel();
            result.completeError(
              TimeoutException('Async state task timed out.', timeout),
            );
          }
        });
  unawaited(
    Future<T>.sync(() => task(producerToken)).then<void>(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!result.isCompleted) result.completeError(error, stackTrace);
      },
    ),
  );
  try {
    return await result.future;
  } finally {
    timer?.cancel();
    unawaited(cancellation.cancel());
  }
}
