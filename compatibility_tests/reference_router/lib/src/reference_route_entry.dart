import 'dart:async';

import 'package:vf_flutter/navigation_adapter.dart';

/// One mounted route instance on the in-memory reference router stack.
final class ReferenceRouteEntry {
  ReferenceRouteEntry({
    required this.instanceId,
    required this.route,
    required this.definition,
    required this.binding,
    this.resultCompleter,
    this.visible = true,
  });

  final String instanceId;
  final VfRoute route;
  final VfRouteDefinition definition;
  final VfRouteScopeBinding binding;
  final Completer<Object?>? resultCompleter;
  bool visible;

  void completeResult([Object? value]) {
    final completer = resultCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(value);
    }
  }
}
