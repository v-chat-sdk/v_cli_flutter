import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart' show VfFailure;
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_flutter/vf_flutter.dart' show VfScopeBinding;
import 'package:vf_router/vf_router.dart';

import 'support/route_test_frames.dart';

void main() {
  _ownershipCases();

  testWidgets(
    'typed entry builds with its owned handle and validates native results',
    (tester) async {
      final runtime = await VfRuntime.start();
      final adapter = VfGoRouterAdapter(
        parent: runtime.root,
        routes: [
          VfGoRoute(
            path: '/',
            name: 'home',
            builder: (_, _) => const Text('Home'),
          ),
          VfRouteDefinition.typed<Uri, String?, int>(
            path: '/detail',
            name: 'detail',
            urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
            memoryCodec: (
              encode: (memory) => memory,
              decode: (memory) => memory as String?,
              fromUrl: () => null,
            ),
            decodeResult: (value) => value as int,
            builder: (context, scope, url, memory, handle) =>
                Text('Detail $memory'),
          ),
        ],
      );
      try {
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: adapter.native),
        );
        final result = adapter.pushTyped(
          const VfRoute<int>(name: 'detail', arguments: 'value'),
        );
        final rejection = expectLater(
          result,
          throwsA(
            isA<VfFailure>().having(
              (failure) => failure.code,
              'code',
              'invalid_route_result',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Detail value'), findsOneWidget);
        adapter.native.pop<Object>('wrong');
        await completeWithFrames(tester, rejection);
        expect(adapter.current?.name, 'home');
      } finally {
        await disposeRouter(tester, adapter, runtime);
      }
    },
  );
}

VfGoRoute _namedPage(String name, String path) =>
    VfGoRoute(path: path, name: name, builder: (_, _) => Text(name));

void _ownershipCases() {
  testWidgets(
    'settles each same-URI entry across replacement, reset, route reports and close',
    (tester) async {
      final runtime = await VfRuntime.start();
      final adapter = VfGoRouterAdapter(
        parent: runtime.root,
        routes: [
          _namedPage('home', '/'),
          _namedPage('detail', '/detail'),
          _namedPage('settings', '/settings'),
        ],
      );
      const detail = VfRoute<String>(name: 'detail');
      final events = <VfNavigationEvent>[];
      final subscription = adapter.events.listen(events.add);
      final completions = <VfRouteEntryId?, int>{};
      final closeGate = Completer<void>();
      final cleanupStarted = Completer<void>();

      Future<VfNavigationOutcome<String>> push() =>
          adapter.pushOutcome(detail).then((outcome) {
            completions.update(
              outcome.entryId,
              (count) => count + 1,
              ifAbsent: () => 1,
            );
            return outcome;
          });

      VfRouteEntryId latestDetailId() => VfRouteEntryId(
        events
            .lastWhere(
              (event) =>
                  event.phase == VfNavigationPhase.entered &&
                  event.route.name == 'detail',
            )
            .instanceId,
      );

      Future<void> expectSettlement(
        Future<VfNavigationOutcome<String>> future,
        VfRouteEntryId id,
        VfNavigationReason reason,
      ) async {
        final outcome = await completeWithFrames(tester, future);
        expect(outcome.entryId, id);
        expect(outcome.reason, reason);
        expect(outcome.value, isNull);
        expect(outcome.failure, isNull);
        expect(adapter.visibilityFor(id), isNull);
      }

      Future<void> reportLocation(String path) async {
        await adapter.native.routeInformationProvider.didPushRouteInformation(
          RouteInformation(uri: Uri.parse(path)),
        );
        await tester.pumpAndSettle();
      }

      try {
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: adapter.routerConfig),
        );
        await tester.pumpAndSettle();
        final lower = push();
        await tester.pumpAndSettle();
        final lowerId = latestDetailId();
        final upper = push();
        await tester.pumpAndSettle();
        final upperId = latestDetailId();
        expect(upperId, isNot(lowerId));

        await completeWithFrames(tester, adapter.replace(detail));
        await expectSettlement(upper, upperId, VfNavigationReason.replaced);
        expect(completions.containsKey(lowerId), isFalse);
        final firstReplacementId = latestDetailId();
        expect(firstReplacementId, isNot(upperId));
        await completeWithFrames(tester, adapter.replace(detail));
        final secondReplacementId = latestDetailId();
        expect(secondReplacementId, isNot(firstReplacementId));
        expect(completions.containsKey(lowerId), isFalse);

        final resetTop = push();
        await tester.pumpAndSettle();
        final resetTopId = latestDetailId();
        await completeWithFrames(tester, adapter.resetTo(detail));
        await expectSettlement(resetTop, resetTopId, VfNavigationReason.reset);
        await expectSettlement(lower, lowerId, VfNavigationReason.reset);
        final addressableId = latestDetailId();
        expect(addressableId, isNot(resetTopId));

        final historyLower = push();
        await tester.pumpAndSettle();
        final historyLowerId = latestDetailId();
        final historyUpper = push();
        await tester.pumpAndSettle();
        final historyUpperId = latestDetailId();
        await reportLocation('/settings');
        await expectSettlement(
          historyUpper,
          historyUpperId,
          VfNavigationReason.closed,
        );
        await expectSettlement(
          historyLower,
          historyLowerId,
          VfNavigationReason.closed,
        );
        expect(adapter.current?.uri, Uri.parse('/settings'));
        await reportLocation('/detail');
        expect(adapter.current?.uri, Uri.parse('/detail'));
        expect(latestDetailId(), isNot(addressableId));

        final closeLower = push();
        await tester.pumpAndSettle();
        final closeLowerId = latestDetailId();
        final closeUpper = push();
        await tester.pumpAndSettle();
        final closeUpperId = latestDetailId();
        final scope = VfScopeBinding.of(tester.element(find.text('detail')));
        scope.own(
          Object(),
          dispose: (_) {
            cleanupStarted.complete();
            return closeGate.future;
          },
        );
        await tester.pumpWidget(const SizedBox.shrink());
        final close = adapter.dispose();
        expect(adapter.dispose(), same(close));
        await completeWithFrames(tester, cleanupStarted.future);
        await expectSettlement(
          closeUpper,
          closeUpperId,
          VfNavigationReason.routerClosed,
        );
        await expectSettlement(
          closeLower,
          closeLowerId,
          VfNavigationReason.routerClosed,
        );
        closeGate.complete();
        await completeWithFrames(tester, close);

        expect(completions, {
          for (final id in [
            lowerId,
            upperId,
            resetTopId,
            historyLowerId,
            historyUpperId,
            closeLowerId,
            closeUpperId,
          ])
            id: 1,
        });
        for (final id in completions.keys) {
          expect(
            events.where(
              (event) =>
                  event.instanceId == id?.value &&
                  event.phase == VfNavigationPhase.removed,
            ),
            hasLength(1),
          );
        }
      } finally {
        if (!closeGate.isCompleted) closeGate.complete();
        await completeWithFrames(tester, subscription.cancel());
        await disposeRouter(tester, adapter, runtime);
      }
    },
  );

  testWidgets('same go keeps its entry and reset opens a fresh entry', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_namedPage('home', '/'), _namedPage('detail', '/detail')],
    );
    const route = VfRoute(name: 'detail');
    Map<String, Object?> owner() =>
        (adapter.diagnosticSnapshot()['routes'] as List<Map<String, Object?>>)
            .single;
    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await completeWithFrames(tester, adapter.go(route));
      await tester.pumpAndSettle();
      final initial = owner();
      await completeWithFrames(tester, adapter.go(route));
      expect(owner(), initial);
      await completeWithFrames(tester, adapter.resetTo(route));
      await tester.pumpAndSettle();
      expect(owner()['instanceId'], isNot(initial['instanceId']));
      expect(owner()['scopeId'], isNot(initial['scopeId']));
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('settles cancellation and replacement through exact outcomes', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final gate = Completer<VfGuardDecision>();
    var waiting = true;
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_namedPage('home', '/'), _namedPage('detail', '/detail')],
      admissionGuard: (request) =>
          waiting && request.chain.last.name == 'detail'
          ? gate.future
          : const VfGuardDecision.allow(),
    );
    const route = VfRoute<String>(name: 'detail');
    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final cancelled = adapter.pushOutcome(route);
      await tester.pump();
      expect(await completeWithFrames(tester, adapter.pop()), isFalse);
      final cancellation = await completeWithFrames(tester, cancelled);
      expect(cancellation.reason, VfNavigationReason.cancelled);
      expect(cancellation.entryId, isNull);
      expect(cancellation.value, isNull);
      waiting = false;
      gate.complete(const VfGuardDecision.allow());
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'home');

      final replaced = adapter.pushOutcome(route);
      await tester.pumpAndSettle();
      await completeWithFrames(tester, adapter.replace(route));
      final old = await completeWithFrames(tester, replaced);
      expect(old.entryId, isNotNull);
      expect(old.reason, VfNavigationReason.replaced);
      expect(old.value, isNull);
      expect(adapter.visibilityFor(old.entryId!), isNull);
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'detail');
      expect(
        await completeWithFrames(tester, adapter.pop('new-result')),
        isTrue,
      );
    } finally {
      if (!gate.isCompleted) gate.complete(const VfGuardDecision.deny());
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('settles a route report that produces no delegate commit', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_namedPage('home', '/'), _namedPage('detail', '/detail')],
    );
    final provider = adapter.native.routeInformationProvider;
    // Hold the old configuration at the delegate boundary while GoRouter is
    // parsing a new push. Equal configurations do not notify listeners.
    void keepCurrent() {
      if (provider.value.uri.path == '/detail') {
        unawaited(adapter.setNewRoutePath(adapter.currentConfiguration));
      }
    }

    provider.addListener(keepCurrent);
    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final result = await completeWithFrames(
        tester,
        adapter.pushOutcome(const VfRoute<String>(name: 'detail')),
      );
      expect(result.reason, VfNavigationReason.failed);
      expect(result.failure?.code, 'navigation_engine_rejected');
      expect(result.entryId, isNull);
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'home');
      expect(find.text('detail'), findsNothing);
    } finally {
      provider.removeListener(keepCurrent);
      await disposeRouter(tester, adapter, runtime);
    }
  });
}
