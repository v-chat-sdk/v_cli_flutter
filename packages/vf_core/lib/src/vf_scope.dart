part of '../vf_core.dart';

/// An explicit lifetime boundary with immutable binding declarations.
final class VfScope {
  VfScope._(this._runtime, this.parent)
    : id = _runtime._id('scope'),
      operationContext = VfOperationContext.current ?? parent?.operationContext;

  final VfRuntime _runtime;
  final VfScope? parent;

  /// Correlation captured on scope creation for later lifecycle callbacks.
  final VfOperationContext? operationContext;

  /// The optional observer used by resources owned by this scope.
  VfDiagnosticWriter? get diagnosticWriter => _runtime._diagnostics;

  /// The root of this scope's runtime, including after close.
  VfScope get root => _runtime.root;

  final String id;
  final _children = <VfScope>{};
  final _bindings = <VfKey<Object>, _Binding>{};
  final _singletons = <String, _ResolutionValue>{};
  final _shared = <String, VfResolution>{};
  final _attempts = <VfResolution>{};
  final _waiters = <_ResolutionWaiter>{};
  final _resources = <_OwnedResource>{};
  Queue<Map<String, Object?>>? _history;
  final cancellation = VfCancellationSignal();
  List<Map<String, Object?>> _closedBindings = const [];

  Completer<void>? _closing;
  late final Zone _closingZone;
  Expando<Future<void>>? _closeProjections;
  Completer<void>? _closeSettlement;
  Set<(_OwnedResource, VfScope)>? _closeWaits;
  bool _admissionFenced = false;
  VfSessionAuthority<Object>? _sessionAuthority;
  VfSessionGeneration? _sessionGeneration;
  bool _closeStarted = false;
  bool _closed = false;
  int _pending = 0;
  int _creations = 0;
  int _disposals = 0;
  int _initFailures = 0;
  int _disposalFailures = 0;

  /// Whether this scope and its owners still accept new work.
  ///
  /// Use [closeAdmission] to stop subtree work while acquired resources
  /// remain available for physical cleanup.
  bool get isOpen =>
      _closing == null && !cancellation.isCancelled && (parent?.isOpen ?? true);

  /// Opens a distinct child and validates its declarations before activation.
  VfScope openChild({
    Iterable<VfRegistration<Object>> registrations = const [],
  }) {
    _requireOpen('open_child');
    final child = VfScope._(_runtime, this);
    child._bind(registrations);
    child._validatePrerequisites();
    // A caller-supplied declarations iterable can close the parent during iteration.
    _requireOpen('open_child');
    child._installValues();
    _children.add(child);
    _runtime._record('scope_opened', scope: child);
    return child;
  }

  /// Resolves the nearest visible binding from this scope.
  Future<T> resolve<T extends Object>(
    VfKey<T> key, {
    VfCancellationSignal? cancellation,
  }) => _resolve<T>(
    key,
    cancellation: cancellation,
    from: _runtime._currentCanonicalAttempt,
  );

  /// Resolves the nearest visible value or synchronous lazy.
  ///
  /// An asynchronous declaration always requires [findAsync], even when warm.
  T find<T extends Object>(VfKey<T> key) =>
      _findSync(key, from: _runtime._currentCanonicalAttempt) as T;

  /// Resolves either activation kind using the same scope and instance as [find].
  Future<T> findAsync<T extends Object>(
    VfKey<T> key, {
    VfCancellationSignal? cancellation,
  }) => resolve(key, cancellation: cancellation);

  /// Checks visibility without activating the binding.
  bool isRegistered<T extends Object>(VfKey<T> key) =>
      isOpen && _find(key, null) != null;

  /// Transfers an already acquired resource to this open scope.
  T own<T extends Object>(T value, {required VfResourceDisposer<T> dispose}) {
    _requireOpen('acquire');
    _own(value, (object) => dispose(object as T), {}, explicitTransfer: true);
    return value;
  }

  VfScopeSnapshot snapshot() => VfScopeSnapshot._(this);

