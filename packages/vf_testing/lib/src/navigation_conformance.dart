import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'navigation_conformance_report.dart';
import 'scope_assertions.dart';
import 'test_runtime.dart';

/// Creates a fresh [VfRouter] instance for one isolated conformance check.
typedef VfRouterFactory = FutureOr<VfRouter> Function();

/// Disposes a [VfRouter] instance created by [VfRouterFactory].
typedef VfRouterDisposer = FutureOr<void> Function(VfRouter router);

/// A runnable conformance check case without coupling to a test runner package.
typedef VfConformanceCase = ({String name, Future<void> Function() run});

/// Reusable portable conformance suite for [VfRouter] implementations.
final class VfNavigationConformanceSuite {
  VfNavigationConformanceSuite({
    required this.createRouter,
    this.disposeRouter,
    VfRoute? initialRoute,
    VfRoute? detailRoute,
    VfRoute? repeatedDetailRoute,
    VfRoute? replacementRoute,
    VfRoute? targetRoute,
    this.eventTimeout = const Duration(milliseconds: 200),
  }) : initialRoute =
           initialRoute ??
           VfRoute(
             name: 'home',
             uri: Uri(path: '/'),
           ),
       detailRoute =
           detailRoute ??
           VfRoute(
             name: 'detail',
             uri: Uri(path: '/items/42', queryParameters: {'tab': 'info'}),
             pathParameters: const {'id': '42'},
             queryParameters: const {'tab': 'info'},
             arguments: 'detail-arg',
           ),
       repeatedDetailRoute =
           repeatedDetailRoute ??
           VfRoute(
             name: 'detail',
             uri: Uri(path: '/items/42', queryParameters: {'tab': 'second'}),
             pathParameters: const {'id': '42'},
             queryParameters: const {'tab': 'second'},
             arguments: 'second-arg',
           ),
       replacementRoute =
           replacementRoute ??
           VfRoute(
             name: 'replaced',
             uri: Uri(path: '/replaced'),
             arguments: 'replaced-arg',
           ),
       targetRoute =
           targetRoute ??
           VfRoute(
             name: 'settings',
             uri: Uri(path: '/settings'),
           );

  final VfRouterFactory createRouter;
  final VfRouterDisposer? disposeRouter;
  final VfRoute initialRoute;
  final VfRoute detailRoute;
  final VfRoute repeatedDetailRoute;
  final VfRoute replacementRoute;
  final VfRoute targetRoute;
  final Duration eventTimeout;

  /// Individual checks that can be executed directly or wrapped in any test runner.
  List<VfConformanceCase> get cases => List<VfConformanceCase>.unmodifiable([
    (
      name: 'go_sets_current_and_emits_entered',
      run: () => _runIsolated(_checkGoSetsCurrentAndEmitsEntered),
    ),
    (
      name: 'push_and_pop_preserve_route_data_and_result',
      run: () => _runIsolated(_checkPushAndPopPreserveRouteDataAndResult),
    ),
    (
      name: 'repeated_push_uses_distinct_instance_ids',
      run: () => _runIsolated(_checkRepeatedPushUsesDistinctInstanceIds),
    ),
    (
      name: 'pop_on_root_returns_false_without_removing',
      run: () => _runIsolated(_checkPopOnRootReturnsFalseWithoutRemoving),
    ),
    (
      name: 'replace_swaps_top_instance_and_removes_replaced',
      run: () => _runIsolated(_checkReplaceSwapsTopInstanceAndRemovesReplaced),
    ),
    (
      name: 'same_uri_replacement_settles_only_the_displaced_result',
      run: () => _runIsolated(_checkSameUriReplacementSettlesExactResult),
    ),
    (
      name: 'go_replaces_stack_and_removes_prior_instances',
      run: () => _runIsolated(_checkGoReplacesStackAndRemovesPriorInstances),
    ),
    (
      name: 'route_instance_lifecycle_visibility_and_single_removal',
      run: () =>
          _runIsolated(_checkRouteInstanceLifecycleVisibilityAndSingleRemoval),
    ),
    (
      name: 'route_scope_ownership_tracks_navigation_lifecycle',
      run: () => _runIsolated(_checkRouteScopeOwnershipTracksNavigation),
    ),
  ]);

  /// Runs every conformance check and returns a structured report.
  Future<VfNavigationConformanceReport> run() async {
    final results = <VfConformanceCheckResult>[];
    for (final testCase in cases) {
      try {
        await testCase.run();
        results.add((
          name: testCase.name,
          passed: true,
          message: null,
          error: null,
        ));
      } catch (error) {
        results.add((
          name: testCase.name,
          passed: false,
          message: error.toString(),
          error: error,
        ));
      }
    }
    return VfNavigationConformanceReport(results);
  }

