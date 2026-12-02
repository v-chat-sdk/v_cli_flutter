import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart'
    show VfDiagnosticWriter, VfFailure;
import 'package:vf_core/vf_core.dart';
import 'package:vf_router/vf_router.dart';
import 'package:vf_testing/vf_testing.dart';

import 'support/route_test_frames.dart';

void main() {
  for (final (index, name) in _conformanceChecks.indexed) {
    testWidgets('portable conformance: $name', (tester) async {
      final runtime = await VfRuntime.start();
      final adapter = VfGoRouterAdapter(parent: runtime.root, routes: _routes);
      await tester.pumpWidget(MaterialApp.router(routerConfig: adapter.native));
      final suite = VfNavigationConformanceSuite(createRouter: () => adapter);
      final check = suite.cases[index];
      expect(check.name, name);
      try {
        await completeWithFrames(tester, check.run());
      } finally {
        await disposeRouter(tester, adapter, runtime);
      }
    });
  }

  testWidgets(
    'newer navigation cancels an async guard and ignores its redirect',
    (tester) async {
      final runtime = await VfRuntime.start();
      final gate = Completer<({VfGuardAction action, VfRoute? to})>();
      final guardStarted = Completer<void>();
      final adapter = VfGoRouterAdapter(
        parent: runtime.root,
        routes: _routes,
        guard: (request) {
          if (request.name == 'detail') {
            guardStarted.complete();
            return gate.future;
          }
          return (action: VfGuardAction.allow, to: null);
        },
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: adapter.native));
      await tester.pumpAndSettle();
      final events = <VfNavigationEvent>[];
      final subscription = adapter.events.listen(events.add);
      final first = adapter.push<String>(
        const VfRoute(name: 'detail', pathParameters: {'id': '42'}),
      );
      await completeWithFrames(tester, guardStarted.future);
      expect(adapter.current?.name, 'home');

      final next = adapter.go(const VfRoute(name: 'settings'));
      await tester.pumpAndSettle();
      await completeWithFrames(tester, next);
      expect(await completeWithFrames(tester, first), isNull);
      gate.complete((
        action: VfGuardAction.redirect,
        to: const VfRoute(name: 'replaced'),
      ));
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'settings');
      expect(
        events.map((event) => event.route.name),
        isNot(contains('detail')),
      );
      expect(
        events.map((event) => event.route.name),
        isNot(contains('replaced')),
      );

      await completeWithFrames(tester, subscription.cancel());
      await disposeRouter(tester, adapter, runtime);
    },
  );
  testWidgets('denial leaves the owner active and redirect preserves push', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final diagnostics = _RecordingWriter();
    final nativeGuardReached = Completer<void>();
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: _routes,
      diagnostics: diagnostics,
      guard: (request) async {
        if (request.name == 'settings') {
          if (!nativeGuardReached.isCompleted) nativeGuardReached.complete();
          return (action: VfGuardAction.deny, to: null);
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
      await tester.pumpWidget(MaterialApp.router(routerConfig: adapter.native));
      await tester.pumpAndSettle();
      final home = adapter.diagnosticSnapshot();
      expect(adapter.current?.name, 'home');

      adapter.native.go('/settings');
      await completeWithFrames(tester, nativeGuardReached.future);
      await tester.pumpAndSettle();
      expect(adapter.diagnosticSnapshot(), home);
      expect(adapter.current?.name, 'home');
      expect(
        await completeWithFrames(
          tester,
          adapter.push<Object?>(const VfRoute(name: 'settings')),
        ),
        isNull,
      );
      expect(adapter.diagnosticSnapshot(), home);

      const secret = 'synthetic-sensitive-navigation-value';
      final redirected = adapter.push<String>(
        VfRoute(
          uri: Uri.parse('/items/$secret?token=$secret'),
          arguments: secret,
        ),
      );
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'replaced');
      expect(adapter.current?.arguments, secret);
      expect(adapter.diagnosticSnapshot()['routeCount'], 2);
      expect('${adapter.diagnosticSnapshot()}', isNot(contains(secret)));
      final nativeHistory = adapter.native.routeInformationParser
          .restoreRouteInformation(
            adapter.native.routerDelegate.currentConfiguration,
          );
      expect('${nativeHistory?.state}', isNot(contains(secret)));

      expect(
        await completeWithFrames(tester, adapter.pop<String>(secret)),
        isTrue,
      );
      expect(await completeWithFrames(tester, redirected), secret);
      expect(adapter.current?.name, 'home');
      expect(
        diagnostics.operations,
        containsAll(['guard_denied', 'guard_redirected', 'removed']),
      );
      expect('${diagnostics.records}', isNot(contains(secret)));
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('invalid routes and redirect loops leave the stack intact', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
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
      await tester.pumpWidget(MaterialApp.router(routerConfig: adapter.native));
      await tester.pumpAndSettle();
      final home = adapter.diagnosticSnapshot();
      expect(
        await completeWithFrames(
          tester,
          _failureFrom(adapter.go(const VfRoute(name: 'detail'))),
        ),
        isA<VfFailure>().having(
          (failure) => failure.code,
          'code',
          'invalid_route',
        ),
      );
      expect(
        await completeWithFrames(
          tester,
          _failureFrom(adapter.replace(const VfRoute(name: 'settings'))),
        ),
        isA<VfFailure>().having(
          (failure) => failure.code,
          'code',
          'guard_redirect_loop',
        ),
      );
      expect(adapter.diagnosticSnapshot(), home);
      expect(adapter.current?.name, 'home');

      final pending = adapter.push<Object?>(
        const VfRoute(name: 'detail', pathParameters: {'id': '42'}),
      );
      expect(await completeWithFrames(tester, adapter.pop<void>()), isFalse);
      expect(await completeWithFrames(tester, pending), isNull);
      expect(adapter.diagnosticSnapshot(), home);
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });
}

Future<Object?> _failureFrom(Future<void> operation) =>
    operation.then<Object?>((_) => null, onError: (Object error) => error);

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
    VfGoRoute(name: name, path: path, builder: (_, route) => Text(route.name!)),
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
