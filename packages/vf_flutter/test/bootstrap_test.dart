import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';

VfAppConfig _config({
  String selected = 'dev',
  VfBuildMode mode = VfBuildMode.debug,
  bool inspectDevelopment = true,
  VfEnvironmentRole? developmentRole = VfEnvironmentRole.development,
  VfPlatformIdentity? expectedIdentity,
  Map<String, Object?> overrides = const {},
}) => VfAppConfig(
  appId: 'dev.example.vf',
  selectedEnvironment: selected,
  buildMode: mode,
  overrides: overrides,
  environments: {
    'dev': VfEnvironmentConfig(
      name: 'dev',
      role: developmentRole,
      platformIdentity: expectedIdentity,
      apiBaseUrl: Uri.parse('https://dev.example.test/private?token=secret'),
      inspectionEnabled: inspectDevelopment,
      values: const {'secret': 'fixture-value'},
    ),
    'prod': VfEnvironmentConfig(
      name: 'prod',
      role: VfEnvironmentRole.production,
      apiBaseUrl: Uri.parse('https://example.test'),
    ),
  },
);

VfDiagnosticRegistry _observer() => VfDiagnosticRegistry(
  identity: const VfDiagnosticIdentity(
    appId: 'dev.example.vf',
    environment: 'dev',
    instanceId: 'test',
    sessionId: 'test',
  ),
  config: VfDiagnosticsConfig(allowedEventDataKeys: {'code', 'state'}),
);

Future<List<VfDiagnosticEvent>> _events(VfDiagnostics diagnostics) async =>
    (await diagnostics.readEvents(sessionId: diagnostics.identity.sessionId))
        .events;

final class _RecordSink implements VfLogSink {
  final records = <VfLogRecord>[];

