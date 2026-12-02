import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vf_contracts/vf_contracts.dart';

/// The live visibility of the route entry that owns this widget subtree.
///
/// Flutter route adapters publish one listenable per entry. Widgets borrow it
/// while attached and remove any listener they add when they detach. The
/// adapter owns the listenable and publishes false when the entry is removed.
final class VfRouteVisibility extends InheritedWidget {
  const VfRouteVisibility({
    super.key,
    required this.visibility,
    required super.child,
  });

  final ValueListenable<bool> visibility;

  static ValueListenable<bool>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<VfRouteVisibility>()
      ?.visibility;

  static ValueListenable<bool> of(BuildContext context) =>
      maybeOf(context) ??
      (throw const VfFailure(
        code: 'route_visibility_unavailable',
        operation: 'route.visibility',
        message: 'Read route visibility inside a mounted route entry.',
      ));

  @override
  bool updateShouldNotify(VfRouteVisibility oldWidget) =>
      !identical(visibility, oldWidget.visibility);
}