  /// Runs the full suite and throws an [AssertionError] if any check fails.
  Future<void> verify() async {
    final report = await run();
    report.throwIfFailed();
  }

  Future<void> _runIsolated(
    Future<void> Function(
      VfRouter router,
      List<VfNavigationEvent> events,
      Future<VfNavigationEvent> Function(
        bool Function(VfNavigationEvent event) predicate,
        String description,
      )
      waitForEvent,
    )
    check,
  ) async {
    final router = await createRouter();
    final events = <VfNavigationEvent>[];
    final waiters =
        <
          ({
            bool Function(VfNavigationEvent event) predicate,
            Completer<VfNavigationEvent> completer,
          })
        >[];
    final subscription = router.events.listen((event) {
      events.add(event);
      for (var i = waiters.length - 1; i >= 0; i--) {
        final waiter = waiters[i];
        if (!waiter.completer.isCompleted && waiter.predicate(event)) {
          waiters.removeAt(i);
          waiter.completer.complete(event);
        }
      }
    });
    Future<VfNavigationEvent> waitForEvent(
      bool Function(VfNavigationEvent event) predicate,
      String description,
    ) async {
      for (final existing in events) {
        if (predicate(existing)) return existing;
      }
      final completer = Completer<VfNavigationEvent>();
      final waiter = (predicate: predicate, completer: completer);
      waiters.add(waiter);
      try {
        return await completer.future.timeout(eventTimeout);
      } on TimeoutException {
        waiters.remove(waiter);
        throw AssertionError(
          'Timed out waiting for navigation event: $description.',
        );
      }
    }

    try {
      await check(router, events, waitForEvent);
    } finally {
      await subscription.cancel();
      if (disposeRouter != null) {
        await disposeRouter!(router);
      }
    }
  }

