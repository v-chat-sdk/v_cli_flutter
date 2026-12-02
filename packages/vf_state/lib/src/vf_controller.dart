import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'linked_cancellation.dart';

/// Explicit lifecycle phases for a [VfController].
enum VfControllerLifecycle {
  /// Constructed and not yet initialized.
  created,

  /// Currently executing [VfController.onInit].
  initializing,

  /// Initialized and ready for normal operation.
  ready,

  /// Disposal is in progress and new work is fenced.
  disposing,

  /// Disposed; terminal state.
  disposed,
}

/// Value-free inspection data for an explicitly observed controller.
typedef VfControllerMetadata = ({
  String lifecycle,
  int signalCount,
  int computedCount,
  int writeCount,
});

/// Opens an observation in the owning scope. A null sink disables collection.
typedef VfControllerObserver = void Function(VfControllerMetadata)? Function(
  VfScope scope,
);

/// Optional scoped resolver for the observer supplied by the state module.
typedef VfControllerObserverResolver = FutureOr<VfControllerObserver?> Function(
  VfScope scope,
  VfCancellationSignal cancellation,
);

const vfControllerObserverKey = VfKey<VfControllerObserverResolver>();

/// Narrow diagnostic sink that accepts a [VfDiagnosticWriter.record] tear-off.
typedef VfControllerDiagnosticSink = void Function({
  required String category,
  required String severity,
  required String operation,
  required String? scopeId,
});

/// Signals-backed controller with explicit scope or manual lifecycle ownership.
class VfController {
  /// Creates a controller optionally owned by an explicit [scope].
  ///
  /// Supply [observe] with its owning scope to publish lifecycle, ownership
  /// counts and successful guarded writes. Observation never reads signals.
  VfController({VfScope? scope, VfControllerObserver? observe})
    : _scope = scope {
    if (observe != null && scope == null) {
      throw ArgumentError('Controller inspection requires an owning scope.');
    }
    if (scope != null) {
      _runtimeDiagnostics = scope.diagnosticWriter;
      scope.own(this, dispose: (controller) => controller.dispose());
      _listenToOwner(scope);
      _startObservation(scope, observe);
    }
  }

  /// Creates a controller whose factory or singleton registration owns it.
  ///
  /// The registration supplies the disposer. The scope fences work and
  /// provides the owner identity for observation.
  VfController.forRegistration({
    required VfScope scope,
    VfControllerObserver? observe,
  }) : _scope = scope {
    _runtimeDiagnostics = scope.diagnosticWriter;
    _startObservation(scope, observe);
  }

  /// Declares one controller instance per declaring scope.
  ///
  /// The factory returns a fresh, unbound controller. It may resolve
  /// dependencies asynchronously through [VfResolution]. Core acquires the
  /// controller before [initialize] starts and disposes it with the owner.
  /// Spell out `C` when adding this registration to a heterogeneous list.
  /// The state module's observer is used if [observe] is omitted.
  /// Pass a diagnostic sink to record value-free initialization failures,
  /// including attempts that fail after the owner has already retired.
  static VfRegistration<C> registration<C extends VfController>(
    VfKey<C> key,
    VfCreate<C> create, {
    String? bindingId,
    bool overrideInherited = false,
    VfControllerObserver? observe,
    VfControllerDiagnosticSink? diagnostics,
  }) => VfRegistration<C>.lazyAsync(
    key,
    (resolution) async {
      final controller = await create(resolution);
      var selected = observe;
      if (selected == null &&
          resolution.scope.isRegistered(vfControllerObserverKey)) {
        try {
          final resolveObserver = await resolution.resolve(
            vfControllerObserverKey,
          );
          selected = await resolveObserver(
            resolution.scope,
            resolution.cancellation,
          );
        } on Object {
          // A diagnostic observer cannot veto creation of a controller.
        }
      }
      controller._runtimeDiagnostics = resolution.scope.diagnosticWriter;
      controller._attachRegistration(resolution.scope, selected, diagnostics);
      return controller;
    },
    bindingId: bindingId,
    overrideInherited: overrideInherited,
    dispose: (controller) => controller.dispose(),
  );

