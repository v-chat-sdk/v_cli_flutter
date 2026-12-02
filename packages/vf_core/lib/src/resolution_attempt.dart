part of '../vf_core.dart';

/// The dependency and cancellation context of one creator or readiness callback.
final class VfResolution {
  VfResolution._(
    this._scope,
    this._binding,
    this._moduleId, {
    this._syncParent,
  });

  final VfScope _scope;
  final _Binding? _binding;
  final String? _moduleId;
  VfResolution? _syncParent;
  final cancellation = VfCancellationSignal();
  final _waiters = <_ResolutionWaiter>{};
  final _outgoing = <_ResolutionWaiter, VfResolution>{};
  final _parents = <VfResolution, int>{};
  final _dependencies = <_OwnedResource>{};
  final _acquisitions = <_OwnedResource>{};
  bool _accepting = true;
  Future<List<VfFailure>>? _rollbackFuture;

  /// The lifetime owner for creating child scopes and wiring cancellation.
  ///
  /// Use [resolve] for dependencies needed by this callback so VF records
  /// dependency ownership, visibility and disposal order.
  VfScope get scope => _scope;

  String get scopeId => _scope.id;
  bool get _active =>
      _accepting &&
      _scope.isOpen &&
      !cancellation.isCancelled &&
      (_binding?.definition._factory != true ||
          _waiters.any((waiter) => waiter._eligible));
  bool get _callerOwned => _binding?.definition.ownership == VfOwnership.caller;

  Future<T> resolve<T extends Object>(
    VfKey<T> key, {
    VfCancellationSignal? cancellation,
  }) => _scope._resolve<T>(key, from: this, cancellation: cancellation);

  /// Resolves a synchronous dependency and records its ownership edge.
  T find<T extends Object>(VfKey<T> key) =>
      _scope._findSync(key, from: this) as T;

  /// Resolves an explicitly selected capability through its declaring owner.
  Future<T> require<T extends Object>(
    VfCapabilityKey<T> key, {
    VfCancellationSignal? cancellation,
  }) async {
    _requireActive();
    final binding = _scope._runtime._capabilityBinding(
      key,
      moduleId: _moduleId,
    );
    return _scope._resolve<T>(
      binding.definition.key,
      from: this,
      cancellation: cancellation,
      selected: binding,
    );
  }

  Object _requireSyncCapability(VfCapabilityKey<Object> key) {
    _requireActive();
    final binding = _scope._runtime._capabilityBinding(
      key,
      moduleId: _moduleId,
    );
    try {
      _scope._requireSync(binding);
      return _scope._resolveSyncBinding(binding, from: this).value;
    } on VfFailure catch (failure) {
      _scope._recordResolutionIssue(failure);
      rethrow;
    }
  }

  /// Registers a completed acquisition for rollback if this creation fails.
  T own<T extends Object>(T value, {required VfResourceDisposer<T> dispose}) {
    _requireActive();
    if (_callerOwned) throw _lifetimeFailure();
    final resource = _scope._own(value, (object) => dispose(object as T), {
      ..._dependencies,
    }, explicitTransfer: true);
    _acquisitions.add(resource);
    _dependencies.add(resource);
    return value;
  }

  void _requireActive() {
    if (!_active) throw _scope._cancelled();
  }

  VfFailure _lifetimeFailure() => _scope._runtime._failure(
    'invalid_lifetime',
    'resolve',
    'A caller-owned result cannot depend on a VF-managed disposable.',
    {
      'scopeId': scopeId,
      if (_binding case final binding?) 'bindingId': binding.id,
    },
  );

  void _receive(
    Set<_OwnedResource> resources,
    Set<_OwnedResource> acquisitions,
  ) {
    if (_callerOwned && resources.isNotEmpty) throw _lifetimeFailure();
    _dependencies.addAll(resources);
    _acquisitions.addAll(acquisitions);
  }

  void _link(_ResolutionWaiter waiter, VfResolution target) {
    _outgoing[waiter] = target;
    target._parents.update(this, (count) => count + 1, ifAbsent: () => 1);
  }

  void _unlink(_ResolutionWaiter waiter, VfResolution target) {
    _outgoing.remove(waiter);
    final count = target._parents[this]!;
    if (count == 1) {
      target._parents.remove(this);
    } else {
      target._parents[this] = count - 1;
    }
  }

