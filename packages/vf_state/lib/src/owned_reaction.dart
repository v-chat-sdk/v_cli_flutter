import 'dart:async';

import 'package:signals_flutter/signals_flutter.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'linked_cancellation.dart';
import 'vf_controller.dart';

/// A single replaceable stream subscription owned by a controller.
final class VfOwnedSubscription<T> {
  VfOwnedSubscription._(
    this._owner,
    void Function(T) onData,
    void Function(Object, StackTrace)? onError,
    void Function()? onDone,
  ) : _onData = onData,
      _onError = onError,
      _onDone = onDone {
    _registration = _owner.registerReactionCleanup(close);
    _lifetime = _ownerLifetime(_owner);
    _retirement = _lifetime.token.onCancel(() {
      // When physical disposal has started, the owner keeps its cleanup order.
      if (!_owner.isDisposed) close().ignore();
    });
  }

  final VfController _owner;
  late final VfControllerCleanupRegistration _registration;
  late final LinkedCancellation _lifetime;
  late final StreamSubscription<void> _retirement;
  void Function(T)? _onData;
  void Function(Object, StackTrace)? _onError;
  void Function()? _onDone;
  Stream<T>? _source;
  StreamSubscription<T>? _subscription;
  // These waits can be joined from a different Dart error zone.
  Future<_CleanupFailure?>? _attaching;
  Future<_CleanupFailure?>? _canceling;
  Future<_CleanupFailure?>? _closing;
  _CleanupFailure? _terminalCancellationFailure;
  int _epoch = 0;

  bool get _isActive => _owner.isActive && _onData != null;

  bool _admits(int epoch) => _isActive && epoch == _epoch;

  /// Cancels the current source before listening to [source].
  ///
  /// Replacing with the current source is a no-op. Concurrent replacements
  /// admit only the most recently requested binding. Closing the handle or
  /// retiring its owner prevents delivery even while cancellation is pending.
  Future<void> replace(Stream<T> source) async {
    if (!_isActive || identical(source, _source)) return;
    final epoch = ++_epoch;
    await _cancelCurrent();
    if (!_admits(epoch)) return;

    _source = source;
    final attaching = Completer<_CleanupFailure?>();
    final pending = _attaching = attaching.future;
    // A listener whose setup retires the owner can return a subscription
    // after close begins. Replacement and close wait for its cleanup.
    try {
      final subscription = source.listen(
        (value) {
          if (_admits(epoch)) _onData?.call(value);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!_admits(epoch)) return;
          final handler = _onError;
          if (handler == null) {
            Zone.current.handleUncaughtError(error, stackTrace);
          } else {
            handler(error, stackTrace);
          }
        },
        onDone: () {
          if (!_admits(epoch)) return;
          _epoch++;
          _subscription = null;
          _source = null;
          _onDone?.call();
        },
      );
      if (_admits(epoch)) {
        _subscription = subscription;
      } else {
        final canceled = _settleCancellation(
          Future<void>.sync(subscription.cancel),
        );
        attaching.complete(canceled);
        await _awaitCleanupResult(canceled);
      }
    } catch (_) {
      if (_admits(epoch)) _source = null;
      rethrow;
    } finally {
      if (!attaching.isCompleted) attaching.complete(null);
      if (identical(_attaching, pending)) _attaching = null;
    }
  }

  /// Stops delivery immediately and waits for subscription cleanup.
  ///
  /// Callers share the native cleanup and receive any failure in their own
  /// error zone.
  Future<void> close() =>
      _awaitCleanupResult(_closing ??= _settleCleanup(_close()));

  Future<void> _close() async {
    _epoch++;
    _onData = null;
    _onError = null;
    _onDone = null;
    await Future.wait([
      _cancelCurrent(),
      _retirement.cancel(),
      _lifetime.detach(),
    ]);
    final failure = _terminalCancellationFailure;
    if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
    _registration.release();
  }

  Future<void> _cancelCurrent() async {
    final previous = _subscription;
    _subscription = null;
    _source = null;
    if (previous == null) {
      final pending = _attaching ?? _canceling;
      if (pending != null) await _awaitCleanupResult(pending);
      return;
    }
    // Publish the outcome before calling into an external stream.
    final pending = _canceling = _settleCancellation(
      Future<void>.microtask(previous.cancel),
    );
    try {
      await _awaitCleanupResult(pending);
    } finally {
      if (identical(_canceling, pending)) _canceling = null;
    }
  }

  Future<_CleanupFailure?> _settleCancellation(
    Future<void> cancellation,
  ) async {
    final failure = await _settleCleanup(cancellation);
    if (failure != null && !_isActive) {
      // A newer disposer can delay this slot until after the native wait
      // clears. Keep the first terminal failure for the registered close.
      _terminalCancellationFailure ??= failure;
    }
    return failure;
  }
}