  /// Captures attached scopes breadth-first and each owner's local declarations.
  ///
  /// Both limits apply across the entire read and are capped by the runtime's
  /// snapshotLimit. Closed children detach after cleanup. Reading a closed
  /// scope directly returns its final scope row and no live declarations.
  VfScopeTreeSnapshot snapshotTree({
    int maxScopes = 16,
    int maxRegistrations = 16,
  }) {
    RangeError.checkNotNegative(maxScopes, 'maxScopes');
    RangeError.checkNotNegative(maxRegistrations, 'maxRegistrations');
    final scopeLimit = maxScopes.clamp(0, _runtime._snapshotLimit);
    final registrationLimit = maxRegistrations.clamp(
      0,
      _runtime._snapshotLimit,
    );
    final pending = <(VfScope, bool)>[if (scopeLimit > 0) (this, isOpen)];
    final scopes = <Map<String, Object?>>[];
    final registrations = <Map<String, Object?>>[];
    var scopesTruncated = scopeLimit == 0;
    var registrationsTruncated = false;

    for (var index = 0; index < pending.length; index++) {
      final (scope, open) = pending[index];
      scopes.add(
        Map.unmodifiable({
          'scopeId': scope.id,
          'parentId': scope.parent?.id,
          'state': scope._closed
              ? 'closed'
              : open
              ? 'open'
              : 'closing',
          'activeResourceCount': scope._resources.length,
          'pendingCreations': scope._pending,
        }),
      );
      final room = registrationLimit - registrations.length;
      if (scope._bindings.length > room) registrationsTruncated = true;
      for (final binding in scope._bindings.values.take(room)) {
        registrations.add(
          _registrationMetadata(
            binding,
            scope._bindingState(binding.id, open: open),
          ),
        );
      }

      final childRoom = scopeLimit - pending.length;
      if (scope._children.length > childRoom) scopesTruncated = true;
      for (final child in scope._children.take(childRoom)) {
        pending.add((
          child,
          open && child._closing == null && !child.cancellation.isCancelled,
        ));
      }
    }
    return (
      scopes: List.unmodifiable(scopes),
      registrations: List.unmodifiable(registrations),
      scopesTruncated: scopesTruncated,
      registrationsTruncated: registrationsTruncated || scopesTruncated,
    );
  }

  /// Tracks a private host attachment under the nearest session generation.
  ///
  /// [withdraw] immediately fences the exact attachment during retirement.
  /// [detach] returns a bounded acknowledgement of physical removal. Return
  /// [VfDetachResult.pending] when the host cannot confirm within its deadline.
  /// Both callbacks run in the registration zone and can be retried. The
  /// detach check must safely observe or join existing physical teardown.
  /// The adapter also owns normal teardown outside session retirement. Call
  /// the returned release only after physical detachment. A captured retirement
  /// still waits for its acknowledgement.
  ///
  /// Requires an open scope. Public scopes return a no-op release.
  void Function() trackSessionAttachment({
    required void Function() withdraw,
    required Future<VfDetachResult> Function() detach,
  }) {
    _requireOpen('session.track_attachment');
    for (VfScope? owner = this; owner != null; owner = owner.parent) {
      if (owner._sessionGeneration case final generation?) {
        return generation._trackAttachment(withdraw, detach);
      }
    }
    return () {};
  }

  /// Observes physical close after acquired cleanup and bookkeeping.
  ///
  /// Settles successfully even when [close] reports a disposer failure.
  /// Admission closure alone leaves this pending. Work already cancelled
  /// logically can still return later and follow the late-result policy.
  Future<void> get whenClosed =>
      _closeSettlement?.future ??
      (_closed
          ? Future<void>.value()
          : (_closeSettlement = Completer<void>()).future);

  /// Stops new work and cancels pending requests in this subtree immediately.
  ///
  /// Acquired resources remain owned until [close] runs their disposers.
  void closeAdmission() {
    _runtime._fencingDepth++;
    try {
      final fenced = <VfScope>[];
      _collectAdmissionFences(fenced);
      for (final scope in fenced) {
        scope.cancellation.cancel();
      }
      for (final scope in fenced) {
        scope._cancelWork();
      }
    } finally {
      _runtime._fencingDepth--;
    }
  }