  VfScope? _scope;
  VfDiagnosticWriter? _runtimeDiagnostics;
  VfControllerLifecycle? _reportedLifecycle;
  StreamSubscription<void>? _ownerCancellation;
  bool _sharesInitialization = false;
  Completer<void>? _ownedInitialization;
  bool _ownedInitializationFailed = false;
  VfControllerDiagnosticSink? _diagnostics;
  bool _notifiedReady = false;
  final VfCancellationSignal _cancellation = VfCancellationSignal();
  final List<FutureOr<void> Function()> _disposers = [];
  VfControllerLifecycle _lifecycle = VfControllerLifecycle.created;
  Completer<void>? _disposing;
  void Function(VfControllerMetadata)? _inspection;
  int _signalCount = 0;
  int _computedCount = 0;
  int _writeCount = 0;

  void _attachRegistration(
    VfScope scope,
    VfControllerObserver? observe,
    VfControllerDiagnosticSink? diagnostics,
  ) {
    if (_scope != null || _lifecycle != VfControllerLifecycle.created) {
      throw _failure(
        'controller_already_bound',
        'bind_controller',
        'Return a fresh controller without a scope from its registration.',
      );
    }
    _scope = scope;
    _sharesInitialization = true;
    if (!scope.isOpen) {
      _cancellation.cancel();
      return;
    }
    _diagnostics = diagnostics;
    _listenToOwner(scope);
    _startObservation(scope, observe);
  }

  void _listenToOwner(VfScope scope) {
    _ownerCancellation = scope.cancellation.onCancel(() {
      _cancellation.cancel();
      _cancelOwnedInitialization();
    });
  }

  void _startObservation(VfScope scope, VfControllerObserver? observer) {
    if (observer == null) return;
    try {
      _inspection = observer(scope);
    } catch (_) {
      // An observer cannot veto controller construction.
    }
    _reportInspection();
  }

  void _reportInspection({int signals = 0, int computed = 0, int writes = 0}) {
    _signalCount += signals;
    _computedCount += computed;
    _writeCount += writes;
    final writer = _runtimeDiagnostics;
    if (writer != null && _reportedLifecycle != _lifecycle) {
      _reportedLifecycle = _lifecycle;
      try {
        writer.record(
          category: 'state',
          severity: 'debug',
          operation: 'controller.${_lifecycle.name}',
          scopeId: _scope?.id,
          traceId: _scope?.operationContext?.traceId,
        );
      } on Object {
        // Observer availability cannot change controller lifecycle work.
      }
    }
    final sink = _inspection;
    if (sink == null) return;
    try {
      sink((
        lifecycle: _lifecycle.name,
        signalCount: _signalCount,
        computedCount: _computedCount,
        writeCount: _writeCount,
      ));
    } catch (_) {
      // Detach a failing observer without disturbing controller work or cleanup.
      _inspection = null;
    }
  }

  /// Current lifecycle phase.
  VfControllerLifecycle get lifecycle => _lifecycle;

  /// Explicit owning scope, if bound.
  VfScope? get scope => _scope;

  /// Cooperative cancellation signal linked to owner admission and [dispose].
  ///
  /// Owner cancellation fences [isActive] immediately. Delivery to this
  /// signal follows the owner's cancellation notification.
  VfCancellationSignal get cancellation => _cancellation;

  /// Whether [initialize] has completed and the controller is still active.
  bool get isInitialized =>
      _lifecycle == VfControllerLifecycle.ready && isActive;

  /// Whether [dispose] has started or completed.
  bool get isDisposed =>
      _lifecycle == VfControllerLifecycle.disposing ||
      _lifecycle == VfControllerLifecycle.disposed;

  /// Whether the controller and any bound scope are still open for work.
  bool get isActive =>
      !isDisposed &&
      !_cancellation.isCancelled &&
      (_scope?.isOpen ?? true) &&
      !_ownedInitializationFailed;

