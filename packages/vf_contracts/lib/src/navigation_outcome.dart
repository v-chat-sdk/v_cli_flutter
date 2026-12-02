import 'dart:async';

import 'vf_failure.dart';
import 'vf_router.dart';

enum VfNavigationReason {
  returned,
  closed,
  cancelled,
  denied,
  superseded,
  redirected,
  replaced,
  reset,
  historyRemoved,
  scopeClosed,
  routerClosed,
  failed,
}

typedef VfNavigationOutcome<R> = ({
  VfNavigationIntentId intentId,
  VfRouteEntryId? entryId,
  VfNavigationReason reason,
  R? value,
  VfFailure? failure,
});

/// One push's result boundary, owned by its adapter. Settle at precommit
/// rejection or committed removal, before waiting for a visual detach.
final class VfNavigationSettlement<R> {
  VfNavigationSettlement({required this.intentId, required this._decodeResult});

  final VfNavigationIntentId intentId;
  final Object? Function(Object value) _decodeResult;
  final _completion = Completer<VfNavigationOutcome<R>>();
  VfRouteEntryId? _entryId;
  bool _settled = false;

  Future<VfNavigationOutcome<R>> get outcome => _completion.future;

  /// The ordinary nullable push result projects the same terminal outcome.
  Future<R?> get result async {
    final settled = await outcome;
    final failure = settled.failure;
    if (failure != null) throw failure;
    return settled.value;
  }

  /// Binds this intent to the exact entry after the engine commits it.
  bool commit(VfRouteEntryId entryId) {
    if (_settled || _entryId != null) return false;
    _entryId = entryId;
    return true;
  }

  /// The adapter supplies the observed reason and the committed entry ID,
  /// when one exists. Precommit denial, redirection and supersession require
  /// an uncommitted intent. Removal reasons require a committed entry. Late,
  /// duplicate, foreign-entry and wrong-phase signals return false.
  bool settle(
    VfNavigationReason reason, {
    VfRouteEntryId? entryId,
    Object? value,
    VfFailure? failure,
  }) {
    if (_settled || _entryId != entryId) return false;
    final validPhase = switch (reason) {
      VfNavigationReason.returned ||
      VfNavigationReason.closed ||
      VfNavigationReason.replaced ||
      VfNavigationReason.reset ||
      VfNavigationReason.historyRemoved => entryId != null,
      VfNavigationReason.denied ||
      VfNavigationReason.superseded ||
      VfNavigationReason.redirected => entryId == null,
      VfNavigationReason.cancelled ||
      VfNavigationReason.scopeClosed ||
      VfNavigationReason.routerClosed ||
      VfNavigationReason.failed => true,
    };
    if (!validPhase) return false;
    if ((reason == VfNavigationReason.failed) != (failure != null)) {
      throw ArgumentError(
        'Supply a failure exactly when the reason is failed.',
      );
    }
    if (value != null && reason != VfNavigationReason.returned) {
      throw ArgumentError('A value requires the returned reason.');
    }

    _settled = true;
    R? result;
    if (reason == VfNavigationReason.returned) {
      try {
        final decoded = value == null ? null : _decodeResult(value);
        if (decoded == null || decoded is! R) {
          throw const FormatException('Expected a declared result value.');
        }
        result = decoded as R;
      } on Object {
        reason = VfNavigationReason.failed;
        failure = const VfFailure(
          code: 'invalid_route_result',
          operation: 'settle_navigation',
          message: 'Return a value accepted by the destination result codec.',
        );
      }
    }

    _completion.complete((
      intentId: intentId,
      entryId: entryId,
      reason: reason,
      value: result,
      failure: failure,
    ));
    return true;
  }
}