  void _collectAdmissionFences(List<VfScope> fenced) {
    if (_admissionFenced) return;
    _admissionFenced = true;
    fenced.add(this);
    for (final child in _children) {
      child._collectAdmissionFences(fenced);
    }
  }

  /// Fences the complete subtree synchronously, then awaits acquired cleanup.
  /// Ordinary callers in the same Dart error zone share a close future.
  ///
  /// A scope held for session retirement reports `cleanup_pending` until the
  /// session transition confirms detach and purge.
  Future<void> close() {
    final active =
        Zone.current[_runtime._disposerZoneKey] as List<_OwnedResource>?;
    final blocking = active?.where(_isCloseBlocker);
    if (blocking?.any((item) => _contains(item._scope)) == true) {
      return Future.error(
        _runtime._failure(
          'close_reentrant',
          'close',
          'A disposer cannot await its own scope or an ancestor that would await it.',
          {'scopeId': id},
        ),
      );
    }

    if (_runtime.root._sessionAuthority?._holdsClose(this) ?? false) {
      return Future.error(
        _runtime._failure(
          'cleanup_pending',
          'close',
          'Finish the session transition to detach and purge before closing its scopes.',
          {'scopeId': id},
        ),
      );
    }
    final disposer = blocking?.lastOrNull;
    if (disposer == null || _closed) return _requestClose();
    final source = disposer._scope;
    if (_wouldWaitFor(source)) {
      return Future.error(
        _runtime._failure(
          'close_dependency_cycle',
          'close',
          'Remove a close dependency between the reported scopes.',
          {'scopeId': id, 'disposerScopeId': source.id},
        ),
      );
    }
    final edge = (disposer, this);
    final waits = source._closeWaits ??= {};
    waits.add(edge);
    return _requestClose(fromDisposer: true).whenComplete(() {
      waits.remove(edge);
      if (waits.isEmpty && identical(source._closeWaits, waits)) {
        source._closeWaits = null;
      }
    });
  }

  Future<void> _requestClose({bool fromDisposer = false}) {
    if (_closing == null) {
      _fenceClose();
      closeAdmission();
      _startCloseAfterFencing();
    } else if (fromDisposer) {
      _startCloseAfterFencing();
    }

    final errorZone = Zone.current.errorZone;
    if (identical(errorZone, _closingZone.errorZone)) return _closing!.future;

    // Preserve shared future identity within each foreign error zone without
    // attaching the caller's error listener across the zone boundary.
    final projections = _closeProjections ??= Expando<Future<void>>();
    if (projections[errorZone] case final existing?) return existing;
    final projected = errorZone.run<Future<void>>(() async {
      if (await _observeCloseError() case (final error, final stack)) {
        Error.throwWithStackTrace(error, stack);
      }
    });
    projections[errorZone] = projected;
    return projected;
  }

  void _startCloseAfterFencing() {
    if (_runtime._fencingDepth == 0) {
      _startClose();
    } else {
      scheduleMicrotask(_startClose);
    }
  }

  static bool _isCloseBlocker(_OwnedResource resource) =>
      resource._inDisposer && resource._scope._resources.contains(resource);

  bool _wouldWaitFor(VfScope source) {
    final pending = <VfScope>[this];
    final visited = <VfScope>{};
    while (pending.isNotEmpty) {
      final scope = pending.removeLast();
      if (scope._closed || !visited.add(scope)) continue;
      if (identical(scope, source)) return true;
      pending.addAll(scope._children);
      for (final (disposer, target)
          in scope._closeWaits ?? const <(_OwnedResource, VfScope)>[]) {
        if (_isCloseBlocker(disposer)) pending.add(target);
      }
    }
    return false;
  }

  bool _contains(VfScope scope) {
    for (VfScope? current = scope; current != null; current = current.parent) {
      if (identical(this, current)) return true;
    }
    return false;
  }

  void _fenceClose() {
    if (_closing != null) return;
    _closingZone = Zone.current;
    _closing = Completer<void>();
    for (final child in _children) {
      child._fenceClose();
    }
  }

