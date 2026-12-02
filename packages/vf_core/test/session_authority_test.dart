import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

Matcher failure(String code) =>
    isA<VfFailure>().having((error) => error.code, 'code', code);

void main() {
  test('close settlement waits for cleanup and final bookkeeping', () async {
    final runtime = await VfRuntime.start(snapshotLimit: 8);
    final scope = runtime.root.openChild();
    final child = scope.openChild();
    final cleanup = Completer<void>();
    var settlements = 0;
    scope.own(Object(), dispose: (_) => cleanup.future);
    final observer = scope.whenClosed;
    final observed = observer.then((_) {
      settlements++;
      expect(scope.snapshot().state, 'closed');
      expect(scope.snapshot().activeResourceCount, 0);
      final attached = runtime.root.snapshotTree().scopes;
      expect(attached.any((row) => row['scopeId'] == scope.id), isFalse);
    });

    scope.cancellation.cancel();
    await Future<void>.value();
    expect(settlements, 0);
    scope.closeAdmission();
    expect(child.cancellation.isCancelled, isTrue);
    expect(scope.whenClosed, same(observer));
    final closing = scope.close();
    expect(scope.close(), same(closing));
    await Future<void>.value();
    expect(settlements, 0);
    cleanup.complete();
    await Future.wait([closing, observed, child.whenClosed]);
    expect(settlements, 1);
    expect(scope.whenClosed, same(observer));
    await runtime.close();
  });

  test(
    'failed cleanup settles observers once and keeps the close error',
    () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      var settlements = 0;
      scope.own(Object(), dispose: (_) => throw StateError('fixture'));
      final observer = scope.whenClosed;
      final observed = observer.then((_) {
        settlements++;
        expect(scope.snapshot().state, 'closed');
        expect(scope.snapshot().disposalFailures, 1);
      });
      final closing = scope.close();
      await Future.wait([
        observed,
        expectLater(closing, throwsA(failure('cleanup_failed'))),
      ]);
      expect(scope.whenClosed, same(observer));
      expect(scope.close(), same(closing));
      expect(settlements, 1);
      await runtime.close();
    },
  );

  test(
    'switch fences held work and waits for parallel physical proof',
    () async {
      final f = _SessionFixture();
      final traces = f.events;
      final shared = Completer<String>();
      const key = VfKey<String>();
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration<String>.lazyAsync(key, (_) => shared.future),
        ],
      );
      addTearDown(runtime.close);
      final hostDetach = Completer<VfDetachResult>();
      final storeFence = Completer<void>();
      final entered = Completer<void>();
      late VfSessionAuthority<String> authority;
      var reentrantRejected = false;
      Future<void>? reentrantCheck;
      authority = f.authority(runtime, (account, generation) async {
        expect(authority.current, isNull);
        expect(
          () => generation.admission,
          throwsA(failure('session_generation_inactive')),
        );
        traces.add('ready:$account');
        if (account == 'a') {
          generation.attach(
            _Host(
              generation.id,
              f,
              detach: () => hostDetach.future,
              withdraw: () {
                expect(authority.current, isNull);
                reentrantCheck = expectLater(
                  authority.switchTo('reentrant'),
                  throwsA(failure('session_transition_in_progress')),
                ).then((_) => reentrantRejected = true);
              },
            ),
          );
          generation.scope.own(Object(), dispose: (_) => traces.add('parent'));
          generation.scope.openChild().own(
            Object(),
            dispose: (_) => traces.add('child'),
          );
        }
      });

      final a = await authority.switchTo('a');
      final waiter = a.scope.openChild().findAsync(key);
      final waiterFailed = expectLater(waiter, throwsA(failure('cancelled')));
      final survivor = runtime.root.findAsync(key);
      final heldRequest = Completer<String>();
      var replayed = 0;
      final service = a.run((owner) async {
        final value = await heldRequest.future;
        if (owner.admits(a.id)) replayed++;
        return value;
      });
      final requestFailed = expectLater(
        service,
        throwsA(failure('session_generation_inactive')),
      );
      await f.transact(a.id.writer, a.id, _queue);
      final heldWrite = Completer<void>();
      f.holdWrite = heldWrite.future;
      final lateWrite = f.transact(a.id.writer, a.id, _queue);
      f.holdStoreProof = () async {
        entered.complete();
        await storeFence.future;
      };

      final switching = authority.switchTo('b');
      expect(authority.current, isNull);
      expect(a.admission.isOpen, isFalse);
      await expectLater(
        authority.switchTo('competing'),
        throwsA(failure('session_transition_in_progress')),
      );
      await Future.wait([
        entered.future,
        waiterFailed,
        requestFailed,
        reentrantCheck!,
      ]);
      await expectLater(a.scope.close(), throwsA(failure('cleanup_pending')));
      await expectLater(runtime.close(), throwsA(failure('cleanup_pending')));
      expect(reentrantRejected, isTrue);
      expect(
        traces,
        containsAllInOrder([
          'withdraw',
          'credentials_closed',
          'commit:retiredCleanupPending',
          'detach',
          'store_proof',
          'credentials_proof',
        ]),
      );
      expect(traces, isNot(contains('purge_credentials')));
      expect(traces, isNot(contains('child')));
      expect(a.scope.snapshot().activeResourceCount, 1);
      var newDispatch = false;
      await expectLater(
        a.run((_) => newDispatch = true),
        throwsA(failure('session_generation_inactive')),
      );
      expect(newDispatch, isFalse);

      heldRequest.complete('old callback');
      heldWrite.complete();
      expect((await lateWrite).rejection, VfCommitRejection.generationInactive);
      hostDetach.complete(VfDetachResult.detached);
      await Future<void>.value();
      expect(traces, isNot(contains('purge_credentials')));
      storeFence.complete();
      final b = await switching;
      expect(b.id.epoch, a.id.epoch);
      expect(
        traces,
        containsAllInOrder([
          'purge_credentials',
          'purge_store',
          'child',
          'parent',
          'ready:b',
        ]),
      );
      expect(traces, isNot(contains('ready:competing')));
      expect(traces, isNot(contains('ready:reentrant')));
      expect(f.queues, isEmpty);
      expect(replayed, 0);
      shared.complete('shared settings');
      expect(await survivor, 'shared settings');
      final again = await authority.switchTo('a');
      expect(again.id.sameNamespace(a.id), isFalse);
      expect(f.queues, isEmpty);
    },
  );

  test(
    'verified retirement abort remains fenced and retries the same commit',
    () async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final f = _SessionFixture();
      final authority = f.authority(runtime, (_, _) {});
      final original = await authority.switchTo('a');
      f.commitFault = (_, _, _, next) =>
          const VfControlCommit.rejected(VfCommitRejection.verifiedAbort);

      await expectLater(
        authority.signOut(),
        throwsA(failure('retirement_incomplete')),
      );
      expect(authority.current, isNull);
      expect(original.admission.isOpen, isFalse);
      expect(f.phase, VfControlPhase.active);
      expect(f.events, isNot(contains('store_proof')));
      final first = f.commits.last;

      await authority.signOut();
      expect(f.commits[f.commits.length - 2], first);
      expect(f.phase, VfControlPhase.idle);
    },
  );

  test(
    'unknown old revision closes the writer before exact retirement retry',
    () async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final f = _SessionFixture();
      final authority = f.authority(runtime, (_, _) {});
      final original = await authority.switchTo('a');
      late VfControlCommit Function() delayedCommit;
      f.commitFault = (writer, revision, id, next) {
        delayedCommit = () => f.apply(writer, revision, id, next);
        return const VfControlCommit.unknown();
      };

      await expectLater(
        authority.signOut(),
        throwsA(failure('retirement_unknown')),
      );
      expect(f.events.last, 'release:${original.id.epoch}');
      expect(f.events, isNot(contains('store_proof')));
      expect(authority.current, isNull);
      final old = f.commits.last;
      expect(delayedCommit().rejection, VfCommitRejection.writerLost);
      await authority.signOut();
      final retried = f.commits[f.commits.length - 2];
      expect(retried.id, old.id);
      expect(retried.revision, old.revision);
      expect(retried.generation, old.generation);
      expect(retried.epoch, original.id.epoch + 1);
    },
  );

  test(
    'matching reread confirms lost retirement reply in the original epoch',
    () async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final f = _SessionFixture();
      final authority = f.authority(runtime, (_, _) {});
      final original = await authority.switchTo('a');
      f.commitFault = (writer, revision, id, next) {
        expect(
          f.apply(writer, revision, id, next).status,
          VfCommitStatus.committed,
        );
        return const VfControlCommit.unknown();
      };
      await authority.signOut();
      expect(f.phase, VfControlPhase.idle);
      expect(f.events, isNot(contains('release:${original.id.epoch}')));
      expect(f.events, contains('purge_store'));
    },
  );

  test(
    'a live owner conflict never runs readiness or publishes a competitor',
    () async {
      final f = _SessionFixture();
      final firstRuntime = await VfRuntime.start();
      final secondRuntime = await VfRuntime.start();
      addTearDown(firstRuntime.close);
      addTearDown(secondRuntime.close);
      final first = f.authority(firstRuntime, (_, _) {});
      final second = f.authority(
        secondRuntime,
        (_, _) => fail('competing prepare'),
      );
      final owner = await first.switchTo('a');
      await expectLater(
        second.switchTo('b'),
        throwsA(failure('session_owner_conflict')),
      );
      expect(second.current, isNull);
      expect(first.current, same(owner));
    },
  );

  test('crash before retirement commit can restore only after fresh readiness', () async {
    final f = _SessionFixture();
    final oldRuntime = await VfRuntime.start();
    final newRuntime = await VfRuntime.start();
    // The abandoned runtime models a process that cannot shut down gracefully.
    addTearDown(newRuntime.close);
    final old = f.authority(oldRuntime, (_, _) {});
    final original = await old.switchTo('a');
    f.commitFault = (_, _, _, _) {
      f.crash();
      return const VfControlCommit.unknown();
    };
    await expectLater(old.signOut(), throwsA(failure('retirement_unknown')));
    expect(old.current, isNull);

    final readiness = Completer<void>();
    final preparing = Completer<void>();
    final replacement = f.authority(newRuntime, (_, candidate) async {
      expect(candidate.id.sameNamespace(original.id), isTrue);
      expect(candidate.id.epoch, greaterThan(original.id.epoch));
      preparing.complete();
      await readiness.future;
    });
    final restored = replacement.restore('a', previousHostConfirmedDead: true);
    await preparing.future;
    expect(replacement.current, isNull);
    readiness.complete();
    expect(await restored, same(replacement.current));
    expect(f.phase, VfControlPhase.active);
    expect(f.events, isNot(contains('store_proof')));
  });

  test('crash after retirement commit requires new writer proof before purge', () async {
    final f = _SessionFixture();
    final oldRuntime = await VfRuntime.start();
    final newRuntime = await VfRuntime.start();
    // The abandoned runtime models a process that cannot shut down gracefully.
    addTearDown(newRuntime.close);
    final old = f.authority(oldRuntime, (_, _) {});
    final original = await old.switchTo('a');
    await f.transact(original.id.writer, original.id, _queue);
    f.commitFault = (writer, revision, id, next) {
      f.apply(writer, revision, id, next);
      f.crash();
      return const VfControlCommit.unknown();
    };
    await expectLater(old.signOut(), throwsA(failure('retirement_unknown')));
    final replacement = f.authority(
      newRuntime,
      (_, _) => fail('retired readiness'),
    );

    await expectLater(
      replacement.restore('a'),
      throwsA(failure('cleanup_pending')),
    );
    expect(f.queues, {original.id.id});
    f.storeProofPending = true;
    await expectLater(
      replacement.restore('a', previousHostConfirmedDead: true),
      throwsA(failure('cleanup_pending')),
    );
    expect(f.queues, {original.id.id});
    expect(f.lastStoreProof?.epoch, greaterThan(original.id.epoch));
    f.storeProofPending = false;
    expect(
      await replacement.restore('a', previousHostConfirmedDead: true),
      isNull,
    );
    expect(f.queues, isEmpty);
    expect(f.phase, VfControlPhase.idle);
    expect(replacement.current, isNull);
  });

  test('interrupted preparation is cleared without publication on restart', () async {
    final f = _SessionFixture();
    final oldRuntime = await VfRuntime.start();
    final newRuntime = await VfRuntime.start();
    // The abandoned runtime models a process that cannot shut down gracefully.
    addTearDown(newRuntime.close);
    final preparation = Completer<void>();
    late VfSessionGeneration pending;
    final old = f.authority(oldRuntime, (account, generation) {
      pending = generation;
      preparation.complete();
      return Future<void>.error(StateError('interrupted readiness'));
    });
    final activation = expectLater(old.switchTo('a'), throwsStateError);
    await preparation.future;
    await activation;
    expect(f.phase, VfControlPhase.preparing);
    expect(old.current, isNull);
    expect(
      () => pending.admission,
      throwsA(failure('session_generation_inactive')),
    );
    f.crash();
    final recovered = f.authority(
      newRuntime,
      (_, _) => fail('preparing restore'),
    );
    expect(
      await recovered.restore('a', previousHostConfirmedDead: true),
      isNull,
    );
    expect(f.phase, VfControlPhase.idle);
    expect(f.events, contains('purge_store'));
  });

  test('sign-out awaits tracked private detachment despite an already settled result', () async {
    final f = _SessionFixture();
    final runtime = await VfRuntime.start();
    final publicScope = runtime.root.openChild();
    publicScope.own(Object(), dispose: (_) => f.events.add('public_dispose'));
    final releasePublic = publicScope.trackSessionAttachment(
      withdraw: () => f.events.add('public_withdraw'),
      detach: () async {
        f.events.add('public_detach');
        return VfDetachResult.pending;
      },
    );
    releasePublic();
    releasePublic();
    final authority = f.authority(runtime, (_, generation) {
      generation.attach(
        _Host(
          generation.id,
          f,
          detach: () async => VfDetachResult.detached,
          withdraw: () {},
        ),
      );
      generation.scope.openChild().trackSessionAttachment(
        withdraw: () => f.events.add('prepared_withdraw'),
        detach: () async {
          f.events.add('prepared_detach');
          return VfDetachResult.detached;
        },
      );
      generation.scope.own(
        Object(),
        dispose: (_) => f.events.add('private_dispose'),
      );
    }, deadline: const Duration(milliseconds: 100));

    final generation = await authority.switchTo('a');
    final route = generation.scope.openChild().openChild();
    final navigation = Completer<String>();
    final physicalDetach = Completer<VfDetachResult>();
    var heldDetachCalls = 0;
    final release = route.trackSessionAttachment(
      withdraw: () {
        f.events.add('overlay_withdraw');
        if (!navigation.isCompleted) navigation.complete('retired');
      },
      detach: () {
        heldDetachCalls++;
        f.events.add('overlay_detach_started');
        return physicalDetach.future;
      },
    );
    final releaseEarlier = route.trackSessionAttachment(
      withdraw: () => f.events.add('stale_withdraw'),
      detach: () async {
        f.events.add('stale_detach');
        return VfDetachResult.pending;
      },
    );
    releaseEarlier();
    releaseEarlier();
    navigation.complete('already settled');
    expect(await navigation.future, 'already settled');

    final signingOut = authority.signOut(previousHostConfirmedDead: true);
    final withdrewImmediately = f.events.contains('overlay_withdraw');
    await expectLater(signingOut, throwsA(failure('cleanup_pending')));
    expect(withdrewImmediately, isTrue);
    expect(await navigation.future, 'already settled');
    expect(authority.current, isNull);
    expect(f.phase, VfControlPhase.retiredCleanupPending);
    expect(route.isOpen, isFalse);
    expect(
      () => route.trackSessionAttachment(
        withdraw: () {},
        detach: () async => VfDetachResult.detached,
      ),
      throwsA(failure('scope_closed')),
    );
    expect(
      f.events,
      containsAllInOrder([
        'withdraw',
        'prepared_withdraw',
        'overlay_withdraw',
        'credentials_closed',
        'commit:retiredCleanupPending',
        'detach',
        'prepared_detach',
        'overlay_detach_started',
        'store_proof',
        'credentials_proof',
      ]),
    );
    expect(f.events, isNot(contains('purge_credentials')));
    expect(f.events, isNot(contains('purge_store')));
    expect(f.events, isNot(contains('private_dispose')));

    await expectLater(
      authority.switchTo('replacement'),
      throwsA(failure('cleanup_pending')),
    );
    expect(heldDetachCalls, 2);
    expect(authority.current, isNull);
    expect(f.events, isNot(contains('purge_store')));

    f.events.add('overlay_detached');
    physicalDetach.complete(VfDetachResult.detached);
    release();
    release();
    await authority.signOut();
    await generation.scope.whenClosed;
    expect(f.phase, VfControlPhase.idle);
    expect(
      f.events,
      containsAllInOrder([
        'overlay_detached',
        'purge_credentials',
        'purge_store',
        'private_dispose',
      ]),
    );
    expect(heldDetachCalls, 3);
    expect(f.events.where((event) => event == 'purge_store'), hasLength(1));
    expect(f.events, isNot(contains('stale_withdraw')));
    expect(f.events, isNot(contains('stale_detach')));
    expect(f.events, isNot(contains('public_withdraw')));
    expect(f.events, isNot(contains('public_detach')));
    expect(publicScope.isOpen, isTrue);
    expect(publicScope.snapshot().activeResourceCount, 1);
    expect(f.events, isNot(contains('public_dispose')));
    await runtime.close();
    expect(f.events, contains('public_dispose'));
  });

  test(
    'additional attachment failures leave all local fences eligible for retry',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      final authority = f.authority(runtime, (_, _) {});
      final generation = await authority.switchTo('a');
      var failWithdraw = true;
      var detachAttempt = 0;
      final releaseFirst = generation.scope.trackSessionAttachment(
        withdraw: () {
          f.events.add('first_withdraw');
          if (failWithdraw) throw StateError('private withdrawal error');
        },
        detach: () {
          f.events.add('first_detach');
          return switch (++detachAttempt) {
            1 => throw StateError('private detach error'),
            2 => Future.value(VfDetachResult.pending),
            _ => Future.value(VfDetachResult.detached),
          };
        },
      );
      final releaseSecond = generation.scope.trackSessionAttachment(
        withdraw: () => f.events.add('second_withdraw'),
        detach: () async {
          f.events.add('second_detach');
          return VfDetachResult.detached;
        },
      );

      await expectLater(
        authority.signOut(),
        throwsA(failure('cleanup_pending')),
      );
      expect(f.phase, VfControlPhase.active);
      expect(authority.current, isNull);
      expect(
        f.events,
        containsAllInOrder([
          'first_withdraw',
          'second_withdraw',
          'credentials_closed',
        ]),
      );
      expect(f.events, isNot(contains('first_detach')));
      failWithdraw = false;

      for (var attempt = 1; attempt <= 2; attempt++) {
        await expectLater(
          authority.signOut(),
          throwsA(failure('cleanup_pending')),
        );
        expect(f.phase, VfControlPhase.retiredCleanupPending);
        expect(detachAttempt, attempt);
        expect(
          f.events.where((event) => event == 'second_detach'),
          hasLength(attempt),
        );
        expect(
          f.events.where((event) => event == 'store_proof'),
          hasLength(attempt),
        );
        expect(
          f.events.where((event) => event == 'credentials_proof'),
          hasLength(attempt),
        );
        expect(f.events, isNot(contains('purge_credentials')));
      }
      await authority.signOut();
      expect(f.phase, VfControlPhase.idle);
      expect(f.events.where((event) => event == 'first_detach'), hasLength(3));
      expect(f.events.where((event) => event == 'second_detach'), hasLength(3));
      expect(f.events.where((event) => event == 'purge_store'), hasLength(1));
      releaseFirst();
      releaseSecond();
      await runtime.close();
    },
  );

  for (final thirdZone in [false, true]) {
    test(
      'detach failure in an error zone permits retry (third zone: $thirdZone)',
      () async {
        final f = _SessionFixture();
        final runtime = await VfRuntime.start();
        final authority = f.authority(
          runtime,
          (_, _) {},
          deadline: const Duration(milliseconds: 100),
        );
        final generation = await authority.switchTo('a');
        final callbackZones = <Zone>[];
        final registrationErrors = <Object>[];
        final thirdZoneErrors = <Object>[];
        final marker = StateError('private detach failure');
        final entered = Completer<void>();
        late Zone registrationZone;
        late Zone futureZone;
        late Completer<VfDetachResult> firstDetach;
        var detachCalls = 0;

        void createFailingFuture() {
          futureZone = Zone.current;
          firstDetach = Completer<VfDetachResult>();
        }

        final release = runZonedGuarded(() {
          registrationZone = Zone.current;
          if (thirdZone) {
            runZonedGuarded(
              createFailingFuture,
              (error, _) => thirdZoneErrors.add(error),
            );
          } else {
            createFailingFuture();
          }
          return generation.scope.trackSessionAttachment(
            withdraw: () => callbackZones.add(Zone.current),
            detach: () {
              callbackZones.add(Zone.current);
              if (++detachCalls == 1) {
                entered.complete();
                return firstDetach.future;
              }
              return Future.value(VfDetachResult.detached);
            },
          );
        }, (error, _) => registrationErrors.add(error))!;

        final first = expectLater(
          authority.signOut(),
          throwsA(failure('cleanup_pending')),
        );
        await entered.future;
        futureZone.run(() => firstDetach.completeError(marker));
        await first;
        expect(f.phase, VfControlPhase.retiredCleanupPending);
        expect(authority.current, isNull);
        expect(generation.scope.snapshot().state, 'closing');
        expect(f.events, isNot(contains('purge_credentials')));
        expect(f.events, isNot(contains('purge_store')));
        expect(detachCalls, 1);

        await authority.signOut();
        await generation.scope.whenClosed;
        expect(f.phase, VfControlPhase.idle);
        expect(detachCalls, 2);
        expect(callbackZones, everyElement(same(registrationZone)));
        expect(registrationErrors, isEmpty);
        expect(thirdZoneErrors, thirdZone ? [same(marker)] : isEmpty);
        expect(
          f.events.where((event) => event == 'purge_credentials'),
          hasLength(1),
        );
        expect(f.events.where((event) => event == 'purge_store'), hasLength(1));
        release();
        await runtime.close();
      },
    );
  }

  test(
    'a detach deadline does not restart writer proof already in progress',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      final authority = f.authority(
        runtime,
        (_, _) {},
        deadline: const Duration(milliseconds: 100),
      );
      final generation = await authority.switchTo('a');
      final writerProof = Completer<void>();
      final undecidableDetach = Completer<VfDetachResult>();
      f.holdStoreProof = () => writerProof.future;
      var detachCalls = 0;
      final release = generation.scope.trackSessionAttachment(
        withdraw: () {},
        detach: () => ++detachCalls == 1
            ? undecidableDetach.future
            : Future.value(VfDetachResult.detached),
      );

      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          authority.signOut(),
          throwsA(failure('cleanup_pending')),
        );
        expect(detachCalls, 1);
        expect(f.events.where((event) => event == 'store_proof'), hasLength(1));
        expect(
          f.events.where((event) => event == 'credentials_proof'),
          hasLength(1),
        );
        expect(f.events, isNot(contains('purge_credentials')));
        expect(f.events, isNot(contains('purge_store')));
      }

      writerProof.complete();
      await Future<void>.delayed(Duration.zero);
      await authority.signOut();
      expect(detachCalls, 2);
      expect(f.phase, VfControlPhase.idle);
      expect(f.events.where((event) => event == 'store_proof'), hasLength(2));
      expect(
        f.events.where((event) => event == 'purge_credentials'),
        hasLength(1),
      );
      expect(f.events.where((event) => event == 'purge_store'), hasLength(1));
      undecidableDetach.complete(VfDetachResult.pending);
      release();
      await runtime.close();
    },
  );

  test(
    'retirement blocks direct closes between failed attempts until purge',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start(snapshotLimit: 8);
      var disposals = 0;
      var settlements = 0;
      var detachResult = VfDetachResult.failed;
      final authority = f.authority(runtime, (_, generation) {
        generation.attach(
          _Host(
            generation.id,
            f,
            detach: () async => detachResult,
            withdraw: () {},
          ),
        );
        generation.scope.own(Object(), dispose: (_) => disposals++);
      });
      final owner = await authority.switchTo('a');
      final observed = owner.scope.whenClosed.then((_) => settlements++);

      Future<void> expectHeld() async {
        await expectLater(
          owner.scope.close(),
          throwsA(failure('cleanup_pending')),
        );
        await expectLater(
          runtime.root.close(),
          throwsA(failure('cleanup_pending')),
        );
        expect(runtime.root.isOpen, isTrue);
        expect(owner.admission.isOpen, isFalse);
        expect(authority.current, isNull);
        expect(owner.scope.snapshot().activeResourceCount, 1);
        expect(disposals, 0);
        expect(settlements, 0);
      }

      f.commitFault = (_, _, _, _) =>
          const VfControlCommit.rejected(VfCommitRejection.verifiedAbort);
      await expectLater(
        authority.signOut(),
        throwsA(failure('retirement_incomplete')),
      );
      expect(f.phase, VfControlPhase.active);
      await expectHeld();

      await expectLater(
        authority.signOut(),
        throwsA(failure('cleanup_pending')),
      );
      expect(f.phase, VfControlPhase.retiredCleanupPending);
      expect(f.events, isNot(contains('purge_credentials')));
      await expectHeld();

      detachResult = VfDetachResult.detached;
      f.storeProofPending = true;
      await expectLater(
        authority.signOut(),
        throwsA(failure('cleanup_pending')),
      );
      expect(f.events, isNot(contains('purge_credentials')));
      await expectHeld();

      f.storeProofPending = false;
      f.credentialPurgePending = true;
      await expectLater(
        authority.signOut(),
        throwsA(failure('cleanup_pending')),
      );
      expect(f.events, isNot(contains('purge_store')));
      await expectHeld();

      f.credentialPurgePending = false;
      f.storePurgePending = true;
      await expectLater(
        authority.signOut(),
        throwsA(failure('cleanup_pending')),
      );
      await expectHeld();

      f.storePurgePending = false;
      await authority.signOut();
      await observed;
      await owner.scope.close();
      await runtime.root.close();
      expect(f.phase, VfControlPhase.idle);
      expect(disposals, 1);
      expect(settlements, 1);
    },
  );

  test(
    'failed credential purge preserves store and owners until retry',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      var disposals = 0;
      final authority = f.authority(runtime, (_, generation) {
        generation.scope.own(Object(), dispose: (_) => disposals++);
      });
      final owner = await authority.switchTo('a');
      final settled = owner.scope.whenClosed;
      f.credentialPurgePending = true;
      await expectLater(
        authority.switchTo('b'),
        throwsA(failure('cleanup_pending')),
      );
      expect(f.phase, VfControlPhase.retiredCleanupPending);
      expect(f.events, isNot(contains('purge_store')));
      expect(disposals, 0);
      expect(authority.current, isNull);
      f.credentialPurgePending = false;
      await authority.signOut();
      await settled;
      expect(disposals, 1);
    },
  );

  test(
    'applied but unobserved idle clears retirement before a new switch',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final authority = f.authority(runtime, (_, _) {});
      final original = await authority.switchTo('a');
      f.commitFault = (writer, revision, id, next) {
        final retired = f.apply(writer, revision, id, next);
        f.commitFault = (writer, revision, id, next) {
          f.apply(writer, revision, id, next);
          f.failRead = true;
          return const VfControlCommit.unknown();
        };
        return retired;
      };
      await expectLater(
        authority.signOut(),
        throwsA(failure('session_control_unknown')),
      );
      expect(f.phase, VfControlPhase.idle);
      final replacement = await authority.switchTo('b');
      expect(replacement.id.epoch, greaterThan(original.id.epoch));
      await authority.signOut();
      expect(f.phase, VfControlPhase.idle);
    },
  );

  test(
    'own unobserved preparation can clean up without a crash assertion',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final prepared = <String>[];
      final authority = f.authority(
        runtime,
        (account, _) => prepared.add(account),
      );
      f.commitFault = (writer, revision, id, next) {
        f.apply(writer, revision, id, next);
        f.failRead = true;
        return const VfControlCommit.unknown();
      };
      await expectLater(
        authority.switchTo('a'),
        throwsA(failure('session_control_unknown')),
      );
      expect(f.phase, VfControlPhase.preparing);
      expect(prepared, isEmpty);
      expect(authority.current, isNull);
      await authority.switchTo('b');
      expect(f.events, containsAllInOrder(['store_proof', 'purge_store']));
      expect(prepared, ['b']);
    },
  );

  test('active commit followed by writer loss can only publish after restart', () async {
    final f = _SessionFixture();
    final originalRuntime = await VfRuntime.start();
    final recoveryRuntime = await VfRuntime.start();
    // Keep the lost process distinct from the runtime that recovers its lease.
    addTearDown(recoveryRuntime.close);
    late VfGenerationId oldGeneration;
    final original = f.authority(originalRuntime, (_, generation) {
      oldGeneration = generation.id;
      f.commitFault = (writer, revision, id, next) {
        final commit = f.apply(writer, revision, id, next);
        f.crash();
        return commit;
      };
    });
    await expectLater(
      original.switchTo('a'),
      throwsA(failure('session_writer_lost')),
    );
    expect(original.current, isNull);
    expect(f.phase, VfControlPhase.active);
    final recovery = f.authority(recoveryRuntime, (account, candidate) {
      expect(account, 'a');
      expect(candidate.id.sameNamespace(oldGeneration), isTrue);
      expect(candidate.id.epoch, greaterThan(oldGeneration.epoch));
    });
    expect(
      await recovery.restore('a', previousHostConfirmedDead: true),
      isNotNull,
    );
    expect(recovery.current, isNotNull);
  });

  test(
    'unconfirmed writer release stays bounded and blocks a new claim',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final authority = f.authority(
        runtime,
        (_, _) {},
        deadline: const Duration(milliseconds: 100),
      );
      final a = await authority.switchTo('a');
      final release = Completer<void>();
      f.holdRelease = release.future;
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      f.commitFault = (_, _, _, _) => const VfControlCommit.unknown();
      await expectLater(
        authority.signOut(),
        throwsA(failure('retirement_unknown')),
      );
      await expectLater(
        authority.signOut(),
        throwsA(failure('session_writer_lost')),
      );
      expect(
        f.events.where((event) => event.startsWith('claim:')),
        hasLength(1),
      );
      expect(a.admission.isOpen, isFalse);
      release.complete();
      await authority.signOut();
      expect(f.phase, VfControlPhase.idle);
    },
  );

  test(
    'timed-out epoch read requires confirmed release before sign-out',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      var disposals = 0;
      final authority = f.authority(runtime, (_, generation) {
        generation.scope.own(Object(), dispose: (_) => disposals++);
      }, deadline: const Duration(milliseconds: 100));
      final owner = await authority.switchTo('a');
      final oldEpoch = owner.id.epoch;
      final read = Completer<void>();
      final release = Completer<void>();
      f.holdRead = (writer) async {
        if (writer.epoch == oldEpoch) {
          f.events.add('read-held:$oldEpoch');
          await read.future;
        }
      };

      try {
        await expectLater(
          authority.revalidate(),
          throwsA(failure('session_writer_lost')),
        );
        expect(authority.current, isNull);
        expect(owner.admission.isOpen, isFalse);
        expect(disposals, 0);
        expect(f.phase, VfControlPhase.active);

        f.holdRelease = release.future;
        final retiring = authority.signOut().then<Object?>(
          (_) => null,
          onError: (Object e) => e,
        );
        await Future<void>.delayed(Duration.zero);
        expect(f.events, contains('release:$oldEpoch'));
        expect(f.events.where((event) => event.startsWith('claim:')), [
          'claim:$oldEpoch',
        ]);
        expect(f.phase, VfControlPhase.active);
        expect(disposals, 0);

        release.complete();
        expect(await retiring, isNull);
        expect(f.lastStoreProof?.epoch, oldEpoch + 1);
        expect(
          f.events,
          containsAllInOrder([
            'read-held:$oldEpoch',
            'release:$oldEpoch',
            'claim:${oldEpoch + 1}',
            'store_proof',
            'purge_store',
          ]),
        );
        expect(
          f.events.where((event) => event == 'read-held:$oldEpoch'),
          hasLength(1),
        );
        expect(f.phase, VfControlPhase.idle);
        expect(disposals, 1);
        await owner.scope.whenClosed;

        read.complete();
        await Future<void>.delayed(Duration.zero);
        expect(owner.admission.isOpen, isFalse);
        expect(authority.current, isNull);
        expect((await authority.switchTo('b')).id.epoch, oldEpoch + 1);
        await runtime.close();
      } finally {
        if (!read.isCompleted) read.complete();
        if (!release.isCompleted) release.complete();
      }
    },
  );

  test(
    'writer loss on resume closes dispatch and permits fresh fenced cleanup',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final authority = f.authority(runtime, (_, _) {});
      final original = await authority.switchTo('a');
      await expectLater(
        authority.restore('b'),
        throwsA(failure('session_already_active')),
      );
      expect(authority.current, same(original));
      f.crash();
      await expectLater(
        authority.revalidate(),
        throwsA(failure('session_writer_lost')),
      );
      expect(original.admission.isOpen, isFalse);
      expect(authority.current, isNull);
      await authority.signOut();
      expect(f.lastStoreProof?.epoch, greaterThan(original.id.epoch));
    },
  );

  test('timed-out disposal stays pending and later retry joins it', () async {
    final f = _SessionFixture();
    final runtime = await VfRuntime.start();
    addTearDown(runtime.close);
    final dispose = Completer<void>();
    var disposals = 0;
    final authority = f.authority(runtime, (account, generation) {
      if (account == 'a') {
        generation.scope.own(
          Object(),
          dispose: (_) {
            disposals++;
            return dispose.future;
          },
        );
      }
    }, deadline: const Duration(milliseconds: 100));
    final a = await authority.switchTo('a');
    await expectLater(
      authority.switchTo('b'),
      throwsA(failure('cleanup_pending')),
    );
    expect(f.phase, VfControlPhase.retiredCleanupPending);
    expect(authority.current, isNull);
    expect(disposals, 1);
    dispose.complete();
    await a.scope.whenClosed;
    await authority.switchTo('b');
    expect(disposals, 1);
    expect(f.events.where((event) => event == 'purge_store'), hasLength(1));
  });

  test(
    'diagnostic reentry fences an async handoff while the scope stays alive',
    () async {
      const key = VfKey<Object>();
      final diagnostic = _ResolutionDiagnostic();
      final runtime = await VfRuntime.start(diagnostics: diagnostic);
      addTearDown(runtime.close);
      final disposed = Completer<void>();
      final scope = runtime.root.openChild(
        registrations: [
          VfRegistration.factory(
            key,
            (_) async => Object(),
            ownership: VfOwnership.caller,
            dispose: (_) => disposed.complete(),
          ),
        ],
      );
      diagnostic.onResolved = scope.closeAdmission;
      await expectLater(scope.findAsync(key), throwsA(failure('cancelled')));
      await disposed.future;
      expect(scope.snapshot().state, 'closing');
      await scope.close();
    },
  );

  test(
    'scope disposal failure blocks activation after observer settlement',
    () async {
      final f = _SessionFixture();
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      var disposalAttempts = 0;
      final authority = f.authority(runtime, (account, generation) {
        expect(account, 'a');
        generation.scope.own(
          Object(),
          dispose: (_) {
            disposalAttempts++;
            throw StateError('fixture cleanup error');
          },
        );
      });
      final owner = await authority.switchTo('a');
      await expectLater(
        authority.switchTo('b'),
        throwsA(failure('cleanup_pending')),
      );
      await owner.scope.whenClosed;
      await expectLater(
        authority.switchTo('b'),
        throwsA(failure('cleanup_pending')),
      );
      expect(disposalAttempts, 1);
      expect(authority.current, isNull);
      expect(f.phase, VfControlPhase.retiredCleanupPending);
    },
  );

  test(
    'independently closing siblings break mutual close wait and dispose',
    () async {
      final runtime = await VfRuntime.start();
      final left = runtime.root.openChild();
      final right = runtime.root.openChild();
      final leftEntered = Completer<void>();
      final rightEntered = Completer<void>();
      final leftWaiting = Completer<void>();
      final disposed = <String>[];

      left.own(Object(), dispose: (_) => disposed.add('left independent'));
      right.own(Object(), dispose: (_) => disposed.add('right independent'));
      left.own(
        Object(),
        dispose: (_) async {
          leftEntered.complete();
          await rightEntered.future;
          final wait = right.close();
          leftWaiting.complete();
          await wait;
        },
      );
      right.own(
        Object(),
        dispose: (_) async {
          rightEntered.complete();
          await leftWaiting.future;
          await left.close();
        },
      );

      final closingLeft = left.close();
      final closingRight = right.close();
      await leftEntered.future;
      final outcomes = await Future.wait([
        closingLeft.then<Object?>((_) => null, onError: (Object e) => e),
        closingRight.then<Object?>((_) => null, onError: (Object e) => e),
      ]).timeout(const Duration(seconds: 1));

      expect(outcomes, everyElement(failure('cleanup_failed')));
      final causes = (outcomes.last as VfFailure).context['failures'] as List;
      expect(
        causes,
        contains(containsPair('causeCode', 'close_dependency_cycle')),
      );
      expect(disposed, ['right independent', 'left independent']);
      await runtime.close();
    },
  );
}

