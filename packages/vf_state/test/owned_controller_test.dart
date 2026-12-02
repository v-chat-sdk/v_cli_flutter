import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

const _controllerKey = VfKey<_PageController>();

void main() {
  testWidgets('legacy stateless build and lifecycle switch still compile', (
    tester,
  ) async {
    const watch = VfWatch(builder: _legacyPage);
    const StatelessWidget stateless = watch;
    final Widget Function(BuildContext) build = watch.build;
    expect(stateless, same(watch));
    await tester.pumpWidget(_fixture([Builder(builder: build)]));
    expect(find.text('legacy-watch'), findsOneWidget);
    expect(
      VfControllerLifecycle.values.map(
        (phase) => switch (phase) {
          VfControllerLifecycle.created => 0,
          VfControllerLifecycle.initializing => 1,
          VfControllerLifecycle.ready => 2,
          VfControllerLifecycle.disposing => 3,
          VfControllerLifecycle.disposed => 4,
        },
      ),
      [0, 1, 2, 3, 4],
    );
  });

  test(
    'logical removal rejects initialization before physical close',
    () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final controller = _PageController(scope: scope);
      addTearDown(runtime.close);

      scope.closeAdmission();
      await expectLater(
        controller.initialize(),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.code,
            'code',
            'controller_disposed',
          ),
        ),
      );
      expect(controller.initCount, 0);
      expect(controller.disposeCount, 0);

      await scope.close();
      expect(controller.disposeCount, 1);
    },
  );

  testWidgets(
    'reopened page has its own controller while held initialization retires',
    (tester) async {
      final runtime = await VfRuntime.start();
      final oldGate = Completer<void>();
      final created = <_PageController>[];
      final oldVisibility = ValueNotifier(true);
      final newVisibility = ValueNotifier(true);
      final oldScope = runtime.root.openChild(
        registrations: [
          _binding(() {
            final controller = _PageController(init: () => oldGate.future);
            created.add(controller);
            return controller;
          }),
        ],
      );
      final newScope = runtime.root.openChild(
        registrations: [
          _binding(() {
            final controller = _PageController();
            created.add(controller);
            return controller;
          }),
        ],
      );
      addTearDown(oldVisibility.dispose);
      addTearDown(newVisibility.dispose);

      final oldPage = _page('old', oldScope, oldVisibility);
      final oldDescendant = _page('child', oldScope, oldVisibility);
      final newPage = _page('new', newScope, newVisibility);
      expect(created, isEmpty);
      await tester.pumpWidget(_fixture([oldPage, oldDescendant]));
      await tester.pumpAndSettle();
      expect(find.text('old loading'), findsOneWidget);
      expect(find.text('child loading'), findsOneWidget);
      final oldController = created.single;
      expect(oldController.initCount, 1);
      expect(oldController.readyCount, 0);

      final shared = oldController.initialize();
      expect(identical(shared, oldController.initialize()), isTrue);
      Object? initFailure;
      unawaited(
        shared.then<void>(
          (_) {},
          onError: (Object error, StackTrace _) => initFailure = error,
        ),
      );
      final taskGate = Completer<int>();
      late VfCancellationSignal taskCancellation;
      final guard = VfAsyncWriteGuard(controller: oldController);
      bool? taskOutcome;
      unawaited(
        guard
            .runLatest(
              task: (cancellation) {
                taskCancellation = cancellation;
                return taskGate.future;
              },
              onValue: (value) => oldController.count.value = value,
            )
            .then<void>((result) => taskOutcome = result),
      );

      oldScope.closeAdmission();
      expect(oldController.isActive, isFalse);
      expect(oldController.writeIfActive(oldController.count, 10), isFalse);
      expect(oldController.disposeCount, 0);
      await tester.pumpWidget(_fixture([oldPage, oldDescendant, newPage]));
      await tester.pumpAndSettle();
      expect(
        initFailure,
        isA<VfFailure>().having(
          (failure) => failure.code,
          'code',
          'controller_disposed',
        ),
      );
      expect(oldController.cancellation.isCancelled, isTrue);
      expect(taskCancellation.isCancelled, isTrue);
      expect(oldController.disposeCount, 0);
      expect(oldController.readyCount, 0);

      expect(created, hasLength(2));
      final newController = created.last;
      expect(newController.scope, same(newScope));
      expect(newController.initCount, 1);
      expect(newController.readyCount, 1);
      expect(find.text('new 0'), findsOneWidget);
      await tester.tap(find.text('new 0'));
      await tester.pumpAndSettle();
      expect(find.text('new 1'), findsOneWidget);

      oldGate.completeError(StateError('late initialization failure'));
      taskGate.complete(99);
      await tester.pump();
      expect(taskOutcome, isFalse);
      expect(oldController.count.value, 0);
      expect(oldController.readyCount, 0);
      expect(oldController.disposeCount, 0);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(_fixture([newPage]));
      await _settleClose(tester, oldScope.close());
      await _settleClose(tester, oldScope.close());
      expect(oldController.disposeCount, 1);
      expect(oldController.count.disposed, isTrue);
      expect(newController.disposeCount, 0);
      expect(newController.readyCount, 1);
      expect(find.text('new 1'), findsOneWidget);
      await tester.pumpWidget(_fixture([]));
      await _settleClose(tester, runtime.close());
    },
  );

  testWidgets('hidden branch waits for a frame that stays eligible', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(false);
    final controller = _PageController(
      ready: () {
        expect(
          WidgetsBinding.instance.schedulerPhase.name,
          'postFrameCallbacks',
        );
      },
    );
    final scope = runtime.root.openChild(
      registrations: [_binding(() => controller)],
    );
    addTearDown(visibility.dispose);

    Widget frame() => _fixture([
      ValueListenableBuilder<bool>(
        valueListenable: visibility,
        builder: (_, visible, child) =>
            Offstage(offstage: !visible, child: child),
        child: _page('tab', scope, visibility),
      ),
    ]);

    await tester.pumpWidget(frame());
    await tester.pumpAndSettle();
    expect(controller.initCount, 1);
    expect(controller.readyCount, 0);
    expect(find.text('tab 0'), findsNothing);
    expect(find.text('tab 0', skipOffstage: false), findsOneWidget);

    WidgetsBinding.instance.addPostFrameCallback(
      (_) => visibility.value = false,
    );
    visibility.value = true;
    await tester.pumpAndSettle();
    expect(controller.readyCount, 0);
    expect(controller.disposeCount, 0);

    visibility.value = true;
    await tester.pumpAndSettle();
    expect(find.text('tab 0'), findsOneWidget);
    expect(controller.readyCount, 1);
    visibility.value = false;
    await tester.pumpAndSettle();
    visibility.value = true;
    await tester.pumpAndSettle();
    expect(controller.initCount, 1);
    expect(controller.readyCount, 1);
    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, runtime.close());
  });

  testWidgets('a removal before an already queued ready callback wins', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final generation = runtime.root.openChild();
    final visibility = ValueNotifier(false);
    final controller = _PageController();
    final scope = generation.openChild(
      registrations: [_binding(() => controller)],
    );
    addTearDown(visibility.dispose);

    await tester.pumpWidget(_fixture([_page('page', scope, visibility)]));
    await tester.pumpAndSettle();
    expect(controller.isInitialized, isTrue);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => generation.closeAdmission(),
    );
    visibility.value = true;
    await tester.pumpAndSettle();
    expect(controller.readyCount, 0);
    expect(controller.disposeCount, 0);
    // An engine-level write can still notify existing subscribers before
    // detach. The retired page builder must suppress that queued delivery.
    controller.count.value = 42;
    await tester.pump();
    expect(find.text('page 42'), findsNothing);

    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, scope.close());
    expect(controller.disposeCount, 1);
    expect(controller.readyCount, 0);
    await _settleClose(tester, runtime.close());
  });

  testWidgets(
    'async acquisition returning after close is released without init',
    (tester) async {
      final runtime = await VfRuntime.start();
      final visibility = ValueNotifier(true);
      final factory = Completer<_PageController>();
      var acquisitions = 0;
      final scope = runtime.root.openChild(
        registrations: [
          _binding(() {
            acquisitions++;
            return factory.future;
          }),
        ],
      );
      addTearDown(visibility.dispose);

      await tester.pumpWidget(
        _fixture([
          _page('a', scope, visibility),
          _page('b', scope, visibility),
        ]),
      );
      await tester.pumpAndSettle();
      expect(acquisitions, 1);
      expect(find.text('a loading'), findsOneWidget);
      expect(find.text('b loading'), findsOneWidget);

      scope.closeAdmission();
      await tester.pumpWidget(_fixture([]));
      await _settleClose(tester, scope.close());
      final lateController = _PageController();
      factory.complete(lateController);
      await tester.pumpAndSettle();
      expect(lateController.initCount, 0);
      expect(lateController.readyCount, 0);
      expect(lateController.disposeCount, 1);
      expect(tester.takeException(), isNull);
      await _settleClose(tester, runtime.close());
    },
  );

  testWidgets('physical close does not wait for non-cooperative init', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(true);
    final gate = Completer<void>();
    final controller = _PageController(init: () => gate.future);
    final diagnostics = <_DiagnosticEvent>[];
    final scope = runtime.root.openChild(
      registrations: [
        _binding(
          () => controller,
          diagnostics: _recordDiagnostics(diagnostics),
        ),
      ],
    );
    addTearDown(visibility.dispose);

    await tester.pumpWidget(_fixture([_page('pending', scope, visibility)]));
    await tester.pumpAndSettle();
    expect(controller.initCount, 1);
    expect(controller.readyCount, 0);

    scope.closeAdmission();
    await tester.pumpAndSettle();
    expect(controller.disposeCount, 0);
    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, scope.close());
    expect(gate.isCompleted, isFalse);
    expect(controller.disposeCount, 1);
    expect(controller.count.disposed, isTrue);

    expect(diagnostics, isEmpty);
    gate.completeError(StateError('synthetic private late failure'));
    await tester.pumpAndSettle();
    expect(diagnostics, [
      (
        category: 'state',
        severity: 'error',
        operation: 'late_controller_initialization_failed',
        scopeId: scope.id,
      ),
    ]);
    expect(controller.lifecycle, VfControllerLifecycle.disposed);
    expect(controller.readyCount, 0);
    expect(controller.disposeCount, 1);
    expect(tester.takeException(), isNull);
    await _settleClose(tester, runtime.close());
  });

  testWidgets('a fresh mount can retry a shared factory failure', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(true);
    final first = Completer<_PageController>();
    final controller = _PageController();
    var acquisitions = 0;
    final scope = runtime.root.openChild(
      registrations: [
        _binding(() {
          acquisitions++;
          return acquisitions == 1 ? first.future : controller;
        }),
      ],
    );
    addTearDown(visibility.dispose);

    await tester.pumpWidget(
      _fixture([_page('a', scope, visibility), _page('b', scope, visibility)]),
    );
    await tester.pumpAndSettle();
    expect(acquisitions, 1);
    first.completeError(StateError('acquisition failed'));
    await tester.pumpAndSettle();
    expect(find.text('a failed'), findsOneWidget);
    expect(find.text('b failed'), findsOneWidget);

    await tester.pumpWidget(_fixture([]));
    await tester.pumpWidget(_fixture([_page('c', scope, visibility)]));
    await tester.pumpAndSettle();
    expect(acquisitions, 2);
    expect(controller.initCount, 1);
    expect(controller.readyCount, 1);
    expect(find.text('c 0'), findsOneWidget);

    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, runtime.close());
  });

  testWidgets('retired pending watch uses an inert frame on further updates', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final generation = runtime.root.openChild();
    final visibility = ValueNotifier(true);
    final gate = Completer<void>();
    final controller = _PageController(init: () => gate.future);
    final scope = generation.openChild(
      registrations: [_binding(() => controller)],
    );
    addTearDown(visibility.dispose);
    var loading = 0;
    var errors = 0;
    var pages = 0;

    Widget frame() => _fixture([
      VfWatch.owned<_PageController>(
        scope: scope,
        controllerKey: _controllerKey,
        visibility: visibility,
        loading: (_) {
          loading++;
          return const Text('pending-page');
        },
        error: (_, _) {
          errors++;
          return const Text('failed-page');
        },
        builder: (_, _) {
          pages++;
          return const Text('ready-page');
        },
      ),
    ]);

    await tester.pumpWidget(frame());
    await tester.pumpAndSettle();
    expect(controller.initCount, 1);
    expect(loading, greaterThan(0));
    expect(find.text('pending-page'), findsOneWidget);
    final admittedLoading = loading;

    generation.closeAdmission();
    // Keep the existing watch attached while its FutureBuilder settles and
    // force a widget update against the same closed owner.
    await tester.pumpWidget(frame());
    await tester.pumpAndSettle();
    expect(loading, admittedLoading);
    expect(errors, 0);
    expect(pages, 0);
    expect(controller.readyCount, 0);
    expect(find.text('pending-page'), findsNothing);
    expect(find.text('failed-page'), findsNothing);

    // A fresh mount under the same retired scope is inert as well.
    await tester.pumpWidget(_fixture([]));
    await tester.pumpWidget(frame());
    await tester.pumpAndSettle();
    expect(loading, admittedLoading);
    expect(errors, 0);
    expect(pages, 0);
    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, runtime.close());
    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('local controller disposal withdraws a pending watch', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(true);
    final gate = Completer<void>();
    final controller = _PageController(init: () => gate.future);
    final scope = runtime.root.openChild(
      registrations: [_binding(() => controller)],
    );
    addTearDown(visibility.dispose);
    var loading = 0;
    var errors = 0;
    var pages = 0;

    Widget frame() => _fixture([
      VfWatch.owned<_PageController>(
        scope: scope,
        controllerKey: _controllerKey,
        visibility: visibility,
        loading: (_) {
          loading++;
          return const Text('pending-local');
        },
        error: (_, _) {
          errors++;
          return const Text('failed-local');
        },
        builder: (_, _) {
          pages++;
          return const Text('ready-local');
        },
      ),
    ]);

    await tester.pumpWidget(frame());
    await tester.pumpAndSettle();
    expect(controller.initCount, 1);
    expect(loading, greaterThan(0));
    final admittedLoading = loading;
    await _settleClose(tester, controller.dispose());
    await tester.pumpWidget(frame());
    await tester.pumpAndSettle();
    expect(scope.isOpen, isTrue);
    expect(loading, admittedLoading);
    expect(errors, 0);
    expect(pages, 0);
    expect(find.text('pending-local'), findsNothing);
    expect(controller.readyCount, 0);

    gate.complete();
    await tester.pumpAndSettle();
    expect(controller.lifecycle, VfControllerLifecycle.disposed);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, runtime.close());
    expect(controller.disposeCount, 1);
  });

  testWidgets('explicit dependency reads stop if one retires the scope', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(true);
    final controller = _PageController();
    final scope = runtime.root.openChild(
      registrations: [_binding(() => controller)],
    );
    final retire = vfComputed(() {
      scope.closeAdmission();
      return 1;
    });
    var retiredReads = 0;
    final afterRetirement = vfComputed(() => ++retiredReads);
    addTearDown(visibility.dispose);
    addTearDown(retire.dispose);
    addTearDown(afterRetirement.dispose);
    var pageBuilds = 0;

    await tester.pumpWidget(
      _fixture([
        VfWatch.owned<_PageController>(
          scope: scope,
          controllerKey: _controllerKey,
          visibility: visibility,
          dependencies: [retire, afterRetirement],
          loading: (_) => const Text('pending-dependencies'),
          error: (_, _) => const Text('failed-dependencies'),
          builder: (_, _) {
            pageBuilds++;
            return const Text('ready-dependencies');
          },
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(scope.isOpen, isFalse);
    expect(retiredReads, 0);
    expect(pageBuilds, 0);
    expect(controller.readyCount, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, runtime.close());
  });

  for (final explicit in [true, false]) {
    for (final closeScope in [true, false]) {
      testWidgets(
        '${explicit ? 'explicit' : 'implicit'} computed stays quiet before '
        'the frame after ${closeScope ? 'scope retirement' : 'local disposal'}',
        (tester) async {
          final runtime = await VfRuntime.start();
          final visibility = ValueNotifier(true);
          final controller = _PageController();
          final scope = runtime.root.openChild(
            registrations: [_binding(() => controller)],
          );
          final parent = 0.obs;
          var computations = 0;
          var unsubscribes = 0;
          final derived = computed(() {
            computations++;
            return parent.value ~/ 2;
          }, options: ComputedOptions(unwatched: () => unsubscribes++));
          addTearDown(visibility.dispose);
          addTearDown(parent.dispose);
          addTearDown(derived.dispose);
          // Prime the computed before either subscription path reads it.
          expect(derived.value, 0);
          var builds = 0;

          await tester.pumpWidget(
            _fixture([
              VfWatch.owned<_PageController>(
                scope: scope,
                controllerKey: _controllerKey,
                visibility: visibility,
                dependencies: explicit ? [derived] : const [],
                loading: (_) => const Text('pending-computed'),
                error: (_, _) => const Text('failed-computed'),
                builder: (_, _) {
                  builds++;
                  return Text(explicit ? 'page' : 'page ${derived.value}');
                },
              ),
            ]),
          );
          await tester.pumpAndSettle();
          expect(controller.readyCount, 1);
          expect(unsubscribes, 0);
          final firstBuilds = builds;

          parent.value = 1;
          await tester.pumpAndSettle();
          expect(builds, firstBuilds);
          parent.value = 2;
          await tester.pumpAndSettle();
          expect(builds, firstBuilds + 1);
          expect(find.text(explicit ? 'page' : 'page 1'), findsOneWidget);
          final beforeRapidWrites = computations;
          parent.value = 3;
          parent.value = 4;
          parent.value = 6;
          expect(computations, beforeRapidWrites);
          await tester.pumpAndSettle();
          expect(computations, beforeRapidWrites + 1);
          expect(builds, firstBuilds + 2);
          expect(find.text(explicit ? 'page' : 'page 3'), findsOneWidget);
          final beforeRetirement = computations;

          if (explicit) {
            // Queue a notification while admitted, then retire before its
            // guarded microtask gets a chance to enter the engine batch.
            parent.value = 8;
            expect(computations, beforeRetirement);
          }
          Future<void>? localDisposal;
          if (closeScope) {
            scope.closeAdmission();
          } else {
            localDisposal = controller.dispose();
          }
          // Mutation in the same synchronous turn, before the cancellation
          // listener or a Flutter frame can retire the subscriptions.
          parent.value = 10;
          expect(computations, beforeRetirement);

          if (localDisposal != null) {
            await _settleClose(tester, localDisposal);
          }
          await tester.pumpAndSettle();
          expect(computations, beforeRetirement);
          expect(unsubscribes, 1);
          expect(find.textContaining('page'), findsNothing);
          expect(builds, firstBuilds + 2);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(_fixture([]));
          await _settleClose(tester, runtime.close());
        },
      );
    }
  }

  testWidgets('unmount detaches the watch from a live computed', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(true);
    final scope = runtime.root.openChild(
      registrations: [_binding(_PageController.new)],
    );
    final parent = 0.obs;
    var computations = 0;
    var unsubscribes = 0;
    final derived = computed(() {
      computations++;
      return parent.value * 2;
    }, options: ComputedOptions(unwatched: () => unsubscribes++));
    addTearDown(visibility.dispose);
    addTearDown(parent.dispose);
    addTearDown(derived.dispose);

    await tester.pumpWidget(
      _fixture([
        VfWatch.owned<_PageController>(
          scope: scope,
          controllerKey: _controllerKey,
          visibility: visibility,
          loading: (_) => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
          builder: (_, _) => Text('unmount ${derived.value}'),
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('unmount 0'), findsOneWidget);
    await tester.pumpWidget(_fixture([]));
    final atUnmount = computations;
    expect(unsubscribes, 1);

    parent.value = 1;
    await tester.pumpAndSettle();
    expect(computations, atUnmount);
    expect(scope.isOpen, isTrue);
    expect(tester.takeException(), isNull);
    await _settleClose(tester, runtime.close());
  });

  testWidgets('failed initialization is shared across rebuild and remount', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final visibility = ValueNotifier(true);
    final gate = Completer<void>();
    final controller = _PageController(init: () => gate.future);
    final updates = <VfControllerMetadata>[];
    final diagnostics = <_DiagnosticEvent>[];
    final shownErrors = <Object>[];
    controller.count;
    var acquisitions = 0;
    final scope = runtime.root.openChild(
      registrations: [
        VfController.registration<_PageController>(
          _controllerKey,
          (_) {
            acquisitions++;
            return controller;
          },
          observe: (_) => updates.add,
          diagnostics: _recordDiagnostics(diagnostics),
        ),
      ],
    );
    addTearDown(visibility.dispose);

    await tester.pumpWidget(
      _fixture([
        _page('a', scope, visibility, onError: shownErrors.add),
        _page('b', scope, visibility, onError: shownErrors.add),
      ]),
    );
    await tester.pumpAndSettle();
    final initError = StateError('synthetic private startup failure');
    gate.completeError(initError);
    await tester.pumpAndSettle();
    expect(find.text('a failed'), findsOneWidget);
    expect(find.text('b failed'), findsOneWidget);
    expect(shownErrors, [same(initError), same(initError)]);
    expect(controller.isInitialized, isFalse);
    expect(controller.isActive, isFalse);
    expect(controller.lifecycle, VfControllerLifecycle.created);
    expect(updates.first.signalCount, 1);
    expect(updates.last.lifecycle, 'created');
    expect(diagnostics, [
      (
        category: 'state',
        severity: 'error',
        operation: 'controller_initialization_failed',
        scopeId: scope.id,
      ),
    ]);
    expect(controller.disposeCount, 0);
    expect(controller.readyCount, 0);

    await tester.pumpWidget(_fixture([]));
    await tester.pumpWidget(_fixture([_page('c', scope, visibility)]));
    await tester.pumpAndSettle();
    expect(find.text('c failed'), findsOneWidget);
    expect(acquisitions, 1);
    expect(controller.initCount, 1);
    expect(diagnostics, hasLength(1));
    expect(controller.readyCount, 0);
    await tester.pumpWidget(_fixture([]));
    await _settleClose(tester, scope.close());
    expect(controller.disposeCount, 1);
    await _settleClose(tester, runtime.close());
  });
}

Future<void> _settleClose(WidgetTester tester, Future<void> closing) async {
  var closed = false;
  Object? failure;
  unawaited(
    closing.then<void>(
      (_) {
        closed = true;
      },
      onError: (Object error, StackTrace _) {
        failure = error;
      },
    ),
  );
  await tester.pump();
  expect(failure, isNull);
  expect(closed, isTrue);
}

typedef _DiagnosticEvent = ({
  String category,
  String severity,
  String operation,
  String? scopeId,
});

VfControllerDiagnosticSink _recordDiagnostics(List<_DiagnosticEvent> records) =>
    ({
      required category,
      required severity,
      required operation,
      required scopeId,
    }) {
      records.add((
        category: category,
        severity: severity,
        operation: operation,
        scopeId: scopeId,
      ));
    };

VfRegistration<_PageController> _binding(
  FutureOr<_PageController> Function() factory, {
  VfControllerDiagnosticSink? diagnostics,
}) => VfController.registration(
  _controllerKey,
  (_) => factory(),
  diagnostics: diagnostics,
);

Widget _legacyPage(BuildContext context) => const Text('legacy-watch');

Widget _fixture(List<Widget> pages) => Directionality(
  textDirection: TextDirection.ltr,
  child: Column(children: pages),
);

Widget _page(
  String label,
  VfScope scope,
  ValueNotifier<bool> visibility, {
  void Function(Object)? onError,
}) => VfWatch.owned(
  key: ValueKey(label),
  scope: scope,
  controllerKey: _controllerKey,
  visibility: visibility,
  loading: (_) => Text('$label loading'),
  error: (_, error) {
    onError?.call(error);
    return Text('$label failed');
  },
  builder: (_, controller) => GestureDetector(
    onTap: () => controller.updateIfActive(controller.count, (n) => n + 1),
    child: Text('$label ${controller.count.value}'),
  ),
);

final class _PageController extends VfController {
  _PageController({super.scope, this.init, this.ready});

  final FutureOr<void> Function()? init;
  final void Function()? ready;
  late final count = ownSignal(0.obs);
  var initCount = 0;
  var readyCount = 0;
  var disposeCount = 0;

  @override
  FutureOr<void> onInit() {
    initCount++;
    count.value = 0;
    return init?.call();
  }

  @override
  void onReady() {
    readyCount++;
    ready?.call();
  }

  @override
  void onDispose() => disposeCount++;
}
