part of '../v_cli_flutter.dart';

/// Product options and stable injection keys for the official providers.
final class VfOfficialModuleSet {
  /// Supply [routes] and [_catalog] when their official modules are selected.
  VfOfficialModuleSet({
    Iterable<VfRouteDefinition>? routes,
    this._catalog,
    this._initialLocation = '/',
    this._guard,
    this._cacheMaxEntries = 128,
  }) : _routes = List.unmodifiable(routes ?? const []);

  static const stateId = VfStateModule.id;
  static const routerId = VfRouterModule.id;
  static const httpId = VfHttpModule.id;

  /// Compatibility alias for disabling both storage providers.
  static const storageId = 'storage';

  static const cacheId = VfCacheModule.id;
  static const i18nId = VfLocalizationModule.id;

  static const stateCapability = VfCapability(stateId);
  static const routerCapability = VfCapability('navigation');
  static const httpCapability = VfCapability(httpId);
  static const preferencesCapability =
      VfPreferencesAdapter.preferencesCapability;
  static const secureStorageCapability =
      VfNativeSecureStorageAdapter.nativeSecureCapability;
  static const cacheCapability = VfCapability(cacheId);
  static const i18nCapability = VfCapability('localization');

  /// Resolving this factory creates a controller owned by the requesting scope.
  static const stateKey = VfStateModule.controllerKey;
  static const routerKey = VfRouterModule.routerKey;
  static const httpKey = VfHttpModule.key;
  static const preferencesKey = VfPreferencesModule.key;
  static const secureStorageKey = VfSecureStorageModule.key;
  static const cacheKey = VfCacheModule.cacheKey;
  static const catalogKey = VfLocalizationModule.catalogKey;

  /// The fallback-locale lookup for non-widget consumers.
  ///
  /// Widgets should use [KeyedLocalization.of] to follow Flutter locale changes.
  static const localizationKey = VfLocalizationModule.key;

  final List<VfRouteDefinition> _routes;
  final TranslationCatalog? _catalog;
  final String _initialLocation;
  final VfNavigationGuard? _guard;
  final int _cacheMaxEntries;

  bool _usesOfficial(
    String id,
    String capability,
    Set<String> disabled,
    List<VfModule> additional,
  ) =>
      !disabled.contains(id) &&
      !additional.any(
        (module) =>
            !disabled.contains(module.id) &&
            module.replaces[capability] == id &&
            (module.providedCapabilities.keys.any(
                  (item) => item.id == capability,
                ) ||
                module.capabilities.any((item) => item.id == capability)),
      );

  void _validateOptions(Set<String> disabled, List<VfModule> additional) {
    // The runtime validates replacements. This only checks whether the
    // displaced official provider needs product options.
    bool needsOptions(String id, String capability) =>
        _usesOfficial(id, capability, disabled, additional);

    if (needsOptions(routerId, VfFlutterCapabilities.router.id) &&
        _routes.isEmpty) {
      throw const VfFailure(
        code: 'official_module_configuration_missing',
        operation: 'vf_full_app.start',
        message: 'Supply at least one route for the official router.',
        context: {'moduleId': routerId, 'field': 'routes'},
      );
    }
    if (needsOptions(i18nId, VfLocalizationModule.capability.id) &&
        _catalog == null) {
      throw const VfFailure(
        code: 'official_module_configuration_missing',
        operation: 'vf_full_app.start',
        message: 'Supply a translation catalog for official localization.',
        context: {'moduleId': i18nId, 'field': 'catalog'},
      );
    }
    if (needsOptions(cacheId, VfCacheModule.cacheCapability.id) &&
        _cacheMaxEntries < 1) {
      throw const VfFailure(
        code: 'official_module_configuration_invalid',
        operation: 'vf_full_app.start',
        message: 'Set cacheMaxEntries to a positive number.',
        context: {'moduleId': cacheId, 'field': 'cacheMaxEntries'},
      );
    }
  }