const _storeId = (appId: 'test-app', environmentId: 'test');
final _queue = VfSessionBatch([
  VfSessionMutation.put('journal', 'queued', [1]),
]);

typedef _Commit = ({
  int epoch,
  int revision,
  String id,
  VfControlPhase phase,
  String? generation,
});

final class _SessionFixture implements VfFencedStore, VfSessionCredentials {
  final events = <String>[];
  final commits = <_Commit>[];
  final queues = <String>{};
  VfWriterLease? _writer;
  int _epoch = 0;
  int _revision = 0;
  String? _lastTransition;
  String? _namespace;
  VfControlPhase phase = VfControlPhase.idle;
  VfControlCommit Function(VfWriterLease, int, String, VfControlState)?
  commitFault;
  Future<void>? holdWrite;
  Future<void>? holdRelease;
  Future<void> Function(VfWriterLease)? holdRead;
  Future<void> Function()? holdStoreProof;
  bool credentialPurgePending = false;
  bool storeProofPending = false;
  bool storePurgePending = false;
  bool failRead = false;
  VfGenerationId? lastStoreProof;

  VfSessionAuthority<String> authority(
    VfRuntime runtime,
    VfSessionPrepare<String> prepare, {
    Duration deadline = const Duration(seconds: 2),
  }) => VfSessionAuthority(
    runtime: runtime,
    storeId: _storeId,
    store: this,
    credentials: this,
    prepare: prepare,
    cleanupDeadline: deadline,
  );

