part of '../vf_flutter.dart';

/// Mounts owned presentations against an explicit Material navigator.
///
/// The navigator must live inside this widget's subtree. A scoped dialog or
/// sheet withdraws when its owner retires, including on an ancestor host's
/// navigator. Mount the private page navigator in its [VfSessionVisibilityHost]
/// to withdraw the rest of the session's UI together.
/// Give each mounted host an opaque [id] unique within its runtime. Its VF
/// snackbar layer sits above the hosted navigator. Use the page's native
/// messenger for notices that should stay under that navigator's modals.
final class VfPresentationHost extends StatefulWidget {
  const VfPresentationHost({
    required GlobalKey<VfPresentationHostState> super.key,
    required this.id,
    required this.owner,
    required this.navigatorKey,
    required this.child,
    this.diagnostics,
    this.nativeMessengerKey,
  });

  final String id;
  final VfScope owner;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final VfDiagnosticWriter? diagnostics;

  /// Key for native calls to the messenger inside this host's pages.
  final GlobalKey<ScaffoldMessengerState>? nativeMessengerKey;

  /// Selects only this host. The target may be injected before the widget
  /// mounts. Calls made before mount or after removal fail with a VfFailure.
  static VfPresentationTarget target(GlobalKey<VfPresentationHostState> key) {
    VfPresentationHostState mountedHost(String operation) =>
        key.currentState ?? (throw _presentationHostUnavailable(operation));

    return (
      openDialog:
          <T>(
            owner,
            builder, {
            required barrierDismissible,
            required onDispose,
          }) => mountedHost('dialog.open')._openDialog<T>(
            owner,
            builder,
            barrierDismissible: barrierDismissible,
            onDispose: onDispose,
          ),
      openSheet:
          <T>(
            owner,
            builder, {
            required barrierDismissible,
            required onDispose,
          }) => mountedHost('sheet.open')._openSheet<T>(
            owner,
            builder,
            barrierDismissible: barrierDismissible,
            onDispose: onDispose,
          ),
      openSnackbar: (owner, snackBar) =>
          mountedHost('snackbar.open')._openSnackbar(owner, snackBar),
    );
  }

  @override
  VfPresentationHostState createState() => VfPresentationHostState();
}

