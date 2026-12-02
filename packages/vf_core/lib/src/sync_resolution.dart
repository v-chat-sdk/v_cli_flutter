part of '../vf_core.dart';

/// The restricted lookup and ownership context of a synchronous lazy.
final class VfSyncResolution {
  VfSyncResolution._(this._attempt);

  final VfResolution _attempt;

  /// Resolves a visible synchronous dependency without starting async work.
  T find<T extends Object>(VfKey<T> key) => _attempt.find(key);

  /// Resolves a declared capability whose selected binding is synchronous.
  T require<T extends Object>(VfCapabilityKey<T> key) =>
      _attempt._requireSyncCapability(key) as T;

  /// Registers an acquisition whose rollback must finish before lookup fails.
  T own<T extends Object>(T value, {required VfSyncDisposer<T> dispose}) {
    _attempt._requireActive();
    final scope = _attempt._scope;
    if (dispose is Future<void> Function(T)) {
      throw _asyncDisposalRequired(scope);
    }
    return _attempt.own(
      value,
      dispose: (item) => _runSyncDisposer(scope, dispose, item),
    );
  }
}

VfFailure _asyncDisposalRequired(VfScope scope) => scope._runtime._failure(
  'async_disposal_required',
  'dispose',
  'Use an asynchronous lazy for a disposer requiring asynchronous work.',
  {'scopeId': scope.id},
);

void _runSyncDisposer<T extends Object>(
  VfScope scope,
  VfSyncDisposer<T> dispose,
  T value,
) {
  // Dart's void return type also admits callbacks that return a Future.
  // Guard that boundary even for a callback whose static return hides it.
  final result = Function.apply(dispose, [value]);
  if (result is Future<Object?>) {
    unawaited(result.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    throw _asyncDisposalRequired(scope);
  }
}

extension on _OwnedResource {
  VfFailure? _disposeSynchronously() {
    // If a reentrant scope close is already disposing this acquisition, it
    // owns the cleanup and its completion. Never invoke the callback twice.
    if (_cleanup != null) return null;
    final completion = Completer<VfFailure?>();
    _cleanup = completion.future;
    final runtime = _scope._runtime;
    final enclosing =
        Zone.current[runtime._disposerZoneKey] as List<_OwnedResource>?;
    _inDisposer = true;
    VfFailure? failure;
    try {
      // The synchronous registration wrapper rejects asynchronous disposal.
      runZoned<void>(
        () => _disposer!(_value!),
        zoneValues: {
          runtime._disposerZoneKey: [...?enclosing, this],
        },
      );
    } catch (cause) {
      failure = runtime._failure(
        'disposal_failed',
        'dispose',
        'A disposer failed. Remaining eligible resources were still processed.',
        {
          'scopeId': _scope.id,
          'resourceId': id,
          if (cause is VfFailure && runtime._failures[cause] == true)
            'causeCode': cause.code,
        },
      );
    } finally {
      _inDisposer = false;
      _release();
      _scope._resources.remove(this);
      _scope._disposals++;
      if (failure != null) {
        _scope._disposalFailures++;
        runtime._record(
          'disposal_failed',
          scope: _scope,
          error: true,
          data: failure.context,
        );
      }
      completion.complete(failure);
    }
    return failure;
  }
}