  void _checkCycle(VfResolution target) {
    final sharedPath = _attemptPath(
      target,
      (node) => identical(node, this),
      (node) => node._outgoing.values,
    );
    final recursivePath = _attemptPath(
      this,
      (node) =>
          node._binding?.id == target._binding?.id &&
          node._scope == target._scope,
      (node) => [...node._parents.keys, ?node._syncParent],
    );
    final path = sharedPath == null
        ? recursivePath == null
              ? null
              : [...recursivePath.reversed, target]
        : [this, ...sharedPath];
    if (path == null) return;
    throw _scope._runtime._failure(
      'resolution_cycle',
      'resolve',
      'Remove a dependency from the reported resolution cycle.',
      {
        'path': List.unmodifiable(
          path.map(
            (node) => Map<String, Object?>.unmodifiable({
              'scopeId': node.scopeId,
              if (node._binding case final binding?) ...{
                'bindingId': binding.id,
                ...binding.definition.key._metadata,
              },
            }),
          ),
        ),
      },
    );
  }

  void _start() {
    _scope._attempts.add(this);
    _scope._pending++;
    unawaited(_run());
  }

  void _stop() {
    _accepting = false;
    for (final waiter in _outgoing.keys.toList()) {
      waiter._cancel();
    }
  }

  void _cancel() {
    if (cancellation.isCancelled) return;
    cancellation.cancel();
    _stop();
    if (_scope.isOpen && _acquisitions.isNotEmpty) {
      // Schedule rollback after the cancellation fence. A simultaneous scope
      // close can then share the acquired resources' existing cleanup futures.
      unawaited(
        Future.microtask(() async {
          if (_scope.isOpen) await _rollback();
        }),
      );
    } else if (!_scope.isOpen) {
      _acquisitions.clear();
      _dependencies.clear();
    }
  }

  _ResolutionValue _runSync() {
    final binding = _binding!;
    final definition = binding.definition;
    final runtime = _scope._runtime;
    _scope._attempts.add(this);
    _scope._pending++;
    try {
      final value = runtime._invokeCreator(
        this,
        () => definition._syncCreate!(VfSyncResolution._(this)),
      );
      _stop();
      _scope._creations++;
      final disposer = definition._syncDisposer(_scope);
      if (!_scope.isOpen || cancellation.isCancelled) {
        if (disposer == null) {
          runtime._record(
            'late_result_discarded',
            scope: _scope,
            moduleId: _moduleId,
          );
        } else {
          _disposeLateSync(value, disposer);
        }
        throw _scope._cancelled();
      }
      final owned = disposer == null
          ? null
          : _scope._own(value, disposer, {..._dependencies});
      final result = (
        value: value,
        resources: owned == null ? {..._dependencies} : {owned},
      );
      _scope._singletons[binding.id] = result;
      return result;
    } catch (cause, stack) {
      _stop();
      final primary = runtime._normalize(cause, 'resolve');
      final cleanup = <VfFailure>[];
      if (_scope.isOpen) {
        for (final resource in _acquisitions.toList().reversed) {
          if (resource._disposeSynchronously() case final failure?) {
            cleanup.add(failure);
          }
        }
      }
      Error.throwWithStackTrace(
        _creationFailureWithCleanup(primary, cleanup),
        stack,
      );
    } finally {
      _scope._pending--;
      _forget();
    }
  }

  void _disposeLateSync(Object value, VfResourceDisposer<Object> disposer) {
    final runtime = _scope._runtime;
    VfFailure? failure;
    String outcome;
    try {
      failure = runtime
          ._claim(_scope, value, disposer, {})
          ._disposeSynchronously();
      outcome = failure == null
          ? 'late_result_disposed'
          : 'late_cleanup_failed';
    } on VfFailure catch (error) {
      failure = error;
      outcome = 'late_ownership_conflict';
    }
    runtime._record(
      outcome,
      scope: _scope,
      moduleId: _moduleId,
      error: failure != null,
      data: {
        'ownership': VfOwnership.scope.name,
        if (failure != null) 'code': failure.code,
      },
    );
  }

  Future<void> _run() async {
    final definition = _binding!.definition;
    Object value;
    try {
      final runtime = _scope._runtime;
      value = definition._exactKeyType
          ? (await runtime._invokeCreator(
              this,
              () => definition._createAsyncValue(this),
            )).value
          : await runtime._invokeCreator(this, () => definition._create!(this));
    } catch (cause, stack) {
      _scope._pending--;
      await _reject(cause, stack);
      return;
    }
    _scope._pending--;
    try {
      await _publish(value);
    } catch (cause, stack) {
      await _reject(cause, stack);
    }
  }

  Future<void> _initializeModule(
    FutureOr<void> Function(VfResolution) initialize,
  ) async {
    try {
      await _scope._runtime._invokeCreator(this, () => initialize(this));
      _stop();
    } catch (cause, stack) {
      _stop();
      final failure = await _creationFailure(cause, 'startup');
      Error.throwWithStackTrace(failure, stack);
    } finally {
      _forget();
    }
  }