  /// Runs [onInit] once.
  ///
  /// Controllers acquired through [registration] share the attempt and its
  /// outcome across readers. Their scope owns cleanup, including on failure.
  /// For direct initialization, duplicate calls still fail and initialization
  /// failure rolls back resources while the owner remains open.
  Future<void> initialize() {
    if (_scope?.isOpen == false || isDisposed || _cancellation.isCancelled) {
      return Future<void>.error(_initializationCancelled());
    }
    if (!_sharesInitialization) return _initializeDirectly();
    final existing = _ownedInitialization;
    if (existing != null) return existing.future;
    final attempt = _ownedInitialization = Completer<void>();
    unawaited(_initializeOwned(attempt));
    return attempt.future;
  }

  Future<void> _initializeDirectly() async {
    if (_lifecycle != VfControllerLifecycle.created) {
      throw _failure(
        'controller_already_initialized',
        'initialize',
        'Controller initialization has already started or completed.',
      );
    }
    _lifecycle = VfControllerLifecycle.initializing;
    _reportInspection();
    try {
      if (!isActive) throw _initializationCancelled();
      await onInit();
      if (!isActive) throw _initializationCancelled();
    } catch (error, stackTrace) {
      // A direct scope acquisition remains owned through physical close.
      // Legacy registration factories acquire only after initialization.
      if (_scope?.isOpen != false || _ownerCancellation == null) {
        await _disposeIgnoringErrors();
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
    _lifecycle = VfControllerLifecycle.ready;
    _reportInspection();
  }

  Future<void> _initializeOwned(Completer<void> attempt) async {
    final diagnostics = _diagnostics;
    final scopeId = _scope?.id;
    _lifecycle = VfControllerLifecycle.initializing;
    _reportInspection();
    try {
      if (!isActive) {
        _cancelOwnedInitialization();
        return;
      }
      await onInit();
      if (attempt.isCompleted) return;
      if (!isActive) {
        _cancelOwnedInitialization();
        return;
      }
      _lifecycle = VfControllerLifecycle.ready;
      _reportInspection();
      if (isActive) {
        attempt.complete();
      } else {
        _cancelOwnedInitialization();
      }
    } catch (error, stackTrace) {
      final lateFailure = attempt.isCompleted || !isActive;
      if (lateFailure) {
        _cancelOwnedInitialization();
      } else {
        _ownedInitializationFailed = true;
        _lifecycle = VfControllerLifecycle.created;
        attempt.completeError(error, stackTrace);
        _reportInspection();
      }
      if (diagnostics != null) {
        runZonedGuarded(
          () => diagnostics(
            category: 'state',
            severity: 'error',
            operation: lateFailure
                ? 'late_controller_initialization_failed'
                : 'controller_initialization_failed',
            scopeId: scopeId,
          ),
          (_, _) {},
        );
      }
    }
  }

  void _cancelOwnedInitialization() {
    final attempt = _ownedInitialization;
    if (attempt == null || attempt.isCompleted) return;
    attempt.completeError(_initializationCancelled());
  }

  VfFailure _initializationCancelled() => _failure(
    'controller_disposed',
    'initialize',
    'Controller was disposed or its owner stopped admitting work.',
  );

  /// Schedules the first eligible visible-frame notification.
  ///
  /// Call from a visible host's build. [isEligible] must still identify that
  /// same mounted, visible owner when the frame ends. The controller rechecks
  /// owner admission immediately before invoking [onReady].
  void scheduleReady({required bool Function() isEligible}) {
    if (_notifiedReady || !isInitialized) return;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      if (_notifiedReady || !isInitialized) return;
      if (!isEligible() || !isInitialized) return;
      _notifiedReady = true;
      onReady();
    }, debugLabel: 'VfController.onReady');
    scheduler.ensureVisualUpdate();
  }

  /// Subclass hook invoked once after an eligible visible frame.
  @protected
  void onReady() {}

  /// Subclass hook invoked once during [initialize].
  @protected
  FutureOr<void> onInit() {}

  /// Subclass hook invoked once during [dispose] before owned disposers run.
  @protected
  FutureOr<void> onDispose() {}

  /// Transfers a native [Signal] to this controller's disposal lifecycle.
  T ownSignal<T extends Signal<Object?>>(T target) {
    _requireActive('own_signal');
    _disposers.add(target.dispose);
    _reportInspection(signals: 1);
    return target;
  }