/// Signals-backed reactions whose resources belong to a [VfController].
extension VfOwnedReactions on VfController {
  /// Creates an initially unbound subscription handle.
  VfOwnedSubscription<T> ownedSubscription<T>(
    void Function(T value) onData, {
    void Function(Object error, StackTrace stackTrace)? onError,
    void Function()? onDone,
  }) => VfOwnedSubscription._(this, onData, onError, onDone);

  /// Creates a broadcast stream that sends the current [source] value to each
  /// listener. The bridge uses one native effect while it has listeners.
  ///
  /// The bridge releases its effect when the last listener detaches and ends
  /// on owner retirement. The source retains its own lifetime.
  /// An active owner's last cancellation waits for native teardown. When
  /// admission has closed, the owner receives any teardown failure.
  Stream<T> ownedSignalStream<T>(ReadonlySignal<T> source) {
    final listeners = <MultiStreamController<T>>{};
    VfControllerCleanupRegistration? registration;
    LinkedCancellation? lifetime;
    StreamSubscription<void>? retirement;
    EffectCleanup? unsubscribe;
    var detaching = false;

    List<MultiStreamController<T>> takeListeners() {
      final detached = listeners.toList();
      listeners.clear();
      return detached;
    }

    void closeListeners(
      List<MultiStreamController<T>> closing, [
      (Object, StackTrace)? failure,
    ]) {
      for (final target in closing) {
        if (isActive && failure != null) {
          target.addError(failure.$1, failure.$2);
        }
        unawaited(target.close());
      }
    }

    void detach() {
      if (lifetime == null) return;
      final oldUnsubscribe = unsubscribe;
      final oldRetirement = retirement;
      final oldLifetime = lifetime;
      unsubscribe = null;
      retirement = null;
      lifetime = null;
      registration = null;
      unawaited(oldRetirement?.cancel());
      unawaited(oldLifetime?.detach());
      detaching = true;
      try {
        oldUnsubscribe?.call();
      } finally {
        detaching = false;
      }
    }

    void retire() {
      final closing = takeListeners();
      try {
        detach();
      } finally {
        closeListeners(closing);
      }
    }

    void observe() {
      if (detaching || lifetime != null || listeners.isEmpty || !isActive) {
        return;
      }
      final owned = registration = registerReactionCleanup(retire);
      final linked = lifetime = _ownerLifetime(this);
      retirement = linked.token.onCancel(() {
        // Physical controller disposal already owns this cleanup and orders
        // it with the other resources. Admission-only retirement can act now.
        if (isDisposed || !identical(registration?.release, owned.release)) {
          return;
        }
        try {
          retire();
        } catch (error, stackTrace) {
          _retainCleanupFailure(owned, error, stackTrace);
          return;
        }
        owned.release();
      });
      try {
        unsubscribe = source.subscribe((value) {
          if (!isActive) return;
          for (final target in listeners) {
            target.add(value);
          }
        });
      } catch (error, stackTrace) {
        final closing = takeListeners();
        try {
          detach();
        } finally {
          closeListeners(closing, (error, stackTrace));
          if (isActive) {
            owned.release();
          } else {
            _retainCleanupFailure(owned, error, stackTrace);
          }
        }
      }
    }

    final stream = Stream<T>.multi((listener) {
      if (!isActive) {
        unawaited(listener.close());
        return;
      }
      listeners.add(listener);
      listener.onCancel = () async {
        if (!listeners.remove(listener) || listeners.isNotEmpty) return;
        // Allow the native effect to finish any callback currently on its
        // stack. The cancellation future is the teardown barrier.
        await Future<void>.microtask(() {
          final owned = registration;
          if (listeners.isNotEmpty || owned == null || isDisposed) return;
          try {
            detach();
          } catch (error, stackTrace) {
            closeListeners(takeListeners(), (error, stackTrace));
            if (!isActive) {
              _retainCleanupFailure(owned, error, stackTrace);
              return;
            }
            owned.release();
            rethrow;
          }
          owned.release();
          if (isActive) {
            observe();
          } else {
            closeListeners(takeListeners());
          }
        });
      };
      if (detaching) return;
      if (lifetime == null) {
        observe();
      } else if (unsubscribe != null) {
        // A listener joining during initial attachment receives the initial
        // broadcast from that attachment instead of its own snapshot.
        try {
          listener.add(source.peek());
        } catch (error, stackTrace) {
          listeners.remove(listener);
          closeListeners([listener], (error, stackTrace));
        }
      }
    }, isBroadcast: true);

    return stream.transform(
      StreamTransformer<T, T>.fromHandlers(
        handleData: (value, sink) {
          if (isActive) sink.add(value);
        },
        handleError: (error, stackTrace, sink) {
          if (isActive) sink.addError(error, stackTrace);
        },
      ),
    );
  }

