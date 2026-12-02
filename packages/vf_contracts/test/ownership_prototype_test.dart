import 'dart:async';

import 'package:test/test.dart';

import 'support/controlled_acquisition.dart';
import 'support/ownership_model.dart';

Matcher stateError(String message) =>
    isA<StateError>().having((error) => error.message, 'message', message);

Future<void> cancelled(Waiter waiter) =>
    expectLater(waiter.result, throwsA(stateError('waiter cancelled')));

void main() {
  test(
    'child cleanup is independent of its sibling and borrowed root work',
    () async {
      final root = OwnershipModel('root');
      final checkout = root.child('checkout');
      final profile = root.child('profile');
      final borrowed = ControlledAcquisition('borrowed');
      root.defineShared(
        'api',
        (_) => borrowed.start(),
        dispose: borrowed.dispose,
      );
      final checkoutApi = checkout.shared('api');
      borrowed.succeed();
      expect(await checkoutApi.result, 'borrowed');

      final cleanup = <String>[];
      await checkout
          .acquire(() async => 'route', dispose: (_) => cleanup.add('checkout'))
          .result;
      await profile
          .acquire(() async => 'route', dispose: (_) => cleanup.add('profile'))
          .result;

      expect(await checkout.close(), isEmpty);
      expect(cleanup, ['checkout']);
      expect(borrowed.disposed, isEmpty);
      expect(await profile.shared('api').result, 'borrowed');
      expect(await root.shared('api').result, 'borrowed');
      expect(borrowed.starts, 1);

      expect(await root.close(), isEmpty);
      expect(cleanup, ['checkout', 'profile']);
      expect(borrowed.disposed, ['borrowed']);
    },
  );

  test(
    'closing or cancelling waiters leaves their shared owner work live',
    () async {
      final root = OwnershipModel('root');
      final checkout = root.child('checkout');
      final profile = root.child('profile');
      final source = ControlledAcquisition('client');
      root.defineShared('api', (_) => source.start(), dispose: source.dispose);

      final closingWaiter = checkout.shared('api');
      final cancelledWaiter = profile.shared('api');
      final closingResult = cancelled(closingWaiter);
      final cancelledResult = cancelled(cancelledWaiter);
      cancelledWaiter.cancel();
      expect(await checkout.close(), isEmpty);
      await Future.wait([closingResult, cancelledResult]);
      expect(source.starts, 1);

      final surviving = profile.shared('api');
      final another = profile.shared('api');
      source.succeed();
      expect(await surviving.result, 'client');
      expect(await another.result, 'client');
      expect(source.starts, 1);
      expect(await profile.close(), isEmpty);
      expect(source.disposed, isEmpty);
      expect(await root.close(), isEmpty);
      expect(source.disposed, ['client']);
    },
  );

  test(
    'root close fences the full subtree before any disposal callback',
    () async {
      final late = Completer<LateOutcome>();
      final root = OwnershipModel(
        'root',
        observeLate: (event, _) => late.complete(event),
      );
      final sibling = root.child('sibling');
      final branch = root.child('branch');
      final leaf = branch.child('leaf');
      final pending = ControlledAcquisition('pending');
      final checkCancellation = cancelled(
        sibling.acquire(pending.start, dispose: pending.dispose),
      );
      final disposerEntered = Completer<void>();
      final releaseDisposer = Completer<void>();
      final cleanup = <String>[];

      await root.acquire(() async => 'root', dispose: cleanup.add).result;
      await branch.acquire(() async => 'branch', dispose: cleanup.add).result;
      await leaf
          .acquire(
            () async => 'leaf',
            dispose: (value) {
              disposerEntered.complete();
              for (final scope in [root, sibling, branch, leaf]) {
                expect(
                  () => scope.child('too late'),
                  throwsA(stateError('scope closed')),
                );
              }
              return releaseDisposer.future.then((_) => cleanup.add(value));
            },
          )
          .result;

      final close = root.close();
      var closed = false;
      unawaited(close.then((_) => closed = true));
      expect(root.close(), same(close));
      final leafClose = leaf.close();
      expect(leaf.close(), same(leafClose));
      for (final scope in [root, sibling, branch, leaf]) {
        expect(
          () => scope.acquire(() async => 'too late', dispose: (_) {}),
          throwsA(stateError('scope closed')),
        );
      }
      await disposerEntered.future;
      await checkCancellation;
      expect(closed, isFalse);
      expect(cleanup, isEmpty);

      releaseDisposer.complete();
      expect(await close, isEmpty);
      expect(await leafClose, isEmpty);
      expect(cleanup, ['leaf', 'branch', 'root']);
      expect(pending.disposed, isEmpty);
      pending.succeed();
      expect(await late.future, LateOutcome.disposed);
      expect(pending.disposed, ['pending']);
    },
  );

  test(
    'closure after physical success but before delivery wins handoff',
    () async {
      final observed = Completer<LateOutcome>();
      final root = OwnershipModel(
        'root',
        observeLate: (event, _) => observed.complete(event),
      );
      final source = ControlledAcquisition('caller-owned');
      final waiter = root.acquire(
        source.start,
        dispose: source.dispose,
        ownership: Ownership.caller,
      );
      final checkCancellation = cancelled(waiter);

      source.succeed();
      final close = root.close();
      await checkCancellation;
      expect(await observed.future, LateOutcome.disposed);
      expect(await close, isEmpty);
      expect(source.disposed, ['caller-owned']);
    },
  );

  test('successful handoff leaves cleanup with the caller', () async {
    final root = OwnershipModel('root');
    final source = ControlledAcquisition('caller-owned');
    final waiter = root.acquire(
      source.start,
      dispose: source.dispose,
      ownership: Ownership.caller,
    );
    source.succeed();
    final delivered = await waiter.result;

    waiter.cancel();
    expect(await root.close(), isEmpty);
    expect(source.disposed, isEmpty);
    source.dispose(delivered);
    expect(source.disposed, ['caller-owned']);
  });

  test(
    'late managed factory and shared results are disposed after root close',
    () async {
      final outcomes = <LateOutcome>[];
      final bothObserved = Completer<void>();
      final root = OwnershipModel(
        'root',
        observeLate: (event, _) {
          outcomes.add(event);
          if (outcomes.length == 2) bothObserved.complete();
        },
      );
      final child = root.child('route');
      final factory = ControlledAcquisition('factory');
      final singleton = ControlledAcquisition('singleton');
      root.defineShared(
        'shared',
        (_) => singleton.start(),
        dispose: singleton.dispose,
      );
      final factoryCancelled = cancelled(
        child.acquire(factory.start, dispose: factory.dispose),
      );
      final sharedCancelled = cancelled(child.shared('shared'));

      expect(await root.close(), isEmpty);
      await Future.wait([factoryCancelled, sharedCancelled]);
      expect(outcomes, isEmpty);
      factory.succeed();
      singleton.succeed();
      await bothObserved.future;
      expect(outcomes, [LateOutcome.disposed, LateOutcome.disposed]);
      expect(factory.disposed, ['factory']);
      expect(singleton.disposed, ['singleton']);
      expect(await root.close(), isEmpty);
    },
  );

  test(
    'borrowed late success and both kinds of late errors reach the observer',
    () async {
      final outcomes = <(LateOutcome, Object?)>[];
      final observed = List.generate(4, (_) => Completer<void>());
      final root = OwnershipModel(
        'root',
        observeLate: (event, error) {
          outcomes.add((event, error));
          observed[outcomes.length - 1].complete();
        },
      );
      final external = ControlledAcquisition('external');
      final externalFailure = ControlledAcquisition('external error');
      final managedFailure = ControlledAcquisition('managed error');
      final cleanupFailure = ControlledAcquisition('cleanup error');
      final checks = [
        for (final source in [external, externalFailure])
          cancelled(
            root.acquire(
              source.start,
              dispose: source.dispose,
              ownership: Ownership.external,
            ),
          ),
        cancelled(
          root.acquire(managedFailure.start, dispose: managedFailure.dispose),
        ),
      ];
      final cleanupStarted = Completer<void>();
      final cleanupResult = Completer<void>();
      checks.add(
        cancelled(
          root.acquire(
            cleanupFailure.start,
            dispose: (value) {
              cleanupFailure.dispose(value);
              cleanupStarted.complete();
              return cleanupResult.future;
            },
          ),
        ),
      );

      final close = root.close();
      expect(await close, isEmpty);
      await Future.wait(checks);
      final externalError = StateError('external initialization failed');
      final managedError = StateError('managed initialization failed');
      final cleanupError = StateError('managed cleanup failed');
      external.succeed();
      await observed[0].future;
      externalFailure.fail(externalError);
      await observed[1].future;
      managedFailure.fail(managedError);
      await observed[2].future;
      cleanupFailure.succeed();
      await cleanupStarted.future;
      cleanupResult.completeError(cleanupError);
      await observed[3].future;

      expect(outcomes, [
        (LateOutcome.externalResult, null),
        (LateOutcome.initializationFailed, externalError),
        (LateOutcome.initializationFailed, managedError),
        (LateOutcome.cleanupFailed, cleanupError),
      ]);
      expect(external.disposed, isEmpty);
      expect(externalFailure.disposed, isEmpty);
      expect(managedFailure.disposed, isEmpty);
      expect(cleanupFailure.disposed, ['cleanup error']);
      expect(root.close(), same(close));
      expect(await close, isEmpty);
    },
  );

  test(
    'detects a cycle between independently started async owner acquisitions',
    () async {
      final root = OwnershipModel('root');
      final firstReady = Completer<void>();
      final secondReady = Completer<void>();
      final firstLookup = Completer<void>();
      final secondLookup = Completer<void>();
      final firstWaiting = Completer<void>();
      root.defineShared('first', (resolve) async {
        firstReady.complete();
        await firstLookup.future;
        final dependency = resolve('second');
        firstWaiting.complete();
        return dependency;
      }, dispose: (_) {});
      root.defineShared('second', (resolve) async {
        secondReady.complete();
        await secondLookup.future;
        return resolve('first');
      }, dispose: (_) {});

      final first = root.shared('first');
      final second = root.shared('second');
      final cycle = throwsA(
        stateError('dependency cycle in root: second -> first -> second'),
      );
      final firstResult = expectLater(first.result, cycle);
      final secondResult = expectLater(second.result, cycle);
      await Future.wait([firstReady.future, secondReady.future]);
      firstLookup.complete();
      await firstWaiting.future;
      secondLookup.complete();

      await Future.wait([firstResult, secondResult]);
      expect(await root.close(), isEmpty);
    },
  );

  test('rejects a disposer awaiting its own or its ancestor close', () async {
    final root = OwnershipModel('root');
    final child = root.child('child');
    final entered = Completer<void>();
    final resume = Completer<void>();
    final reentrant = throwsA(stateError('close would await its own disposer'));
    await child
        .acquire(
          () async => 'owned',
          dispose: (_) async {
            entered.complete();
            await resume.future;
            await expectLater(child.close(), reentrant);
            await expectLater(root.close(), reentrant);
          },
        )
        .result;

    final close = root.close();
    await entered.future;
    expect(root.close(), same(close));
    resume.complete();
    expect(await close, isEmpty);
    expect(await child.close(), isEmpty);
  });

  test('shared close awaits acquired cleanup and preserves dependency order after errors', () async {
    final root = OwnershipModel('root');
    final cleanup = <String>[];
    final blocked = Completer<void>();
    final release = Completer<void>();
    final failure = StateError('first cleanup failed');
    final dependencyFailure = StateError('dependency cleanup failed');

    await root
        .acquire(
          () async => 'dependent',
          dispose: cleanup.add,
          dependencies: {'dependency'},
        )
        .result;
    await root
        .acquire(
          () async => 'dependency',
          dispose: (value) {
            cleanup.add(value);
            throw dependencyFailure;
          },
        )
        .result;
    await root.acquire(() async => 'independent', dispose: cleanup.add).result;
    await root
        .acquire(
          () async => 'last independent',
          dispose: (value) async {
            cleanup.add(value);
            blocked.complete();
            await release.future;
            throw failure;
          },
        )
        .result;

    final first = root.close();
    final second = root.close();
    expect(second, same(first));
    await blocked.future;
    expect(cleanup, ['last independent']);
    release.complete();
    expect(await first, [failure, dependencyFailure]);
    expect(await second, [failure, dependencyFailure]);
    expect(cleanup, [
      'last independent',
      'independent',
      'dependent',
      'dependency',
    ]);
  });
}