  void _cancelWork() {
    for (final waiter in _waiters.toList()) {
      waiter._cancel();
    }
    for (final attempt in _attempts.toList()) {
      attempt._cancel();
    }
    _attempts.clear();
    _shared.clear();
  }

  void _startClose() {
    if (_closeStarted) return;
    _closeStarted = true;
    unawaited(_finishClose());
  }

  Future<(Object, StackTrace)?> _observeCloseError() {
    // A raw Future error cannot cross error zones. Observe it where close was
    // fenced and deliver its outcome as a value to the waiting zone.
    return _closingZone.run(
      () => _closing!.future.then<(Object, StackTrace)?>(
        (_) => null,
        onError: (Object error, StackTrace stack) => (error, stack),
      ),
    );
  }

  Future<void> _finishClose() async {
    final failures = <Map<String, Object?>>[];
    (Object, StackTrace)? closeError;
    try {
      _runtime._record('scope_closing', scope: this);
      for (final child
          in _children.isEmpty
              ? const <VfScope>[]
              : _children.toList().reversed) {
        final childOutcome = child._observeCloseError();
        child._startClose();
        switch (await childOutcome) {
          case (
            VfFailure(
              code: 'cleanup_failed',
              context: {'failures': final List<Map<String, Object?>> causes},
            ),
            _,
          ):
            failures.addAll(causes);
          case (final error, final stack):
            Error.throwWithStackTrace(error, stack);
          case null:
            break;
        }
      }
      if (_resources.isNotEmpty) {
        failures.addAll(_cleanupContexts(await _disposeResources(_resources)));
      }
      if (failures.isNotEmpty) {
        throw _runtime._failure(
          'cleanup_failed',
          'close',
          'One or more resource disposers failed.',
          {
            'scopeId': id,
            'failures': List<Map<String, Object?>>.unmodifiable(failures),
          },
        );
      }
    } catch (error, stack) {
      closeError = (error, stack);
    }

    if (_runtime._snapshotLimit != 0) {
      _closedBindings = List.unmodifiable(_bindingMetadata(closedHere: true));
    }
    _closed = true;
    _bindings.clear();
    _singletons.clear();
    _children.clear();
    _sessionAuthority = null;
    _sessionGeneration = null;
    parent?._children.remove(this);
    _runtime._record(
      'scope_closed',
      scope: this,
      error: closeError != null,
      data: {'cleanupFailures': failures.length},
    );
    if (closeError case (final error, final stack)) {
      _closing!.completeError(error, stack);
    } else {
      _closing!.complete();
    }
    _closeSettlement?.complete();
  }

  void _requireOpen(String operation) {
    if (!isOpen) {
      throw _runtime._failure(
        'scope_closed',
        operation,
        'Use an open scope for new runtime work.',
        {'scopeId': id},
      );
    }
  }

  void _bind(
    Iterable<VfRegistration<Object>> registrations, {
    String? moduleId,
  }) {
    for (final definition in registrations) {
      final key = definition.key;
      final existing = _bindings[key];
      final inherited = parent?._find(key, moduleId);
      String? code;
      String? message;
      if (existing != null) {
        code = 'registration_duplicate';
        message =
            'Declare this key once per scope or use a different qualifier.';
      } else if (inherited != null && !definition.overrideInherited) {
        code = 'override_required';
        message =
            'Use an explicit override to replace a visible inherited binding.';
      } else if (inherited == null && definition.overrideInherited) {
        code = 'override_missing';
        message =
            'Override a key visible in an ancestor or register a new key.';
      } else if (definition._exactKeyType &&
          key.type != definition._registeredType) {
        code = 'registration_invalid';
        message =
            'Use the exact same Dart type for the registration and its key.';
      } else if (definition._value case final value?
          when !key._accepts(value)) {
        code = 'registration_invalid';
        message = 'Supply a value whose type matches the registration key.';
      } else if (definition._hasAsyncDisposer) {
        code = 'async_disposal_required';
        message = 'Use an asynchronous lazy for a disposer requiring asynchronous work.';
      } else if ((definition.modulePrivate && moduleId == null) ||
          (definition.ownership == VfOwnership.external &&
              definition._disposer != null) ||
          (!definition._factory &&
              definition.ownership == VfOwnership.caller)) {
        code = 'registration_invalid';
        message = 'Use module visibility inside a module and match the disposer to the ownership mode.';
      }

      if (code != null) {
        final conflicting = existing ?? inherited;
        final context = {
          ...key._metadata,
          'scopeId': id,
          'moduleId': ?moduleId,
          if (conflicting != null) ...{
            'existingBindingId': conflicting.id,
            'existingScopeId': conflicting.owner.id,
            if (conflicting.moduleId != null)
              'existingModuleId': conflicting.moduleId,
          },
        };
        _runtime._record(code, scope: this, error: true, data: context);
        throw _runtime._failure(code, 'register', message!, context);
      }

      _bindings[key] = (
        id: _runtime._id('binding'),
        definition: definition,
        owner: this,
        moduleId: moduleId,
        inheritedBindingId: inherited?.id,
      );
    }
  }

