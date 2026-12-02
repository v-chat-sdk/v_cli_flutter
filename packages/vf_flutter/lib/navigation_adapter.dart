/// Flutter route ownership and the portable navigation contracts.
library;

export 'package:vf_contracts/vf_contracts.dart'
    show
        VfAsyncNavigationGuard,
        VfCloseRouteEntry,
        VfGuardAction,
        VfGuardDecision,
        VfGuardRequest,
        VfNavigationEvent,
        VfNavigationGuard,
        VfNavigationIntentId,
        VfNavigationOutcome,
        VfNavigationPhase,
        VfNavigationReason,
        VfNavigationSettlement,
        VfRoute,
        VfRouteEntry,
        VfRouteEntryId,
        VfRouteHandle,
        VfRouteMemoryCodec,
        VfRouteResultCodec,
        VfRouteUrlCodec,
        VfRouter,
        VfTypedNavigation;

export 'vf_flutter.dart'
    show VfFlutterCapabilities, VfFlutterRouterMount, VfRouteScopeBinding;
export 'src/route_definition.dart';
export 'src/route_visibility.dart';