/// The mounted host identity selected by [VfPresentationHost.target].
final class VfPresentationHostState extends State<VfPresentationHost> {
  static const _maxQueuedSnackbars = 16;

  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _withdrawModals = <VoidCallback>{};
  final _pendingSnackbars = <_PendingSnackbar>[];
  _ActiveSnackbar? _activeSnackbar;
  VfDiagnosticWriter? _inheritedDiagnostics;
  var _nextId = 0;
  var _dispatchScheduled = false;
  var _withdrawn = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inherited = _InheritedScope.maybeOf(context);
    if (inherited != null &&
        identical(_rootOf(inherited.scope), _rootOf(widget.owner))) {
      _inheritedDiagnostics = inherited.writer;
    } else {
      _inheritedDiagnostics = null;
    }
  }

  @override
  void didUpdateWidget(VfPresentationHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.owner, widget.owner) ||
        !identical(oldWidget.navigatorKey, widget.navigatorKey) ||
        oldWidget.id != widget.id) {
      throw const VfFailure(
        code: 'presentation_host_changed',
        operation: 'presentation.mount',
        message: 'Use a new host key when changing its owner, ID or navigator.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    key: _messengerKey,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      // Native page Scaffolds register with their own messenger. The outer
      // Scaffold is the only subscriber to the dedicated VF messenger.
      body: ScaffoldMessenger(
        key: widget.nativeMessengerKey,
        child: widget.child,
      ),
    ),
  );

  @override
  void dispose() {
    _withdrawn = true;
    for (final withdraw in _withdrawModals.toList()) {
      withdraw();
    }
    final pending = _pendingSnackbars.toList();
    _pendingSnackbars.clear();
    for (final entry in pending) {
      entry.settle(null, 'host_detached');
      entry.finishDetach();
    }
    if (_activeSnackbar case final active?) {
      // Flutter unmounts the host's descendants before disposing this State.
      // Messenger disposal can leave the native closed future unsettled.
      active.entry.settle(null, 'host_detached');
      _finishActiveSnackbar(active);
    }
    super.dispose();
  }

  NavigatorState _requireNavigator(VfScope owner, String operation) {
    _requirePresentationOwner(owner, operation);
    for (VfScope? scope = owner; scope != null; scope = scope.parent) {
      if (!identical(scope, widget.owner)) continue;
      if (_mountedNavigator case final navigator?) return navigator;
      throw _presentationHostUnavailable(operation);
    }
    throw VfFailure(
      code: 'presentation_owner_mismatch',
      operation: operation,
      message: 'Select a host mounted for this scope or one of its ancestors.',
    );
  }

  NavigatorState? get _mountedNavigator {
    final navigator = widget.navigatorKey.currentState;
    if (_withdrawn ||
        navigator == null ||
        !navigator.mounted ||
        !identical(
          navigator.context.findAncestorStateOfType<VfPresentationHostState>(),
          this,
        )) {
      return null;
    }
    return navigator;
  }

  VfModalHandle<T> _openDialog<T>(
    VfScope owner,
    WidgetBuilder builder, {
    required bool barrierDismissible,
    required FutureOr<void> Function()? onDispose,
  }) => _openModal(
    owner,
    kind: 'dialog',
    onDispose: onDispose,
    create: (context, withdrawn) => _OwnedDialogRoute<T>(
      context: context,
      builder: builder,
      withdrawn: withdrawn,
      barrierDismissible: barrierDismissible,
      barrierColor: DialogTheme.of(context).barrierColor ?? Colors.black54,
    ),
  );

  VfModalHandle<T> _openSheet<T>(
    VfScope owner,
    WidgetBuilder builder, {
    required bool barrierDismissible,
    required FutureOr<void> Function()? onDispose,
  }) => _openModal(
    owner,
    kind: 'sheet',
    onDispose: onDispose,
    create: (context, withdrawn) {
      final strings = MaterialLocalizations.of(context);
      return _OwnedBottomSheetRoute<T>(
        builder: builder,
        withdrawn: withdrawn,
        isDismissible: barrierDismissible,
        modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
        barrierLabel: strings.scrimLabel,
        barrierOnTapHint: strings.scrimOnTapHint(strings.bottomSheetLabel),
      );
    },
  );

  VfModalHandle<T> _openModal<T>(
    VfScope owner, {
    required String kind,
    required TransitionRoute<T> Function(BuildContext, ValueListenable<bool>)
    create,
    required FutureOr<void> Function()? onDispose,
  }) {
    final operation = '$kind.open';
    final navigator = _requireNavigator(owner, operation);
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      throw VfFailure(
        code: 'presentation_during_build',
        operation: operation,
        message:
            'Open a modal from an event handler or after the current frame.',
      );
    }
    if (Localizations.of<MaterialLocalizations>(
          navigator.context,
          MaterialLocalizations,
        ) ==
        null) {
      throw _presentationHostUnavailable(operation);
    }

    final withdrawn = ValueNotifier(false);
    final route = create(navigator.context, withdrawn);
    final id = _newId();
    final result = Completer<T?>();
    final detached = Completer<void>();
    final cleanup = Completer<void>();
    // Callers may await only the result. The cleanup error stays available
    // through the exact handle and through diagnostics.
    unawaited(
      cleanup.future.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    String? reason;
    Future<void> Function(T?)? dismissAttached;

    void settle(T? value, String dismissal) {
      if (result.isCompleted) return;
      reason = dismissal;
      result.complete(value);
      _record('settled', kind, id, owner, reason: dismissal);
    }

    void withdraw(T? value, String dismissal) {
      if (result.isCompleted) return;
      settle(value, dismissal);
      // Removal can be requested from a cancellation listener or during a
      // widget/Navigator teardown. Flutter must be outside either mutation.
      scheduleMicrotask(() {
        if (navigator.mounted &&
            identical(route.navigator, navigator) &&
            route.isActive) {
          navigator.removeRoute<T>(route, value);
        }
      });
    }

    void withdrawVisibility(String dismissal) {
      void hide() {
        if (!detached.isCompleted) withdrawn.value = true;
      }

      if (WidgetsBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        scheduleMicrotask(hide);
      } else {
        hide();
      }
      // Native Back can settle the result while Flutter still paints the exit.
      withdraw(null, dismissal);
    }

    void retire() => withdrawVisibility('owner_closed');
    void unmount() => withdrawVisibility('host_detached');

    // Each modal has a private scope containing only its detach lease.
    // Parent shutdown can fence admission immediately, then await the lease
    // before disposing page resources even if the modal is on another host.
    final lease = owner.openChild();
    lease.own(
      detached,
      dispose: (_) async {
        retire();
        await detached.future;
        try {
          await onDispose?.call();
          cleanup.complete();
        } on Object {
          _record(
            'cleanup_failed',
            kind,
            id,
            owner,
            reason: reason,
            error: true,
          );
          cleanup.completeError(
            VfFailure(
              code: 'presentation_cleanup_failed',
              operation: '$kind.dispose',
              message: 'Check the cleanup callback of this presentation.',
              context: {'overlayId': id},
            ),
          );
        }
      },
    );
    final releaseAttachment = owner.trackSessionAttachment(
      withdraw: retire,
      detach: () => _acknowledgePresentationDetach(detached),
    );
    final cancellation = owner.cancellation.onCancel(retire);
    _withdrawModals.add(unmount);
    dismissAttached = (value) {
      if (_withdrawn) {
        unmount();
      } else if (owner.isOpen) {
        withdraw(value, 'dismissed');
      } else {
        retire();
      }
      return cleanup.future;
    };

    void finish() {
      if (detached.isCompleted) return;
      unawaited(cancellation.cancel());
      _withdrawModals.remove(unmount);
      dismissAttached = null;
      _record('detached', kind, id, owner, reason: reason);
      detached.complete();
      releaseAttachment();
      withdrawn.dispose();
      unawaited(_closePresentationLease(lease));
    }

    unawaited(
      route.popped.then<void>((value) {
        if (_withdrawn) {
          settle(null, 'host_detached');
        } else if (owner.isOpen) {
          settle(value, 'native');
        } else {
          settle(null, 'owner_closed');
        }
      }),
    );
    unawaited(
      route.completed.then<void>((_) {
        settle(null, _withdrawn ? 'host_detached' : 'owner_closed');
        finish();
      }),
    );
    try {
      unawaited(navigator.push(route));
      _record('opened', kind, id, owner);
    } on Object {
      withdrawVisibility('open_failed');
      // If push failed after installing the route, wait for its own proof.
      if (route.navigator == null) finish();
      rethrow;
    }
    return (
      id: id,
      result: result.future,
      dismiss: ([T? value]) => dismissAttached?.call(value) ?? cleanup.future,
    );
  }

  VfSnackbarHandle _openSnackbar(VfScope owner, SnackBar snackBar) {
    const operation = 'snackbar.open';
    final navigator = _requireNavigator(owner, operation);
    if (_messengerKey.currentState == null) {
      throw _presentationHostUnavailable(operation);
    }
    if (_pendingSnackbars.length >= _maxQueuedSnackbars) {
      throw const VfFailure(
        code: 'presentation_queue_full',
        operation: operation,
        message: 'Wait for a queued snackbar to finish before showing another.',
      );
    }

    final id = _newId();
    final result = Completer<SnackBarClosedReason?>();
    final removed = Completer<void>();
    final lease = owner.openChild();
    late final _PendingSnackbar entry;
    late final StreamSubscription<void> cancellation;
    VoidCallback? dismissAttached;
    String? dismissal;
    var disposingLease = false;

    void settle(SnackBarClosedReason? value, String reason) {
      if (result.isCompleted) return;
      dismissal = reason;
      result.complete(value);
      _record('settled', 'snackbar', id, owner, reason: reason);
    }

    void acknowledgeRemoval() {
      if (removed.isCompleted) return;
      dismissAttached = null;
      unawaited(cancellation.cancel());
      removed.complete();
      if (!disposingLease) unawaited(_closePresentationLease(lease));
    }

    void finishDetach() {
      acknowledgeRemoval();
      _record('detached', 'snackbar', id, owner, reason: dismissal);
    }

    void remove(String reason, SnackBarClosedReason? value) {
      if (removed.isCompleted) return;
      settle(value, reason);
      if (_pendingSnackbars.remove(entry)) {
        finishDetach();
      } else if (_activeSnackbar case final active?
          when active.entry.id == id) {
        _removeActiveSnackbar(active, value ?? SnackBarClosedReason.remove);
      }
    }

    void retire() => remove('owner_closed', null);
    entry = (
      owner: owner,
      navigator: navigator,
      snackBar: snackBar,
      settle: settle,
      retire: retire,
      acknowledgeRemoval: acknowledgeRemoval,
      finishDetach: finishDetach,
      removed: removed,
      id: id,
    );
    lease.own(
      removed,
      dispose: (_) {
        disposingLease = true;
        retire();
        return removed.future;
      },
    );
    dismissAttached = () => owner.isOpen
        ? remove('dismissed', SnackBarClosedReason.remove)
        : retire();
    cancellation = owner.cancellation.onCancel(retire);
    _pendingSnackbars.add(entry);
    _record('queued', 'snackbar', id, owner);
    _scheduleSnackbarDispatch();

    return (
      id: id,
      result: result.future,
      dismiss: () {
        dismissAttached?.call();
        return removed.future;
      },
    );
  }

  void _scheduleSnackbarDispatch() {
    if (_withdrawn ||
        _dispatchScheduled ||
        _activeSnackbar != null ||
        _pendingSnackbars.isEmpty) {
      return;
    }
    _dispatchScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _dispatchScheduled = false;
      if (!_withdrawn) _dispatchSnackbar();
    });
    binding.ensureVisualUpdate();
  }

  void _dispatchSnackbar() {
    final messenger = _messengerKey.currentState;
    final navigator = _mountedNavigator;
    while (_pendingSnackbars.isNotEmpty) {
      final entry = _pendingSnackbars.removeAt(0);
      if (!entry.owner.isOpen ||
          !identical(navigator, entry.navigator) ||
          messenger == null ||
          !messenger.mounted) {
        entry.settle(
          null,
          entry.owner.isOpen ? 'host_detached' : 'owner_closed',
        );
        entry.finishDetach();
        continue;
      }

      final detached = Completer<void>();
      final releaseAttachment = entry.owner.trackSessionAttachment(
        withdraw: entry.retire,
        detach: () => _acknowledgePresentationDetach(detached),
      );
      final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
      controller;
      try {
        controller = messenger.showSnackBar(entry.snackBar);
      } on Object {
        // Dispatch runs after the frame. At most this failed entry could have
        // reached the dedicated messenger's queue, and it has not built.
        messenger.removeCurrentSnackBar();
        detached.complete();
        releaseAttachment();
        entry.settle(null, 'open_failed');
        entry.finishDetach();
        _scheduleSnackbarDispatch();
        rethrow;
      }

      final active = (
        entry: entry,
        messenger: messenger,
        controller: controller,
        detached: detached,
        releaseAttachment: releaseAttachment,
      );
      _activeSnackbar = active;
      _record('opened', 'snackbar', entry.id, entry.owner);
      unawaited(
        controller.closed.then<void>((reason) async {
          if (!identical(_activeSnackbar?.controller, controller)) return;
          if (entry.owner.isOpen) {
            entry.settle(reason, reason.name);
          } else {
            entry.settle(null, 'owner_closed');
          }
          entry.acknowledgeRemoval();

          // The pinned messenger settles closed before the Scaffold can
          // finalize removal of the widget. Keep this slot through that frame.
          final binding = WidgetsBinding.instance;
          binding.ensureVisualUpdate();
          await binding.endOfFrame;
          _finishActiveSnackbar(active);
        }),
      );
      return;
    }
  }

  void _finishActiveSnackbar(_ActiveSnackbar active) {
    if (!identical(_activeSnackbar?.controller, active.controller)) return;
    _activeSnackbar = null;
    active.detached.complete();
    active.releaseAttachment();
    active.entry.finishDetach();
    _scheduleSnackbarDispatch();
  }

  void _removeActiveSnackbar(
    _ActiveSnackbar active,
    SnackBarClosedReason reason,
  ) {
    scheduleMicrotask(() {
      if (!_withdrawn &&
          !active.entry.removed.isCompleted &&
          identical(_activeSnackbar?.controller, active.controller) &&
          identical(_messengerKey.currentState, active.messenger) &&
          active.messenger.mounted) {
        // Only VF's one active controller uses this dedicated messenger.
        active.messenger.removeCurrentSnackBar(reason: reason);
      }
    });
  }

  String _newId() => '${widget.id}:${++_nextId}';

  void _record(
    String event,
    String kind,
    String id,
    VfScope owner, {
    String? reason,
    bool error = false,
  }) {
    final writer = widget.diagnostics ?? _inheritedDiagnostics;
    if (writer == null) return;
    runZonedGuarded(
      () => writer.record(
        category: 'presentation.$kind',
        severity: error ? 'error' : 'debug',
        operation: event,
        scopeId: owner.id,
        traceId: id,
        data: {
          'kind': kind,
          'hostId': widget.id,
          'overlayId': id,
          'reason': ?reason,
          'state': ?reason,
        },
      ),
      (_, _) {},
    );
  }
}

