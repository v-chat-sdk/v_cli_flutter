import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_testing/vf_testing.dart';

import 'package:reference_router/reference_router.dart';

void main() {
  for (final operation in ['reset', 'history', 'close']) {
    testWidgets(
      'settles both same-URI results while $operation cleanup is held',
      (tester) async {
        final runtime = await VfRuntime.start();
        final router = ReferenceRouterAdapter(
          parent: runtime.root,
          routes: _routes,
        );
        final gate = Completer<void>();
        final cleanupStarted = Completer<void>();
        final counts = <int, int>{};
        const detail = VfRoute<int>(
          name: 'detail',
          pathParameters: {'id': '42'},
        );
        Future<int?> push(int caller) => router.pushTyped(detail).then((value) {
          counts.update(caller, (count) => count + 1, ifAbsent: () => 1);
          return value;
        });

        try {
          await router.go(const VfRoute(name: 'home'));
          final lower = push(1);
          await tester.pump();
          final lowerId = router.stackListenable.value.last.instanceId;
          final upper = push(2);
          await tester.pump();
          expect(router.stackListenable.value.last.instanceId, isNot(lowerId));
          router.stackListenable.value.last.binding.scope.own(
            Object(),
            dispose: (_) {
              cleanupStarted.complete();
              return gate.future;
            },
          );

          final removal = switch (operation) {
            'reset' => router.go(detail),
            'history' => router.go(VfRoute(uri: Uri.parse('/settings'))),
            _ => router.dispose(),
          };
          Future<void>? closeDuringReset;
          try {
            await _completeWithFrames(tester, cleanupStarted.future);
            expect(await _completeWithFrames(tester, upper), isNull);
            expect(await _completeWithFrames(tester, lower), isNull);
            expect(counts, {1: 1, 2: 1});
            switch (operation) {
              case 'reset':
                expect(router.current?.uri, Uri.parse('/items/42'));
                expect(
                  router.stackListenable.value.last.instanceId,
                  isNot(lowerId),
                );
                var closed = false;
                closeDuringReset = router.dispose().then((_) => closed = true);
                await tester.pump();
                expect(closed, isFalse);
              case 'history':
                expect(router.current?.uri, Uri.parse('/settings'));
              case 'close':
                expect(router.current, isNull);
                expect(router.dispose(), same(removal));
            }
          } finally {
            gate.complete();
            await _completeWithFrames(tester, removal);
            if (closeDuringReset != null) {
              await _completeWithFrames(tester, closeDuringReset);
              expect(router.current, isNull);
            }
          }
          if (operation == 'history') {
            await router.go(VfRoute(uri: Uri.parse('/items/42')));
            expect(
              router.stackListenable.value.last.instanceId,
              isNot(lowerId),
            );
          }
          expect(counts, {1: 1, 2: 1});
        } finally {
          await _completeWithFrames(tester, router.dispose());
          await _completeWithFrames(tester, runtime.close());
        }
      },
    );
  }

  for (final (index, name) in _conformanceChecks.indexed) {
    testWidgets('shared portable conformance: $name', (tester) async {
      final runtime = await VfRuntime.start();
      final router = ReferenceRouterAdapter(
        parent: runtime.root,
        routes: _routes,
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ReferenceRouterView(router: router),
        ),
      );
      final suite = VfNavigationConformanceSuite(createRouter: () => router);
      final check = suite.cases[index];
      expect(check.name, name);
      try {
        await _completeWithFrames(tester, check.run());
        await tester.pump();
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _completeWithFrames(tester, router.dispose());
        await _completeWithFrames(tester, runtime.close());
      }
    });
  }

  testWidgets(
    'binds distinct VfRouteScopeBinding per mounted route instance and disposes on pop/go',
    (tester) async {
      final runtime = await VfRuntime.start();
      final boundScopes = <String, VfScope>{};
      final disposed = <String>[];
      final routes = [
        VfRouteDefinition(
          name: 'home',
          path: '/',
          builder: (context, route) {
            final scope = VfScopeBinding.of(context);
            boundScopes.putIfAbsent('home', () {
              scope.own(Object(), dispose: (_) => disposed.add('home'));
              return scope;
            });
            return const Text('home-page');
          },
        ),
        VfRouteDefinition(
          name: 'detail',
          path: '/items/:id',
          builder: (context, route) {
            final label =
                'detail:${route.pathParameters['id']}:${route.queryParameters['tab']}';
            final scope = VfScopeBinding.of(context);
            boundScopes.putIfAbsent(label, () {
              scope.own(Object(), dispose: (_) => disposed.add(label));
              return scope;
            });
            return Text(label);
          },
        ),
        VfRouteDefinition(
          name: 'settings',
          path: '/settings',
          builder: (_, _) => const Text('settings-page'),
        ),
      ];

      final router = ReferenceRouterAdapter(
        parent: runtime.root,
        routes: routes,
      );
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ReferenceRouterView(router: router),
          ),
        );
        await router.go(
          VfRoute(
            name: 'home',
            uri: Uri(path: '/'),
          ),
        );
        await tester.pump();
        expect(find.text('home-page'), findsOneWidget);

        final firstEntered = router.events.firstWhere(
          (event) => event.phase == VfNavigationPhase.entered,
        );
        unawaited(
          router.push<String>(
            const VfRoute(
              name: 'detail',
              pathParameters: {'id': '42'},
              queryParameters: {'tab': 'first'},
            ),
          ),
        );
        await firstEntered;
        await tester.pump();
        expect(find.text('detail:42:first'), findsOneWidget);

        final secondEntered = router.events.firstWhere(
          (event) => event.phase == VfNavigationPhase.entered,
        );
        unawaited(
          router.push<String>(
            const VfRoute(
              name: 'detail',
              pathParameters: {'id': '42'},
              queryParameters: {'tab': 'second'},
            ),
          ),
        );
        await secondEntered;
        await tester.pump();
        expect(find.text('detail:42:second'), findsOneWidget);
        expect(
          boundScopes['detail:42:first'],
          isNot(same(boundScopes['detail:42:second'])),
        );
        assertScopeOpen(boundScopes['detail:42:first']!);
        assertScopeOpen(boundScopes['detail:42:second']!);

        expect(await router.pop<String>('done'), isTrue);
        await tester.pump();
        assertScopeClean(boundScopes['detail:42:second']!);
        assertScopeOpen(boundScopes['detail:42:first']!);
        expect(disposed, ['detail:42:second']);

        await router.go(const VfRoute(name: 'settings'));
        await tester.pump();
        expect(find.text('settings-page'), findsOneWidget);
        assertScopeClean(boundScopes['detail:42:first']!);
        assertScopeClean(boundScopes['home']!);
        expect(disposed, ['detail:42:second', 'detail:42:first', 'home']);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await router.dispose();
        await runtime.close();
      }
    },
  );

  testWidgets(
    'enforces guards, superseding cancellation, redirect loops, and sanitized diagnostics',
    (tester) async {
      final runtime = await VfRuntime.start();
      final diagnostics = _RecordingWriter();
      final gate = Completer<({VfGuardAction action, VfRoute? to})>();
      final guardStarted = Completer<void>();

      final router = ReferenceRouterAdapter(
        parent: runtime.root,
        routes: _routes,
        diagnostics: diagnostics,
        guard: (request) {
          if (request.name == 'settings') {
            return (action: VfGuardAction.deny, to: null);
          }
          if (request.name == 'detail' && request.pathParameters['id'] == '1') {
            if (!guardStarted.isCompleted) guardStarted.complete();
            return gate.future;
          }
          if (request.name == 'detail') {
            return (
              action: VfGuardAction.redirect,
              to: VfRoute(name: 'replaced', arguments: request.arguments),
            );
          }
          return (action: VfGuardAction.allow, to: null);
        },
      );
      try {
        await router.go(const VfRoute(name: 'home'));
        final initialSnapshot = router.diagnosticSnapshot();

        // Denied navigation leaves stack intact.
        expect(
          await router.push<Object?>(const VfRoute(name: 'settings')),
          isNull,
        );
        expect(router.diagnosticSnapshot(), initialSnapshot);
        expect(router.current?.name, 'home');

        // Superseded async guard cancels older push without mutating stack.
        final superseded = router.push<String>(
          const VfRoute(name: 'detail', pathParameters: {'id': '1'}),
        );
        await guardStarted.future;
        await router.go(const VfRoute(name: 'replaced'));
        gate.complete((
          action: VfGuardAction.redirect,
          to: const VfRoute(name: 'home'),
        ));
        expect(await superseded, isNull);
        expect(router.current?.name, 'replaced');

        // Redirect preserves push result and diagnostics never leak secrets.
        const secret = 'synthetic-sensitive-navigation-value';
        final redirected = router.push<String>(
          VfRoute(
            uri: Uri.parse('/items/$secret?token=$secret'),
            arguments: secret,
          ),
        );
        await tester.pump();
        expect(router.current?.name, 'replaced');
        expect(router.current?.arguments, secret);
        expect('${router.diagnosticSnapshot()}', isNot(contains(secret)));
        expect(await router.pop<String>(secret), isTrue);
        expect(await redirected, secret);
        expect(
          diagnostics.operations,
          containsAll(['guard_denied', 'guard_redirected', 'removed']),
        );
        expect('${diagnostics.records}', isNot(contains(secret)));

        // Invalid route fails with VfFailure(code: 'invalid_route').
        await expectLater(
          router.go(const VfRoute(name: 'detail')),
          throwsA(
            isA<VfFailure>().having(
              (failure) => failure.code,
              'code',
              'invalid_route',
            ),
          ),
        );
      } finally {
        await router.dispose();
        await runtime.close();
      }

      // Redirect loop fails with guard_redirect_loop.
      final loopRuntime = await VfRuntime.start();
      final loopRouter = ReferenceRouterAdapter(
        parent: loopRuntime.root,
        routes: _routes,
        guard: (request) => switch (request.name) {
          'settings' => (
            action: VfGuardAction.redirect,
            to: const VfRoute(name: 'replaced'),
          ),
          'replaced' => (
            action: VfGuardAction.redirect,
            to: const VfRoute(name: 'settings'),
          ),
          _ => (action: VfGuardAction.allow, to: null),
        },
      );
      try {
        await loopRouter.go(const VfRoute(name: 'home'));
        await expectLater(
          loopRouter.replace(const VfRoute(name: 'settings')),
          throwsA(
            isA<VfFailure>().having(
              (failure) => failure.code,
              'code',
              'guard_redirect_loop',
            ),
          ),
        );
        expect(loopRouter.current?.name, 'home');
      } finally {
        await loopRouter.dispose();
        await loopRuntime.close();
      }
    },
  );

  test('hydrates through the typed navigation capability during readiness and closes its owner', () async {
    VfRouter? resolvedInReadiness;
    final routerModule = ReferenceRouterAdapter.declare(routes: _routes);
    final consumer = VfModule(
      'community.nav_consumer',
      requiredCapabilities: {VfFlutterCapabilities.router},
      initialize: (context) async {
        final router = resolvedInReadiness = await context.require(
          VfFlutterCapabilities.router,
        );
        await router.go(VfRoute(uri: Uri.parse('/items/42?tab=history')));
      },
    );

    final runtime = await VfRuntime.start(
      modules: [consumer, routerModule],
      target: 'macos',
    );
    addTearDown(runtime.close);
    final router = await runtime.require(
      VfFlutterCapabilities.router,
    ) as ReferenceRouterAdapter;
    expect(router, same(resolvedInReadiness));
    expect(router, same(await runtime.root.resolve(const VfKey<VfRouter>())));
    expect(router.current?.name, 'detail');
    expect(router.current?.pathParameters, {'id': '42'});
    expect(router.current?.queryParameters, {'tab': 'history'});
    final routeScope = router.stackListenable.value.single.binding.scope;
    expect(routeScope.parent, same(runtime.root));
    expect(routeScope.isOpen, isTrue);

    await runtime.close();
    expect(routeScope.isOpen, isFalse);
    expect(router.current, isNull);
    await expectLater(
      router.go(const VfRoute(name: 'settings')),
      throwsA(
        isA<VfFailure>().having(
          (failure) => failure.code,
          'code',
          'router_closed',
        ),
      ),
    );
  });
}