  Future<void> _checkGoSetsCurrentAndEmitsEntered(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final entered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, initialRoute),
      'entered initialRoute',
    );
    _assertNonEmptyInstanceId(entered.instanceId, 'initialRoute entered');
    _assertTrue(entered.visible, 'Entered initialRoute must be visible.');
    _assertRouteMatches(router.current, initialRoute, 'current after go');
  }

  Future<void> _checkPushAndPopPreserveRouteDataAndResult(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final initialEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, initialRoute),
      'entered initialRoute',
    );
    final pushFuture = router.push<String>(detailRoute);
    _observeSafely(pushFuture);
    final detailEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, detailRoute),
      'entered detailRoute',
    );
    _assertNonEmptyInstanceId(detailEntered.instanceId, 'detailRoute entered');
    _assertTrue(
      detailEntered.instanceId != initialEntered.instanceId,
      'Pushed route must have a distinct instanceId from initialRoute.',
    );
    _assertTrue(detailEntered.visible, 'Pushed detailRoute must be visible.');
    _assertRouteMatches(router.current, detailRoute, 'current after push');
    final popped = await router.pop<String>('done');
    _assertTrue(popped, 'pop must return true when popping a pushed route.');
    final result = await pushFuture.timeout(
      eventTimeout,
      onTimeout: () =>
          throw AssertionError('push<T> future did not complete after pop.'),
    );
    _assertTrue(
      result == 'done',
      'Expected push result "done", got "$result".',
    );
    final removed = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == detailEntered.instanceId,
      'removed detailRoute',
    );
    _assertTrue(!removed.visible, 'Removed event must have visible == false.');
    _assertTrue(
      removed.result == 'done',
      'Removed event must carry pop result "done", got "${removed.result}".',
    );
    _assertRouteMatches(router.current, initialRoute, 'current after pop');
  }

  Future<void> _checkRepeatedPushUsesDistinctInstanceIds(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final firstPush = router.push<String>(detailRoute);
    _observeSafely(firstPush);
    final firstEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, detailRoute),
      'entered first detailRoute',
    );
    final secondPush = router.push<String>(repeatedDetailRoute);
    _observeSafely(secondPush);
    final secondEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          event.instanceId != firstEntered.instanceId &&
          _routesMatch(event.route, repeatedDetailRoute),
      'entered repeatedDetailRoute',
    );
    _assertNonEmptyInstanceId(
      secondEntered.instanceId,
      'repeatedDetailRoute entered',
    );
    _assertTrue(
      firstEntered.instanceId != secondEntered.instanceId,
      'Repeated pushes of the same route must use distinct instanceIds.',
    );
    _assertTrue(await router.pop<String>('second'), 'pop second failed.');
    await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == secondEntered.instanceId,
      'removed repeatedDetailRoute',
    );
    final firstRemovedEarly = events.any(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == firstEntered.instanceId,
    );
    _assertTrue(
      !firstRemovedEarly,
      'Popping the second instance must not remove the first instance.',
    );
    _assertRouteMatches(router.current, detailRoute, 'current after first pop');
    _assertTrue(await router.pop<String>('first'), 'pop first failed.');
    await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == firstEntered.instanceId,
      'removed first detailRoute',
    );
    _assertTrue(
      await secondPush.timeout(eventTimeout) == 'second',
      'Second push future must resolve with "second".',
    );
    _assertTrue(
      await firstPush.timeout(eventTimeout) == 'first',
      'First push future must resolve with "first".',
    );
  }

  Future<void> _checkPopOnRootReturnsFalseWithoutRemoving(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final entered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, initialRoute),
      'entered initialRoute',
    );
    final popped = await router.pop<void>();
    _assertTrue(!popped, 'pop on root route must return false.');
    await Future<void>.delayed(Duration.zero);
    final rootRemoved = events.any(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == entered.instanceId,
    );
    _assertTrue(!rootRemoved, 'Failed root pop must not emit removed.');
    _assertRouteMatches(router.current, initialRoute, 'current after root pop');
  }

  Future<void> _checkReplaceSwapsTopInstanceAndRemovesReplaced(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final pushFuture = router.push<Object?>(detailRoute);
    _observeSafely(pushFuture);
    final detailEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, detailRoute),
      'entered detailRoute before replace',
    );
    await router.replace(replacementRoute);
    _assertTrue(
      await _awaitPushResult(pushFuture, 'replace') == null,
      'A displaced push must return null after replace.',
    );
    final detailRemoved = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == detailEntered.instanceId,
      'removed detailRoute on replace',
    );
    _assertTrue(!detailRemoved.visible, 'Replaced route must not be visible.');
    final replacementEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, replacementRoute),
      'entered replacementRoute',
    );
    _assertNonEmptyInstanceId(
      replacementEntered.instanceId,
      'replacementRoute entered',
    );
    _assertTrue(
      replacementEntered.instanceId != detailEntered.instanceId,
      'Replacement route must have a new instanceId.',
    );
    _assertRouteMatches(
      router.current,
      replacementRoute,
      'current after replace',
    );
    _assertTrue(
      await router.pop<void>(),
      'Popping replacementRoute should return to initialRoute.',
    );
    _assertRouteMatches(
      router.current,
      initialRoute,
      'current after popping replacementRoute',
    );
  }

  Future<void> _checkGoReplacesStackAndRemovesPriorInstances(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final initialEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, initialRoute),
      'entered initialRoute',
    );
    final pushFuture = router.push<Object?>(detailRoute);
    _observeSafely(pushFuture);
    final detailEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, detailRoute),
      'entered detailRoute',
    );
    await router.go(targetRoute);
    _assertTrue(
      await _awaitPushResult(pushFuture, 'declarative go') == null,
      'A displaced push must return null after declarative go.',
    );
    await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == detailEntered.instanceId,
      'removed detailRoute on go',
    );
    await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == initialEntered.instanceId,
      'removed initialRoute on go',
    );
    final targetEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, targetRoute),
      'entered targetRoute',
    );
    _assertNonEmptyInstanceId(targetEntered.instanceId, 'targetRoute entered');
    _assertTrue(
      targetEntered.instanceId != initialEntered.instanceId &&
          targetEntered.instanceId != detailEntered.instanceId,
      'go target must use a fresh instanceId.',
    );
    _assertRouteMatches(router.current, targetRoute, 'current after go');
    _assertTrue(
      !(await router.pop<void>()),
      'pop after declarative go must return false on the new root.',
    );
  }

  Future<void> _checkSameUriReplacementSettlesExactResult(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event) predicate,
      String description,
    )
    waitForEvent,
  ) async {
    final seen = <String>{};
    Future<String> nextDetailId() async {
      final entered = await waitForEvent(
        (event) =>
            event.phase == VfNavigationPhase.entered &&
            _routesMatch(event.route, detailRoute) &&
            !seen.contains(event.instanceId),
        'a fresh instance for the same detail URI',
      );
      seen.add(entered.instanceId);
      return entered.instanceId;
    }

    await router.go(initialRoute);
    var lowerSettlements = 0;
    final lower = router.push<int>(detailRoute).then((value) {
      lowerSettlements++;
      return value;
    });
    _observeSafely(lower);
    final lowerId = await nextDetailId();
    var upperSettlements = 0;
    final upper = router.push<String>(detailRoute).then((value) {
      upperSettlements++;
      return value;
    });
    _observeSafely(upper);
    final upperId = await nextDetailId();

    for (var attempt = 0; attempt < 2; attempt++) {
      await router.replace(detailRoute);
      await nextDetailId();
      _assertTrue(
        await _awaitPushResult(upper, 'same-URI replace') == null &&
            upperSettlements == 1 &&
            lowerSettlements == 0,
        'Same-URI replace must settle only the displaced caller once.',
      );
    }
    _assertTrue(await router.pop<void>(), 'Pop the last replacement.');
    _assertTrue(await router.pop<int>(42), 'Pop the surviving detail entry.');
    _assertTrue(
      await _awaitPushResult(lower, 'pop of surviving detail') == 42 &&
          lowerSettlements == 1,
      'The surviving caller must receive its own typed result exactly once.',
    );
    for (final id in [upperId, lowerId]) {
      await waitForEvent(
        (event) =>
            event.instanceId == id && event.phase == VfNavigationPhase.removed,
        'removal of the pushed detail instance',
      );
      _assertTrue(
        events
                .where(
                  (event) =>
                      event.instanceId == id &&
                      event.phase == VfNavigationPhase.removed,
                )
                .length ==
            1,
        'Each pushed instance must publish a single removal.',
      );
    }
  }

  Future<T?> _awaitPushResult<T>(Future<T?> future, String operation) async {
    try {
      return await future.timeout(eventTimeout);
    } on TimeoutException {
      throw AssertionError(
        'Timed out waiting for a push result after $operation.',
      );
    }
  }

  Future<void> _checkRouteInstanceLifecycleVisibilityAndSingleRemoval(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await router.go(initialRoute);
    final initialEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, initialRoute),
      'entered initialRoute',
    );
    final pushFuture = router.push<void>(detailRoute);
    _observeSafely(pushFuture);
    final detailEntered = await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.entered &&
          _routesMatch(event.route, detailRoute),
      'entered detailRoute',
    );
    await Future<void>.delayed(Duration.zero);
    final initialRemovedWhileCovered = events.any(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == initialEntered.instanceId,
    );
    _assertTrue(
      !initialRemovedWhileCovered,
      'Covering a route with push must not emit removed for the underlying instance.',
    );
    final hiddenEvents = events.where(
      (event) =>
          event.phase == VfNavigationPhase.visibilityChanged &&
          event.instanceId == initialEntered.instanceId,
    );
    for (final hidden in hiddenEvents) {
      _assertTrue(
        !hidden.visible,
        'Covered route visibilityChanged must report visible == false.',
      );
    }
    _assertTrue(await router.pop<void>(), 'pop detailRoute failed.');
    await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == detailEntered.instanceId,
      'removed detailRoute',
    );
    await router.go(targetRoute);
    await waitForEvent(
      (event) =>
          event.phase == VfNavigationPhase.removed &&
          event.instanceId == initialEntered.instanceId,
      'removed initialRoute on go',
    );
    final removalsById = <String, int>{};
    for (final event in events) {
      if (event.phase == VfNavigationPhase.removed) {
        _assertTrue(
          !event.visible,
          'Removed event for ${event.instanceId} must have visible == false.',
        );
        removalsById[event.instanceId] =
            (removalsById[event.instanceId] ?? 0) + 1;
      }
    }
    for (final entry in removalsById.entries) {
      _assertTrue(
        entry.value == 1,
        'Instance ${entry.key} emitted removed ${entry.value} times (expected 1).',
      );
    }
  }

  Future<void> _checkRouteScopeOwnershipTracksNavigation(
    VfRouter router,
    List<VfNavigationEvent> events,
    Future<VfNavigationEvent> Function(
      bool Function(VfNavigationEvent event),
      String,
    )
    waitForEvent,
  ) async {
    await VfTestRuntime.run((testRuntime) async {
      final routeScopes = <String, VfScope>{};
      final disposedIds = <String>[];
      final pendingClosures = <Future<void>>[];
      final subscription = router.events.listen((event) {
        if (event.phase == VfNavigationPhase.entered) {
          final scope = testRuntime.openChild();
          scope.own(
            Object(),
            dispose: (_) => disposedIds.add(event.instanceId),
          );
          routeScopes[event.instanceId] = scope;
        } else if (event.phase == VfNavigationPhase.removed) {
          final scope = routeScopes[event.instanceId];
          if (scope != null) {
            pendingClosures.add(scope.close());
          }
        }
      });
      try {
        await router.go(initialRoute);
        final initialEntered = await waitForEvent(
          (event) =>
              event.phase == VfNavigationPhase.entered &&
              _routesMatch(event.route, initialRoute),
          'entered initialRoute for scope check',
        );
        final firstPush = router.push<void>(detailRoute);
        _observeSafely(firstPush);
        final firstEntered = await waitForEvent(
          (event) =>
              event.phase == VfNavigationPhase.entered &&
              _routesMatch(event.route, detailRoute),
          'entered first detailRoute for scope check',
        );
        final secondPush = router.push<void>(repeatedDetailRoute);
        _observeSafely(secondPush);
        final secondEntered = await waitForEvent(
          (event) =>
              event.phase == VfNavigationPhase.entered &&
              event.instanceId != firstEntered.instanceId &&
              _routesMatch(event.route, repeatedDetailRoute),
          'entered second detailRoute for scope check',
        );
        assertScopeOpen(routeScopes[initialEntered.instanceId]!);
        assertScopeOpen(routeScopes[firstEntered.instanceId]!);
        assertScopeOpen(routeScopes[secondEntered.instanceId]!);
        await router.pop<void>();
        await waitForEvent(
          (event) =>
              event.phase == VfNavigationPhase.removed &&
              event.instanceId == secondEntered.instanceId,
          'removed second detailRoute for scope check',
        );
        await Future.wait(pendingClosures);
        assertScopeClean(routeScopes[secondEntered.instanceId]!);
        assertScopeOpen(routeScopes[firstEntered.instanceId]!);
        await router.go(targetRoute);
        await waitForEvent(
          (event) =>
              event.phase == VfNavigationPhase.removed &&
              event.instanceId == firstEntered.instanceId,
          'removed first detailRoute on go',
        );
        await waitForEvent(
          (event) =>
              event.phase == VfNavigationPhase.removed &&
              event.instanceId == initialEntered.instanceId,
          'removed initialRoute on go',
        );
        await Future.wait(pendingClosures);
        assertScopeClean(routeScopes[firstEntered.instanceId]!);
        assertScopeClean(routeScopes[initialEntered.instanceId]!);
        _assertTrue(
          disposedIds.where((id) => id == secondEntered.instanceId).length == 1,
          'Second route resource must be disposed exactly once.',
        );
        _assertTrue(
          disposedIds.where((id) => id == firstEntered.instanceId).length == 1,
          'First route resource must be disposed exactly once.',
        );
      } finally {
        await subscription.cancel();
      }
    });
  }

  void _observeSafely(Future<Object?> future) {
    unawaited(future.then<void>((_) {}, onError: (_, _) {}));
  }

  void _assertNonEmptyInstanceId(String instanceId, String context) {
    _assertTrue(
      instanceId.trim().isNotEmpty,
      'Expected non-empty instanceId for $context.',
    );
  }

  void _assertRouteMatches(VfRoute? actual, VfRoute expected, String context) {
    if (!_routesMatch(actual, expected)) {
      throw AssertionError(
        'Route mismatch at $context: expected '
        '(name=${expected.name}, uri=${expected.uri}, '
        'path=${expected.pathParameters}, query=${expected.queryParameters}, '
        'args=${expected.arguments}), got '
        '(name=${actual?.name}, uri=${actual?.uri}, '
        'path=${actual?.pathParameters}, query=${actual?.queryParameters}, '
        'args=${actual?.arguments}).',
      );
    }
  }

  bool _routesMatch(VfRoute? actual, VfRoute expected) {
    if (actual == null) return false;
    if (expected.name != null && actual.name != expected.name) return false;
    if (expected.uri != null && actual.uri != expected.uri) return false;
    if (!_mapsEqual(actual.pathParameters, expected.pathParameters)) {
      return false;
    }
    if (!_mapsEqual(actual.queryParameters, expected.queryParameters)) {
      return false;
    }
    return actual.arguments == expected.arguments;
  }

  bool _mapsEqual(Map<String, String> left, Map<String, String> right) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      if (right[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _assertTrue(bool condition, String message) {
    if (!condition) {
      throw AssertionError(message);
    }
  }
}