  void _validatePrerequisites({
    Set<String>? checked,
    bool allowSetupKeys = false,
  }) {
    if (_bindings.isEmpty) return;
    final complete = checked ?? <String>{};
    final active = <String>{};
    bool visit(_Binding binding) {
      if (complete.contains(binding.id)) return true;
      if (!active.add(binding.id)) {
        throw _runtime._failure(
          'resolution_cycle',
          'register',
          'Remove a dependency from the declared binding cycle.',
          {'scopeId': id, 'bindingId': binding.id},
        );
      }
      var verified = true;
      for (final key in binding.definition.prerequisites) {
        if (allowSetupKeys && !_bindings.containsKey(key)) {
          verified = false;
          continue;
        }
        final dependency = _lookup(key, binding.moduleId);
        _checkDependencyLifetime(
          dependency,
          binding.owner,
          consumerBindingId: binding.id,
        );
        if (binding.definition.activation == VfActivationKind.lazy) {
          _requireSync(dependency);
        }
        if (identical(dependency.owner, this) && !visit(dependency)) {
          verified = false;
        }
      }
      active.remove(binding.id);
      if (verified) complete.add(binding.id);
      return verified;
    }

    for (final binding in _bindings.values) {
      visit(binding);
    }
  }

  void _installValues() {
    Set<Object>? claimed;
    for (final binding in _bindings.values) {
      final definition = binding.definition;
      final value = definition._value;
      if (value != null &&
          definition._hasDisposer &&
          (_runtime._hasClaim(value, explicitTransfer: true) ||
              !(claimed ??= Set<Object>.identity()).add(value))) {
        throw _runtime._failure(
          'ownership_conflict',
          'register',
          'Transfer each disposable object to a single owner.',
          {'scopeId': id, 'bindingId': binding.id, ...definition.key._metadata},
        );
      }
    }
    for (final binding in _bindings.values) {
      final definition = binding.definition;
      final value = definition._value;
      if (value == null) continue;
      final disposer = definition._disposer;
      _singletons[binding.id] = (
        value: value,
        resources: disposer == null
            ? const {}
            : {_own(value, disposer, {}, explicitTransfer: true)},
      );
    }
  }

  _Binding? _find(VfKey<Object> key, String? moduleId) {
    for (VfScope? scope = this; scope != null; scope = scope.parent) {
      final binding = scope._bindings[key];
      if (binding != null &&
          (!binding.definition.modulePrivate || binding.moduleId == moduleId)) {
        return binding;
      }
    }
    return null;
  }

  _OwnedResource _own(
    Object value,
    VfResourceDisposer<Object> dispose,
    Set<_OwnedResource> dependencies, {
    bool explicitTransfer = false,
  }) {
    final resource = _runtime._claim(
      this,
      value,
      dispose,
      dependencies,
      explicitTransfer: explicitTransfer,
    );
    _resources.add(resource);
    return resource;
  }

  _Binding _lookup(VfKey<Object> key, String? moduleId) {
    final binding = _find(key, moduleId);
    if (binding == null) {
      throw _runtime._failure(
        'registration_missing',
        'resolve',
        'Declare this key in the requester or a visible ancestor.',
        {'scopeId': id, ...key._metadata},
      );
    }
    _runtime._checkBindingDependency(moduleId, binding);
    return binding;
  }

