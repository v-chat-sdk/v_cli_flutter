import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_testing/vf_testing.dart';

void main() {
  test(
    'concurrent isolated runtimes keep independent overrides and ownership',
    () async {
      const serviceKey = VfKey<String>(qualifier: 'service');
      const resourceKey = VfKey<Object>(qualifier: 'resource');
      final baseRegistrations = [
        VfRegistration<String>.value(serviceKey, 'real-service'),
        VfRegistration<Object>.singleton(resourceKey, (_) => Object()),
      ];
      final disposedA = <Object>[];
      final disposedB = <Object>[];
      final resourceA = Object();
      final resourceB = Object();
      final bothResolved = ControlledCompletion<void>();
      var resolvedCount = 0;

      Future<void> markResolved() async {
        resolvedCount++;
        if (resolvedCount == 2) {
          bothResolved.complete();
        }
        await bothResolved.future;
      }

      final runtimeA = await VfTestRuntime.start(
        registrations: baseRegistrations,
        overrides: [
          vfOverrideValue<String>(serviceKey, 'fake-a'),
          vfOverrideSingleton<Object>(
            resourceKey,
            (_) => resourceA,
            dispose: disposedA.add,
          ),
        ],
      );
      final runtimeB = await VfTestRuntime.start(
        registrations: baseRegistrations,
        overrides: [
          vfOverrideValue<String>(serviceKey, 'fake-b'),
          vfOverrideSingleton<Object>(
            resourceKey,
            (_) => resourceB,
            dispose: disposedB.add,
          ),
        ],
      );

      final results = await Future.wait([
        () async {
          final service = await runtimeA.resolve(serviceKey);
          final resource = await runtimeA.resolve(resourceKey);
          await markResolved();
          return (service, resource);
        }(),
        () async {
          final service = await runtimeB.resolve(serviceKey);
          final resource = await runtimeB.resolve(resourceKey);
          await markResolved();
          return (service, resource);
        }(),
      ]);

      expect(results[0].$1, 'fake-a');
      expect(results[0].$2, same(resourceA));
      expect(results[1].$1, 'fake-b');
      expect(results[1].$2, same(resourceB));
      assertScopeActiveResources(runtimeA.scope, expected: 1);
      assertScopeActiveResources(runtimeB.scope, expected: 1);

      await runtimeA.close();
      assertScopeClean(runtimeA.scope);
      assertScopeDisposals(runtimeA.scope, expected: 1);
      expect(disposedA, [same(resourceA)]);
      expect(disposedB, isEmpty);
      assertScopeOpen(runtimeB.scope);
      expect(await runtimeB.resolve(serviceKey), 'fake-b');
      await assertScopeRejectsAfterClose(runtimeA.scope, serviceKey);

      await runtimeB.close();
      assertScopeClean(runtimeB.scope);
      assertScopeDisposals(runtimeB.scope, expected: 1);
      expect(disposedB, [same(resourceB)]);
    },
  );

  test('start rejects invalid overrides and cleans up root runtime', () async {
    const key = VfKey<String>(qualifier: 'missing');
    await expectVfFailure(
      () => VfTestRuntime.start(
        overrides: [vfOverrideValue<String>(key, 'orphan')],
      ),
      code: 'override_missing',
      operation: 'register',
    );
  });

  test(
    'controlled completions deterministically drive factory and close races',
    () async {
      const factoryKey = VfKey<Object>(qualifier: 'pending-factory');
      final acquisitionGate = ControlledCompletion<Object>();
      final disposerGate = ControlledCompletion<void>();
      final disposed = <String>[];
      final lateValue = Object();

      await VfTestRuntime.run(
        registrations: [
          VfRegistration<Object>.factory(
            factoryKey,
            (_) => acquisitionGate.start(),
            dispose: (value) {
              expect(value, same(lateValue));
              disposed.add('late-factory');
            },
          ),
        ],
        (testRuntime) async {
          final child = testRuntime.openChild();
          child.own(
            Object(),
            dispose: (_) {
              disposed.add('acquired-start');
              return disposerGate.start().then((_) {
                disposed.add('acquired-end');
              });
            },
          );

          final pendingRequest = child.resolve(factoryKey);
          unawaited(pendingRequest.then<void>((_) {}, onError: (_, _) {}));
          await acquisitionGate.started;
          expect(acquisitionGate.startCount, 1);

          final closing = child.close();
          await disposerGate.started;
          expect(disposed, ['acquired-start']);
          disposerGate.complete();
          await closing;

          expect(disposed, ['acquired-start', 'acquired-end']);
          await expectVfFailure(
            () => pendingRequest,
            code: 'cancelled',
            operation: 'resolve',
          );
          assertScopeClosed(child);
          assertScopeActiveResources(child, expected: 0);
          expect(child.snapshot().pendingCreations, 1);

          acquisitionGate.complete(lateValue);
          await Future<void>.delayed(Duration.zero);
          expect(disposed, ['acquired-start', 'acquired-end', 'late-factory']);
          assertScopeClean(child);
        },
      );
    },
  );

  test(
    'ControlledCompletion reports errors and rejects duplicate completion',
    () async {
      final gate = ControlledCompletion<int>();
      final future = gate.start();
      gate.completeError(StateError('boom'));
      await expectLater(future, throwsStateError);
      expect(() => gate.complete(1), throwsStateError);
    },
  );

  test(
    'TestClock advances deterministically and orders scheduled work',
    () async {
      final initial = DateTime.utc(2026, 5, 1, 12);
      final clock = TestClock(initial);
      final log = <String>[];

      expect(clock(), initial);
      final lateFuture = clock.schedule(const Duration(seconds: 10), () {
        log.add('10s@${clock.now.second}');
        return 'ten';
      });
      final tieFirst = clock.schedule(const Duration(seconds: 5), () {
        log.add('5s-a@${clock.now.second}');
        return 'five-a';
      });
      final tieSecond = clock.schedule(const Duration(seconds: 5), () {
        log.add('5s-b@${clock.now.second}');
        return 'five-b';
      });
      final delayFuture = clock.delay(const Duration(seconds: 15));
      expect(clock.pendingCount, 4);

      clock.advance(const Duration(seconds: 4));
      expect(log, isEmpty);
      expect(clock.now, DateTime.utc(2026, 5, 1, 12, 0, 4));

      clock.advance(const Duration(seconds: 6));
      expect(await tieFirst, 'five-a');
      expect(await tieSecond, 'five-b');
      expect(await lateFuture, 'ten');
      expect(log, ['5s-a@5', '5s-b@5', '10s@10']);
      expect(clock.now, DateTime.utc(2026, 5, 1, 12, 0, 10));
      expect(clock.pendingCount, 1);

      clock.set(DateTime.utc(2026, 5, 1, 12, 0, 15));
      await delayFuture;
      expect(clock.pendingCount, 0);

      expect(
        () => clock.advance(const Duration(seconds: -1)),
        throwsArgumentError,
      );
      expect(
        () => clock.set(DateTime.utc(2026, 5, 1, 12, 0, 14)),
        throwsArgumentError,
      );
      expect(
        () => clock.delay(const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    },
  );

  test(
    'scope assertion helpers detect open, closed, and failure mismatches',
    () async {
      await VfTestRuntime.run((testRuntime) async {
        final child = testRuntime.openChild();
        child.own(Object(), dispose: (_) {});
        assertScopeOpen(child);
        expect(() => assertScopeClosed(child), throwsA(isA<AssertionError>()));
        expect(() => assertScopeClean(child), throwsA(isA<AssertionError>()));
        expect(
          () => assertScopeActiveResources(child, expected: 0),
          throwsA(isA<AssertionError>()),
        );
        await expectLater(
          expectVfFailure(() async => 'ok'),
          throwsA(isA<AssertionError>()),
        );
        await child.close();
        assertScopeClean(child);
        assertScopeDisposals(child, expected: 1);
        expect(() => assertScopeOpen(child), throwsA(isA<AssertionError>()));
      });
    },
  );
}
