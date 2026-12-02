import '../cli_version.dart';

/// Requested project-level capability composition action.
enum CapabilityAction { enable, disable, exclude }

/// Pure CLI-15 capability mutation request.
typedef CapabilityChange = ({
  CapabilityAction action,
  String capabilityId,
  String? providerId,
});

/// Pure proposal returned by [ModuleSelection.changeCapability].
typedef CapabilityChangeProposal = ({
  CapabilityAction action,
  String capabilityId,
  String providerId,
  List<String> affectedCapabilities,
  ModuleSelection before,
  ModuleSelection after,
  bool compositionChanged,
  bool changed,
  List<String> addedPackages,
  List<String> removedPackages,
  List<String> retainedPackages,
  List<String> supportedTargets,
  List<String> unsupportedTargets,
  bool requiresDependencyResolution,
});

/// The ordered official modules selected for one generated application.
final class ModuleSelection {
  ModuleSelection._(
    this.composition,
    Iterable<String> modules, [
    Iterable<String> disabledModules = const [],
  ]) : modules = List.unmodifiable(modules),
       disabledModules = List.unmodifiable(disabledModules);

  static const official = [
    'state',
    'router',
    'http',
    'storage',
    'cache',
    'i18n',
  ];
  static const packageConstraint = '^$vfCliVersion';
  static const legacyPackageConstraint = '^0.0.1';

  static bool isManagedPackageConstraint(Object? value) =>
      value == packageConstraint || value == legacyPackageConstraint;

  /// The package that owns this official provider.
  static String? officialProviderPackage(String provider) =>
      _descriptors[provider]?.package;

  static const officialCapabilities = [
    'state',
    'navigation',
    'navigation.flutter_mount',
    'http',
    'storage.preferences',
    'storage.native_secure',
    'cache',
    'localization',
  ];
  static const mandatoryCapabilities = [
    'foundation',
    'core',
    'di',
    'lifecycle',
    'contracts',
    'config',
    'logger',
    'diagnostics',
    'flutter',
  ];

  static const _storage = ['storage.preferences', 'storage.native_secure'];
  static const _routerMountCapability = 'navigation.flutter_mount';
  static const _acceptedTargets = {
    'android',
    'ios',
    'web',
    'macos',
    'windows',
    'linux',
  };
  static const _mandatoryAliases = {
    'foundation',
    'core',
    'di',
    'lifecycle',
    'contracts',
    'config',
    'logger',
    'diagnostics',
    'flutter',
    'vf_core',
    'vf_contracts',
    'vf_config',
    'vf_logger',
    'vf_diagnostics',
    'vf_flutter',
  };

  factory ModuleSelection({
    bool minimal = false,
    List<String> include = const [],
    List<String> exclude = const [],
    List<String> disabled = const [],
  }) {
    if (exclude.isNotEmpty && (minimal || include.isNotEmpty)) {
      throw const FormatException(
        'Use --exclude with the default composition, or use --include to select modules.',
      );
    }
    final String composition;
    final List<String> modules;
    if (include.isEmpty && exclude.isEmpty) {
      composition = minimal ? 'minimal' : 'full';
      modules = minimal ? const [] : official;
    } else {
      final includeMode = include.isNotEmpty;
      final names = <String>{};
      for (final group in includeMode ? include : exclude) {
        for (final value in group.split(',')) {
          final name = value.trim();
          if (name != 'storage' && !_descriptors.containsKey(name)) {
            final choices = [...official, ..._storage].join(', ');
            throw FormatException(
              'Unknown module "$name". Choose from $choices.',
            );
          }
          for (final declaration in name == 'storage' ? _storage : [name]) {
            if (!names.add(declaration)) {
              throw FormatException('Select module "$declaration" only once.');
            }
          }
        }
      }
      final selected = {
        for (final name in _descriptors.keys)
          if (names.contains(name) == includeMode) name,
      };
      composition = 'custom';
      modules = _canonicalModules(selected);
    }
    final installed = _expandModules(modules).toSet();
    final disabledCanonical = _canonicalDisabled(disabled, installed);
    return ModuleSelection._(composition, modules, disabledCanonical);
  }