  VfScope _checkDependencyLifetime(
    _Binding binding,
    VfScope? consumer, {
    String? consumerBindingId,
  }) {
    final owner = binding.definition._factory ? this : binding.owner;
    if (consumer != null && !owner._contains(consumer)) {
      throw _runtime._failure(
        'invalid_lifetime',
        'resolve',
        'Resolve dependencies owned by the consumer scope or one of its ancestors.',
        {
          'scopeId': consumer.id,
          'dependencyScopeId': owner.id,
          'dependencyBindingId': binding.id,
          'consumerBindingId': ?consumerBindingId,
        },
      );
    }
    return owner;
  }

  void _requireSync(_Binding binding) {
    if (binding.definition.activation == VfActivationKind.lazyAsync) {
      throw _runtime._failure(
        'async_resolution_required',
        'resolve',
        'Use findAsync for this asynchronous declaration.',
        {
          'scopeId': id,
          'bindingId': binding.id,
          ...binding.definition.key._metadata,
        },
      );
    }
  }

  Object _findSync(VfKey<Object> key, {VfResolution? from}) {
    try {
      _requireOpen('resolve');
      from?._requireActive();
      final binding = _lookup(key, from?._moduleId);
      _requireSync(binding);
      return _resolveSyncBinding(binding, from: from).value;
    } on VfFailure catch (failure) {
      _recordResolutionIssue(failure);
      rethrow;
    }
  }

  _ResolutionValue _resolveSyncBinding(
    _Binding binding, {
    VfResolution? from,
    VfCancellationSignal? caller,
  }) {
    final owner = _checkDependencyLifetime(
      binding,
      from?._scope,
      consumerBindingId: from?._binding?.id,
    );
    var result = owner._singletons[binding.id];
    if (result == null) {
      final existing = owner._shared[binding.id];
      if (existing != null) {
        (from ?? existing)._checkCycle(existing);
        // A reentrant call that bypassed the active context is still a cycle.
        existing._checkCycle(existing);
      }
      final attempt = VfResolution._(
        owner,
        binding,
        binding.moduleId,
        syncParent: from,
      );
      owner._shared[binding.id] = attempt;
      result = attempt._runSync();
    }
    if (!_eligibleForResolution(from, caller)) {
      throw _cancelled();
    }
    from?._receive(result.resources, const {});
    _observeResolution(binding, from);
    // The diagnostic writer can synchronously close the requester or cancel
    // the caller. Keep it outside the final eligibility/delivery boundary.
    if (_runtime._diagnostics != null &&
        !_eligibleForResolution(from, caller)) {
      throw _cancelled();
    }
    return result;
  }

  bool _eligibleForResolution(
    VfResolution? from,
    VfCancellationSignal? caller,
  ) => isOpen && !(caller?.isCancelled ?? false) && (from?._active ?? true);

  Future<T> _resolve<T extends Object>(
    VfKey<Object> key, {
    VfCancellationSignal? cancellation,
    VfResolution? from,
    _Binding? selected,
  }) {
    try {
      _requireOpen('resolve');
      from?._requireActive();
      if (cancellation?.isCancelled ?? false) {
        throw _cancelled();
      }
      final binding = selected ?? _lookup(key, from?._moduleId);
      if (binding.definition.activation != VfActivationKind.lazyAsync) {
        final result = _resolveSyncBinding(
          binding,
          from: from,
          caller: cancellation,
        );
        return Future<T>.syncValue(result.value as T);
      }
      final factory = binding.definition._factory;
      final owner = _checkDependencyLifetime(
        binding,
        from?._scope,
        consumerBindingId: from?._binding?.id,
      );
      final cached = owner._singletons[binding.id];
      if (cached != null) {
        from?._receive(cached.resources, const {});
        _observeResolution(binding, from);
        if (_runtime._diagnostics != null &&
            !_eligibleForResolution(from, cancellation)) {
          _runtime._record('request_cancelled', scope: this);
          return Future.error(_cancelled());
        }
        return Future<T>.syncValue(cached.value as T);
      }
      final existing = factory ? null : owner._shared[binding.id];
      final attempt =
          existing ?? VfResolution._(owner, binding, binding.moduleId);
      from?._checkCycle(attempt);
      final waiter = _ResolutionWaiter(this, binding, cancellation, from);
      waiter._attach(attempt);
      if (existing == null) {
        if (!factory) owner._shared[binding.id] = attempt;
        attempt._start();
      }
      return waiter._result.future.then<T>((result) {
        final value = result.value as T;
        // Keep Future-valued registrations as values. Ordinary services do not
        // need an additional Future to cross the typed resolution boundary.
        return value is Future ? Future<T>.syncValue(value) : value;
      });
    } catch (error, stack) {
      if (error is VfFailure) {
        _recordResolutionIssue(error);
      }
      return Future.error(error, stack);
    }
  }