  Future<void> _publish(Object value) async {
    _stop();
    _scope._creations++;
    final definition = _binding!.definition;
    final disposer = definition._disposer;
    if (!_scope.isOpen ||
        cancellation.isCancelled ||
        (definition._factory && !_waiters.any((waiter) => waiter._eligible))) {
      for (final waiter in _waiters.toList()) {
        waiter._cancel();
      }
      await _disposeLate(value, disposer);
      if (_scope.isOpen) await _rollback();
      _forget();
      return;
    }

    if (!definition.key._accepts(value)) {
      if (disposer != null) {
        _acquisitions.add(_scope._own(value, disposer, {..._dependencies}));
      }
      throw _scope._runtime._failure(
        'registration_result_invalid',
        'resolve',
        'Return a value whose type matches the registration key.',
        {'bindingId': _binding.id, ...definition.key._metadata},
      );
    }

    _OwnedResource? owned;
    _OwnedResource? handoff;
    if (disposer != null) {
      if (_callerOwned) {
        handoff = _scope._runtime._claim(_scope, value, disposer, {});
      } else {
        owned = _scope._own(value, disposer, {..._dependencies});
        _acquisitions.add(owned);
      }
    }
    final result = (
      value: value,
      resources: owned == null ? {..._dependencies} : {owned},
    );

    if (!definition._factory) {
      _scope._singletons[_binding.id] = result;
      _scope._shared.remove(_binding.id);
      for (final waiter in _waiters.toList()) {
        waiter._deliver(result, const {});
      }
    } else {
      final delivered = _waiters.toList().first._deliver(
        result,
        _acquisitions,
        callerHandoff: handoff,
        rollbackOnRejection: true,
      );
      if (!delivered) {
        await handoff?._dispose();
        await _rollback();
      }
    }
    _forget();
  }

  Future<void> _disposeLate(
    Object value,
    VfResourceDisposer<Object>? dispose,
  ) async {
    final runtime = _scope._runtime;
    final ownership = _binding!.definition.ownership;
    String outcome = 'late_result_discarded';
    VfFailure? failure;
    if (dispose != null) {
      try {
        final resource = runtime._claim(_scope, value, dispose, {});
        failure = await resource._dispose();
        outcome = failure == null
            ? 'late_result_disposed'
            : 'late_cleanup_failed';
      } on VfFailure catch (error) {
        failure = error;
        outcome = 'late_ownership_conflict';
      }
    }
    runtime._record(
      outcome,
      scope: _scope,
      moduleId: _moduleId,
      error: failure != null,
      data: {
        'ownership': ownership.name,
        if (failure != null) 'code': failure.code,
      },
    );
  }

  Future<void> _reject(Object cause, StackTrace stack) async {
    _stop();
    final late = !_scope.isOpen || cancellation.isCancelled;
    final failure = await _creationFailure(cause, 'resolve');
    if (late || !_scope.isOpen || cancellation.isCancelled) {
      for (final waiter in _waiters.toList()) {
        waiter._cancel();
      }
      _scope._runtime._record(
        'late_initialization_failed',
        scope: _scope,
        moduleId: _moduleId,
        error: true,
        data: {'code': failure.code},
      );
    } else {
      for (final waiter in _waiters.toList()) {
        waiter._fail(failure, stack);
      }
    }
    _forget();
  }

  Future<VfFailure> _creationFailure(Object cause, String operation) async {
    final primary = _scope._runtime._normalize(cause, operation);
    final cleanup = _scope.isOpen ? await _rollback() : const <VfFailure>[];
    return _creationFailureWithCleanup(primary, cleanup);
  }

  VfFailure _creationFailureWithCleanup(
    VfFailure primary,
    List<VfFailure> cleanup,
  ) {
    _scope._initFailures++;
    final runtime = _scope._runtime;
    runtime._record(
      'initialization_failed',
      scope: _scope,
      moduleId: _moduleId,
      error: true,
      data: {'code': primary.code},
    );
    if (cleanup.isEmpty) return primary;
    return runtime._failure(primary.code, primary.operation, primary.message, {
      ...primary.context,
      'rollbackFailures': _cleanupContexts(cleanup),
    });
  }

  Future<List<VfFailure>> _rollback() =>
      _rollbackFuture ??= _disposeResources(_acquisitions);

  void _forget() {
    if (_binding case final binding?) {
      if (identical(_scope._shared[binding.id], this)) {
        _scope._shared.remove(binding.id);
      }
    }
    _scope._attempts.remove(this);
    _syncParent = null;
    _acquisitions.clear();
    _dependencies.clear();
    _rollbackFuture = null;
  }
}

List<VfResolution>? _attemptPath(
  VfResolution start,
  bool Function(VfResolution) matches,
  Iterable<VfResolution> Function(VfResolution) links,
) {
  final visited = <VfResolution>{};
  List<VfResolution>? visit(VfResolution node) {
    if (!visited.add(node)) return null;
    if (matches(node)) return [node];
    for (final neighbor in links(node)) {
      final path = visit(neighbor);
      if (path != null) return [node, ...path];
    }
    return null;
  }

  return visit(start);
}
