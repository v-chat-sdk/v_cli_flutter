import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'scope_resolution_test.dart' show failure;

const resource = VfKey<Object>();

void main() {
  test(
    'closing one requester leaves a shared owner attempt available',
    () async {
      final result = Completer<Object>();
      var starts = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.singleton(resource, (context) {
            starts++;
            return result.future;
          }),
        ],
      );
      final left = runtime.root.openChild();
      final right = runtime.root.openChild();
      final cancelled = expectLater(
        left.resolve(resource),
        throwsA(failure('cancelled')),
      );
      final surviving = right.resolve(resource);
      await left.close();
      await cancelled;
      final value = Object();
      result.complete(value);
      expect(await surviving, same(value));
      expect(starts, 1);
      await runtime.close();
    },
  );

  test(
    'closure before caller delivery cleans up the undelivered value once',
    () async {
      final physical = Completer<Object>();
      final disposed = Completer<Object>();
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.factory(
            resource,
            (context) => physical.future,
            ownership: VfOwnership.caller,
            dispose: disposed.complete,
          ),
        ],
      );

      final waiter = expectLater(
        runtime.root.resolve(resource),
        throwsA(failure('cancelled')),
      );
      final value = Object();
      physical.complete(value);
      final close = runtime.close();
      await waiter;
      await close;
      expect(await disposed.future, same(value));
      expect(runtime.close(), same(close));
    },
  );
  test(
    'caller cancellation does not cancel another waiter for the same singleton',
    () async {
      final physical = Completer<Object>();
      final signal = VfCancellationSignal();
      late VfCancellationSignal ownerSignal;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.singleton(resource, (context) {
            ownerSignal = context.cancellation;
            return physical.future;
          }),
        ],
      );
      final cancelled = expectLater(
        runtime.root.resolve(resource, cancellation: signal),
        throwsA(failure('cancelled')),
      );
      final surviving = runtime.root.resolve(resource);
      signal.cancel();
      await cancelled;
      expect(ownerSignal.isCancelled, isFalse);
      final value = Object();
      physical.complete(value);
      expect(await surviving, same(value));
      expect(await runtime.root.resolve(resource), same(value));
      await runtime.close();
    },
  );

  test('successful caller handoff and external results remain outside scope cleanup', () async {
    const external = VfKey<Object>(qualifier: 'external');
    final lateExternal = Completer<Object>();
    final diagnostics = RecordingWriter();
    var disposals = 0;
    final runtime = await VfRuntime.start(
      diagnostics: diagnostics,
      registrations: [
        VfRegistration.factory(
          resource,
          (_) => Object(),
          ownership: VfOwnership.caller,
          dispose: (_) => disposals++,
        ),
        VfRegistration.factory(
          external,
          (_) => lateExternal.future,
          ownership: VfOwnership.external,
        ),
      ],
    );
    final callerOwned = await runtime.root.resolve(resource);
    final rejected = expectLater(
      runtime.root.resolve(external),
      throwsA(failure('cancelled')),
    );
    await runtime.close();
    await rejected;
    final discarded = diagnostics.waitFor('late_result_discarded');
    lateExternal.complete(Object());
    expect((await discarded)['ownership'], 'external');
    expect(callerOwned, isA<Object>());
    expect(disposals, 0);
  });

  test('root closure reports late initialization and cleanup failures independently', () async {
    const broken = VfKey<Object>(qualifier: 'broken');
    const singleton = VfKey<Object>(qualifier: 'singleton');
    final pending = Completer<Object>();
    final lateError = Completer<Object>();
    final lateSingleton = Completer<Object>();
    final disposalEntered = Completer<void>();
    final disposalRelease = Completer<void>();
    final diagnostics = RecordingWriter();
    final results = <Object>[];
    final runtime = await VfRuntime.start(
      diagnostics: diagnostics,
      registrations: [
        VfRegistration.factory(
          resource,
          (_) => pending.future,
          dispose: (_) async {
            disposalEntered.complete();
            await disposalRelease.future;
            throw StateError('sensitive disposer detail');
          },
        ),
        VfRegistration.factory(broken, (_) => lateError.future),
        VfRegistration.singleton(
          singleton,
          (_) => lateSingleton.future,
          dispose: (_) {},
        ),
      ],
    );

    final child = runtime.root.openChild();
    final checks = [
      for (final key in [resource, broken, singleton])
        expectLater(
          child.resolve(key).then(results.add),
          throwsA(failure('cancelled')),
        ),
    ];
    final close = runtime.close();
    await close;
    await Future.wait(checks);
    expect(child.snapshot().pendingCreations, 2);
    expect(runtime.root.snapshot().pendingCreations, 1);

    final initReport = diagnostics.waitFor('late_initialization_failed');
    final cleanupReport = diagnostics.waitFor('late_cleanup_failed');
    final singletonReport = diagnostics.waitFor('late_result_disposed');
    lateError.completeError(StateError('sensitive initialization detail'));
    pending.complete(Object());
    lateSingleton.complete(Object());
    await disposalEntered.future;
    expect(child.snapshot().pendingCreations, 0);
    disposalRelease.complete();
    expect((await initReport)['code'], 'initialization_failed');
    expect((await cleanupReport)['code'], 'disposal_failed');
    await singletonReport;
    expect(runtime.root.snapshot().pendingCreations, 0);
    expect(results, isEmpty);
    expect(runtime.close(), same(close));
    await runtime.close();
    expect(diagnostics.events.toString(), isNot(contains('sensitive')));
  });

  test(
    'a cancelled creator cannot resume VF-managed lookup or acquisition',
    () async {
      const dependency = VfKey<int>();
      final unblock = Completer<void>();
      final resumed = Completer<void>();
      var dependencyCalls = 0;
      var signalCancelled = false;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.factory(dependency, (_) => ++dependencyCalls),
          VfRegistration.factory(resource, (context) async {
            await unblock.future;
            signalCancelled = context.cancellation.isCancelled;
            await expectLater(
              context.resolve(dependency),
              throwsA(failure('scope_closed')),
            );
            expect(
              () => context.own(Object(), dispose: (_) {}),
              throwsA(failure('cancelled')),
            );
            resumed.complete();
            return Object();
          }),
        ],
      );

      final request = expectLater(
        runtime.root.resolve(resource),
        throwsA(failure('cancelled')),
      );
      await runtime.close();
      await request;
      unblock.complete();
      await resumed.future;
      expect(signalCancelled, isTrue);
      expect(dependencyCalls, 0);
    },
  );

  test('factory acquisition is isolated and remains scoped to the effective requester', () async {
    const dependency = VfKey<Object>(qualifier: 'factory');
    const singleton = VfKey<Object>(qualifier: 'singleton');
    final invocations = <String>[];
    final disposed = <Object>[];
    final runtime = await VfRuntime.start(
      registrations: [
        VfRegistration.factory(dependency, (context) {
          invocations.add(context.scopeId);
          return Object();
        }, dispose: disposed.add),
        VfRegistration.singleton(
          singleton,
          (context) => context.resolve(dependency),
        ),
      ],
    );
    final left = runtime.root.openChild();
    final right = runtime.root.openChild();
    final rootOwned = await left.resolve(singleton);
    final leftOwned = await left.resolve(dependency);
    final secondLeftOwned = await left.resolve(dependency);
    final rightOwned = await right.resolve(dependency);
    expect({rootOwned, leftOwned, secondLeftOwned, rightOwned}, hasLength(4));
    expect(invocations, [runtime.root.id, left.id, left.id, right.id]);
    await left.close();
    expect(disposed, [secondLeftOwned, leftOwned]);
    expect(await right.resolve(singleton), same(rootOwned));
    await runtime.close();
    expect(disposed, [secondLeftOwned, leftOwned, rightOwned, rootOwned]);
  });

  test(
    'independent async factories can finish in the reverse request order',
    () async {
      final physical = [Completer<Object>(), Completer<Object>()];
      final disposed = <Object>[];
      var starts = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.factory(
            resource,
            (_) => physical[starts++].future,
            dispose: disposed.add,
          ),
        ],
      );
      final first = runtime.root.resolve(resource);
      final second = runtime.root.resolve(resource);
      final firstValue = Object();
      final secondValue = Object();
      physical[1].complete(secondValue);
      expect(await second, same(secondValue));
      physical[0].complete(firstValue);
      expect(await first, same(firstValue));
      await runtime.close();
      expect(disposed, [firstValue, secondValue]);
    },
  );

  test('failed attempts release their own acquisitions without releasing a borrowed singleton', () async {
    const local = VfKey<Object>(qualifier: 'local');
    const failing = VfKey<Object>(qualifier: 'failing');
    final disposed = <String>[];
    var starts = 0;
    final runtime = await VfRuntime.start(
      registrations: [
        VfRegistration.singleton(
          resource,
          (_) => Object(),
          dispose: (_) => disposed.add('borrowed'),
        ),
        VfRegistration.factory(
          local,
          (_) => Object(),
          dispose: (_) => disposed.add('factory'),
        ),
        VfRegistration.singleton(failing, (context) async {
          starts++;
          await context.resolve(resource);
          await context.resolve(local);
          context.own(Object(), dispose: (_) => disposed.add('local'));
          if (starts == 1) throw StateError('creator detail');
          return Object();
        }),
      ],
    );
    final root = runtime.root;
    final borrowed = await root.resolve(resource);
    await expectLater(
      root.resolve(failing),
      throwsA(failure('initialization_failed')),
    );
    expect(disposed, ['local', 'factory']);
    expect(await root.resolve(resource), same(borrowed));
    await root.resolve(failing);
    expect(starts, 2);
    await runtime.close();
    expect(disposed, ['local', 'factory', 'local', 'factory', 'borrowed']);
  });

  test(
    'close does not get ahead of an acquired resource in attempt rollback',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var calls = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.factory(resource, (context) {
            context.own(
              Object(),
              dispose: (_) {
                calls++;
                entered.complete();
                return release.future;
              },
            );
            throw StateError('start rollback');
          }),
        ],
      );
      final request = expectLater(
        runtime.root.resolve(resource),
        throwsA(failure('cancelled')),
      );
      await entered.future;
      final close = runtime.close();
      var finished = false;
      unawaited(close.then((_) => finished = true));
      await request;
      expect(finished, isFalse);
      release.complete();
      await close;
      expect(calls, 1);
    },
  );

  test('duplicate live and late results never dispose a previously claimed object twice', () async {
    final sameObject = Object();
    final late = Completer<Object>();
    final writer = RecordingWriter();
    var starts = 0;
    var disposals = 0;
    final runtime = await VfRuntime.start(
      diagnostics: writer,
      registrations: [
        VfRegistration.factory(resource, (_) {
          return ++starts < 3 ? sameObject : late.future;
        }, dispose: (_) => disposals++),
      ],
    );
    final child = runtime.root.openChild();
    expect(await runtime.root.resolve(resource), same(sameObject));
    await expectLater(
      child.resolve(resource),
      throwsA(failure('ownership_conflict')),
    );
    final cancelled = expectLater(
      child.resolve(resource),
      throwsA(failure('cancelled')),
    );
    await runtime.close();
    await cancelled;
    final report = writer.waitFor('late_ownership_conflict');
    late.complete(sameObject);
    await report;
    expect(disposals, 1);
  });

  test('caller-owned factories reject observed borrowing of scope-owned disposables', () async {
    const caller = VfKey<Object>(qualifier: 'caller');
    final runtime = await VfRuntime.start(
      registrations: [
        VfRegistration.singleton(resource, (_) => Object(), dispose: (_) {}),
        VfRegistration.factory(
          caller,
          (context) => context.resolve(resource),
          ownership: VfOwnership.caller,
          dispose: (_) {},
        ),
      ],
    );
    await expectLater(
      runtime.root.resolve(caller),
      throwsA(failure('invalid_lifetime')),
    );
    expect(runtime.root.snapshot().activeResourceCount, 1);
    await runtime.close();
  });
  test(
    'caller cancellation fences a creator before its signal callback runs',
    () async {
      const dependency = VfKey<int>();
      final release = Completer<void>();
      final checked = Completer<void>();
      final caller = VfCancellationSignal();
      var dependencyCalls = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.factory(dependency, (_) => ++dependencyCalls),
          VfRegistration.factory(resource, (context) async {
            await release.future;
            expect(
              () => context.own(Object(), dispose: (_) {}),
              throwsA(failure('cancelled')),
            );
            await expectLater(
              context.resolve(dependency),
              throwsA(failure('cancelled')),
            );
            checked.complete();
            return Object();
          }),
        ],
      );
      final cancelled = expectLater(
        runtime.root.resolve(resource, cancellation: caller),
        throwsA(failure('cancelled')),
      );
      release.complete();
      caller.cancel();
      await Future.wait([cancelled, checked.future]);
      expect(dependencyCalls, 0);
      await runtime.close();
    },
  );

  test(
    'a delivered caller-owned result can be explicitly transferred back to VF',
    () async {
      var discarded = 0;
      var disposed = 0;
      final value = Object();
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.factory(
            resource,
            (_) => value,
            ownership: VfOwnership.caller,
            dispose: (_) => discarded++,
          ),
        ],
      );
      expect(await runtime.root.resolve(resource), same(value));
      await expectLater(
        runtime.root.resolve(resource),
        throwsA(failure('ownership_conflict')),
      );
      final child = runtime.root.openChild();
      expect(child.own(value, dispose: (_) => disposed++), same(value));
      await runtime.close();
      expect(discarded, 0);
      expect(disposed, 1);
    },
  );
  test('a rejected nested factory acquisition finishes rollback before failure propagates', () async {
    const caller = VfKey<Object>(qualifier: 'caller');
    final entered = Completer<void>();
    final release = Completer<void>();
    final runtime = await VfRuntime.start(
      registrations: [
        VfRegistration.factory(
          resource,
          (_) => Object(),
          dispose: (_) {
            entered.complete();
            return release.future;
          },
        ),
        VfRegistration.factory(
          caller,
          (context) => context.resolve(resource),
          ownership: VfOwnership.caller,
        ),
      ],
    );
    final failureCheck = expectLater(
      runtime.root.resolve(caller),
      throwsA(failure('invalid_lifetime')),
    );
    var rejected = false;
    unawaited(failureCheck.then((_) => rejected = true));
    await entered.future;
    expect(rejected, isFalse);
    release.complete();
    await failureCheck;
    expect(runtime.root.snapshot().activeResourceCount, 0);
    await runtime.close();
  });
  test(
    'late cleanup may join a completed close without a reentrancy failure',
    () async {
      final pending = Completer<Object>();
      final writer = RecordingWriter();
      late VfRuntime runtime;
      runtime = await VfRuntime.start(
        diagnostics: writer,
        registrations: [
          VfRegistration.factory(
            resource,
            (_) => pending.future,
            dispose: (_) => runtime.close(),
          ),
        ],
      );
      final request = expectLater(
        runtime.root.resolve(resource),
        throwsA(failure('cancelled')),
      );
      await runtime.close();
      await request;
      final outcome = writer.waitFor('late_result_disposed');
      pending.complete(Object());
      await outcome;
    },
  );
}

final class RecordingWriter implements VfDiagnosticWriter {
  final events = <Map<String, Object?>>[];
  final _waiters = <String, Completer<Map<String, Object?>>>{};

  Future<Map<String, Object?>> waitFor(String operation) async {
    for (final event in events) {
      if (event['operation'] == operation) return event;
    }
    return (_waiters[operation] ??= Completer()).future;
  }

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
    final item = {...data, 'operation': operation, 'scopeId': scopeId};
    events.add(item);
    _waiters.remove(operation)?.complete(item);
  }
}