  /// Reconstructs only compositions emitted by the starter.
  factory ModuleSelection.fromComposition(
    String composition,
    List<String> modules, {
    List<String> disabledModules = const [],
  }) {
    final selection = switch (composition) {
      'full' => ModuleSelection(),
      'minimal' => ModuleSelection(minimal: true),
      'custom' when modules.isEmpty => ModuleSelection(exclude: official),
      'custom' => ModuleSelection(include: modules),
      _ => throw const FormatException('Unknown starter composition.'),
    };
    if (!_sameStrings(modules, selection.modules)) {
      throw const FormatException('Starter module selection is not canonical.');
    }
    if (disabledModules.isEmpty) return selection;
    final installed = selection._declarationIds.toSet();
    final canonicalDisabled = _canonicalDisabled(disabledModules, installed);
    if (!_sameStrings(disabledModules, canonicalDisabled)) {
      throw const FormatException(
        'Starter disabled module selection is not canonical.',
      );
    }
    return ModuleSelection._(
      selection.composition,
      selection.modules,
      canonicalDisabled,
    );
  }

  final String composition;
  final List<String> modules;
  final List<String> disabledModules;

  bool get full => composition == 'full';

  /// Whether the official router package is installed in this composition.
  bool get hasRouter => modules.contains('router');

  /// Whether the official router provider is installed and active at startup.
  bool get hasActiveRouter => isModuleActive('router');

  /// Whether the official localization provider is installed and active.
  bool get hasActiveI18n => isModuleActive('i18n');

  /// Whether any official storage provider is installed and active.
  bool get hasActiveStorage => _activeDeclarationIds.any(_storage.contains);

  /// Canonical active declaration IDs in official order.
  List<String> get activeModules => List.unmodifiable(_activeDeclarationIds);

  bool isModuleDisabled(String id) => disabledModules.contains(id);

  bool isModuleActive(String id) =>
      _declarationIds.contains(id) && !disabledModules.contains(id);

  bool isCapabilityDisabled(String capabilityId) =>
      disabledProviders.containsKey(capabilityId);

  /// Active capability IDs and their providers in the generated startup plan.
  Map<String, String> get planningProviders => Map.unmodifiable({
    for (final id in _activeDeclarationIds)
      for (final capability in _descriptors[id]!.capabilities) capability: id,
  });

  /// Installed capability IDs and their providers, including runtime-disabled.
  Map<String, String> get installedProviders => Map.unmodifiable({
    for (final id in _declarationIds)
      for (final capability in _descriptors[id]!.capabilities) capability: id,
  });

  /// Runtime-disabled capability IDs whose provider packages stay installed.
  Map<String, String> get disabledProviders => Map.unmodifiable({
    for (final id in disabledModules)
      for (final capability in _descriptors[id]!.capabilities) capability: id,
  });

  /// Native secure storage's public declaration only supports these targets.
  bool supportsPlanningTarget(String capability, String target) =>
      capability != 'storage.native_secure' ||
      const {'android', 'ios'}.contains(target);

  /// Packages whose noncanonical sources can invalidate these provider facts.
  Set<String> get planningPackages => {
    ...packages,
    'material_ui',
    'vf_config',
    'vf_contracts',
    'vf_core',
    'vf_diagnostics',
    'vf_flutter',
    'vf_logger',
    for (final id in _declarationIds) _descriptors[id]!.package,
    if (hasRouter) 'go_router',
    if (modules.contains('state')) ...const {'signals_flutter', 'signals_core'},
    if (modules.contains('http')) ...const {'dio', 'dio_web_adapter'},
    if (hasStorage) ...const {'shared_preferences', 'flutter_secure_storage'},
    if (modules.contains('i18n')) 'intl',
  };