  /// Transfers a native [Computed] signal to this controller's disposal lifecycle.
  T ownComputed<T extends Computed<Object?>>(T target) {
    _requireActive('own_computed');
    _disposers.add(target.dispose);
    _reportInspection(computed: 1);
    return target;
  }

  /// Transfers a [StreamSubscription] to this controller's disposal lifecycle.
  StreamSubscription<T> ownSubscription<T>(StreamSubscription<T> subscription) {
    _requireActive('own_subscription');
    _disposers.add(subscription.cancel);
    return subscription;
  }

  /// Registers a cleanup callback to run in reverse order on [dispose].
  void ownDisposer(FutureOr<void> Function() disposer) {
    _requireActive('own_disposer');
    _disposers.add(disposer);
  }

  /// Starts a controller-owned Signals [effect] that respects [cancellation].
  EffectCleanup watch(
    EffectCallback fn, {
    EffectOptions? options,
    VfCancellationSignal? cancellation,
  }) {
    _requireActive('watch');
    if (cancellation?.isCancelled ?? false) {
      return () {};
    }
    var cleanedUp = false;
    StreamSubscription<void>? externalCancellation;
    late final EffectCleanup rawDispose;
    late final void Function() ownedCleanup;
    ownedCleanup = () {
      if (cleanedUp) return;
      cleanedUp = true;
      _disposers.remove(ownedCleanup);
      unawaited(externalCancellation?.cancel());
      rawDispose();
    };
    rawDispose = effect(() {
      if (!isActive || (cancellation?.isCancelled ?? false)) {
        return;
      }
      return fn();
    }, options: options);
    if (!isActive || (cancellation?.isCancelled ?? false)) {
      rawDispose();
      return () {};
    }
    _disposers.add(ownedCleanup);
    externalCancellation = cancellation?.onCancel(ownedCleanup);
    return ownedCleanup;
  }

  /// Watches a single [ReadonlySignal] and invokes [listener] on updates.
  EffectCleanup watchValue<T>(
    ReadonlySignal<T> source,
    void Function(T value) listener, {
    bool fireImmediately = false,
    EffectOptions? options,
    VfCancellationSignal? cancellation,
  }) {
    var hasRun = false;
    return watch(
      () {
        final next = source.value;
        if (!hasRun) {
          hasRun = true;
          if (!fireImmediately) return;
        }
        listener(next);
      },
      options: options,
      cancellation: cancellation,
    );
  }

  /// Writes [value] to [target] only if the controller, scope, and token are active.
  bool writeIfActive<T>(
    Signal<T> target,
    T value, {
    VfCancellationSignal? cancellation,
    bool force = false,
  }) {
    if (!isActive || (cancellation?.isCancelled ?? false) || target.disposed) {
      return false;
    }
    target.set(value, force: force);
    _reportInspection(writes: 1);
    return true;
  }

  /// Updates [target] non-reactively only if the controller, scope, and token are active.
  bool updateIfActive<T>(
    Signal<T> target,
    T Function(T current) transform, {
    VfCancellationSignal? cancellation,
    bool force = false,
  }) {
    if (!isActive || (cancellation?.isCancelled ?? false) || target.disposed) {
      return false;
    }
    target.set(transform(target.peek()), force: force);
    _reportInspection(writes: 1);
    return true;
  }

  /// Mutates a collection/object in [target] in place only while active.
  bool mutateIfActive<T>(
    Signal<T> target,
    void Function(T current) mutator, {
    VfCancellationSignal? cancellation,
  }) {
    if (!isActive || (cancellation?.isCancelled ?? false) || target.disposed) {
      return false;
    }
    final current = target.peek();
    mutator(current);
    target.set(current, force: true);
    _reportInspection(writes: 1);
    return true;
  }

