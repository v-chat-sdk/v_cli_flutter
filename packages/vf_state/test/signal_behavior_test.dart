import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

final class _User {
  const _User(this.id, this.name);

  final int id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is _User && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

final class _LifecycleController extends VfController {
  _LifecycleController({super.scope, this.initHook, this.disposeHook});

  final FutureOr<void> Function(_LifecycleController controller)? initHook;
  final FutureOr<void> Function()? disposeHook;

  late final FlutterSignal<int> count = ownSignal(0.obs);
  late final FlutterComputed<int> doubled = ownComputed(
    vfComputed(() => count.value * 2),
  );

  @override
  FutureOr<void> onInit() => initHook?.call(this);

  @override
  FutureOr<void> onDispose() => disposeHook?.call();
}

void main() {
  group('signals .obs, equality modes, and collection updates', () {
    test('.obs creates native FlutterSignal with standard equality', () {
      final count = 0.obs;
      final label = 'initial'.obs;
      final flag = false.obs;
      final notifications = <int>[];
      final dispose = effect(() => notifications.add(count.value));
      count.value = 0;
      count.value = 1;
      count.value = 1;
      count.value = 2;
      label.value = 'updated';
      flag.value = true;
      dispose();
      expect(count, isA<FlutterSignal<int>>());
      expect(notifications, [0, 1, 2]);
      expect(label.value, 'updated');
      expect(flag.value, isTrue);
    });

    test('equality modes: standard, identity, deep collection, and custom', () {
      final standardSignal = vfSignal(const _User(1, 'Ada'));
      final identitySignal = vfSignal(const _User(1, 'Ada'), equals: identical);
      final deepSignal = listSignal<int>([1, 2]);
      final customSignal = vfSignal(
        const _User(1, 'Ada'),
        equals: (a, b) => a.id == b.id,
      );
      var standardRuns = 0;
      var identityRuns = 0;
      var deepRuns = 0;
      var customRuns = 0;
      final d1 = effect(() {
        standardSignal.value;
        standardRuns++;
      });
      final d2 = effect(() {
        identitySignal.value;
        identityRuns++;
      });
      final d3 = effect(() {
        deepSignal.value;
        deepRuns++;
      });
      final d4 = effect(() {
        customSignal.value;
        customRuns++;
      });
      standardSignal.value = _User(1, 'Ada');
      standardSignal.value = _User(1, 'Grace');
      identitySignal.value = _User(1, 'Ada');
      final sameRef = identitySignal.peek();
      identitySignal.value = sameRef;
      deepSignal.value = [1, 2];
      deepSignal.value = [1, 2, 3];
      customSignal.value = const _User(1, 'Renamed Same Id');
      customSignal.value = const _User(2, 'Different Id');
      d1();
      d2();
      d3();
      d4();
      expect(standardRuns, 2);
      expect(identityRuns, 2);
      expect(deepRuns, 2);
      expect(customRuns, 2);
    });

    test(
      'explicit collection updates notify while raw in-place mutation does not',
      () {
        final items = <String>['a'].obs;
        final snapshots = <List<String>>[];
        final dispose = effect(
          () => snapshots.add(List<String>.of(items.value)),
        );
        items.value.add('silent');
        expect(snapshots, [
          ['a'],
        ]);
        items.mutate((list) => list.add('explicit'));
        expect(snapshots, [
          ['a'],
          ['a', 'silent', 'explicit'],
        ]);
        items.update((list) => [...list, 'replaced']);
        expect(snapshots.last, ['a', 'silent', 'explicit', 'replaced']);
        dispose();
        items.dispose();
        var mutatorCalled = false;
        expect(
          () => items.mutate((list) {
            mutatorCalled = true;
            list.add('after-dispose');
          }),
          throwsA(isA<SignalsWriteAfterDisposeError>()),
        );
        expect(mutatorCalled, isFalse);
        expect(
          () => items.update((list) => [...list, 'after-dispose']),
          throwsA(isA<SignalsWriteAfterDisposeError>()),
        );
      },
    );
  });

  group('computed, batch, untracked, and effect order', () {
    test(
      'diamond computed graph is glitch-free and batch coalesces effects',
      () {
        final base = 1.obs;
        final doubled = vfComputed(() => base.value * 2);
        final tripled = vfComputed(() => base.value * 3);
        final sum = vfComputed(() => doubled.value + tripled.value);
        final extra = 10.obs;
        final trace = <String>[];
        final dispose = effect(() {
          final untrackRead = untracked(() => extra.value);
          trace.add('sum=${sum.value},extra=$untrackRead');
        });
        expect(trace, ['sum=5,extra=10']);
        extra.value = 20;
        expect(trace, ['sum=5,extra=10']);
        base.value = 2;
        expect(trace, ['sum=5,extra=10', 'sum=10,extra=20']);
        batch(() {
          base.value = 3;
          base.value = 4;
        });
        expect(trace, ['sum=5,extra=10', 'sum=10,extra=20', 'sum=20,extra=20']);
        dispose();
      },
    );
  });

  group('VfController lifecycle, ownership, and errors', () {
    test(
      'initializes once, owns watchers/subscriptions, and disposes LIFO',
      () async {
        final events = <String>[];
        final streamController = StreamController<int>.broadcast();
        final controller = _LifecycleController(
          initHook: (self) {
            events.add('onInit');
            self.ownDisposer(() => events.add('disposer-1'));
            self.ownDisposer(() => events.add('disposer-2'));
            self.ownSubscription(
              streamController.stream.listen((v) => events.add('stream:$v')),
            );
            self.watchValue(self.doubled, (v) => events.add('doubled:$v'));
          },
          disposeHook: () => events.add('onDispose'),
        );
        expect(controller.lifecycle, VfControllerLifecycle.created);
        await controller.initialize();
        expect(controller.lifecycle, VfControllerLifecycle.ready);
        expect(controller.isInitialized, isTrue);
        controller.count.value = 3;
        streamController.add(7);
        await Future<void>.delayed(Duration.zero);
        expect(events, ['onInit', 'doubled:6', 'stream:7']);
        await controller.dispose();
        await controller.dispose();
        expect(controller.lifecycle, VfControllerLifecycle.disposed);
        expect(controller.isDisposed, isTrue);
        expect(controller.cancellation.isCancelled, isTrue);
        expect(controller.count.disposed, isTrue);
        expect(controller.doubled.disposed, isTrue);
        expect(events.sublist(3), ['onDispose', 'disposer-2', 'disposer-1']);
        streamController.add(99);
        await Future<void>.delayed(Duration.zero);
        expect(events.where((e) => e == 'stream:99'), isEmpty);
        await streamController.close();
      },
    );

    test(
      'watcher respects external VfCancellationSignal and pre-cancelled tokens',
      () async {
        final controller = _LifecycleController();
        await controller.initialize();
        final token = VfCancellationSignal();
        final observed = <int>[];
        controller.watch(
          () => observed.add(controller.count.value),
          cancellation: token,
        );
        final alreadyCancelled = VfCancellationSignal()..cancel();
        var preCancelledRan = false;
        controller.watch(() {
          preCancelledRan = true;
        }, cancellation: alreadyCancelled);
        controller.count.value = 1;
        token.cancel();
        await Future<void>.delayed(Duration.zero);
        controller.count.value = 2;
        expect(preCancelledRan, isFalse);
        expect(observed, [0, 1]);
        await controller.dispose();
      },
    );

    test('lifecycle errors: double init, init after dispose, init failure rollback, and post-dispose ownership', () async {
      final readyController = _LifecycleController();
      await readyController.initialize();
      await expectLater(
        readyController.initialize(),
        throwsA(
          isA<VfFailure>().having(
            (f) => f.code,
            'code',
            'controller_already_initialized',
          ),
        ),
      );
      await readyController.dispose();
      await expectLater(
        readyController.initialize(),
        throwsA(
          isA<VfFailure>().having((f) => f.code, 'code', 'controller_disposed'),
        ),
      );
      expect(
        () => readyController.ownSignal(1.obs),
        throwsA(
          isA<VfFailure>().having((f) => f.code, 'code', 'controller_disposed'),
        ),
      );
      expect(
        () => readyController.watch(() {}),
        throwsA(
          isA<VfFailure>().having((f) => f.code, 'code', 'controller_disposed'),
        ),
      );
      var cleanedAfterInitFailure = false;
      final failingController = _LifecycleController(
        initHook: (self) {
          self.ownDisposer(() => cleanedAfterInitFailure = true);
          throw StateError('boom');
        },
      );
      await expectLater(
        failingController.initialize(),
        throwsA(isA<StateError>()),
      );
      expect(cleanedAfterInitFailure, isTrue);
      expect(failingController.isDisposed, isTrue);
    });

    test(
      'dispose during async onInit fences and prevents ready transition',
      () async {
        final gate = Completer<void>();
        final controller = _LifecycleController(initHook: (_) => gate.future);
        final initFuture = controller.initialize();
        expect(controller.lifecycle, VfControllerLifecycle.initializing);
        final disposeFuture = controller.dispose();
        expect(controller.isDisposed, isTrue);
        expect(controller.cancellation.isCancelled, isTrue);
        gate.complete();
        await disposeFuture;
        await expectLater(
          initFuture,
          throwsA(
            isA<VfFailure>().having(
              (f) => f.code,
              'code',
              'controller_disposed',
            ),
          ),
        );
        expect(controller.isInitialized, isFalse);
      },
    );

    test(
      'dispose aggregates disposer errors without skipping remaining cleanups',
      () async {
        var secondCleanupRan = false;
        final controller = _LifecycleController(
          initHook: (self) {
            self.ownDisposer(() => secondCleanupRan = true);
            self.ownDisposer(() => throw StateError('cleanup-boom'));
          },
        );
        await controller.initialize();
        await expectLater(
          controller.dispose(),
          throwsA(
            isA<VfFailure>()
                .having((f) => f.code, 'code', 'controller_dispose_failed')
                .having((f) => f.context['errorCount'], 'errorCount', 1),
          ),
        );
        expect(secondCleanupRan, isTrue);
        expect(controller.lifecycle, VfControllerLifecycle.disposed);
      },
    );

    test(
      'scope ownership disposes bound controller and rejects closed scope',
      () async {
        final runtime = await VfRuntime.start();
        final scopeA = runtime.root.openChild();
        final scopeB = runtime.root.openChild();
        final controllerA = _LifecycleController(scope: scopeA);
        final controllerB = _LifecycleController(scope: scopeB);
        await controllerA.initialize();
        await controllerB.initialize();
        await scopeA.close();
        expect(controllerA.isDisposed, isTrue);
        expect(controllerB.isActive, isTrue);
        expect(
          () => _LifecycleController(scope: scopeA),
          throwsA(
            isA<VfFailure>().having((f) => f.code, 'code', 'scope_closed'),
          ),
        );
        await runtime.close();
        expect(controllerB.isDisposed, isTrue);
      },
    );
  });

  group('deterministic stale async write suppression', () {
    test('writeIfActive, updateIfActive, mutateIfActive, and runGuarded suppress late writes', () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final controller = _LifecycleController(scope: scope);
      final externalSignal = <String>['init'].obs;
      await controller.initialize();
      final completer = Completer<int>();
      var onValueCalled = false;
      final guardedFuture = controller.runGuarded<int>(
        task: (_) => completer.future,
        onValue: (value) {
          onValueCalled = true;
          controller.writeIfActive(controller.count, value);
        },
      );
      expect(controller.writeIfActive(controller.count, 5), isTrue);
      expect(controller.updateIfActive(controller.count, (v) => v + 1), isTrue);
      expect(
        controller.mutateIfActive(externalSignal, (list) => list.add('ok')),
        isTrue,
      );
      expect(controller.count.value, 6);
      expect(externalSignal.value, ['init', 'ok']);
      await scope.close();
      completer.complete(99);
      expect(await guardedFuture, isFalse);
      expect(onValueCalled, isFalse);
      expect(controller.writeIfActive(controller.count, 100), isFalse);
      expect(
        controller.updateIfActive(controller.count, (v) => v + 1),
        isFalse,
      );
      expect(
        controller.mutateIfActive(externalSignal, (list) => list.add('stale')),
        isFalse,
      );
      expect(externalSignal.value, ['init', 'ok']);
      externalSignal.dispose();
      await runtime.close();
    });

    test('VfAsyncWriteGuard cancels superseded requests and suppresses out-of-order late writes', () async {
      final controller = _LifecycleController();
      await controller.initialize();
      final guard = VfAsyncWriteGuard(controller: controller);
      final first = Completer<int>();
      final second = Completer<int>();
      late VfCancellationSignal firstToken;
      late VfCancellationSignal secondToken;
      final writes = <int>[];
      final run1 = guard.runLatest<int>(
        task: (token) {
          firstToken = token;
          return first.future;
        },
        onValue: (value) {
          writes.add(value);
          controller.writeIfActive(controller.count, value);
        },
      );
      final run2 = guard.runLatest<int>(
        task: (token) {
          secondToken = token;
          return second.future;
        },
        onValue: (value) {
          writes.add(value);
          controller.writeIfActive(controller.count, value);
        },
      );
      expect(firstToken.isCancelled, isTrue);
      expect(secondToken.isCancelled, isFalse);
      second.complete(20);
      expect(await run2, isTrue);
      expect(controller.count.value, 20);
      first.complete(10);
      expect(await run1, isFalse);
      expect(controller.count.value, 20);
      expect(writes, [20]);
      final third = Completer<int>();
      final run3 = guard.runLatest<int>(
        task: (_) => third.future,
        onValue: (value) => writes.add(value),
      );
      guard.invalidate();
      third.complete(30);
      expect(await run3, isFalse);
      expect(writes, [20]);
      await controller.dispose();
    });
  });
}