  Iterable<String> get _declarationIds => _expandModules(modules);

  Iterable<String> get _activeDeclarationIds =>
      _declarationIds.where((id) => !disabledModules.contains(id));

  /// Canonical factory calls to emit inside the validated startup callback.
  Iterable<String> get declarations =>
      _renderDeclarations(activeOnly: false, includeGuard: false);

  /// Canonical factory calls adding `guard: vfGeneratedGuard` on active router.
  Iterable<String> declarationsWithGuard() =>
      _renderDeclarations(activeOnly: false, includeGuard: true);

  /// Active-only factory calls omitting runtime-disabled modules.
  Iterable<String> get activeDeclarations =>
      _renderDeclarations(activeOnly: true, includeGuard: false);

  /// Active-only factory calls adding `guard: vfGeneratedGuard` on router.
  Iterable<String> activeDeclarationsWithGuard() =>
      _renderDeclarations(activeOnly: true, includeGuard: true);

  bool get hasStorage => _declarationIds.any(_storage.contains);

  /// Direct packages used by the generated facade and its declarations.
  Iterable<String> get packages => full
      ? const ['v_cli_flutter']
      : {
          'vf_flutter',
          if (modules.contains('cache') || hasStorage) 'vf_contracts',
          for (final id in _declarationIds) _descriptors[id]!.package,
        };

  /// Public Dart imports and exports for this composition.
  Iterable<String> directives({
    required bool exporting,
    bool includeTypedNavigation = false,
    bool includeStateHelpers = false,
  }) sync* {
    final selected = packages.toList()..sort();
    for (final package in selected) {
      if (package == 'vf_contracts' && !exporting) continue;
      final contracts = [
        if (modules.contains('cache')) 'VfCache',
        if (hasStorage) 'VfStorage',
      ];
      final filter = package == 'vf_contracts'
          ? ' show ${contracts.join(', ')}'
          : exporting
          ? _exports[package] ?? ''
          : '';
      final helpers = exporting && package == 'vf_state' && includeStateHelpers
          ? ''',
        AsyncData,
        AsyncError,
        AsyncLoading,
        AsyncState,
        VfAsyncStateOwnership,
        VfOwnedAction,
        VfOwnedActionOwnership,
        VfOwnedAsyncState,
        VfOwnedReactions'''
          : '';
      yield "${exporting ? 'export' : 'import'} 'package:$package/$package.dart'$filter$helpers;";
    }
    if (!full && exporting && hasRouter) {
      yield includeTypedNavigation
          ? "export 'package:vf_flutter/navigation_adapter.dart'\n"
                '    show\n'
                '        VfFlutterCapabilities,\n'
                '        VfFlutterRouterMount,\n'
                '        VfRouteMemoryCodec,\n'
                '        VfRouteTransition,\n'
                '        VfRouteUrlCodec,\n'
                '        VfRouteVisibility,\n'
                '        VfTypedNavigation;'
          : "export 'package:vf_flutter/navigation_adapter.dart'\n"
                '    show\n'
                '        VfFlutterCapabilities,\n'
                '        VfFlutterRouterMount,\n'
                '        VfRouteMemoryCodec,\n'
                '        VfRouteUrlCodec,\n'
                '        VfRouteVisibility;';
    }
  }