// Keep the content mounted until the Navigator reports physical detach.
Widget _withdrawableModalContent(
  ValueListenable<bool> withdrawn,
  Widget child,
) => ValueListenableBuilder<bool>(
  valueListenable: withdrawn,
  child: child,
  builder: (_, hidden, child) => ExcludeFocus(
    excluding: hidden,
    child: Offstage(offstage: hidden, child: child),
  ),
);

// Flutter puts the scrim and its semantics in a separate overlay entry.
Widget _withdrawableModalBarrier(
  ValueListenable<bool> withdrawn,
  Widget child,
) => ValueListenableBuilder<bool>(
  valueListenable: withdrawn,
  child: child,
  builder: (_, hidden, child) => hidden ? const SizedBox.shrink() : child!,
);

typedef _PendingSnackbar = ({
  VfScope owner,
  NavigatorState navigator,
  SnackBar snackBar,
  void Function(SnackBarClosedReason?, String) settle,
  VoidCallback retire,
  VoidCallback acknowledgeRemoval,
  VoidCallback finishDetach,
  Completer<void> removed,
  String id,
});

typedef _ActiveSnackbar = ({
  _PendingSnackbar entry,
  ScaffoldMessengerState messenger,
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> controller,
  Completer<void> detached,
  VoidCallback releaseAttachment,
});

Future<VfDetachResult> _acknowledgePresentationDetach(
  Completer<void> detached,
) async {
  if (detached.isCompleted) return VfDetachResult.detached;
  return detached.future
      .then((_) => VfDetachResult.detached)
      .timeout(
        const Duration(seconds: 10),
        onTimeout: () => VfDetachResult.pending,
      );
}

Future<void> _closePresentationLease(VfScope lease) async {
  try {
    await lease.close();
  } on VfFailure catch (failure) {
    // The session authority will close a held lease after detach and purge.
    if (failure.code != 'cleanup_pending') rethrow;
  }
}

VfFailure _presentationHostUnavailable(String operation) => VfFailure(
  code: 'presentation_host_unavailable',
  operation: operation,
  message:
      'Mount the selected Material navigator inside its VF presentation host.',
);
