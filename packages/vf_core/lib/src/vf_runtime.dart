part of '../vf_core.dart';

/// An independent root scope and its startup, diagnostics, and ownership state.
final class VfRuntime {
  VfRuntime._(this._diagnostics, this._snapshotLimit, this.target) {
    root = VfScope._(this, null);
  }

  final VfDiagnosticWriter? _diagnostics;
  final int _snapshotLimit;
  final _failures = Expando<bool>();
  final _claimedObjects = Expando<bool>();
  final _callerWaiters = Expando<Set<_ResolutionWaiter>>();
  final _liveClaims = HashMap<Object, _OwnedResource>.identity();
  final _disposerZoneKey = Object();
  final _creatorZoneKey = Object();
  int _nextIdentity = 0;
  int _fencingDepth = 0;

  late final VfScope root;

  /// The canonical application target, when supplied by the caller.
  final VfTarget? target;
  late final _ModulePlan _plan;
  late final Map<String, VfModule> _activeModules;

  /// Validates and installs declarations before running module readiness hooks.
  ///
  /// Each same-owner pair applies when its trigger is available. Use
  /// [requiredCapabilities] to also require the trigger on this target.
  static Future<VfRuntime> start({
    Iterable<VfRegistration<Object>> registrations = const [],
    Iterable<VfModule> modules = const [],
    Set<String> disabledModules = const {},
    String? target,
    Set<VfCapabilityKey<Object>> requiredCapabilities = const {},
    List<({VfCapabilityKey<Object> trigger, VfCapabilityKey<Object> companion})>
        sameOwnerCapabilities =
        const [],
    void Function(VfBindingBuilder)? register,
    VfDiagnosticWriter? diagnostics,
    int? snapshotLimit,
  }) async {
    final limit = snapshotLimit ?? (diagnostics == null ? 0 : 64);
    if (limit < 0 || limit > 256) {
      throw const VfFailure(
        code: 'invalid_snapshot_limit',
        operation: 'startup',
        message: 'Set the snapshot limit to a value between 0 and 256.',
      );
    }
    final runtime = VfRuntime._(
      diagnostics,
      limit,
      target == null ? null : VfTarget.tryParse(target),
    );
    try {
      final plan = runtime._plan = _planModules(
        runtime,
        modules,
        disabledModules,
        requiredCapabilities,
        sameOwnerCapabilities,
        target,
      );
      runtime._activeModules = plan.ordered.isEmpty
          ? const {}
          : {for (final module in plan.ordered) module.id: module};
      runtime.root._bind(registrations);
      for (final module in plan.ordered) {
        runtime.root._bind(module.registrations, moduleId: module.id);
      }
      if (register != null) {
        final checked = <String>{};
        runtime.root._validatePrerequisites(
          checked: checked,
          allowSetupKeys: true,
        );
        runtime._setupBindings(register);
        runtime.root._validatePrerequisites(checked: checked);
      } else {
        runtime.root._validatePrerequisites();
      }
      runtime.root._installValues();
      for (final module in plan.ordered) {
        final initialize = module.initialize;
        if (initialize != null) {
          final context = VfResolution._(runtime.root, null, module.id);
          await context._initializeModule(initialize);
        }
        runtime._record(
          'module_ready',
          scope: runtime.root,
          moduleId: module.id,
        );
      }
      runtime._record('runtime_ready', scope: runtime.root);
      return runtime;
    } catch (error, stack) {
      final primary = runtime._normalize(error, 'startup');
      runtime._record(
        'startup_failed',
        scope: runtime.root,
        error: true,
        data: {'code': primary.code},
      );
      try {
        await runtime.close();
      } on VfFailure catch (cleanup) {
        Error.throwWithStackTrace(
          runtime._failure(primary.code, primary.operation, primary.message, {
            ...primary.context,
            'shutdownFailures': cleanup.context['failures'],
          }),
          stack,
        );
      }
      Error.throwWithStackTrace(primary, stack);
    }
  }

  /// Reports the selected typed provider and target without activating a service.
  ///
  /// A canonical application target is required for target-aware observation.
  VfCapabilityObservation<T> observeCapability<T extends Object>(
    VfCapabilityKey<T> key,
  ) {
    final selected = _plan.typed[key];
    final runtimeTarget = target;
    if (runtimeTarget == null) {
      throw _failure(
        'capability_unsupported',
        'capability.observe',
        'Supply a canonical application target when starting the runtime.',
        {'capability': key.id},
      );
    }
    return (
      key: key,
      target: runtimeTarget,
      availability: selected?.availability ?? VfCapabilityAvailability.missing,
      providerId: selected?.moduleId,
    );
  }

  /// Resolves the selected provider's exact root binding.
  Future<T> require<T extends Object>(
    VfCapabilityKey<T> key, {
    VfCancellationSignal? cancellation,
  }) async {
    root._requireOpen('resolve');
    if (_currentCanonicalAttempt case final attempt?) {
      return attempt.require(key, cancellation: cancellation);
    }
    final binding = _capabilityBinding(key);
    return root._resolve<T>(
      binding.definition.key,
      cancellation: cancellation,
      selected: binding,
    );
  }

  _Binding _capabilityBinding(VfCapabilityKey<Object> key, {String? moduleId}) {
    final selected = _requireCapability(
      this,
      key.id,
      _plan.typed[key],
      'resolve',
      moduleId: moduleId,
    );
    final consumer = _activeModules[moduleId];
    if (consumer?._canonical == true &&
        consumer!.id != selected.moduleId &&
        !consumer.requiredCapabilities.contains(key) &&
        !consumer.requiresCapabilities.contains(key.id) &&
        !consumer.dependencies.contains(selected.moduleId)) {
      throw _hiddenDependency(consumer.id, selected.moduleId);
    }
    return root._bindings[selected.binding]!;
  }