Future<T> _completeWithFrames<T>(WidgetTester tester, Future<T> future) async {
  var complete = false;
  unawaited(
    future.then<void>(
      (_) => complete = true,
      onError: (Object _, StackTrace _) => complete = true,
    ),
  );
  for (var frame = 0; frame < 60 && !complete; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() async {});
  }
  expect(
    complete,
    isTrue,
    reason: 'Navigation work did not settle in 60 frames.',
  );
  return future;
}

final class _RecordingWriter implements VfDiagnosticWriter {
  final operations = <String>[];
  final records = <Object?>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    operations.add(operation);
    records.add((
      category,
      severity,
      operation,
      scopeId,
      moduleId,
      traceId,
      data,
    ));
  }
}

final _routes = [
  for (final (name, path) in [
    ('home', '/'),
    ('detail', '/items/:id'),
    ('replaced', '/replaced'),
    ('settings', '/settings'),
  ])
    VfRouteDefinition(
      name: name,
      path: path,
      builder: (_, route) => Text(route.name!),
    ),
];

const _conformanceChecks = [
  'go_sets_current_and_emits_entered',
  'push_and_pop_preserve_route_data_and_result',
  'repeated_push_uses_distinct_instance_ids',
  'pop_on_root_returns_false_without_removing',
  'replace_swaps_top_instance_and_removes_replaced',
  'same_uri_replacement_settles_only_the_displaced_result',
  'go_replaces_stack_and_removes_prior_instances',
  'route_instance_lifecycle_visibility_and_single_removal',
  'route_scope_ownership_tracks_navigation_lifecycle',
];