  @override
  void write(VfLogRecord record) => records.add(record);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'sanitizes console sinks and publishes bounded app log events',
    () async {
      final sink = _RecordSink();
      final started = await VfFlutterBootstrap.start(
        config: _config(),
        logSinks: [sink],
      );
      addTearDown(started.close);
      await started.logger.log(
        VfLogLevel.info,
        'app',
        'ready token=fixtureSecret',
        fields: {'body': 'private-content', 'code': 'booted'},
      );

      expect(sink.records.single.message, 'log');
      expect(sink.records.single.fields, {'code': 'booted'});
      final event = (await _events(started.diagnostics))
          .singleWhere((event) => event.operation == 'log');
      expect(event.severity, 'info');
      expect(event.category, 'app');
      expect(event.data, {'code': 'booted'});
    },
  );

  test(
    'configures logging defaults by role and validates explicit levels',
    () async {
      final development = await VfFlutterBootstrap.start(config: _config());
      addTearDown(development.close);
      expect(development.logger.minimum, VfLogLevel.debug);

      final production = await VfFlutterBootstrap.start(
        config: _config(selected: 'prod'),
      );
      addTearDown(production.close);
      expect(production.logger.minimum, VfLogLevel.warning);

      final explicit = await VfFlutterBootstrap.start(
        config: _config(overrides: {'logLevel': 'error'}),
      );
      addTearDown(explicit.close);
      expect(explicit.logger.minimum, VfLogLevel.error);

      await expectLater(
        VfFlutterBootstrap.start(
          config: _config(overrides: {'logLevel': 'invalid'}),
        ),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.context['field'],
            'field',
            'logLevel',
          ),
        ),
      );
    },
  );

  test('validation rejects invalid config before module readiness', () async {
    var called = false;
    final observer = _observer();
    await expectLater(
      VfFlutterBootstrap.start(
        config: _config(selected: 'unknown'),
        observer: observer,
        modules: [VfModule('feature', initialize: (_) => called = true)],
      ),
      throwsA(isA<VfFailure>()),
    );
    expect(called, isFalse);
    expect((await _events(observer)).single.operation, 'configuration_failed');
  });

  test('roleless dev starts without exposing inspection', () async {
    final started = await VfFlutterBootstrap.start(
      config: _config(developmentRole: null),
    );
    addTearDown(started.close);

    expect(started.logger.minimum, VfLogLevel.debug);
    expect(started.diagnostics.isEnabled, isFalse);
    expect(started.config.effectiveInspectionEnabled, isFalse);
    expect(started.config.effectiveMcpEnabled, isFalse);
  });

  test(
    'observed Flutter target mismatch fails before module readiness',
    () async {
      final previous = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = previous);
      final observer = _observer();
      addTearDown(observer.dispose);
      var registered = false;
      var initialized = false;
      final startup =
          VfFlutterBootstrap.start(
            config: _config(
              expectedIdentity: const VfPlatformIdentity(
                target: VfTarget.ios,
                applicationId: 'dev.example.vf',
              ),
            ),
            observer: observer,
            register: (_) => registered = true,
            modules: [
              VfModule('feature', initialize: (_) => initialized = true),
            ],
          ).then((started) {
            addTearDown(started.close);
            return started;
          });

      await expectLater(
        startup,
        throwsA(
          isA<VfFailure>()
              .having(
                (failure) => failure.code,
                'code',
                VfConfigErrorCodes.identityMismatch,
              )
              .having((failure) => failure.context, 'target evidence', {
                'field': 'targetId',
                'expected': 'ios',
                'actual': 'android',
              }),
        ),
      );
      expect(registered, isFalse);
      expect(initialized, isFalse);
      final failure = (await _events(observer)).single;
      expect(failure.operation, 'configuration_failed');
      expect(failure.data['code'], VfConfigErrorCodes.identityMismatch);
    },
    skip: kIsWeb,
  );

  test(
    'foundation is available during module startup and export is safe',
    () async {
      const key = VfKey<VfValidatedConfig>();
      final started = await VfFlutterBootstrap.start(
        config: _config(mode: VfBuildMode.release),
        modules: [
          VfModule(
            'feature',
            initialize: (context) async {
              final config = await context.resolve(key);
              expect(config.appConfig.buildMode, VfBuildMode.debug);
              expect(config.environmentRole, VfEnvironmentRole.development);
            },
          ),
        ],
      );
      addTearDown(started.close);

      final snapshot = await started.diagnostics.snapshot();
      expect(snapshot.sections.keys, contains('vf.flutter'));
      final exported = snapshot.toJson().toString();
      expect(exported, contains('effectiveInspectionEnabled'));
      for (final value in ['private', 'token', 'fixture-value']) {
        expect(exported, isNot(contains(value)));
      }

      final production = await VfFlutterBootstrap.start(
        config: _config(selected: 'prod'),
      );
      addTearDown(production.close);
      expect(production.config.appConfig.buildMode, VfBuildMode.debug);
      expect(production.config.environmentRole, VfEnvironmentRole.production);
      expect(production.diagnostics.isEnabled, isFalse);
      expect(
        production.diagnostics.identity.instanceId,
        isNot(started.diagnostics.identity.instanceId),
      );
    },
  );

  test('uses the configured diagnostic event allowlist', () async {
    final started = await VfFlutterBootstrap.start(
      config: _config(),
      diagnosticsConfig: VfDiagnosticsConfig(allowedEventDataKeys: {'state'}),
    );
    addTearDown(started.close);
    started.diagnostics.record(
      category: 'test',
      severity: 'debug',
      operation: 'allowlist_test',
      data: {'state': 'resumed', 'code': 'omitted', 'secret': 'omitted'},
    );
    expect((await _events(started.diagnostics)).last.data, {
      'state': 'resumed',
    });
  });

  testWidgets('partial startup rolls back and preserves the Flutter handler', (
    tester,
  ) async {
    final handler = FlutterError.onError;
    final observer = _observer();
    final cleanup = <String>[];
    Object? error;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xff000000),
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, _) => builder(context),
        ),
        home: VfApp(
          start: () => VfFlutterBootstrap.start(
            config: _config(),
            observer: observer,
            modules: [
              VfModule(
                'broken',
                initialize: (context) {
                  context.own(
                    Object(),
                    dispose: (_) => cleanup.add('resource'),
                  );
                  throw StateError('token=fixture-secret');
                },
              ),
            ],
          ),
          builder: (_) => throw StateError('the app must not build'),
          errorBuilder: (_, caught, _) {
            error = caught;
            return const Text('Startup failed');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Startup failed'), findsOneWidget);
    expect(error, isA<VfFailure>());
    expect(cleanup, ['resource']);
    expect(
      (await _events(observer)).map((event) => event.operation),
      contains('startup_failed'),
    );
    expect(
      (await _events(observer)).map((event) => event.toJson()).toString(),
      isNot(contains('fixture-secret')),
    );
    expect(FlutterError.onError, same(handler));
  });

  testWidgets('unmount disposes a runtime that becomes ready afterwards', (
    tester,
  ) async {
    final readiness = Completer<void>();
    VfFlutterBootstrap? started;
    var cleaned = 0;
    var built = false;
    await tester.pumpWidget(
      VfApp(
        start: () async {
          started = await VfFlutterBootstrap.start(
            config: _config(),
            modules: [
              VfModule(
                'slow',
                initialize: (context) {
                  context.own(Object(), dispose: (_) => cleaned++);
                  return readiness.future;
                },
              ),
            ],
          );
          return started!;
        },
        builder: (_) {
          built = true;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(const SizedBox());
    readiness.complete();
    await tester.pumpAndSettle();
    expect(built, isFalse);
    expect(cleaned, 1);
    expect(started!.runtime.root.isOpen, isFalse);
    expect((await _events(started!.diagnostics)), isEmpty);
  });

  testWidgets('app build errors still reach the existing Flutter handler', (
    tester,
  ) async {
    final handler = FlutterError.onError;
    final observer = _observer();
    final error = StateError('private fixture error');
    await tester.pumpWidget(
      VfApp(
        start: () =>
            VfFlutterBootstrap.start(config: _config(), observer: observer),
        builder: (_) => throw error,
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), same(error));
    expect(FlutterError.onError, same(handler));
    final reported = (await _events(observer)).single;
    expect(reported.operation, 'app_build_failed');
    expect(
      reported.toJson().toString(),
      isNot(contains('private fixture error')),
    );
  });

  test('existing app constructors expose the supplied WidgetBuilder', () async {
    final runtime = await VfRuntime.start();
    addTearDown(runtime.close);
    Widget shell(BuildContext _) => const SizedBox();
    final WidgetBuilder startBuilder = VfApp(
      start: () => VfFlutterBootstrap.start(config: _config()),
      builder: shell,
    ).builder;
    final WidgetBuilder runtimeBuilder = VfApp.runtime(
      runtime: runtime,
      builder: shell,
    ).builder;
    expect(startBuilder, same(shell));
    expect(runtimeBuilder, same(shell));
  });

  testWidgets(
    'prepared app publishes its shell and lifecycle only when ready',
    (tester) async {
      final started = await VfFlutterBootstrap.start(config: _config());
      final startup = Completer<VfFlutterBootstrap>();
      final preparation = Completer<WidgetBuilder>();
      final states = <AppLifecycleState>[];
      VfFlutterBootstrap? received;
      VfScope? shellRoot;
      var starts = 0;
      var preparations = 0;
      var closed = 0;
      started.runtime.root.own(Object(), dispose: (_) => closed++);
      const loadingKey = ValueKey('prepared-loading');
      const shellKey = ValueKey('prepared-shell');

      VfApp app() => VfApp.prepared(
        start: () {
          starts++;
          return startup.future;
        },
        prepare: (bootstrap) {
          preparations++;
          received = bootstrap;
          return preparation.future;
        },
        loading: const SizedBox(key: loadingKey),
        onLifecycleChanged: states.add,
      );

      await tester.pumpWidget(app());
      expect(find.byKey(loadingKey), findsOneWidget);
      expect(preparations, 0);

      startup.complete(started);
      await tester.pumpWidget(app());
      expect(received, same(started));
      expect(started.runtime.root.isOpen, isTrue);
      expect(find.byKey(loadingKey), findsOneWidget);
      expect(find.byKey(shellKey), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(states, isEmpty);

      preparation.complete((context) {
        shellRoot = VfScopeBinding.of(context);
        return const SizedBox(key: shellKey);
      });
      await tester.pumpAndSettle();
      await tester.pumpWidget(app());
      expect(find.byKey(loadingKey), findsNothing);
      expect(find.byKey(shellKey), findsOneWidget);
      expect(shellRoot, same(started.runtime.root));
      expect(starts, 1);
      expect(preparations, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(states, [AppLifecycleState.resumed]);

      await tester.pumpWidget(const SizedBox());
      await started.runtime.root.whenClosed;
      expect(closed, 1);
    },
  );

  testWidgets('prepare failure cleans up before rendering the startup error', (
    tester,
  ) async {
    final started = await VfFlutterBootstrap.start(config: _config());
    final preparation = Completer<WidgetBuilder>();
    final cleanup = Completer<void>();
    final failure = StateError('prepare failed');
    final stack = StackTrace.current;
    Object? shownError;
    StackTrace? shownStack;
    var disposals = 0;
    started.runtime.root.own(
      Object(),
      dispose: (_) {
        disposals++;
        return cleanup.future;
      },
    );
    const loadingKey = ValueKey('prepared-loading');
    const errorKey = ValueKey('prepared-error');

    await tester.pumpWidget(
      VfApp.prepared(
        start: () async => started,
        prepare: (_) => preparation.future,
        loading: const SizedBox(key: loadingKey),
        errorBuilder: (_, error, caughtStack) {
          shownError = error;
          shownStack = caughtStack;
          return const SizedBox(key: errorKey);
        },
      ),
    );
    preparation.completeError(failure, stack);
    await tester.pump();
    expect(disposals, 1);
    expect(find.byKey(loadingKey), findsOneWidget);
    expect(find.byKey(errorKey), findsNothing);

    cleanup.complete();
    await tester.pumpAndSettle();
    expect(started.runtime.root.snapshot().state, 'closed');
    expect(find.byKey(errorKey), findsOneWidget);
    expect(shownError, same(failure));
    expect(shownStack, same(stack));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    expect(disposals, 1);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'unmount closes a pending preparation before ${fails ? 'failure' : 'success'}',
      (tester) async {
        final started = await VfFlutterBootstrap.start(config: _config());
        final preparation = Completer<WidgetBuilder>();
        var preparing = false;
        var closed = 0;
        var built = false;
        var showedError = false;
        started.runtime.root.own(Object(), dispose: (_) => closed++);

        await tester.pumpWidget(
          VfApp.prepared(
            start: () async => started,
            prepare: (_) {
              preparing = true;
              return preparation.future;
            },
            errorBuilder: (_, _, _) {
              showedError = true;
              return const SizedBox();
            },
          ),
        );
        expect(preparing, isTrue);
        await tester.pumpWidget(const SizedBox());
        expect(started.runtime.root.isOpen, isFalse);
        await started.runtime.root.whenClosed;
        expect(closed, 1);

        if (fails) {
          preparation.completeError(StateError('late prepare error'));
        } else {
          preparation.complete((_) {
            built = true;
            return const SizedBox();
          });
        }
        await tester.pumpAndSettle();
        expect(closed, 1);
        expect(built, isFalse);
        expect(showedError, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'an unmounted prepared app closes a late start without preparing',
    (tester) async {
      final started = await VfFlutterBootstrap.start(config: _config());
      final startup = Completer<VfFlutterBootstrap>();
      var preparations = 0;
      var closed = 0;
      started.runtime.root.own(Object(), dispose: (_) => closed++);

      await tester.pumpWidget(
        VfApp.prepared(
          start: () => startup.future,
          prepare: (_) async {
            preparations++;
            return (_) => const SizedBox();
          },
        ),
      );
      await tester.pumpWidget(const SizedBox());
      startup.complete(started);
      await tester.pumpAndSettle();
      expect(preparations, 0);
      expect(closed, 1);
      expect(started.runtime.root.snapshot().state, 'closed');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('prepared shell build errors keep the Flutter diagnostic path', (
    tester,
  ) async {
    final handler = FlutterError.onError;
    final observer = _observer();
    final error = StateError('private prepared shell error');
    var showedStartupError = false;
    await tester.pumpWidget(
      VfApp.prepared(
        start: () =>
            VfFlutterBootstrap.start(config: _config(), observer: observer),
        prepare: (_) async =>
            (_) => throw error,
        errorBuilder: (_, _, _) {
          showedStartupError = true;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), same(error));
    expect(FlutterError.onError, same(handler));
    expect(showedStartupError, isFalse);
    final reported = (await _events(observer)).single;
    expect(reported.operation, 'app_build_failed');
    expect(reported.data, {'code': 'app_build_failed'});
    expect(reported.toJson().toString(), isNot(contains(error.message)));
  });

  testWidgets('late app lifecycle failures use a safe report after unmount', (
    tester,
  ) async {
    final observer = _observer();
    final result = Completer<void>();
    final started = await VfFlutterBootstrap.start(
      config: _config(),
      observer: observer,
    );
    await tester.pumpWidget(
      VfApp(
        start: () async => started,
        onLifecycleChanged: (state) {
          if (state == AppLifecycleState.inactive) return result.future;
        },
        builder: (_) => const SizedBox(),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpWidget(const SizedBox());
    expect(started.runtime.root.isOpen, isFalse);
    await started.close();

    result.completeError(StateError('private fixture error'));
    await tester.pump();
    expect(tester.takeException(), isA<VfFailure>());
    final reported = (await _events(observer)).single;
    expect(reported.operation, 'lifecycle_callback_failed');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(
      reported.toJson().toString(),
      isNot(contains('private fixture error')),
    );
  });

  testWidgets(
    'late core failure reaches the observer after root and registry close',
    (tester) async {
      final observer = _observer();
      final value = Completer<Object>();
      final began = Completer<void>();
      const key = VfKey<Object>(qualifier: 'delayed');
      final started = await VfFlutterBootstrap.start(
        config: _config(),
        observer: observer,
        registrations: [
          VfRegistration.factory(key, (_) {
            began.complete();
            return value.future;
          }),
        ],
      );
      final resolution = started.runtime.root.resolve(key);
      final cancelled = expectLater(resolution, throwsA(isA<VfFailure>()));
      await began.future;
      await started.close();
      await cancelled;
      expect((await _events(started.diagnostics)), isEmpty);
      value.completeError(StateError('token=fixture-secret'));
      await tester.pump();
      final late = (await _events(observer)).singleWhere(
        (event) => event.operation == 'late_initialization_failed',
      );
      expect(late.data, {'code': 'initialization_failed'});
      expect(late.toJson().toString(), isNot(contains('fixture-secret')));
    },
  );

  testWidgets('borrowed and transferred supplied runtimes are independent', (
    tester,
  ) async {
    final borrowed = await VfRuntime.start();
    final transferred = await VfRuntime.start();
    final handler = FlutterError.onError;
    final states = <AppLifecycleState>[];
    final observedRoots = <VfScope>{};
    Widget app(VfRuntime runtime, {required bool transfer}) => VfApp.runtime(
      runtime: runtime,
      transferOwnership: transfer,
      onLifecycleChanged: transfer ? states.add : null,
      builder: (context) {
        observedRoots.add(VfScopeBinding.of(context));
        return const SizedBox();
      },
    );
    await tester.pumpWidget(
      Row(
        textDirection: TextDirection.ltr,
        children: [
          app(borrowed, transfer: false),
          app(transferred, transfer: true),
        ],
      ),
    );
    await tester.pump();
    expect(observedRoots, {borrowed.root, transferred.root});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(states, contains(AppLifecycleState.inactive));
    expect(transferred.root.isOpen, isTrue);
    expect(borrowed.root.isOpen, isTrue);

    await tester.pumpWidget(const SizedBox());
    final received = states.length;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(states, hasLength(received));
    expect(transferred.root.isOpen, isFalse);
    expect(borrowed.root.isOpen, isTrue);
    await borrowed.close();
    await transferred.close();
    expect(FlutterError.onError, same(handler));
  });
}