  void crash() {
    events.add('crash');
    _writer = null;
  }

  @override
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store) async {
    if (_writer != null) return const VfWriterClaim.conflict();
    final writer = _writer = (store: store, epoch: ++_epoch);
    events.add('claim:${writer.epoch}');
    return VfWriterClaim.acquired(writer);
  }

  @override
  Future<void> releaseWriter(VfWriterLease writer) async {
    events.add('release:${writer.epoch}');
    await holdRelease;
    if (_writer == writer) _writer = null;
  }

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) async {
    await holdRead?.call(writer);
    if (_writer != writer || failRead) {
      failRead = false;
      throw const VfFailure(
        code: 'session_writer_lost',
        operation: 'read',
        message: 'writer gone',
      );
    }
    final id = _namespace;
    final generation = id == null ? null : VfGenerationId.forWriter(writer, id);
    return VfControlRecord(
      revision: _revision,
      lastAppliedTransitionId: _lastTransition,
      state: switch (phase) {
        VfControlPhase.idle => const VfControlState.idle(),
        VfControlPhase.preparing => VfControlState.preparing(generation!),
        VfControlPhase.active => VfControlState.active(generation!),
        VfControlPhase.retiredCleanupPending =>
          VfControlState.retiredCleanupPending(generation!),
      },
    );
  }

  @override
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  ) async {
    commits.add((
      epoch: writer.epoch,
      revision: expectedRevision,
      id: transitionId,
      phase: next.phase,
      generation: next.generation?.id,
    ));
    events.add('commit:${next.phase.name}');
    final fault = commitFault;
    commitFault = null;
    return fault?.call(writer, expectedRevision, transitionId, next) ??
        apply(writer, expectedRevision, transitionId, next);
  }

  VfControlCommit apply(
    VfWriterLease writer,
    int revision,
    String transition,
    VfControlState next,
  ) {
    if (_writer != writer) {
      return const VfControlCommit.rejected(VfCommitRejection.writerLost);
    }
    if (revision != _revision) {
      return const VfControlCommit.rejected(VfCommitRejection.revisionChanged);
    }
    phase = next.phase;
    _namespace = next.generation?.id;
    _lastTransition = transition;
    return VfControlCommit.committed(++_revision);
  }

  @override
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) async {
    await holdWrite;
    if (_writer != writer) {
      return const VfBatchCommit.rejected(VfCommitRejection.writerLost);
    }
    if (phase != VfControlPhase.active ||
        _namespace != generation.id ||
        generation.writer != writer) {
      return const VfBatchCommit.rejected(VfCommitRejection.generationInactive);
    }
    if (batch.mutations.any((mutation) => mutation.collection == 'journal')) {
      queues.add(generation.id);
    }
    return const VfBatchCommit.committed();
  }

  @override
  void closeAdmission(VfGenerationId generation) =>
      events.add('credentials_closed');

  @override
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  ) async {
    expect(phase, VfControlPhase.retiredCleanupPending);
    expect(writer, _writer);
    events.add('store_proof');
    lastStoreProof = generation;
    final hold = holdStoreProof;
    holdStoreProof = null;
    await hold?.call();
    if (storeProofPending) {
      return VfFenceProof.pending(generation, VfFenceParticipant.store);
    }
    return VfFenceProof.fenced(generation, VfFenceParticipant.store, Object());
  }

  @override
  Future<VfFenceProof> proveDrainOrFence(
    VfGenerationId generation,
    Duration deadline,
  ) async {
    expect(phase, VfControlPhase.retiredCleanupPending);
    events.add('credentials_proof');
    return VfFenceProof.drained(
      generation,
      VfFenceParticipant.credentials,
      Object(),
    );
  }

  @override
  Future<VfPurgeResult> purge(
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    expect(proof.matches(generation, VfFenceParticipant.credentials), isTrue);
    events.add('purge_credentials');
    return credentialPurgePending
        ? VfPurgeResult.pending
        : VfPurgeResult.purged;
  }

  @override
  Future<VfPurgeResult> purgeStore(
    VfWriterLease writer,
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    expect(proof.matches(generation, VfFenceParticipant.store), isTrue);
    events.add('purge_store');
    if (storePurgePending) return VfPurgeResult.pending;
    queues.remove(generation.id);
    return VfPurgeResult.purged;
  }

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) => throw UnimplementedError('credential manifests are a provider concern');

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) => throw UnimplementedError(
    'credential reservations are a provider concern',
  );
}

final class _Host implements VfOwnerAttachment {
  _Host(
    this.generation,
    this.fixture, {
    required this._detach,
    required this._withdraw,
  });

  @override
  final VfGenerationId generation;
  final _SessionFixture fixture;
  final Future<VfDetachResult> Function() _detach;
  final void Function() _withdraw;

  @override
  void withdraw() {
    fixture.events.add('withdraw');
    _withdraw();
  }

  @override
  Future<VfDetachResult> detach() {
    fixture.events.add('detach');
    return _detach();
  }
}

final class _ResolutionDiagnostic implements VfDiagnosticWriter {
  void Function()? onResolved;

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
    if (operation == 'resolved') onResolved?.call();
  }
}