  /// Proposes one validated capability enable, runtime-disable or exclusion.
  CapabilityChangeProposal changeCapability(
    CapabilityChange change, {
    required List<String> projectTargets,
    required Set<String> requiredCapabilities,
  }) {
    final targets = _validateTargets(projectTargets);
    final capabilityId = change.capabilityId;
    if (capabilityId.isEmpty ||
        capabilityId.trim() != capabilityId ||
        RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(capabilityId)) {
      throw const FormatException('Supply a valid canonical capability ID.');
    }
    if (_mandatoryAliases.contains(capabilityId)) {
      if (change.action == CapabilityAction.enable) {
        throw FormatException(
          'Capability "$capabilityId" is part of the mandatory VF foundation and is always active.',
        );
      }
      throw FormatException(
        'Capability "$capabilityId" is part of the mandatory VF foundation and cannot be disabled or excluded.',
      );
    }
    if (change.providerId != null && change.action != CapabilityAction.enable) {
      throw const FormatException(
        'Specify a provider only when enabling a capability.',
      );
    }
    if (capabilityId == 'storage') {
      throw const FormatException(
        'Storage capabilities are distinct. Choose "storage.preferences" or "storage.native_secure".',
      );
    }
    if (capabilityId == _routerMountCapability) {
      throw FormatException(
        'Capability "$_routerMountCapability" shares the indivisible "router" activation unit with "navigation". '
        'Change "navigation" to ${change.action.name} the router unit together.',
      );
    }
    final resolved = _resolveCapabilityUnit(capabilityId);
    final providerId = resolved.providerId;
    final affectedCapabilities = List<String>.unmodifiable(
      resolved.capabilities,
    );
    if (change.action == CapabilityAction.enable && change.providerId != null) {
      final requested = change.providerId!;
      if (requested.isEmpty ||
          requested.trim() != requested ||
          RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(requested)) {
        throw const FormatException('Supply a valid canonical provider ID.');
      }
      if (requested != providerId) {
        throw FormatException(
          'Provider "$requested" is not an available official provider for capability "$capabilityId". '
          'Use "$providerId" or install a compatible adapter.',
        );
      }
    }
    final supportedTargets = List<String>.unmodifiable(
      targets.where((target) => supportsPlanningTarget(capabilityId, target)),
    );
    final unsupportedTargets = List<String>.unmodifiable(
      targets.where((target) => !supportedTargets.contains(target)),
    );
    final installed = _declarationIds.toSet();
    final ModuleSelection after;
    switch (change.action) {
      case CapabilityAction.enable:
        if (supportedTargets.isEmpty) {
          throw FormatException(
            'Capability "$capabilityId" is not supported on any declared project target (${targets.join(', ')}).',
          );
        }
        if (installed.contains(providerId)) {
          after = disabledModules.contains(providerId)
              ? ModuleSelection._(
                  composition,
                  modules,
                  disabledModules.where((id) => id != providerId),
                )
              : this;
        } else {
          final nextInstalled = {...installed, providerId};
          after = ModuleSelection._(
            'custom',
            _canonicalModules(nextInstalled),
            disabledModules,
          );
        }
      case CapabilityAction.disable:
        _requireNotNeeded(
          change.action,
          capabilityId,
          affectedCapabilities,
          requiredCapabilities,
        );
        if (!installed.contains(providerId)) {
          throw FormatException(
            'Capability "$capabilityId" is excluded from this $composition composition and cannot be runtime-disabled.',
          );
        }
        after = disabledModules.contains(providerId)
            ? this
            : ModuleSelection._(
                composition,
                modules,
                _canonicalDisabled([...disabledModules, providerId], installed),
              );
      case CapabilityAction.exclude:
        _requireNotNeeded(
          change.action,
          capabilityId,
          affectedCapabilities,
          requiredCapabilities,
        );
        if (!installed.contains(providerId)) {
          after = this;
        } else {
          final nextInstalled = {...installed}..remove(providerId);
          final nextDisabled = disabledModules
              .where((id) => id != providerId)
              .toList();
          after = ModuleSelection._(
            'custom',
            _canonicalModules(nextInstalled),
            nextDisabled,
          );
        }
    }
    final beforePackages = packages.toSet();
    final afterPackages = after.packages.toSet();
    final addedPackages = List<String>.unmodifiable(
      afterPackages.difference(beforePackages).toList()..sort(),
    );
    final removedPackages = List<String>.unmodifiable(
      beforePackages.difference(afterPackages).toList()..sort(),
    );
    final retainedPackages = List<String>.unmodifiable(
      beforePackages.intersection(afterPackages).toList()..sort(),
    );
    final compositionChanged = composition != after.composition;
    final changed =
        compositionChanged ||
        !_sameStrings(modules, after.modules) ||
        !_sameStrings(disabledModules, after.disabledModules);
    return (
      action: change.action,
      capabilityId: capabilityId,
      providerId: providerId,
      affectedCapabilities: affectedCapabilities,
      before: this,
      after: after,
      compositionChanged: compositionChanged,
      changed: changed,
      addedPackages: addedPackages,
      removedPackages: removedPackages,
      retainedPackages: retainedPackages,
      supportedTargets: supportedTargets,
      unsupportedTargets: unsupportedTargets,
      requiresDependencyResolution:
          addedPackages.isNotEmpty || removedPackages.isNotEmpty,
    );
  }

