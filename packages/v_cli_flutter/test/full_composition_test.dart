import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

VfAppConfig _config({
  String selected = 'dev',
  String storageNamespace = 'full.dev',
}) => VfAppConfig(
  appId: 'example.full',
  selectedEnvironment: selected,
  environments: {
    'dev': VfEnvironmentConfig(
      name: 'dev',
      role: VfEnvironmentRole.development,
      apiBaseUrl: Uri.parse('https://api.example.test/v1/'),
      storageNamespace: storageNamespace,
      inspectionEnabled: true,
    ),
  },
);

TranslationCatalog _catalog() => TranslationCatalog(
  fallbackLocale: 'en',
  translations: const {
    'en': {'welcome': 'Full composition'},
    'ar': {'welcome': 'مرحبًا'},
  },
);

Matcher _throwsFailure(String code) =>
    throwsA(isA<VfFailure>().having((failure) => failure.code, 'code', code));

Future<List<VfDiagnosticEvent>> _events(VfFlutterBootstrap app) async =>
    (await app.diagnostics.readEvents(
      sessionId: app.diagnostics.identity.sessionId,
    )).events;

Set<String?> _readyModules(Iterable<VfDiagnosticEvent> events) => {
  for (final event in events)
    if (event.operation == 'module_ready') event.moduleId,
};

