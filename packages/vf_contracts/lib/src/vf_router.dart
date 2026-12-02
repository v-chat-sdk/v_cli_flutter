import 'dart:async';

import 'cancellation_signal.dart';
import 'fenced_store.dart';
import 'session_authority.dart';

part 'vf_route.dart';

enum VfNavigationPhase { entered, removed, visibilityChanged }

enum VfGuardAction { allow, deny, redirect }

typedef VfNavigationGuard =
    FutureOr<({VfGuardAction action, VfRoute? to})> Function(VfRoute request);

typedef VfNavigationEvent = ({
  String instanceId,
  VfRoute route,
  VfNavigationPhase phase,
  bool visible,
  Object? result,
});

/// Identifies a navigation attempt within one selected router mount.
extension type const VfNavigationIntentId(String value) {}

/// Identifies a committed lifetime within one selected router mount.
extension type const VfRouteEntryId(String value) {}

/// A committed route entry. Reopening the same URI creates a fresh identity.
typedef VfRouteEntry = ({
  VfRouteEntryId id,
  VfRouteEntryId? parentId,
  String navigatorId,
  VfGenerationId? generation,
});

/// A close request targets an exact entry. A stale or vetoed close returns
/// false, leaving the current stack and its pending results alone.
typedef VfCloseRouteEntry = Future<bool> Function(
  VfRouteEntryId entryId,
  Object? result,
);

typedef VfRouteHandle<R> = ({
  VfRouteEntry entry,
  Future<bool> Function([R? result]) close,
});

/// Admission input for the selected navigator. The chain runs from the
/// outermost matched definition to the resolved destination.
extension type VfGuardRequest._(
  ({
    VfNavigationIntentId id,
    String navigatorId,
    List<VfRoute> chain,
    VfSessionAdmission? session,
    VfCancellationSignal cancellation,
  })
  _input,
) {
  VfGuardRequest({
    required VfNavigationIntentId id,
    required String navigatorId,
    required Iterable<VfRoute> chain,
    VfSessionAdmission? session,
    required VfCancellationSignal cancellation,
  }) : this._((
         id: id,
         navigatorId: navigatorId,
         chain: List.unmodifiable(chain.map((route) => route.snapshot())),
         session: session,
         cancellation: cancellation,
       ));

  VfNavigationIntentId get id => _input.id;
  String get navigatorId => _input.navigatorId;
  List<VfRoute> get chain => _input.chain;
  VfSessionAdmission? get session => _input.session;
  VfCancellationSignal get cancellation => _input.cancellation;
}

/// A guard may allow, deny or redirect an intent. A redirect may carry
/// the original result only when the guard opts in and the adapter checks
/// compatibility with the target result contract.
extension type const VfGuardDecision._(
  ({VfGuardAction action, VfRoute? to, bool preservesResult}) _decision,
) {
  const VfGuardDecision.allow()
    : this._((action: VfGuardAction.allow, to: null, preservesResult: false));

  const VfGuardDecision.deny()
    : this._((action: VfGuardAction.deny, to: null, preservesResult: false));

  const VfGuardDecision.redirect(VfRoute to, {bool preservesResult = false})
    : this._((
        action: VfGuardAction.redirect,
        to: to,
        preservesResult: preservesResult,
      ));

  VfGuardAction get action => _decision.action;
  VfRoute? get to => _decision.to;
  bool get preservesResult => _decision.preservesResult;
}

/// The adapter checks intent and session admission again after awaiting a
/// guard and immediately before any protected entry binds.
typedef VfAsyncNavigationGuard = FutureOr<VfGuardDecision> Function(
  VfGuardRequest request,
);

/// Common route operations. Each mounted entry has its own instance identity.
abstract interface class VfRouter {
  VfRoute? get current;
  Stream<VfNavigationEvent> get events;

  Future<T?> push<T>(VfRoute to);
  Future<bool> pop<T>([T? result]);
  Future<void> replace(VfRoute to);
  Future<void> go(VfRoute to);
}

extension VfTypedNavigation on VfRouter {
  /// Infers the result from the destination. Dispatch uses the destination's
  /// declared result type even when the caller widens the returned future.
  Future<R?> pushTyped<R>(VfRoute<R> to) => to._pushWith(push);
}