  Iterable<String> _renderDeclarations({
    required bool activeOnly,
    required bool includeGuard,
  }) sync* {
    final ids = activeOnly ? _activeDeclarationIds : _declarationIds;
    for (final id in ids) {
      final disabled = disabledModules.contains(id);
      if (id == 'router') {
        yield _routerDeclaration(
          active: !disabled,
          includeGuard: !disabled && includeGuard,
        );
      } else if (disabled && id == 'i18n') {
        yield _disabledLocalizationDeclaration;
      } else if (disabled && id == 'storage.preferences') {
        yield _disabledPreferencesDeclaration;
      } else if (disabled && id == 'storage.native_secure') {
        yield _disabledSecureStorageDeclaration;
      } else {
        yield _descriptors[id]!.declaration;
      }
    }
  }

  // Keep the app-local API aligned with the curated full composition.
  static const _exports = {
    'vf_cache': ' show VfCacheModule, VfMemoryCache',
    'vf_flutter': ' hide vfFlutterPackageName',
    'vf_dio': '''

    show
        VfCancellationSignal,
        VfDioHttpClient,
        VfHttpClient,
        VfHttpModule,
        VfHttpResponse''',
    'vf_i18n': '''

    show
        KeyedLocalization,
        TranslationCatalog,
        VfLocalization,
        VfLocalizationModule''',
    'vf_router': '''

    show
        VfGoRouterAdapter,
        VfGuardAction,
        VfNavigationEvent,
        VfNavigationGuard,
        VfNavigationPhase,
        VfRoute,
        VfRouteDefinition,
        VfRouter,
        VfRouterModule''',
    'vf_state': '''

    show
        FlutterComputed,
        FlutterSignal,
        ReadonlySignal,
        VfAsyncWriteGuard,
        VfController,
        VfControllerFactory,
        VfControllerLifecycle,
        VfObsExtension,
        VfSignalUpdateExtension,
        VfStateModule,
        VfWatch,
        vfComputed,
        vfSignal''',
    'vf_storage': '''

    show
        VfNativeSecureStorageAdapter,
        VfPreferencesAdapter,
        VfPreferencesModule,
        VfSecureStorageModule,
        VfStorageErrorCodes,
        VfStorageNamespace''',
  };
}

Iterable<String> _expandModules(Iterable<String> modules) => modules.expand(
  (name) => name == 'storage' ? ModuleSelection._storage : [name],
);

List<String> _canonicalModules(Set<String> selected) => [
  for (final name in ModuleSelection.official)
    if (name == 'storage')
      if (selected.containsAll(ModuleSelection._storage))
        name
      else
        ...ModuleSelection._storage.where(selected.contains)
    else if (selected.contains(name))
      name,
];

List<String> _canonicalDisabled(
  Iterable<String> disabled,
  Set<String> installed,
) {
  final names = <String>{};
  for (final name in disabled) {
    if (name == 'storage') {
      throw const FormatException(
        'Disable storage providers individually using "storage.preferences" or "storage.native_secure".',
      );
    }
    if (!_descriptors.containsKey(name)) {
      throw FormatException(
        'Unknown disabled module "$name". Choose from ${_descriptors.keys.join(', ')}.',
      );
    }
    if (!names.add(name)) {
      throw FormatException('Disable module "$name" only once.');
    }
    if (!installed.contains(name)) {
      throw FormatException('Cannot disable excluded module "$name".');
    }
  }
  return [
    for (final id in _descriptors.keys)
      if (names.contains(id)) id,
  ];
}