  List<VfModule> _declarations(
    VfValidatedConfig config,
    VfDiagnostics diagnostics,
    VfDiagnosticsConfig policy,
    Set<String> disabled,
    List<VfModule> additional,
  ) {
    final usesRouter = _usesOfficial(
      routerId,
      VfFlutterCapabilities.router.id,
      disabled,
      additional,
    );
    final usesPreferences = _usesOfficial(
      VfPreferencesModule.id,
      VfPreferencesModule.capability.id,
      disabled,
      additional,
    );
    final usesSecureStorage =
        (config.target == VfTarget.android || config.target == VfTarget.ios) &&
        _usesOfficial(
          VfSecureStorageModule.id,
          VfSecureStorageModule.capability.id,
          disabled,
          additional,
        );
    final namespace = usesPreferences || usesSecureStorage
        ? VfStorageNamespace.fromConfig(config)
        // Inactive declarations still contribute their capability facts.
        : VfStorageNamespace(appId: 'vf', environment: 'inactive');
    const storageKeys = {
      'adapter',
      'supported',
      'closed',
      'capabilities',
      'counts',
    };
    return [
      VfStateModule.declare(
        resolveObserver: diagnostics.isEnabled
            ? (scope, cancellation) async {
                final inspection = await scope.root.findAsync(
                  const VfKey<VfScopeInspection>(),
                  cancellation: cancellation,
                );
                return inspection.observeController;
              }
            : null,
      ),
      VfFlutterBootstrap.withModuleInspector(
        VfRouterModule.declare(
          // Inactive router declarations retain the typed bindings and mounts.
          routes: usesRouter ? _routes : const [],
          initialLocation: usesRouter ? _initialLocation : '/',
          guard: usesRouter ? _guard : null,
          diagnostics: diagnostics,
        ),
        key: VfRouterModule.routerKey,
        diagnostics: diagnostics,
        policy: policy,
        namespace: 'vf.router',
        allowedKeys: const {'routeCount', 'truncated', 'routes'},
        snapshot: (router) =>
            (router as VfGoRouterAdapter).diagnosticSnapshot(),
      ),
      VfHttpModule.declare(
        baseUri: config.apiBaseUrl,
        diagnostics: diagnostics,
      ),
      VfFlutterBootstrap.withModuleInspector(
        VfPreferencesModule.declare(
          namespace: namespace,
          diagnostics: diagnostics,
        ),
        key: VfPreferencesModule.key,
        diagnostics: diagnostics,
        policy: policy,
        namespace: 'vf.storage.preferences',
        allowedKeys: storageKeys,
        snapshot: (storage) =>
            (storage as VfPreferencesAdapter).diagnosticSnapshot(),
      ),
      VfFlutterBootstrap.withModuleInspector(
        VfSecureStorageModule.declare(
          namespace: namespace,
          diagnostics: diagnostics,
        ),
        key: VfSecureStorageModule.key,
        diagnostics: diagnostics,
        policy: policy,
        namespace: 'vf.storage.native_secure',
        allowedKeys: storageKeys,
        snapshot: (storage) =>
            (storage as VfNativeSecureStorageAdapter).diagnosticSnapshot(),
      ),
      VfFlutterBootstrap.withModuleInspector(
        VfCacheModule.declare(
          namespace: config.effectiveNamespace,
          maxEntries: _cacheMaxEntries,
          diagnostics: diagnostics,
        ),
        key: VfCacheModule.cacheKey,
        diagnostics: diagnostics,
        policy: policy,
        namespace: 'vf.cache',
        allowedKeys: const {'entries', 'hits', 'misses', 'evictions'},
        snapshot: (cache) => (cache as VfMemoryCache).diagnosticCounts(),
      ),
      VfLocalizationModule.declare(
        // An unconfigured declaration remains inert when disabled or displaced.
        catalog:
            _catalog ??
            TranslationCatalog(
              fallbackLocale: 'en',
              translations: const {'en': {}},
            ),
      ),
    ];
  }
}
