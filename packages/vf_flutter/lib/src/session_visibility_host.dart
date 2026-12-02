part of '../vf_flutter.dart';

/// The Flutter attachment for one private session generation.
///
/// Create it during session preparation, then mount [bind] once after the
/// authority publishes the generation. Keep public UI and navigation beside
/// this boundary. All private routes, overlays, barriers and transition layers
/// must be inside it, including any Navigator used for private modals.
final class VfSessionVisibilityHost implements VfOwnerAttachment {
  VfSessionVisibilityHost(
    this._owner, {
    this.detachDeadline = const Duration(seconds: 10),
  }) {
    if (detachDeadline <= Duration.zero) {
      throw ArgumentError.value(detachDeadline, 'detachDeadline');
    }
    _owner.attach(this);
    _cancellation = _owner.scope.cancellation.onCancel(withdraw);
  }

  final VfSessionGeneration _owner;

  /// Maximum time one acknowledgement attempt can wait for a Flutter frame.
  /// A core authority may enforce its own cleanup deadline.
  final Duration detachDeadline;

  final _privateRoot = GlobalKey<_SessionContentState>();
  final _visible = ValueNotifier(true);
  final _pendingResults = <VoidCallback>{};
  StreamSubscription<void>? _cancellation;
  WidgetsBinding? _binding;
  bool _withdrawn = false;
  Future<VfDetachResult>? _detachFrame;

  @override
  VfGenerationId get generation => _owner.id;

  /// Places one private subtree below its [VfApp] and binds its session scope.
  ///
  /// [fallback] belongs to the public app. The private builder is skipped
  /// after withdrawal. A generation-owned Navigator keeps dialogs, modal
  /// barriers and retained transition visuals inside this subtree. Push on
  /// that Navigator directly or use `useRootNavigator: false` from within it.
  Widget bind(
    WidgetBuilder builder, {
    Widget fallback = const SizedBox.shrink(),
  }) => ListenableBuilder(
    key: ObjectKey(this),
    listenable: _visible,
    builder: (context, _) {
      _binding = WidgetsBinding.instance;
      final inherited = _InheritedScope.maybeOf(context);
      if (inherited == null ||
          !identical(_rootOf(inherited.scope), _rootOf(_owner.scope))) {
        throw const VfFailure(
          code: 'session_host_scope_mismatch',
          operation: 'session.bind',
          message: 'Mount private content under its own VF app runtime.',
        );
      }
      if (_withdrawn || !_owner.scope.isOpen || !_isPublished) return fallback;
      return _SessionContent(
        key: _privateRoot,
        onDetach: _withdrawResults,
        child: VfScopeBinding(
          scope: _owner.scope,
          child: Builder(builder: builder),
        ),
      );
    },
  );

  bool get _isPublished {
    try {
      return _owner.admission.admits(generation);
    } on VfFailure catch (failure) {
      if (failure.code != 'session_generation_inactive') rethrow;
      return false;
    }
  }

  /// Starts an owned route or modal and returns its nullable result.
  ///
  /// Mount the presentation inside [bind]. Withdrawal settles an outstanding
  /// result with null, even if the engine never completes its own future.
  /// Unmounting the private subtree settles its results the same way.
  /// Navigation adapters can use their own portable result settlement.
  Future<T?> present<T>(Future<T?> Function() start) {
    final admission = _owner.admission;
    if (_withdrawn || !_owner.scope.isOpen || !admission.admits(generation)) {
      throw const VfFailure(
        code: 'session_generation_inactive',
        operation: 'session.present',
        message: 'Present from the currently published private session.',
      );
    }

    if (_privateRoot.currentContext == null) {
      throw const VfFailure(
        code: 'session_host_unmounted',
        operation: 'session.present',
        message: 'Mount the private session boundary before presenting.',
      );
    }
    final result = Completer<T?>();
    void withdrawResult() {
      if (!result.isCompleted) result.complete(null);
    }

    _pendingResults.add(withdrawResult);
    unawaited(
      result.future.then<void>(
        (_) => _pendingResults.remove(withdrawResult),
        onError: (Object _, StackTrace _) =>
            _pendingResults.remove(withdrawResult),
      ),
    );
    unawaited(
      Future<T?>.sync(start).then<void>(
        (value) {
          if (!result.isCompleted) {
            result.complete(admission.isOpen ? value : null);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (result.isCompleted) return;
          if (admission.isOpen) {
            result.completeError(error, stack);
          } else {
            result.complete(null);
          }
        },
      ),
    );
    return result.future;
  }

  @override
  void withdraw() {
    if (_withdrawn) return;
    _withdrawn = true;

    // Dirtying an ancestor from a descendant's build is invalid. Admission
    // still closes now, and the rebuild is scheduled before the next frame.
    if (_binding?.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduleMicrotask(() => _visible.value = false);
    } else {
      _visible.value = false;
    }

    _privateRoot.currentState?.withdrawFocus();
    _withdrawResults();
    unawaited(_cancellation?.cancel());
    _cancellation = null;
  }

  void _withdrawResults() {
    for (final withdrawResult in _pendingResults) {
      withdrawResult();
    }
    _pendingResults.clear();
  }

  @override
  Future<VfDetachResult> detach() async {
    withdraw();
    if (_privateRoot.currentContext == null) return VfDetachResult.detached;
    final frame = _detachFrame ??= _confirmAfterFrame();
    return frame.timeout(
      detachDeadline,
      onTimeout: () => VfDetachResult.pending,
    );
  }

  Future<VfDetachResult> _confirmAfterFrame() async {
    // Flutter finalizes the element tree before endOfFrame completes. Removing
    // the whole private subtree also drops the Navigator's outgoing overlays.
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      await Future<void>.value();
    }
    binding.ensureVisualUpdate();
    await binding.endOfFrame;
    _detachFrame = null;
    return _privateRoot.currentContext == null
        ? VfDetachResult.detached
        : VfDetachResult.pending;
  }
}
