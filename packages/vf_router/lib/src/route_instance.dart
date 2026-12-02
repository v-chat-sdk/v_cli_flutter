import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart';

typedef RoutePlacement = ({
  String navigatorId,
  LocalKey? shellKey,
  GlobalKey<NavigatorState> navigatorKey,
});

/// Owns one admitted route scope and every Flutter route attached to it.
final class RouteInstance {
  RouteInstance({
    required this.match,
    required this.prepared,
    required this.parent,
    required this.placement,
    required this.addressable,
    required VfScope mountScope,
    required Iterable<VfRegistration<Object>> registrations,
    required VfRouteEntryId id,
    required VfGenerationId? generation,
    required this.settlement,
  }) : entry = (
         id: id,
         parentId: parent?.entry.id,
         navigatorId: placement.navigatorId,
         generation: generation,
       ),
       binding = VfRouteScopeBinding(
         instanceId: id.value,
         parent: parent?.binding.scope ?? mountScope,
         registrations: registrations,
       ) {
    parent?._children.add(this);
    settlement?.commit(id);
  }

  final RouteMatch match;
  final VfPreparedRoute prepared;
  final RouteInstance? parent;
  final RoutePlacement placement;
  final bool addressable;
  final VfRouteEntry entry;
  final VfRouteScopeBinding binding;
  final VfNavigationSettlement<Object?>? settlement;
  final pageKey = UniqueKey();

  final _ready = Completer<void>();
  final _attachments = <TransitionRoute<Object?>>{};
  final _children = <RouteInstance>{};
  final _closed = Completer<void>();
  final _visibility = ValueNotifier(false);
  bool entered = false;
  bool removed = false;
  bool _closing = false;
  bool popped = false;
  Object? popResult;

  VfRoute get route => prepared.route;
  String get id => entry.id.value;
  ValueListenable<bool> get visibility => _visibility;
  bool get visible => _visibility.value;
  bool get attached => _attachments.isNotEmpty;
  bool get visuallyCurrent => _attachments.any((route) => route.isCurrent);
  Future<void> get ready => _ready.future;
  Future<void> get closed => _closed.future;

  bool setVisible(bool value) {
    if (visible == value) return false;
    _visibility.value = value;
    return true;
  }

  void attach(TransitionRoute<Object?> visualRoute) {
    if (!_attachments.add(visualRoute)) return;
    if (!_ready.isCompleted) _ready.complete();
    unawaited(
      visualRoute.popped.then((result) {
        popped = true;
        popResult = result;
      }),
    );
    unawaited(
      visualRoute.completed.then((_) {
        _attachments.remove(visualRoute);
        _closeWhenDetached();
      }),
    );
  }

  void remove() {
    if (removed) return;
    removed = true;
    binding.scope.closeAdmission();
    setVisible(false);
    if (!_ready.isCompleted) _ready.complete();
    _closeWhenDetached();
  }

  void completeResult(VfNavigationReason removal) {
    final reason = switch ((removal, popped, popResult)) {
      (VfNavigationReason.closed, true, final Object _) =>
        VfNavigationReason.returned,
      _ => removal,
    };
    settlement?.settle(
      reason,
      entryId: entry.id,
      value: reason == VfNavigationReason.returned ? popResult : null,
    );
  }

  void _closeWhenDetached() {
    if (!removed || attached || _closing || _children.isNotEmpty) return;
    _closing = true;
    _closed.complete(_release());
  }

  Future<void> _release() async {
    try {
      await binding.close();
    } on VfFailure catch (failure) {
      if (failure.code != 'cleanup_pending' || entry.generation == null) {
        rethrow;
      }
      // Session authority holds physical disposal until its aggregate private
      // subtree has detached and the retired generation can be purged.
      await binding.scope.whenClosed;
    } finally {
      _visibility.dispose();
      parent?._children.remove(this);
      parent?._closeWhenDetached();
    }
  }
}