List<String> _validateTargets(List<String> projectTargets) {
  if (projectTargets.isEmpty) {
    throw const FormatException('Declare at least one project target.');
  }
  final seen = <String>{};
  for (final target in projectTargets) {
    if (!ModuleSelection._acceptedTargets.contains(target) ||
        !seen.add(target)) {
      throw FormatException(
        'Use unique canonical project targets: ${ModuleSelection._acceptedTargets.join(', ')}.',
      );
    }
  }
  return List.unmodifiable(projectTargets);
}

({String providerId, List<String> capabilities}) _resolveCapabilityUnit(
  String capabilityId,
) {
  if (capabilityId == 'router') {
    throw const FormatException(
      'Unknown capability "router". Use "navigation" for the official "router" provider.',
    );
  }
  if (capabilityId == 'i18n') {
    throw const FormatException(
      'Unknown capability "i18n". Use "localization" for the official "i18n" provider.',
    );
  }
  for (final entry in _descriptors.entries) {
    if (entry.value.capabilities.contains(capabilityId)) {
      return (providerId: entry.key, capabilities: entry.value.capabilities);
    }
  }
  throw FormatException(
    'Unknown capability "$capabilityId". Choose from ${ModuleSelection.officialCapabilities.join(', ')}.',
  );
}

void _requireNotNeeded(
  CapabilityAction action,
  String capabilityId,
  List<String> affectedCapabilities,
  Set<String> requiredCapabilities,
) {
  final blocked = affectedCapabilities
      .where(requiredCapabilities.contains)
      .toList();
  if (blocked.isNotEmpty) {
    throw FormatException(
      'Cannot ${action.name} "$capabilityId" because the project requires ${blocked.join(', ')}.',
    );
  }
}

bool _sameStrings(List<String> actual, List<String> expected) =>
    actual.length == expected.length &&
    actual.indexed.every((entry) => entry.$2 == expected[entry.$1]);

String _routerDeclaration({required bool active, required bool includeGuard}) =>
    '''VfFlutterBootstrap.withModuleInspector(
  VfRouterModule.declare(
    routes: ${active ? '_routes(config)' : 'const []'},
${includeGuard ? '    guard: vfGeneratedGuard,\n' : ''}    diagnostics: diagnostics,
  ),
  key: VfRouterModule.routerKey,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.router',
  allowedKeys: const {'routeCount', 'truncated', 'routes'},
  snapshot: (router) =>
      (router as VfGoRouterAdapter).diagnosticSnapshot(),
)''';

const _disabledLocalizationDeclaration = '''VfLocalizationModule.declare(
  catalog: TranslationCatalog(
    fallbackLocale: 'en',
    translations: const {'en': {}},
  ),
)''';

const _disabledPreferencesDeclaration =
    '''VfFlutterBootstrap.withModuleInspector(
  VfPreferencesModule.declare(
    namespace: VfStorageNamespace(appId: 'vf', environment: 'inactive'),
    diagnostics: diagnostics,
  ),
  key: VfPreferencesModule.key,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.storage.preferences',
  allowedKeys: const {
    'adapter',
    'supported',
    'closed',
    'capabilities',
    'counts',
  },
  snapshot: (storage) =>
      (storage as VfPreferencesAdapter).diagnosticSnapshot(),
)''';

const _disabledSecureStorageDeclaration =
    '''VfFlutterBootstrap.withModuleInspector(
  VfSecureStorageModule.declare(
    namespace: VfStorageNamespace(appId: 'vf', environment: 'inactive'),
    diagnostics: diagnostics,
  ),
  key: VfSecureStorageModule.key,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.storage.native_secure',
  allowedKeys: const {
    'adapter',
    'supported',
    'closed',
    'capabilities',
    'counts',
  },
  snapshot: (storage) =>
      (storage as VfNativeSecureStorageAdapter).diagnosticSnapshot(),
)''';