  VfFailure _cancelled() => _runtime._failure(
    'cancelled',
    'resolve',
    'The requesting scope, caller, or creation attempt cancelled resolution.',
    {'scopeId': id},
  );

  Iterable<Map<String, Object?>> _bindingMetadata({
    bool closedHere = false,
  }) sync* {
    if (_closed) {
      yield* _closedBindings;
      return;
    }
    final limit = _runtime._snapshotLimit;
    if (limit == 0) return;
    final selected = <VfKey<Object>>{};
    var count = 0;
    for (VfScope? scope = this; scope != null; scope = scope.parent) {
      for (final binding in scope._bindings.values) {
        final definition = binding.definition;
        if (definition.modulePrivate) {
          if (!identical(scope, this)) continue;
        } else if (!selected.add(definition.key)) {
          continue;
        }
        yield _registrationMetadata(
          binding,
          closedHere && identical(scope, this)
              ? 'closed'
              : scope._bindingState(binding.id),
        );
        if (++count == limit) return;
      }
    }
  }

  String _bindingState(String id, {bool? open}) {
    if (!(open ?? isOpen)) return 'closing';
    if (_singletons.containsKey(id)) return 'initialized';
    if (_shared.containsKey(id)) return 'initializing';
    return 'registered';
  }

  void _observeResolution(_Binding binding, VfResolution? from) {
    final limit = _runtime._snapshotLimit;
    if (_runtime._diagnostics == null && limit == 0) return;
    final path = <String>[];
    final pathLimit = limit == 0 ? 64 : limit;
    for (
      VfScope? scope = this;
      scope != null && path.length < pathLimit;
      scope = scope.parent
    ) {
      path.add(scope.id);
      if (identical(scope, binding.owner)) break;
    }
    final metadata = Map<String, Object?>.unmodifiable({
      'operation': 'resolved',
      ...binding.definition.key._metadata,
      'bindingId': binding.id,
      'registrationScopeId': binding.owner.id,
      'effectiveScopeId': binding.definition._factory ? id : binding.owner.id,
      'ownership': binding.definition.ownership.name,
      'scopePath': List<String>.unmodifiable(path),
      if (from?._binding case final source?) 'consumerBindingId': source.id,
    });
    _remember(metadata);
    _runtime._record(
      'resolved',
      scope: this,
      moduleId: binding.moduleId,
      data: metadata,
    );
  }

  void _recordResolutionIssue(VfFailure failure) {
    final limit = _runtime._snapshotLimit;
    if (_runtime._diagnostics == null && limit == 0) return;
    final data = Map<String, Object?>.unmodifiable({
      'operation': failure.code,
      ...failure.context,
      if (failure.context['path'] case final List<Object?> path)
        'path': List<Object?>.unmodifiable(path.take(limit == 0 ? 64 : limit)),
    });
    _remember(data);
    _runtime._record(failure.code, scope: this, error: true, data: data);
  }

  void _remember(Map<String, Object?> metadata) {
    final limit = _runtime._snapshotLimit;
    if (limit == 0) return;
    final history = _history ??= Queue<Map<String, Object?>>();
    if (history.length == limit) history.removeFirst();
    history.addLast(metadata);
  }
}
