import 'package:flutter/widgets.dart';
import 'package:vf_flutter/navigation_adapter.dart' show VfFlutterRouterMount;

import 'go_router_adapter.dart';

/// Borrows the official adapter for Flutter mounting.
final class VfGoRouterMount implements VfFlutterRouterMount {
  const VfGoRouterMount(this._adapter);

  final VfGoRouterAdapter _adapter;

  @override
  RouterConfig<Object> get routerConfig => _adapter.routerConfig;
}