// Host-side selections refer to the owning public declarations. Registration,
// binding identities, and targets remain in those declarations.
const _descriptors =
    <String, ({String package, List<String> capabilities, String declaration})>{
      'state': (
        package: 'vf_state',
        capabilities: ['state'],
        declaration: '''VfStateModule.declare(
  resolveObserver: diagnostics.isEnabled
      ? (scope, cancellation) async {
          final inspection = await scope.root.findAsync(
            const VfKey<VfScopeInspection>(),
            cancellation: cancellation,
          );
          return inspection.observeController;
        }
      : null,
)''',
      ),
      'router': (
        package: 'vf_router',
        capabilities: ['navigation', 'navigation.flutter_mount'],
        declaration: '''VfFlutterBootstrap.withModuleInspector(
  VfRouterModule.declare(
    routes: _routes(config),
    diagnostics: diagnostics,
  ),
  key: VfRouterModule.routerKey,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.router',
  allowedKeys: const {'routeCount', 'truncated', 'routes'},
  snapshot: (router) =>
      (router as VfGoRouterAdapter).diagnosticSnapshot(),
)''',
      ),
      'http': (
        package: 'vf_dio',
        capabilities: ['http'],
        declaration: '''VfHttpModule.declare(
  baseUri: validated.apiBaseUrl,
  diagnostics: diagnostics,
)''',
      ),
      'storage.preferences': (
        package: 'vf_storage',
        capabilities: ['storage.preferences'],
        declaration: '''VfFlutterBootstrap.withModuleInspector(
  VfPreferencesModule.declare(
    namespace: _storageNamespace(
      validated,
      extensions,
      VfPreferencesModule.id,
      VfPreferencesModule.capability,
    ),
    diagnostics: diagnostics,
  ),
  key: VfPreferencesModule.key,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.storage.preferences',
  allowedKeys: const {
    'adapter',
    'supported',
    'closed',
    'capabilities',
    'counts',
  },
  snapshot: (storage) =>
      (storage as VfPreferencesAdapter).diagnosticSnapshot(),
)''',
      ),
      'storage.native_secure': (
        package: 'vf_storage',
        capabilities: ['storage.native_secure'],
        declaration: '''VfFlutterBootstrap.withModuleInspector(
  VfSecureStorageModule.declare(
    namespace: _storageNamespace(
      validated,
      extensions,
      VfSecureStorageModule.id,
      VfSecureStorageModule.capability,
      supported:
          validated.target == VfTarget.android ||
          validated.target == VfTarget.ios,
    ),
    diagnostics: diagnostics,
  ),
  key: VfSecureStorageModule.key,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.storage.native_secure',
  allowedKeys: const {
    'adapter',
    'supported',
    'closed',
    'capabilities',
    'counts',
  },
  snapshot: (storage) =>
      (storage as VfNativeSecureStorageAdapter).diagnosticSnapshot(),
)''',
      ),
      'cache': (
        package: 'vf_cache',
        capabilities: ['cache'],
        declaration: '''VfFlutterBootstrap.withModuleInspector(
  VfCacheModule.declare(
    namespace: validated.effectiveNamespace,
    diagnostics: diagnostics,
  ),
  key: VfCacheModule.cacheKey,
  diagnostics: diagnostics,
  policy: policy,
  namespace: 'vf.cache',
  allowedKeys: const {'entries', 'hits', 'misses', 'evictions'},
  snapshot: (cache) => (cache as VfMemoryCache).diagnosticCounts(),
)''',
      ),
      'i18n': (
        package: 'vf_i18n',
        capabilities: ['localization'],
        declaration: 'VfLocalizationModule.declare(catalog: _catalog())',
      ),
    };