  /// Runs an async [task] and suppresses [onValue]/[onError] if disposed or cancelled.
  Future<bool> runGuarded<T>({
    required Future<T> Function(VfCancellationSignal cancellation) task,
    required void Function(T value) onValue,
    void Function(Object error, StackTrace stackTrace)? onError,
    VfCancellationSignal? cancellation,
  }) async {
    if (!isActive || (cancellation?.isCancelled ?? false)) {
      return false;
    }
    final operation = linkCancellation([
      _cancellation,
      if (_scope case final scope?) scope.cancellation,
      ?cancellation,
    ]);
    final operationToken = operation.token;
    try {
      final result = await task(operationToken);
      if (!isActive ||
          operationToken.isCancelled ||
          (cancellation?.isCancelled ?? false)) {
        return false;
      }
      onValue(result);
      return true;
    } catch (error, stackTrace) {
      if (!isActive ||
          operationToken.isCancelled ||
          (cancellation?.isCancelled ?? false)) {
        return false;
      }
      if (onError != null) {
        onError(error, stackTrace);
        return false;
      }
      rethrow;
    } finally {
      await operation.detach();
    }
  }

  /// Disposes this controller and all owned resources idempotently.
  Future<void> dispose() {
    final existing = _disposing;
    if (existing != null) {
      return existing.future;
    }
    final completer = Completer<void>();
    _disposing = completer;
    _lifecycle = VfControllerLifecycle.disposing;
    _cancellation.cancel();
    _cancelOwnedInitialization();
    _reportInspection();
    unawaited(_finishDispose(completer));
    return completer.future;
  }

  Future<void> _finishDispose(Completer<void> completer) async {
    final errors = <Object>[];
    try {
      await onDispose();
    } catch (error) {
      errors.add(error);
    }
    final snapshot = List<FutureOr<void> Function()>.of(_disposers);
    _disposers.clear();
    for (final disposer in snapshot.reversed) {
      try {
        await disposer();
      } catch (error) {
        errors.add(error);
      }
    }
    // This subscription only forwards cancellation. Stopping delivery does
    // not require waiting for the owner's stream to finish.
    unawaited(_ownerCancellation?.cancel());
    _ownerCancellation = null;
    _lifecycle = VfControllerLifecycle.disposed;
    _reportInspection();
    _inspection = null;
    _diagnostics = null;
    if (errors.isNotEmpty) {
      completer.completeError(
        _failure(
          'controller_dispose_failed',
          'dispose',
          'One or more controller disposers failed.',
          {'errorCount': errors.length},
        ),
      );
      return;
    }
    completer.complete();
  }

  Future<void> _disposeIgnoringErrors() async {
    try {
      await dispose();
    } on VfFailure {
      // Primary initialization failure takes precedence.
    }
  }

  void _requireActive(String operation) {
    if (!isActive) {
      throw _failure(
        'controller_disposed',
        operation,
        'Cannot perform $operation on a disposed or cancelled controller.',
      );
    }
  }

  VfFailure _failure(
    String code,
    String operation,
    String message, [
    Map<String, Object?> context = const {},
  ]) => VfFailure(
    code: code,
    operation: operation,
    message: message,
    context: Map<String, Object?>.unmodifiable({
      'controllerType': runtimeType.toString(),
      if (_scope case final scope?) 'scopeId': scope.id,
      ...context,
    }),
  );
}

/// Handle for one internal controller cleanup registration.
typedef VfControllerCleanupRegistration = ({
  void Function(FutureOr<void> Function()) replace,
  void Function() release,
});

/// Internal controller cleanup registration utilities.
extension VfControllerCleanup on VfController {
  /// Registers one cleanup in acquisition order. A released callback is also
  /// inert if controller disposal has already copied its registration list.
  VfControllerCleanupRegistration registerReactionCleanup(
    FutureOr<void> Function() cleanup,
  ) {
    _requireActive('own_disposer');
    FutureOr<void> Function()? pending = cleanup;
    FutureOr<void> invoke() {
      final current = pending;
      pending = null;
      return current?.call();
    }

    _disposers.add(invoke);
    return (
      replace: (next) {
        if (pending != null) pending = next;
      },
      release: () {
        pending = null;
        _disposers.remove(invoke);
      },
    );
  }

  /// Number of pending cleanup registrations, for ownership regression tests.
  @visibleForTesting
  int get debugDisposerCount => _disposers.length;
}
