/// The official GoRouter adapter and the portable navigation contract.
library;

export 'package:vf_contracts/vf_contracts.dart'
    show
        VfCapability,
        VfGuardAction,
        VfNavigationEvent,
        VfNavigationGuard,
        VfNavigationPhase,
        VfRoute,
        VfRouter,
        VfTypedNavigation;
export 'package:vf_flutter/navigation_adapter.dart'
    show VfRouteDefinition, VfRouteTransition;

export 'src/go_router_adapter.dart';
export 'src/router_module.dart' show VfRouterModule;
export 'src/vf_go_route.dart';

/// Package name used by the workspace skeleton.
const String vfRouterPackageName = 'vf_router';