  /// Runs [listener] with the latest value after [delay] of quiet.
  /// Calling the returned handle cancels pending delivery immediately. If
  /// called from the native effect, teardown finishes outside that effect
  /// and the controller reports any failure at disposal.
  /// Supply [dispatch] to defer delivery, for example to the next Flutter
  /// frame. Only the latest queued delivery can run, and it checks admission
  /// again immediately before calling [listener].
  EffectCleanup watchDebounced<T>(
    ReadonlySignal<T> source,
    Duration delay,
    void Function(T value) listener, {
    VfCancellationSignal? cancellation,
    bool fireImmediately = false,
    void Function(void Function() deliver)? dispatch,
  }) => _watchTimed(
    this,
    source,
    delay,
    listener,
    cancellation: cancellation,
    fireImmediately: fireImmediately,
    dispatch: dispatch,
    debounce: true,
    trailing: false,
  );

  /// Runs [listener] at most once per [window], starting with the leading
  /// value. With [trailing], the latest pending value can start a new window.
  /// Calling the returned handle cancels pending delivery immediately. If
  /// called from the native effect, teardown finishes outside that effect
  /// and the controller reports any failure at disposal.
  /// Supply [dispatch] to defer delivery, for example to the next Flutter
  /// frame. Only the latest queued delivery can run, and it checks admission
  /// again immediately before calling [listener].
  EffectCleanup watchThrottled<T>(
    ReadonlySignal<T> source,
    Duration window,
    void Function(T value) listener, {
    VfCancellationSignal? cancellation,
    bool fireImmediately = false,
    bool trailing = false,
    void Function(void Function() deliver)? dispatch,
  }) => _watchTimed(
    this,
    source,
    window,
    listener,
    cancellation: cancellation,
    fireImmediately: fireImmediately,
    dispatch: dispatch,
    debounce: false,
    trailing: trailing,
  );
}

LinkedCancellation _ownerLifetime(
  VfController owner, [
  VfCancellationSignal? external,
]) => linkCancellation([
  owner.cancellation,
  if (owner.scope case final scope?) scope.cancellation,
  ?external,
]);