VfOfficialModuleSet _official() => VfOfficialModuleSet(
  routes: [VfRouteDefinition(path: '/', builder: (_, _) => const SizedBox())],
  catalog: _catalog(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final consoleEnabled in [false, true]) {
    test(
      'full app event sink works with console enabled: $consoleEnabled',
      () async {
        final lines = <String>[];
        final events = <VfDiagnosticEvent>[];
        await runZoned(
          () async {
            final app = await VfFullApp.start(
              config: _config(),
              modules: _official(),
              logSinks: [if (consoleEnabled) const VfConsoleLogSink()],
              eventSinks: [VfEventSink(events.add)],
            );
            addTearDown(app.close);
            await app.logger.warn('console probe', category: 'test.console');
            await Future<void>.delayed(Duration.zero);
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => lines.add(line),
          ),
        );

        final event = events.singleWhere(
          (event) => event.category == 'test.console',
        );
        expect(event.severity, 'warning');
        expect(lines, consoleEnabled ? [contains(event.eventId)] : isEmpty);
      },
    );
  }

  test(
    'starts seven official providers with live services and isolated roots',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final modules = _official();
      VfRouter? routerDuringReadiness;
      final first = await VfFullApp.start(
        config: _config(),
        modules: modules,
        additionalModules: [
          VfModule(
            'route-consumer',
            requiresCapabilities: const {'navigation'},
            initialize: (context) async {
              routerDuringReadiness = await context.resolve(
                VfOfficialModuleSet.routerKey,
              );
            },
          ),
        ],
      );
      addTearDown(first.close);
      final second = await VfFullApp.start(config: _config(), modules: modules);
      addTearDown(second.close);

      final root = first.runtime.root;
      expect(second.runtime.root, isNot(same(root)));
      const officialIds = {
        'state',
        'router',
        'http',
        'storage.preferences',
        'storage.native_secure',
        'cache',
        'i18n',
      };
      expect(_readyModules(await _events(first)), {
        ...officialIds,
        'route-consumer',
      });
      expect(_readyModules(await _events(second)), officialIds);

      final scope = root.openChild();
      final factory = await first.runtime.require(VfStateModule.capability);
      final state = await factory(scope);
      final signal = state.ownSignal(1.obs);
      expect(state.isInitialized, isTrue);
      expect(state.updateIfActive(signal, (value) => value + 1), isTrue);
      expect(signal.value, 2);
      final stateSnapshot = await first.diagnostics.snapshot();
      expect(
        stateSnapshot.sections['vf.state'],
        containsPair(
          'items',
          contains(
            allOf(
              containsPair('scopeId', scope.id),
              containsPair('signalCount', 1),
              containsPair('writeCount', 1),
            ),
          ),
        ),
      );
      expect(
        await scope.resolve(VfOfficialModuleSet.stateKey),
        isNot(same(state)),
      );
      await scope.close();
      expect(state.isDisposed, isTrue);
      expect(signal.disposed, isTrue);

      final router = await root.resolve(VfOfficialModuleSet.routerKey);
      final http =
          await root.resolve(VfOfficialModuleSet.httpKey) as VfDioHttpClient;
      final prefs = await root.resolve(
        VfOfficialModuleSet.preferencesKey,
      ) as VfPreferencesAdapter;
      final secure = await root.resolve(
        VfOfficialModuleSet.secureStorageKey,
      ) as VfNativeSecureStorageAdapter;
      expect(router, isA<VfGoRouterAdapter>());
      expect(routerDuringReadiness, same(router));
      expect(
        await first.runtime.require(VfFlutterCapabilities.router),
        same(router),
      );
      final mount = await first.runtime.require(
        VfFlutterCapabilities.routerMount,
      );
      expect(
        mount.routerConfig,
        same((router as VfGoRouterAdapter).routerConfig),
      );
      expect(http.dio.options.baseUrl, 'https://api.example.test/v1/');
      expect(prefs.namespace.appId, 'example.full');
      expect(prefs.namespace.environment, 'dev');
      expect(prefs.namespace.namespace, 'full.dev');
      expect(secure.namespace.prefix, prefs.namespace.prefix);
      expect(
        (await root.resolve(VfOfficialModuleSet.localizationKey))
            .translate('welcome'),
        'Full composition',
      );

      final cache = await root.resolve(VfOfficialModuleSet.cacheKey);
      final otherCache = await second.runtime.root.resolve(
        VfOfficialModuleSet.cacheKey,
      );
      cache.write('private-fixture-key', 'private-fixture-value');
      expect(cache.read('private-fixture-key'), 'private-fixture-value');
      expect(otherCache.read('private-fixture-key'), isNull);
      final snapshot = await first.diagnostics.snapshot();
      expect(snapshot.sections['vf.cache'], containsPair('entries', 1));
      expect(snapshot.sections['vf.router'], containsPair('routeCount', 0));
      expect(snapshot.sections['vf.storage.preferences'], contains('counts'));
      expect(snapshot.sections['vf.storage.native_secure'], contains('counts'));
      expect(snapshot.toJson().toString(), isNot(contains('private-fixture')));
      expect(snapshot.toJson().toString(), isNot(contains('https://')));

      await first.close();
      expect(http.isClosed, isTrue);
      expect(prefs.isClosed, isTrue);
      expect(secure.isClosed, isTrue);
      expect(() => cache.read('private-fixture-key'), throwsStateError);
      expect((await first.diagnostics.snapshot()).sections, isEmpty);
      expect(second.runtime.root.isOpen, isTrue);
    },
  );

  test(
    'disabled modules and replacements skip their official registrations',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final replacement = VfDioHttpClient();
      addTearDown(replacement.close);
      final app = await VfFullApp.start(
        config: _config(),
        modules: VfOfficialModuleSet(),
        disabledModules: const {'router', 'i18n'},
        additionalModules: [
          VfModule(
            'custom-http',
            providedCapabilities: {VfHttpModule.capability: VfHttpModule.key},
            replaces: const {'http': VfHttpModule.id},
            registrations: [
              VfRegistration<VfHttpClient>.value(
                VfHttpModule.key,
                replacement,
                bindingId: 'custom-http',
              ),
            ],
          ),
          VfHttpModule.declare(
            baseUri: Uri.parse('https://named.example.test/'),
            qualifier: 'named',
          ),
        ],
      );
      addTearDown(app.close);
      expect(_readyModules(await _events(app)), {
        'state',
        'storage.preferences',
        'storage.native_secure',
        'cache',
        'custom-http',
        'http.named',
      });
      final named = await app.runtime.require(
        VfHttpModule.capabilityFor('named'),
      );
      expect(
        named,
        same(await app.runtime.root.resolve(VfHttpModule.keyFor('named'))),
      );
      expect(named, isNot(same(replacement)));
      expect(
        await app.runtime.require(VfHttpModule.capability),
        same(replacement),
      );
      expect(
        await app.runtime.root.resolve(VfOfficialModuleSet.httpKey),
        same(replacement),
      );
      await expectLater(
        app.runtime.root.resolve(VfOfficialModuleSet.routerKey),
        _throwsFailure('registration_missing'),
      );
      await expectLater(
        app.runtime.root.resolve(VfOfficialModuleSet.catalogKey),
        _throwsFailure('registration_missing'),
      );
      await app.close();
      expect(replacement.isClosed, isFalse);
    },
  );

  test(
    'invalid config and module declarations fail before readiness',
    () async {
      var starts = 0;
      final probe = VfModule('aaa-probe', initialize: (_) => starts++);
      Future<VfFlutterBootstrap> start({
        String selected = 'dev',
        VfOfficialModuleSet? modules,
        Set<String> disabled = const {},
        List<VfModule> extras = const [],
      }) => VfFullApp.start(
        config: _config(selected: selected),
        modules: modules ?? _official(),
        disabledModules: disabled,
        additionalModules: [probe, ...extras],
      );
      final duplicate = VfModule(
        'custom-http',
        capabilities: const [VfOfficialModuleSet.httpCapability],
      );
      final replacement = VfModule(
        'replacement-http',
        providedCapabilities: {VfHttpModule.capability: VfHttpModule.key},
        replaces: const {'http': VfHttpModule.id},
        registrations: [
          VfRegistration<VfHttpClient>.lazy(
            VfHttpModule.key,
            (_) => VfDioHttpClient(),
            bindingId: 'replacement-http',
          ),
        ],
      );

      await expectLater(start(selected: 'unknown'), throwsA(isA<VfFailure>()));
      await expectLater(
        start(disabled: {'missing'}),
        _throwsFailure('module_missing'),
      );
      await expectLater(
        start(extras: [duplicate]),
        _throwsFailure('capability_conflict'),
      );
      await expectLater(
        start(disabled: {'http'}, extras: [replacement]),
        _throwsFailure('invalid_replacement'),
      );
      await expectLater(
        start(modules: VfOfficialModuleSet()),
        _throwsFailure('official_module_configuration_missing'),
      );
      expect(starts, 0);
    },
  );

  test(
    'rolls back official services if additional module readiness fails',
    () async {
      late VfDioHttpClient http;
      late VfCache cache;

      await expectLater(
        VfFullApp.start(
          config: _config(),
          modules: _official(),
          additionalModules: [
            VfModule(
              'failed-consumer',
              requiresCapabilities: const {'http', 'cache'},
              initialize: (context) async {
                http = await context.resolve(
                  VfOfficialModuleSet.httpKey,
                ) as VfDioHttpClient;
                cache = await context.resolve(VfOfficialModuleSet.cacheKey);
                throw StateError('Fixture failure');
              },
            ),
          ],
        ),
        _throwsFailure('initialization_failed'),
      );
      expect(http.isClosed, isTrue);
      expect(() => cache.read('key'), throwsStateError);
    },
  );

  test(
    'storage declarations follow targets and can be disabled together',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final app = await VfFullApp.start(
        config: _config(),
        modules: _official(),
      );
      addTearDown(app.close);
      expect(
        app.runtime
            .observeCapability(VfPreferencesModule.capability)
            .availability,
        VfCapabilityAvailability.available,
      );
      expect(
        app.runtime
            .observeCapability(VfSecureStorageModule.capability)
            .availability,
        VfCapabilityAvailability.unsupported,
      );
      final snapshot = await app.diagnostics.snapshot();
      expect(snapshot.sections, contains('vf.storage.preferences'));
      expect(snapshot.sections, isNot(contains('vf.storage.native_secure')));

      final disabled = await VfFullApp.start(
        config: _config(
          storageNamespace: 'x' * (VfStorageNamespace.maxSegmentLength + 1),
        ),
        modules: _official(),
        disabledModules: const {VfOfficialModuleSet.storageId},
      );
      addTearDown(disabled.close);
      for (final capability in [
        VfPreferencesModule.capability,
        VfSecureStorageModule.capability,
      ]) {
        expect(
          disabled.runtime.observeCapability(capability).availability,
          VfCapabilityAvailability.disabled,
        );
      }
    },
  );

  VfOfficialModuleSet malformedRouter() => VfOfficialModuleSet(
    catalog: _catalog(),
    routes: [
      for (final path in ['/', '/other'])
        VfRouteDefinition(
          path: path,
          name: 'duplicate',
          builder: (_, _) => const SizedBox(),
        ),
    ],
  );

  test('disabled router ignores its inactive application routes', () async {
    final app = await VfFullApp.start(
      config: _config(),
      modules: malformedRouter(),
      disabledModules: const {VfRouterModule.id},
    );
    addTearDown(app.close);
    expect(
      app.runtime
          .observeCapability(VfFlutterCapabilities.routerMount)
          .availability,
      VfCapabilityAvailability.disabled,
    );
  });

  test(
    'complete router replacement ignores displaced application routes',
    () async {
      final router = VfRouterModule.declare(
        routes: [
          VfRouteDefinition(
            path: '/',
            name: 'replacement',
            builder: (_, _) => const SizedBox(),
          ),
        ],
      );
      final app = await VfFullApp.start(
        config: _config(),
        modules: malformedRouter(),
        requireRouterMount: true,
        additionalModules: [
          VfModule(
            'alternate-router',
            routeIds: router.routeIds,
            providedCapabilities: router.providedCapabilities,
            registrations: router.registrations,
            replaces: {
              VfFlutterCapabilities.router.id: VfRouterModule.id,
              VfFlutterCapabilities.routerMount.id: VfRouterModule.id,
            },
          ),
        ],
      );
      addTearDown(app.close);
      expect(
        app.runtime
            .observeCapability(VfFlutterCapabilities.routerMount)
            .providerId,
        'alternate-router',
      );
      expect(
        await app.runtime.require(VfFlutterCapabilities.routerMount),
        isA<VfFlutterRouterMount>(),
      );
    },
  );

  test('required router mount is checked before unrelated readiness', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var ready = 0;
    final replacement = VfModule(
      'windows-router',
      targets: const {VfTarget.windows},
      providedCapabilities: {
        VfFlutterCapabilities.router: VfRouterModule.routerKey,
        VfFlutterCapabilities.routerMount: VfRouterModule.mountKey,
      },
      replaces: {
        VfFlutterCapabilities.router.id: VfRouterModule.id,
        VfFlutterCapabilities.routerMount.id: VfRouterModule.id,
      },
      registrations: [
        VfRegistration<VfRouter>.lazy(
          VfRouterModule.routerKey,
          (_) => throw StateError('Ineligible router'),
          bindingId: 'windows-router.navigation',
        ),
        VfRegistration<VfFlutterRouterMount>.lazy(
          VfRouterModule.mountKey,
          (_) => throw StateError('Ineligible mount'),
          bindingId: 'windows-router.mount',
        ),
      ],
    );
    await expectLater(
      VfFullApp.start(
        config: _config(),
        modules: VfOfficialModuleSet(catalog: _catalog()),
        requireRouterMount: true,
        additionalModules: [
          replacement,
          VfModule('unrelated', initialize: (_) => ready++),
        ],
      ),
      _throwsFailure('capability_unsupported'),
    );
    expect(ready, 0);
  });

  test('honors the inspector namespace policy during startup', () async {
    final app = await VfFullApp.start(
      config: _config(),
      modules: _official(),
      diagnosticsConfig: VfDiagnosticsConfig(
        maxInspectors: 1,
        allowedNamespaces: const {'vf.cache'},
      ),
    );
    addTearDown(app.close);
    expect((await app.diagnostics.snapshot()).sections.keys, ['vf.cache']);
  });

  testWidgets(
    'VfApp mounts the official router with route scopes and catalog',
    (tester) async {
      late VfScope routeScope;
      late VfFlutterBootstrap app;
      late VfRouter router;
      late VfFlutterRouterMount mount;
      final catalog = _catalog();
      final modules = VfOfficialModuleSet(
        catalog: catalog,
        routes: [
          VfRouteDefinition(
            path: '/',
            builder: (context, _) {
              routeScope = VfScopeBinding.of(context);
              return Text(KeyedLocalization.of(context).translate('welcome'));
            },
          ),
          VfRouteDefinition(
            path: '/details',
            builder: (_, _) => const Text('Details'),
          ),
        ],
      );

      await tester.pumpWidget(
        VfApp(
          start: () async {
            app = await VfFullApp.start(config: _config(), modules: modules);
            router = await app.runtime.require(VfFlutterCapabilities.router);
            mount = await app.runtime.require(
              VfFlutterCapabilities.routerMount,
            );
            return app;
          },
          builder: (_) => WidgetsApp.router(
            color: const Color(0xff202020),
            routerConfig: mount.routerConfig,
            supportedLocales: catalog.supportedLocales,
            localizationsDelegates: [catalog.delegate],
            localeListResolutionCallback: catalog.localeListResolutionCallback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Full composition'), findsOneWidget);
      expect(routeScope.parent, same(app.runtime.root));

      final navigationEvents = <VfNavigationEvent>[];
      final subscription = router.events.listen(navigationEvents.add);
      addTearDown(subscription.cancel);
      final departure = router.go(VfRoute(uri: Uri.parse('/details')));
      await tester.pumpAndSettle();
      await departure;
      expect(find.text('Details'), findsOneWidget);
      expect(routeScope.isOpen, isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(app.runtime.root.isOpen, isFalse);
      expect(
        navigationEvents
            .where((event) => event.phase == VfNavigationPhase.removed)
            .map((event) => event.route.uri?.path),
        ['/', '/details'],
      );
    },
  );

  testWidgets('platform locale changes preserve a pinned locale and page', (
    tester,
  ) async {
    const english = Locale('en');
    const arabic = Locale('ar');
    const countKey = VfKey<ValueNotifier<int>>();
    const counterLabel = ValueKey('localized counter');
    final platform = tester.binding.platformDispatcher;
    final selectedLocale = ValueNotifier<Locale?>(null);
    addTearDown(platform.clearLocalesTestValue);
    addTearDown(selectedLocale.dispose);
    platform.localesTestValue = [english];
    final catalog = _catalog();
    final widgetDirection = KeyedLocalization.widgetsDirectionDelegate();
    var counterDisposals = 0;
    late VfScope routeScope;
    late String routeEntryId;
    late VfRouter router;
    late VfFlutterRouterMount mount;
    final modules = VfOfficialModuleSet(
      catalog: catalog,
      routes: [
        VfRouteDefinition(path: '/', builder: (_, _) => const Text('Home')),
        VfRouteDefinition.typed<Uri, Null, String>(
          path: '/localized',
          name: 'localized',
          urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
          memoryCodec: (
            encode: (_) => null,
            decode: (_) => null,
            fromUrl: () => null,
          ),
          decodeResult: (result) => result as String,
          registrations: (_, _) => [
            VfRegistration<ValueNotifier<int>>.value(
              countKey,
              ValueNotifier(0),
              ownership: VfOwnership.scope,
              dispose: (count) {
                counterDisposals++;
                count.dispose();
              },
            ),
          ],
          builder: (context, scope, _, _, handle) {
            routeScope = scope;
            routeEntryId = handle.entry.id.value;
            final title = KeyedLocalization.of(context).translate('welcome');
            final count = scope.find(countKey);
            return Center(
              child: ValueListenableBuilder<int>(
                valueListenable: count,
                builder: (_, value, _) => GestureDetector(
                  key: counterLabel,
                  onTap: () => count.value++,
                  child: Text('$title $value'),
                ),
              ),
            );
          },
        ),
      ],
    );

    try {
      await tester.pumpWidget(
        VfApp(
          start: () async {
            final app = await VfFullApp.start(
              config: _config(),
              modules: modules,
              requireRouterMount: true,
            );
            router = await app.runtime.require(VfFlutterCapabilities.router);
            mount = await app.runtime.require(
              VfFlutterCapabilities.routerMount,
            );
            return app;
          },
          builder: (_) => ValueListenableBuilder<Locale?>(
            valueListenable: selectedLocale,
            builder: (_, locale, _) => WidgetsApp.router(
              color: const Color(0xff202020),
              routerConfig: mount.routerConfig,
              locale: locale,
              supportedLocales: catalog.supportedLocales,
              localeListResolutionCallback:
                  catalog.localeListResolutionCallback,
              localizationsDelegates: [catalog.delegate, widgetDirection],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final results = <String?>[];
      final result = router
          .push<String>(const VfRoute<String>(name: 'localized'))
          .then((value) {
            results.add(value);
            return value;
          });
      await tester.pumpAndSettle();
      final action = find.byKey(counterLabel);
      final originalElement = tester.element(action);
      final originalScope = routeScope;
      final originalEntry = routeEntryId;

      void expectPage(Locale locale, TextDirection direction, String label) {
        final element = tester.element(action);
        expect(element, same(originalElement));
        expect(Localizations.localeOf(element), locale);
        expect(Directionality.of(element), direction);
        expect(find.text(label), findsOneWidget);
        expect(routeScope, same(originalScope));
        expect(routeScope.isOpen, isTrue);
        expect(routeEntryId, originalEntry);
        expect(counterDisposals, 0);
        expect(results, isEmpty);
      }

      expectPage(english, TextDirection.ltr, 'Full composition 0');
      await tester.tap(action);
      await tester.pump();
      platform.localesTestValue = [arabic];
      await tester.pumpAndSettle();
      expectPage(arabic, TextDirection.rtl, 'مرحبًا 1');
      await tester.tap(action);
      await tester.pump();
      expectPage(arabic, TextDirection.rtl, 'مرحبًا 2');

      selectedLocale.value = arabic;
      await tester.pumpAndSettle();
      platform.localesTestValue = [english];
      await tester.pumpAndSettle();
      expectPage(arabic, TextDirection.rtl, 'مرحبًا 2');
      platform.localesTestValue = [english];
      await tester.pumpAndSettle();
      expectPage(arabic, TextDirection.rtl, 'مرحبًا 2');
      await tester.tap(action);
      await tester.pump();
      expectPage(arabic, TextDirection.rtl, 'مرحبًا 3');

      selectedLocale.value = null;
      await tester.pumpAndSettle();
      expectPage(english, TextDirection.ltr, 'Full composition 3');
      await tester.tap(action);
      await tester.pump();
      expectPage(english, TextDirection.ltr, 'Full composition 4');

      final closing = router.pop('kept state');
      await tester.pumpAndSettle();
      expect(await closing, isTrue);
      expect(await result, 'kept state');
      expect(results, ['kept state']);
      expect(originalScope.isOpen, isFalse);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
    expect(counterDisposals, 1);
  });
}
