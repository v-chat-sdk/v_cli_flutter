import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/navigation_adapter.dart' as navigation;
import 'package:vf_flutter/vf_flutter.dart';

VfAppConfig _config() => VfAppConfig(
  appId: 'dev.example.canonical',
  selectedEnvironment: 'dev',
  buildMode: VfBuildMode.debug,
  environments: {
    'dev': VfEnvironmentConfig(
      name: 'dev',
      role: VfEnvironmentRole.development,
      apiBaseUrl: Uri.parse('https://example.test'),
    ),
  },
);

Matcher _failure(String code) =>
    isA<VfFailure>().having((failure) => failure.code, 'code', code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('validates startup configuration before declaring modules', () async {
    var declarations = 0;
    await expectLater(
      VfFlutterBootstrap.start(
        config: _config().copyWith(selectedEnvironment: 'absent'),
        declareModules: (_, _, _) {
          declarations++;
          return [];
        },
      ),
      throwsA(_failure(VfConfigErrorCodes.unknownEnvironment)),
    );
    expect(declarations, 0);
  });

  test('VF appends declarations once using the runtime foundation', () async {
    addTearDown(VF.close);
    final ready = <String>[];
    final policy = VfDiagnosticsConfig();
    late VfValidatedConfig validated;
    late VfDiagnostics diagnostics;
    var declarations = 0;
    final runtime = await VF.initialize(
      config: _config().copyWith(buildMode: VfBuildMode.release),
      diagnosticsConfig: policy,
      modules: [VfModule('first', initialize: (_) => ready.add('first'))],
      declareModules: (config, registry, usedPolicy) {
        declarations++;
        validated = config;
        diagnostics = registry;
        expect(usedPolicy, same(policy));
        return [
          VfModule(
            'second',
            dependencies: const {'first'},
            initialize: (_) => ready.add('second'),
          ),
        ];
      },
    );
    expect(declarations, 1);
    expect(ready, ['first', 'second']);
    expect(validated.appConfig.buildMode, VfBuildMode.debug);
    expect(validated.environmentRole, VfEnvironmentRole.development);
    expect(
      await runtime.root.resolve(const VfKey<VfValidatedConfig>()),
      same(validated),
    );
    expect(
      await runtime.root.resolve(const VfKey<VfDiagnostics>()),
      same(diagnostics),
    );
  });

  test('preflights appended modules before any readiness', () async {
    var declarations = 0;
    var ready = 0;
    late VfDiagnostics diagnostics;
    await expectLater(
      VfFlutterBootstrap.start(
        config: _config(),
        modules: [VfModule('duplicate', initialize: (_) => ready++)],
        declareModules: (_, registry, _) {
          declarations++;
          diagnostics = registry;
          return [VfModule('duplicate', initialize: (_) => ready++)];
        },
      ),
      throwsA(isA<VfFailure>()),
    );
    expect(declarations, 1);
    expect(ready, 0);
    expect((await diagnostics.snapshot()).sections, isEmpty);
  });

  test(
    'optional inspector failure preserves the selected declaration',
    () async {
      const capability = VfCapabilityKey<String>('sample');
      const binding = VfKey<String>(qualifier: 'sample');
      var ready = 0;
      var reads = 0;
      final original = VfModule(
        'sample',
        routeIds: const {'sample-route'},
        providedCapabilities: {capability: binding},
        registrations: [
          VfRegistration<String>.value(binding, 'sample', bindingId: 'sample'),
        ],
        initialize: (_) => ready++,
      );
      final started = await VfFlutterBootstrap.start(
        config: _config(),
        declareModules: (_, diagnostics, policy) {
          final wrapped = VfFlutterBootstrap.withModuleInspector(
            original,
            key: binding,
            diagnostics: diagnostics,
            policy: policy,
            namespace: '',
            allowedKeys: const {'state'},
            snapshot: (_) {
              reads++;
              return {'state': 'ready'};
            },
          );
          expect(
            wrapped.projectDescriptor().toJson(),
            original.projectDescriptor().toJson(),
          );
          return [wrapped];
        },
      );
      addTearDown(started.close);
      expect(started.diagnostics.isEnabled, isTrue);
      expect(ready, 1);
      expect(await started.runtime.require(capability), 'sample');
      expect(
        (await started.diagnostics.snapshot()).sections,
        isNot(contains('')),
      );
      expect(reads, 0);
    },
  );

  testWidgets('an explicit open runtime mounts in the first frame', (
    tester,
  ) async {
    final started = await VfFlutterBootstrap.start(config: _config());
    addTearDown(started.close);
    await tester.pumpWidget(
      VfApp.runtime(
        runtime: started.runtime,
        builder: (context) {
          expect(VfScopeBinding.of(context), same(started.runtime.root));
          return const SizedBox(key: ValueKey('app'));
        },
      ),
    );

    expect(find.byKey(const ValueKey('app')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(started.runtime.root.isOpen, isTrue);
  });

  test('unsupported Flutter target is rejected before callbacks', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.fuchsia;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var initialized = false;
    await expectLater(
      VfFlutterBootstrap.start(
        config: _config(),
        modules: [VfModule('legacy', initialize: (_) => initialized = true)],
      ),
      throwsA(_failure('capability_unsupported')),
    );
    expect(initialized, isFalse);
  }, skip: kIsWeb);

  test('independent roots stay separate from the explicit default', () async {
    addTearDown(VF.close);
    final independent = await VfFlutterBootstrap.start(
      config: _config(),
      register: (bind) => bind.value<String>('independent'),
    );
    addTearDown(independent.close);
    expect(
      () => VF.runtime,
      throwsA(_failure('default_runtime_not_initialized')),
    );
    expect(
      VF.isRegistered<String>,
      throwsA(_failure('default_runtime_not_initialized')),
    );

    const qualified = VfKey<String>(qualifier: 'named');
    VfBindingBuilder? setup;
    var creations = 0;
    final installed = await VF.initialize(
      config: _config(),
      register: (bind) {
        setup = bind;
        bind.value<String>('default');
        bind.value<String>('qualified', key: qualified);
        bind.lazy<Object>((_) {
          creations++;
          return Object();
        });
      },
    );
    expect(
      () => setup!.value<int>(1),
      throwsA(_failure('registration_closed')),
    );
    expect(VF.runtime, same(installed));
    expect(VF.find<String>(), 'default');
    expect(VF.find<String>(key: qualified), 'qualified');
    expect(independent.runtime.root.find(const VfKey<String>()), 'independent');
    expect(VF.isRegistered<Object>(), isTrue);
    expect(creations, 0);
    expect(await VF.findAsync<Object>(), same(VF.find<Object>()));
    expect(creations, 1);

    final left = installed.root.openChild(
      registrations: [
        VfRegistration<String>.value(
          const VfKey<String>(),
          'left',
          overrideInherited: true,
        ),
      ],
    );
    final right = installed.root.openChild(
      registrations: [
        VfRegistration<String>.value(
          const VfKey<String>(),
          'right',
          overrideInherited: true,
        ),
      ],
    );
    expect(left.find(const VfKey<String>()), 'left');
    await left.close();
    expect(right.find(const VfKey<String>()), 'right');
    expect(VF.find<String>(), 'default');

    await VF.close();
    expect(independent.runtime.root.isOpen, isTrue);
    expect(independent.runtime.root.find(const VfKey<String>()), 'independent');
  });

  test(
    'async root lookup retains activation kind and caller cancellation',
    () async {
      addTearDown(VF.close);
      final ready = Completer<Object>();
      var creates = 0;
      await VF.initialize(
        config: _config(),
        register: (bind) => bind.lazyAsync<Object>((_) {
          creates++;
          return ready.future;
        }),
      );
      expect(VF.find<Object>, throwsA(_failure('async_resolution_required')));
      expect(creates, 0);
      final cancellation = VfCancellationSignal();
      final cancelled = expectLater(
        VF.findAsync<Object>(cancellation: cancellation),
        throwsA(_failure('cancelled')),
      );
      final surviving = VF.findAsync<Object>();
      cancellation.cancel();
      final value = Object();
      ready.complete(value);
      await cancelled;
      expect(await surviving, same(value));
      expect(creates, 1);
      expect(VF.find<Object>, throwsA(_failure('async_resolution_required')));
    },
  );

  test(
    'default slot is reserved until readiness and fenced until cleanup',
    () async {
      final readiness = Completer<void>();
      final cleanup = Completer<void>();
      final start = VF.initialize(
        config: _config(),
        modules: [
          VfModule(
            'gated',
            initialize: (context) {
              context.own(Object(), dispose: (_) => cleanup.future);
              return readiness.future;
            },
          ),
        ],
      );
      addTearDown(() async {
        if (!readiness.isCompleted) readiness.complete();
        if (!cleanup.isCompleted) cleanup.complete();
        await start;
        await VF.close();
      });

      expect(
        () => VF.runtime,
        throwsA(_failure('default_runtime_not_initialized')),
      );
      await expectLater(
        VF.initialize(config: _config()),
        throwsA(_failure('default_runtime_duplicate')),
      );
      await VF.close();
      readiness.complete();
      expect(await start, same(VF.runtime));
      await expectLater(
        VF.initialize(config: _config()),
        throwsA(_failure('default_runtime_duplicate')),
      );

      final closing = VF.close();
      expect(VF.close(), same(closing));
      expect(() => VF.runtime, throwsA(_failure('default_runtime_closing')));
      expect(VF.find<Object>, throwsA(_failure('default_runtime_closing')));
      await expectLater(
        VF.initialize(config: _config()),
        throwsA(_failure('default_runtime_closing')),
      );
      cleanup.complete();
      await closing;
      expect(
        () => VF.runtime,
        throwsA(_failure('default_runtime_not_initialized')),
      );
      expect(await VF.initialize(config: _config()), same(VF.runtime));
    },
  );

  test('failed startup reserves the default until rollback finishes', () async {
    final cleanupBegan = Completer<void>();
    final cleanup = Completer<void>();
    addTearDown(() async {
      if (!cleanup.isCompleted) cleanup.complete();
      await VF.close();
    });
    final failed = expectLater(
      VF.initialize(
        config: _config(),
        modules: [
          VfModule(
            'owned',
            initialize: (context) {
              context.own(
                Object(),
                dispose: (_) {
                  cleanupBegan.complete();
                  return cleanup.future;
                },
              );
            },
          ),
          VfModule(
            'broken',
            dependencies: {'owned'},
            initialize: (_) {
              throw StateError('private readiness details');
            },
          ),
        ],
      ),
      throwsA(_failure('initialization_failed')),
    );

    await cleanupBegan.future;
    expect(
      () => VF.runtime,
      throwsA(_failure('default_runtime_not_initialized')),
    );
    await expectLater(
      VF.initialize(config: _config()),
      throwsA(_failure('default_runtime_duplicate')),
    );
    cleanup.complete();
    await failed;
    expect(await VF.initialize(config: _config()), same(VF.runtime));
  });

  test(
    'direct runtime close fences the slot and releases it after failure',
    () async {
      final cleanup = Completer<void>();
      addTearDown(() async {
        if (!cleanup.isCompleted) cleanup.complete();
        await VF.close();
      });
      final installed = await VF.initialize(
        config: _config(),
        modules: [
          VfModule(
            'owned',
            initialize: (context) {
              context.own(
                Object(),
                dispose: (_) async {
                  await cleanup.future;
                  throw StateError('private cleanup details');
                },
              );
            },
          ),
        ],
      );

      final closing = installed.close();
      final failed = expectLater(closing, throwsA(_failure('cleanup_failed')));
      expect(() => VF.runtime, throwsA(_failure('default_runtime_closing')));
      await expectLater(
        VF.initialize(config: _config()),
        throwsA(_failure('default_runtime_closing')),
      );
      cleanup.complete();
      await failed;
      expect(
        () => VF.runtime,
        throwsA(_failure('default_runtime_not_initialized')),
      );
      expect(await VF.initialize(config: _config()), same(VF.runtime));
    },
  );

  test('facade close preserves the core reentrant close guard', () async {
    addTearDown(VF.close);
    await VF.initialize(
      config: _config(),
      modules: [
        VfModule(
          'owned',
          initialize: (context) {
            context.own(
              Object(),
              dispose: (_) async {
                await expectLater(
                  VF.close(),
                  throwsA(_failure('close_reentrant')),
                );
              },
            );
          },
        ),
      ],
    );
    await VF.close();
    await VF.close();
  });

  for (final (platform, target) in [
    (TargetPlatform.android, VfTarget.android),
    (TargetPlatform.iOS, VfTarget.ios),
    (TargetPlatform.macOS, VfTarget.macos),
    (TargetPlatform.windows, VfTarget.windows),
    (TargetPlatform.linux, VfTarget.linux),
  ]) {
    test(
      'normalizes ${platform.name} to the canonical runtime target',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final started = await VfFlutterBootstrap.start(config: _config());
        addTearDown(started.close);
        expect(started.runtime.target, kIsWeb ? VfTarget.web : target);
      },
    );
  }

  testWidgets('resolves the exact router and mount from one activation', (
    tester,
  ) async {
    final provider = _navigationFixture();
    final decoy = _navigationFixture();
    final started = await VfFlutterBootstrap.start(
      config: _config(),
      requireRouterMount: true,
      modules: [
        VfModule(
          'combined',
          providedCapabilities: {
            navigation.VfFlutterCapabilities.router: _routerKey,
            navigation.VfFlutterCapabilities.routerMount: _mountKey,
          },
          registrations: [
            _routerRegistration(provider),
            _mountRegistration(provider),
          ],
        ),
      ],
      register: (bind) => bind.value<navigation.VfFlutterRouterMount>(decoy),
    );
    addTearDown(started.close);

    final portable = navigation.VfFlutterCapabilities.router;
    final flutter = navigation.VfFlutterCapabilities.routerMount;
    expect(portable.id, 'navigation');
    expect(flutter.id, 'navigation.flutter_mount');
    expect(await started.runtime.require(portable), same(provider));
    final selected = await started.runtime.require(flutter);
    expect(selected, same(provider));
    expect(
      started.runtime.root.find(const VfKey<navigation.VfFlutterRouterMount>()),
      same(decoy),
    );
    expect(started.runtime.observeCapability(portable).providerId, 'combined');
    expect(started.runtime.observeCapability(flutter).providerId, 'combined');
    await tester.pumpWidget(
      VfApp.runtime(
        runtime: started.runtime,
        builder: (_) => WidgetsApp.router(
          color: const Color(0xff000000),
          routerConfig: selected.routerConfig,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('mounted-route')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'separately activated router and mount fail even when both exist',
    () async {
      var callbacks = 0;
      await expectLater(
        VfFlutterBootstrap.start(
          config: _config(),
          modules: [
            VfModule(
              'portable',
              providedCapabilities: {
                navigation.VfFlutterCapabilities.router: _routerKey,
              },
              registrations: [_routerRegistration(_navigationFixture())],
              initialize: (_) => callbacks++,
            ),
            VfModule(
              'flutter-mount',
              providedCapabilities: {
                navigation.VfFlutterCapabilities.routerMount: _mountKey,
              },
              registrations: [_mountRegistration(_navigationFixture())],
              initialize: (_) => callbacks++,
            ),
          ],
          register: (_) => callbacks++,
        ),
        throwsA(_failure('capability_conflict')),
      );
      expect(callbacks, 0);
    },
  );

  test('legacy portable-only composition can omit the typed mount', () async {
    var callbacks = 0;
    final modules = [
      VfModule(
        'portable',
        capabilities: const [VfCapability('navigation')],
        registrations: [_routerRegistration(_navigationFixture())],
        initialize: (_) => callbacks++,
      ),
    ];
    final independent = await VfFlutterBootstrap.start(
      config: _config(),
      modules: modules,
    );
    addTearDown(independent.close);
    expect(independent.runtime.root.isRegistered(_routerKey), isTrue);
    expect(callbacks, 1);
    await expectLater(
      VfFlutterBootstrap.start(
        config: _config(),
        modules: modules,
        requireRouterMount: true,
        register: (_) => callbacks++,
      ),
      throwsA(_failure('capability_missing')),
    );
    expect(callbacks, 1);
  });

  test('a required mount for another target fails before activation', () async {
    var callbacks = 0;
    await expectLater(
      VfFlutterBootstrap.start(
        config: _config(),
        requireRouterMount: true,
        modules: [
          VfModule(
            'target-specific',
            targets: {kIsWeb ? VfTarget.ios : VfTarget.web},
            providedCapabilities: {
              navigation.VfFlutterCapabilities.router: _routerKey,
              navigation.VfFlutterCapabilities.routerMount: _mountKey,
            },
            registrations: [
              _routerRegistration(_navigationFixture()),
              _mountRegistration(_navigationFixture()),
            ],
            initialize: (_) => callbacks++,
          ),
        ],
        register: (_) => callbacks++,
      ),
      throwsA(_failure('capability_unsupported')),
    );
    expect(callbacks, 0);
  });

  testWidgets('an unmounted starter closes its late runtime once', (
    tester,
  ) async {
    final readiness = Completer<void>();
    final other = await VfFlutterBootstrap.start(config: _config());
    addTearDown(other.close);
    VfFlutterBootstrap? lateStart;
    var closeCount = 0;
    await tester.pumpWidget(
      VfApp(
        start: () async {
          lateStart = await VfFlutterBootstrap.start(
            config: _config(),
            modules: [
              VfModule(
                'pending',
                initialize: (context) {
                  context.own(Object(), dispose: (_) => closeCount++);
                  return readiness.future;
                },
              ),
            ],
          );
          return lateStart!;
        },
        loading: const SizedBox(key: ValueKey('pending')),
        builder: (_) => throw StateError('unmounted app built'),
      ),
    );
    expect(find.byKey(const ValueKey('pending')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    readiness.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(closeCount, 1);
    expect(lateStart!.runtime.root.isOpen, isFalse);
    expect(other.runtime.root.isOpen, isTrue);
    expect(
      () => VF.runtime,
      throwsA(_failure('default_runtime_not_initialized')),
    );
  });

  testWidgets('a rejected widget-owned startup still cleans up', (
    tester,
  ) async {
    final started = await VfFlutterBootstrap.start(config: _config());
    var closed = 0;
    started.runtime.root.own(Object(), dispose: (_) => closed++);
    started.runtime.root.cancellation.cancel();
    Object? failure;
    await tester.pumpWidget(
      VfApp(
        start: () async => started,
        builder: (_) => throw StateError('rejected runtime built the app'),
        errorBuilder: (_, error, _) {
          failure = error;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(failure, _failure('scope_closed'));
    expect(started.runtime.root.snapshot().state, 'closed');
    await tester.pumpWidget(const SizedBox());
    expect(closed, 1);
  });

  testWidgets('default startup failure is neutral and reported safely once', (
    tester,
  ) async {
    final readiness = Completer<VfFlutterBootstrap>();
    VfApp app() => VfApp(
      start: () => readiness.future,
      loading: const SizedBox(key: ValueKey('pending')),
      builder: (_) => throw StateError('failed startup built the app'),
    );
    await tester.pumpWidget(app());
    expect(find.byKey(const ValueKey('pending')), findsOneWidget);
    readiness.completeError(StateError('private-startup-fixture'));
    await tester.pumpAndSettle();

    final reported = tester.takeException();
    expect(reported, _failure('startup_failed'));
    expect(reported.toString(), isNot(contains('private-startup-fixture')));
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byKey(const ValueKey('pending')), findsNothing);
    await tester.pumpWidget(app());
    expect(tester.takeException(), isNull);
  });
}

const _routerKey = VfKey<navigation.VfRouter>(qualifier: 'selected');
const _mountKey = VfKey<navigation.VfFlutterRouterMount>(qualifier: 'selected');

VfRegistration<navigation.VfRouter> _routerRegistration(
  navigation.VfRouter value,
) => VfRegistration.value(_routerKey, value, bindingId: 'fixture.router');

VfRegistration<navigation.VfFlutterRouterMount> _mountRegistration(
  navigation.VfFlutterRouterMount value,
) => VfRegistration.value(_mountKey, value, bindingId: 'fixture.mount');

_TestNavigation _navigationFixture() {
  final fixture = _TestNavigation();
  addTearDown(fixture.dispose);
  return fixture;
}

final class _TestNavigation extends RouterDelegate<Object>
    with ChangeNotifier
    implements navigation.VfRouter, navigation.VfFlutterRouterMount {
  @override
  late final routerConfig = RouterConfig<Object>(routerDelegate: this);

  @override
  navigation.VfRoute? get current => null;

  @override
  Stream<navigation.VfNavigationEvent> get events => const Stream.empty();

  @override
  Future<void> go(navigation.VfRoute to) async {}

  @override
  Future<bool> pop<T>([T? result]) async => false;

  @override
  Future<T?> push<T>(navigation.VfRoute to) async => null;

  @override
  Future<void> replace(navigation.VfRoute to) async {}

  @override
  Widget build(BuildContext context) =>
      const SizedBox(key: ValueKey('mounted-route'));

  @override
  Future<bool> popRoute() async => false;

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}