  VfResolution? get _currentCanonicalAttempt {
    final attempt = Zone.current[_creatorZoneKey] as VfResolution?;
    if (attempt == null || !attempt._active) return null;
    final disposers = Zone.current[_disposerZoneKey] as List<_OwnedResource>?;
    return disposers?.any((resource) => resource._inDisposer) != true
        ? attempt
        : null;
  }

  T _invokeCreator<T>(VfResolution attempt, T Function() create) {
    final canonical = _activeModules[attempt._moduleId]?._canonical == true;
    if (!canonical && Zone.current[_creatorZoneKey] == null) return create();
    return runZoned(
      create,
      zoneValues: {_creatorZoneKey: canonical ? attempt : null},
    );
  }

  void _checkBindingDependency(String? moduleId, _Binding binding) {
    final dependency = binding.moduleId;
    if (moduleId == null || dependency == null || dependency == moduleId) {
      return;
    }
    final consumer = _activeModules[moduleId];
    if (consumer?._canonical == true &&
        !consumer!.dependencies.contains(dependency) &&
        !_plan.capabilityDependencies[moduleId]!.contains(
          binding.definition.key,
        )) {
      throw _hiddenDependency(moduleId, dependency);
    }
  }

  VfFailure _hiddenDependency(String moduleId, String dependency) => _failure(
    'dependency_undeclared',
    'resolve',
    'Declare the module dependency or required capability before resolving its binding.',
    {'moduleId': moduleId, 'dependencyId': dependency},
  );

  void _setupBindings(void Function(VfBindingBuilder) register) {
    final builder = VfBindingBuilder._(root);
    try {
      // A void callback can still return a Future in Dart. Setup cannot
      // publish declarations until it knows the callback completed inline.
      final result = Function.apply(register, [builder]);
      if (result is Future<Object?>) {
        unawaited(
          result.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
        throw _failure(
          'registration_invalid',
          'register',
          'Complete root registration synchronously during setup.',
        );
      }
      root._bind(builder._declarations);
    } finally {
      builder._finish();
    }
  }

  Future<void> close() => root.close();

  String _id(String kind) => '$kind-${++_nextIdentity}';

  VfFailure _failure(
    String code,
    String operation,
    String message, [
    Map<String, Object?> context = const {},
  ]) {
    final failure = VfFailure(
      code: code,
      operation: operation,
      message: message,
      context: Map.unmodifiable(context),
    );
    _failures[failure] = true;
    return failure;
  }

  VfFailure _normalize(Object error, String operation) {
    if (error is VfFailure && _failures[error] == true) return error;
    return _failure(
      'initialization_failed',
      operation,
      'Initialization failed. Check the creator or readiness callback.',
    );
  }

  bool _canRememberIdentity(Object value) =>
      value is! String && value is! num && value is! bool && value is! Record;

  bool _hasClaim(Object value, {bool explicitTransfer = false}) {
    if (_liveClaims.containsKey(value)) return true;
    if (!_canRememberIdentity(value)) return false;
    try {
      final claim = _claimedObjects[value];
      return claim == true || (claim == false && !explicitTransfer);
    } on ArgumentError {
      // Values such as FFI pointers support live identity tracking only.
      return false;
    }
  }

  void _rememberClaim(Object value, {required bool needsDisposal}) {
    if (!_canRememberIdentity(value)) return;
    try {
      _claimedObjects[value] = needsDisposal;
    } on ArgumentError {
      // Such values are still guarded by the identity map while owned.
    }
  }

  void _watchCaller(VfCancellationSignal signal, _ResolutionWaiter waiter) {
    var waiters = _callerWaiters[signal];
    if (waiters == null) {
      waiters = {};
      _callerWaiters[signal] = waiters;
      // The portable signal offers a Future without unsubscription. A single
      // weak listener per signal avoids retaining settled requests or runtimes.
      final reference = WeakReference(waiters);
      unawaited(
        signal.cancelled.then((_) {
          for (final waiting
              in reference.target?.toList() ?? const <_ResolutionWaiter>[]) {
            waiting._cancel();
          }
        }),
      );
    }
    waiters.add(waiter);
  }

  _OwnedResource _claim(
    VfScope scope,
    Object value,
    VfResourceDisposer<Object> disposer,
    Set<_OwnedResource> dependencies, {
    bool explicitTransfer = false,
  }) {
    if (_hasClaim(value, explicitTransfer: explicitTransfer)) {
      throw _failure(
        'ownership_conflict',
        'acquire',
        'Return a new owned object or borrow it without transferring ownership.',
        {'scopeId': scope.id},
      );
    }
    final resource = _OwnedResource(scope, value, disposer, dependencies);
    _liveClaims[value] = resource;
    _rememberClaim(value, needsDisposal: true);
    return resource;
  }

  void _record(
    String operation, {
    required VfScope scope,
    String? moduleId,
    bool error = false,
    Map<String, Object?> data = const {},
  }) {
    final observer = _diagnostics;
    if (observer == null) return;
    runZonedGuarded(
      () => observer.record(
        category: 'runtime',
        severity: error ? 'error' : 'debug',
        operation: operation,
        scopeId: scope.id,
        moduleId: moduleId,
        traceId: scope.operationContext?.traceId,
        data: data,
      ),
      (_, _) {},
      zoneValues: {_creatorZoneKey: null},
    );
  }
}