EffectCleanup _watchTimed<T>(
  VfController owner,
  ReadonlySignal<T> source,
  Duration interval,
  void Function(T value) listener, {
  required VfCancellationSignal? cancellation,
  required bool fireImmediately,
  required void Function(void Function())? dispatch,
  required bool debounce,
  required bool trailing,
}) {
  if (interval.isNegative) throw ArgumentError.value(interval, 'interval');
  if (!owner.isActive || (cancellation?.isCancelled ?? false)) return () {};

  final lifetime = _ownerLifetime(owner, cancellation);
  EffectCleanup? unsubscribe;
  StreamSubscription<void>? retirement;
  Timer? timer;
  // A record of the pending value also works when a selected value is null.
  (T,)? pending;
  ({Object ticket, T value})? queued;
  var stopped = false;
  var inObservation = false;

  bool isAdmitted() =>
      !stopped && owner.isActive && !(cancellation?.isCancelled ?? false);

  void deliver(T value) {
    if (!isAdmitted()) return;
    if (dispatch == null) {
      untracked(() => listener(value));
      return;
    }
    final ticket = Object();
    queued = (ticket: ticket, value: value);
    dispatch(() {
      final next = queued;
      if (next == null || !identical(next.ticket, ticket)) return;
      queued = null;
      if (isAdmitted()) untracked(() => listener(next.value));
    });
  }

  void endWindow() {
    timer = null;
    final next = pending;
    pending = null;
    if (next == null || !isAdmitted()) return;
    if (!debounce) timer = Timer(interval, endWindow);
    deliver(next.$1);
  }

  Future<void>? detach() {
    if (stopped) return null;
    stopped = true;
    timer?.cancel();
    timer = null;
    pending = null;
    queued = null;
    unawaited(retirement?.cancel());
    retirement = null;
    unawaited(lifetime.detach());
    final nativeStop = unsubscribe;
    unsubscribe = null;
    if (nativeStop != null && inObservation) {
      // A failing unwatched hook must run after Signals has closed its batch.
      return Future<void>.microtask(nativeStop);
    }
    nativeStop?.call();
    return null;
  }

  final owned = owner.registerReactionCleanup(detach);
  void stop({bool reportToOwner = false}) {
    if (stopped) return;
    try {
      final detached = detach();
      if (detached != null) {
        final settled = _settleCleanup(detached).then((failure) {
          if (failure == null) owned.release();
          return failure;
        });
        owned.replace(() => _awaitCleanupResult(settled));
        return;
      }
    } catch (error, stackTrace) {
      if (reportToOwner || !owner.isActive) {
        _retainCleanupFailure(owned, error, stackTrace);
        return;
      }
      owned.release();
      rethrow;
    }
    owned.release();
  }

  void retire() {
    if (!owner.isDisposed) stop(reportToOwner: true);
  }

  retirement = lifetime.token.onCancel(retire);

  var seen = false;
  void acceptValue(T value) {
    final first = !seen;
    seen = true;
    if (!isAdmitted() || (first && !fireImmediately)) return;
    if (debounce) {
      queued = null;
      pending = (value,);
      timer?.cancel();
      timer = Timer(interval, endWindow);
    } else if (timer == null) {
      timer = Timer(interval, endWindow);
      deliver(value);
    } else if (trailing) {
      pending = (value,);
    }
  }

  try {
    unsubscribe = effect(() {
      inObservation = true;
      try {
        if (!isAdmitted()) return;
        final value = source.value;
        untracked(() => acceptValue(value));
      } finally {
        inObservation = false;
      }
    });
  } catch (_) {
    stop();
    rethrow;
  }
  if (!isAdmitted()) retire();
  return stop;
}

void _retainCleanupFailure(
  VfControllerCleanupRegistration registration,
  Object error,
  StackTrace stackTrace,
) {
  // The owner still owns this registration. Its normal disposal result
  // accounts for the failure once, even after logical retirement.
  registration.replace(() => Error.throwWithStackTrace(error, stackTrace));
}

typedef _CleanupFailure = (Object, StackTrace);

// Passing the failure as data lets owner disposal observe it even if native
// cleanup and controller disposal run in different Dart error zones.
Future<_CleanupFailure?> _settleCleanup(Future<void> cleanup) =>
    cleanup.then<_CleanupFailure?>(
      (_) => null,
      onError: (Object error, StackTrace stackTrace) => (error, stackTrace),
    );

Future<void> _awaitCleanupResult(Future<_CleanupFailure?> settlement) async {
  final failure = await settlement;
  if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
}
