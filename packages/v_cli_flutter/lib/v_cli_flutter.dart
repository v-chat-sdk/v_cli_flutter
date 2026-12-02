/// Default application composition for V CLI Flutter.
library;

import 'package:vf_cache/vf_cache.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_dio/vf_dio.dart';
import 'package:vf_i18n/vf_i18n.dart';
import 'package:vf_router/vf_router.dart';
import 'package:vf_state/vf_state.dart';
import 'package:vf_storage/vf_storage.dart';

export 'package:vf_cache/vf_cache.dart' show VfCacheModule, VfMemoryCache;
export 'package:vf_contracts/vf_contracts.dart' show VfCache, VfStorage;
export 'package:vf_flutter/navigation_adapter.dart'
    show
        VfFlutterCapabilities,
        VfFlutterRouterMount,
        VfRouteMemoryCodec,
        VfRouteUrlCodec,
        VfRouteVisibility;
export 'package:vf_flutter/vf_flutter.dart' hide vfFlutterPackageName;
export 'package:vf_dio/vf_dio.dart' show VfDioHttpClient, VfHttpModule;
export 'package:vf_i18n/vf_i18n.dart'
    show
        KeyedLocalization,
        TranslationCatalog,
        VfLocalization,
        VfLocalizationMount,
        VfLocalizationModule;
export 'package:vf_router/vf_router.dart'
    show
        VfGoRouterAdapter,
        VfGuardAction,
        VfNavigationEvent,
        VfNavigationGuard,
        VfNavigationPhase,
        VfRoute,
        VfRouteDefinition,
        VfRouteTransition,
        VfTypedNavigation,
        VfRouter,
        VfRouterModule;
export 'package:vf_state/vf_state.dart'
    show
        AsyncData,
        AsyncError,
        AsyncLoading,
        AsyncState,
        FlutterComputed,
        FlutterSignal,
        ReadonlySignal,
        VfAsyncWriteGuard,
        VfAsyncStateOwnership,
        VfController,
        VfControllerFactory,
        VfControllerLifecycle,
        VfObsExtension,
        VfOwnedAction,
        VfOwnedActionOwnership,
        VfOwnedAsyncState,
        VfOwnedReactions,
        VfSignalUpdateExtension,
        VfStateModule,
        VfWatch,
        vfComputed,
        vfSignal;
export 'package:vf_storage/vf_storage.dart'
    show
        VfNativeSecureStorageAdapter,
        VfPreferencesAdapter,
        VfPreferencesModule,
        VfSecureStorageModule,
        VfStorageErrorCodes,
        VfStorageNamespace;

part 'src/full_app.dart';
part 'src/official_module_set.dart';

/// Package name used by the workspace skeleton.
const String vCliFlutterPackageName = 'v_cli_flutter';
