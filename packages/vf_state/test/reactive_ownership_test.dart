import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signals_flutter/signals_flutter.dart'
    show SignalEffectException;
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/src/vf_controller.dart' show VfControllerCleanup;
import 'package:vf_state/vf_state.dart';

void main() {
  testWidgets('two first-mount map projections isolate key rebuilds', (
    tester,
  ) async {
    var watched = 0;
    var unwatched = 0;
    final fields = mapSignal<String, String?>(
      {'b': 'B'},
      options: MapSignalOptions(
        watched: () => watched++,
        unwatched: () => unwatched++,
      ),
    );
    final builds = {'a': 0, 'b': 0};
    final selections = {'a': 0, 'b': 0};
    Widget view() => Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          for (final key in builds.keys)
            VfWatch.select(
              source: fields,
              select: (map) {
                selections[key] = selections[key]! + 1;
                return (present: map.containsKey(key), value: map[key]);
              },
              builder: (_, field) {
                builds[key] = builds[key]! + 1;
                return Text('$key:${field.present}:${field.value}');
              },
            ),
        ],
      ),
    );

    await tester.pumpWidget(view());
    expect(builds, {'a': 1, 'b': 1});
    expect(selections, {'a': 1, 'b': 1});
    expect(find.text('a:false:null'), findsOneWidget);

    fields['unrelated'] = 'other';
    await tester.pump();
    expect(builds, {'a': 1, 'b': 1});
    expect(selections, {'a': 2, 'b': 2});

    fields['a'] = null;
    await tester.pump();
    expect(builds, {'a': 2, 'b': 1});
    expect(find.text('a:true:null'), findsOneWidget);
    fields['a'] = null;
    await tester.pump();
    expect(builds, {'a': 2, 'b': 1});
    fields.remove('a');
    await tester.pump();
    expect(builds, {'a': 3, 'b': 1});
    expect(find.text('a:false:null'), findsOneWidget);
    fields['b'] = 'new';
    await tester.pump();
    expect(builds, {'a': 3, 'b': 2});
    expect(find.text('b:true:new'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    expect((watched, unwatched), (1, 1));
    await tester.pumpWidget(view());
    expect(builds, {'a': 4, 'b': 3});
    fields['unrelated'] = 'again';
    await tester.pump();
    expect(builds, {'a': 4, 'b': 3});
    await tester.pumpWidget(const SizedBox.shrink());
    expect((watched, unwatched), (2, 2));
    fields.dispose();
  });

  testWidgets('selector exchanges equal but distinct signal sources', (
    tester,
  ) async {
    final backing = {'key': 1};
    var oldDetached = 0;
    var newDetached = 0;
    final first = mapSignal<String, int>(
      backing,
      options: MapSignalOptions(unwatched: () => oldDetached++),
    );
    final second = mapSignal<String, int>(
      backing,
      options: MapSignalOptions(
        watched: () => first.value = {'key': 99},
        unwatched: () => newDetached++,
      ),
    );
    expect(first == second, isTrue);

    int? selectKey(Map<String, int> map) => map['key'];
    int? selectOther(Map<String, int> map) => map['other'];

    var builds = 0;
    Widget view(
      ReadonlySignal<Map<String, int>> source,
      int? Function(Map<String, int>) select,
    ) => Directionality(
      textDirection: TextDirection.ltr,
      child: VfWatch.select(
        source: source,
        select: select,
        builder: (_, value) {
          builds++;
          return Text('$value');
        },
      ),
    );

    await tester.pumpWidget(view(first, selectKey));
    await tester.pumpWidget(view(second, selectKey));
    expect(oldDetached, 1);
    expect(builds, 2);
    expect(find.text('1'), findsOneWidget);
    first.value = {'key': 2};
    await tester.pump();
    expect(builds, 2);
    second.value = {'key': 3, 'other': 4};
    await tester.pump();
    expect(builds, 3);
    expect(find.text('3'), findsOneWidget);
    await tester.pumpWidget(view(second, selectOther));
    expect(newDetached, 0);
    expect(find.text('4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(newDetached, 1);
    first.dispose();
    second.dispose();
  });

  test('list, set and map snapshot self-aliases before batched writes', () {
    final list = listSignal([1, 2, 3]);
    final set = setSignal({1, 2, 3});
    final map = mapSignal({'a': 1, 'b': 2, 'c': 3});
    final trace = <(List<int>, Set<int>, Map<String, int>)>[];
    final stop = effect(() {
      trace.add((list.value, set.value, map.value));
    });

    batch(() {
      list.replaceAll(list.where((item) => item.isOdd));
      set.replaceAll(set.where((item) => item.isOdd));
      map.replaceAll(map.entries.where((entry) => entry.value.isOdd));
    });
    expect(trace.length, 2);
    expect(trace.first.$1, [1, 2, 3]);
    expect(trace.first.$2, {1, 2, 3});
    expect(trace.first.$3, {'a': 1, 'b': 2, 'c': 3});
    expect(list.value, [1, 3]);
    expect(set.value, {1, 3});
    expect(map.value, {'a': 1, 'c': 3});

    Iterable<T> throwing<T>(T first) sync* {
      yield first;
      throw StateError('iteration failed');
    }

    expect(() => list.replaceAll(throwing(4)), throwsStateError);
    expect(() => set.replaceAll(throwing(4)), throwsStateError);
    expect(
      () => map.replaceAll(throwing(const MapEntry('z', 4))),
      throwsStateError,
    );
    expect(identical(list.value, trace.last.$1), isTrue);
    expect(identical(set.value, trace.last.$2), isTrue);
    expect(identical(map.value, trace.last.$3), isTrue);
    list.replaceAll([1, 3]);
    set.replaceAll({1, 3});
    map.replaceAll(const [MapEntry('a', 1), MapEntry('c', 3)]);
    expect(trace.length, 2);
    stop();
    list.dispose();
    set.dispose();
    map.dispose();
  });

  test('native computed equality and batch suppress intermediate effects', () {
    final source = 2.obs;
    final isEven = vfComputed(() => source.value.isEven);
    final trace = <bool>[];
    final stop = effect(() => trace.add(isEven.value));
    source.value = 4;
    batch(() {
      source.value = 5;
      source.value = 6;
    });
    expect(trace, [true]);
    batch(() {
      source.value = 8;
      source.value = 9;
    });
    expect(trace, [true, false]);
    stop();
    isEven.dispose();
    source.dispose();
  });

  test(
    'owned bridge detaches at zero and resumes with live current data',
    () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      var watched = 0;
      var unwatched = 0;
      final source = owner.ownSignal(
        signal<int>(
          1,
          options: SignalOptions<int>(
            watched: () => watched++,
            unwatched: () => unwatched++,
          ),
        ),
      );
      final stream = owner.ownedSignalStream(source);
      final first = <int>[];
      final second = <int>[];

      final one = stream.listen(first.add);
      final two = stream.listen(second.add);
      source.value = 2;
      await _turn();
      expect(first, [1, 2]);
      expect(second, [1, 2]);
      expect((watched, unwatched), (1, 0));

      await one.cancel();
      source.value = 3;
      await _turn();
      expect(first, [1, 2]);
      expect(second, [1, 2, 3]);
      expect((watched, unwatched), (1, 0));
      await two.cancel();
      expect((watched, unwatched), (1, 1));

      source.value = 4;
      expect(source.disposed, isFalse);
      final resumed = <int>[];
      final done = Completer<void>();
      stream.listen(resumed.add, onDone: done.complete);
      await _turn();
      expect(resumed, [4]);
      expect((watched, unwatched), (2, 1));

      source.value = 5; // Already buffered when owner admission is closed.
      scope.closeAdmission();
      await done.future;
      expect(resumed, [4]);
      expect((watched, unwatched), (2, 2));
      expect(source.disposed, isFalse);
      await stream.drain<void>();
      await scope.close();
      expect(source.disposed, isTrue);
      expect(scope.snapshot().activeResourceCount, 0);
      await runtime.close();
    },
  );

  test(
    'owned stream fences queued data, error and done across replacement',
    () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      final release = Completer<void>();
      final old = _RetainedStream<int>(cancelWith: release.future);
      final skipped = _RetainedStream<int>();
      final current = _RetainedStream<int>();
      addTearDown(old.dispose);
      addTearDown(skipped.dispose);
      addTearDown(current.dispose);
      final data = <int>[];
      final errors = <Object>[];
      var done = 0;
      final slot = owner.ownedSubscription<int>(
        (value) {
          data.add(value);
          if (value == 3) scope.closeAdmission();
        },
        onError: (error, _) => errors.add(error),
        onDone: () => done++,
      );

      await slot.replace(old);
      await slot.replace(old);
      expect(old.listenCount, 1);
      old.data(1);
      final olderReplacement = slot.replace(skipped);
      final newerReplacement = slot.replace(current);
      await _turn();
      expect(old.cancelCount, 1);
      expect(current.listenCount, 0);
      old.data(90);
      old.error(StateError('stale'));
      old.done();
      release.complete();
      await Future.wait([olderReplacement, newerReplacement]);
      expect(skipped.listenCount, 0);
      expect(current.listenCount, 1);
      final liveError = StateError('live');
      current.error(liveError);
      current.data(2);
      current.data(3);
      current.data(4);
      current.done();
      await scope.close();

      expect(data, [1, 2, 3]);
      expect(errors, [liveError]);
      expect(done, 0);
      expect(current.cancelCount, 1);
      await slot.close();
      expect(current.cancelCount, 1);
      expect(scope.snapshot().activeResourceCount, 0);
      await runtime.close();
    },
  );

  test('an active slot can replace again after failing to cancel the previous source', () async {
    final owner = VfController();
    final release = Completer<void>();
    final original = _RetainedStream<int>(cancelWith: release.future);
    final rejected = _RetainedStream<int>();
    final recovered = _RetainedStream<int>();
    final delivered = <int>[];
    final slot = owner.ownedSubscription<int>(delivered.add);
    await slot.replace(original);
    final failure = StateError('active native cancellation failed');
    final failedReplace = expectLater(
      slot.replace(rejected),
      throwsA(same(failure)),
    );
    await _turn();
    expect(original.cancelCount, 1);
    expect(rejected.listenCount, 0);
    release.completeError(failure);
    await failedReplace;
    expect(owner.isActive, isTrue);

    await slot.replace(recovered);
    original.data(99);
    recovered.data(7);
    await owner.dispose();

    expect(rejected.listenCount, 0);
    expect(delivered, [7]);
    expect(original.cancelCount, 1);
    expect(recovered.cancelCount, 1);
  });

  test(
    'successfully closed subscription handles return registrations to baseline',
    () async {
      final owner = VfController();
      final baseline = owner.debugDisposerCount;
      final countsAfterClose = <int>[];
      for (var iteration = 0; iteration < 4; iteration++) {
        final bound = owner.ownedSubscription<int>((_) {});
        final unbound = owner.ownedSubscription<int>((_) {});
        expect(owner.debugDisposerCount, baseline + 2);
        final source = _RetainedStream<int>();

        await bound.replace(source);
        await bound.close();
        await bound.close();
        await unbound.close();
        expect(source.cancelCount, 1);
        await source.dispose();
        countsAfterClose.add(owner.debugDisposerCount);
      }
      await owner.dispose();

      expect(countsAfterClose, List.filled(4, baseline));
    },
  );

  test(
    'subscription owner reports one native close failure in acquisition order',
    () async {
      final owner = VfController();
      final failure = StateError('native subscription cancellation failed');
      final trace = <String>[];
      final source = StreamController<int>(
        onCancel: () {
          trace.add('subscription');
          return Future<void>.error(failure);
        },
      );
      owner.ownDisposer(() => trace.add('oldest'));
      final slot = owner.ownedSubscription<int>(
        (_) => fail('retired data delivered'),
      );
      await slot.replace(source.stream);
      final entered = Completer<void>();
      final proceed = Completer<void>();
      owner.ownDisposer(() async {
        trace.add('newest');
        entered.complete();
        await proceed.future;
      });

      final outcome = expectLater(
        owner.dispose(),
        throwsA(
          isA<VfFailure>()
              .having(
                (failure) => failure.code,
                'code',
                'controller_dispose_failed',
              )
              .having(
                (failure) => failure.context['errorCount'],
                'disposer errors',
                1,
              ),
        ),
      );
      await entered.future;
      await _turn();
      final traceWhileNewestHeld = List<String>.of(trace);
      proceed.complete();
      await outcome;
      await expectLater(slot.close(), throwsA(same(failure)));

      expect(traceWhileNewestHeld, ['newest']);
      expect(trace, ['newest', 'subscription', 'oldest']);
      expect(owner.debugDisposerCount, 0);
    },
  );

  test(
    'controller reports a subscription close failure from another error zone',
    () async {
      final owner = VfController();
      final hookError = StateError('cross-zone subscription cleanup');
      final uncaught = <Object>[];
      Object? closeError;
      late VfOwnedSubscription<int> slot;
      await runZonedGuarded(() async {
        slot = owner.ownedSubscription<int>((_) {});
        final source = StreamController<int>(
          onCancel: () => Future<void>.error(hookError),
        );
        await slot.replace(source.stream);
        try {
          await slot.close();
        } catch (error) {
          closeError = error;
        }
      }, (error, _) => uncaught.add(error))!;

      expect(closeError, same(hookError));
      await expectLater(
        slot.close().timeout(const Duration(milliseconds: 300)),
        throwsA(same(hookError)),
      );
      await expectLater(
        owner.dispose().timeout(const Duration(milliseconds: 200)),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.context['errorCount'],
            'disposer errors',
            1,
          ),
        ),
      );
      expect(uncaught, isEmpty);
    },
  );

  for (final (operation, delayedOwner, fails) in [
    ('replacement', false, true),
    ('stale attach', false, true),
    ('explicit close', false, true),
    ('replacement', true, true),
    ('stale attach', true, true),
    ('replacement', true, false),
    ('stale attach', true, false),
  ]) {
    final result = fails ? 'failure' : 'success';
    final timing = delayedOwner
        ? 'before its owner disposer'
        : 'while its owner waits';
    test('cross-zone $operation cleanup $result $timing', () async {
      final duringAttach = operation == 'stale attach';
      final explicitClose = operation == 'explicit close';
      final owner = VfController();
      final parentZone = Zone.current;
      final slot = owner.ownedSubscription<int>(
        (_) => fail('retired data delivered'),
      );
      final newerEntered = Completer<void>();
      final releaseNewer = Completer<void>();
      var newerFinished = false;
      if (delayedOwner) {
        owner.ownDisposer(() async {
          newerEntered.complete();
          await releaseNewer.future;
          newerFinished = true;
        });
      }
      final nativeFailure = StateError('held native cancellation failed');
      final nativeStack = StackTrace.fromString(
        'controlled native cancellation stack',
      );
      final uncaught = <Object>[];
      final cancelStarted = Completer<void>();
      late Completer<void> releaseCancel;
      late Zone nativeCancelZone;
      late Future<void> disposal;
      var nativeCancelCount = 0;
      var nextListens = 0;
      final next = StreamController<int>(onListen: () => nextListens++);
      final source = StreamController<int>(
        onListen: duringAttach
            ? () {
                // Retire synchronously before listen returns its subscription.
                disposal = parentZone.run(owner.dispose);
              }
            : null,
        onCancel: () {
          nativeCancelCount++;
          nativeCancelZone = Zone.current;
          releaseCancel = Completer<void>();
          cancelStarted.complete();
          return releaseCancel.future;
        },
      );
      if (!duringAttach) await slot.replace(source.stream);

      late Zone initiatingZone;
      Zone? initiatingErrorZone;
      Object? initiatingError;
      StackTrace? initiatingStack;
      final initiated = runZonedGuarded(() async {
        initiatingZone = Zone.current;
        try {
          if (explicitClose) {
            await slot.close();
          } else {
            await slot.replace(duringAttach ? source.stream : next.stream);
          }
        } catch (error, stackTrace) {
          initiatingErrorZone = Zone.current;
          initiatingError = error;
          initiatingStack = stackTrace;
        }
      }, (error, _) => uncaught.add(error))!;
      const bounded = Duration(milliseconds: 300);
      await cancelStarted.future.timeout(bounded);
      Zone? joinedCloseZone;
      Object? joinedCloseError;
      final joinedClose = explicitClose
          ? slot.close().then<void>(
              (_) {},
              onError: (Object error, StackTrace _) {
                joinedCloseZone = Zone.current;
                joinedCloseError = error;
              },
            )
          : null;
      if (!duringAttach) disposal = owner.dispose();

      Zone? disposedIn;
      Object? disposeError;
      final reported = disposal.then<void>(
        (_) {},
        onError: (Object error, StackTrace _) {
          disposedIn = Zone.current;
          disposeError = error;
        },
      );
      if (delayedOwner) await newerEntered.future.timeout(bounded);
      await _turn();
      expect(owner.lifecycle, VfControllerLifecycle.disposing);
      expect(owner.debugDisposerCount, 0);
      expect(nativeCancelZone, same(initiatingZone));
      initiatingZone.run(() {
        if (fails) {
          releaseCancel.completeError(nativeFailure, nativeStack);
        } else {
          releaseCancel.complete();
        }
      });

      try {
        // The initiating operation clears its transient wait before the
        // controller can reach the slot in the reverse-order snapshot.
        await initiated.timeout(bounded);
        if (delayedOwner) {
          expect(newerFinished, isFalse);
          expect(owner.lifecycle, VfControllerLifecycle.disposing);
        }
      } finally {
        if (delayedOwner) releaseNewer.complete();
      }
      await reported.timeout(
        bounded,
        onTimeout: () {
          fail(
            'Owner disposal stayed pending after native cancellation failed.',
          );
        },
      );
      if (joinedClose != null) {
        await joinedClose.timeout(
          bounded,
          onTimeout: () {
            fail(
              'The second close stayed pending after native cancellation failed.',
            );
          },
        );
        expect(joinedCloseZone, same(parentZone));
        expect(joinedCloseError, same(nativeFailure));
      }
      if (fails) {
        expect(initiatingErrorZone, same(initiatingZone));
        expect(initiatingError, same(nativeFailure));
        expect(initiatingStack.toString(), nativeStack.toString());
        expect(
          disposeError,
          isA<VfFailure>()
              .having(
                (failure) => failure.code,
                'code',
                'controller_dispose_failed',
              )
              .having(
                (failure) => failure.context['errorCount'],
                'disposer errors',
                1,
              ),
        );
        expect(disposedIn, same(parentZone));
        Object? repeatedCloseError;
        StackTrace? repeatedCloseStack;
        try {
          await slot.close();
        } catch (error, stackTrace) {
          repeatedCloseError = error;
          repeatedCloseStack = stackTrace;
        }
        expect(repeatedCloseError, same(nativeFailure));
        expect(repeatedCloseStack.toString(), nativeStack.toString());
      } else {
        expect(initiatingError, isNull);
        expect(disposeError, isNull);
        await slot.close();
      }
      if (delayedOwner) expect(newerFinished, isTrue);
      expect(owner.dispose(), same(disposal));
      expect(owner.lifecycle, VfControllerLifecycle.disposed);
      expect(nativeCancelCount, 1);
      expect(nextListens, 0);
      expect(uncaught, isEmpty);
    });
  }

  test('stream close waits for cleanup when called inside onListen', () async {
    final owner = VfController();
    final slot = owner.ownedSubscription<int>((_) => fail('closed delivery'));
    final release = Completer<void>();
    var canceled = 0;
    var closed = false;
    final source = StreamController<int>();
    source.onListen = () {
      unawaited(slot.close().then((_) => closed = true));
    };
    source.onCancel = () {
      canceled++;
      return release.future;
    };

    final attaching = slot.replace(source.stream);
    await _turn();
    final closedBeforeCleanup = closed;
    expect(canceled, 1);
    release.complete();
    await attaching;
    await slot.close();
    await source.close();
    await owner.dispose();
    expect(closedBeforeCleanup, isFalse);
    expect(closed, isTrue);
  });

  test(
    'bridge handles listeners joining from both native lifecycle hooks',
    () async {
      final owner = VfController();
      final observerBaseline = <String>[];
      final joined = <int>[];
      final resumed = <int>[];
      final done = Completer<void>();
      late Stream<int> bridge;
      late StreamSubscription<int> joinedSubscription;
      var hasJoined = false;
      var hasResumed = false;
      final value = owner.ownSignal(
        signal<int>(
          1,
          options: SignalOptions<int>(
            watched: () {
              observerBaseline.add('watched');
              if (!hasJoined) {
                hasJoined = true;
                joinedSubscription = bridge.listen(joined.add);
              }
            },
            unwatched: () {
              observerBaseline.add('unwatched');
              if (!hasResumed) {
                hasResumed = true;
                bridge.listen(resumed.add, onDone: done.complete);
              }
            },
          ),
        ),
      );
      bridge = owner.ownedSignalStream(value);
      final first = <int>[];
      final mainSubscription = bridge.listen(first.add);
      await _turn();
      final firstDeliveries = List<int>.of(joined);
      await joinedSubscription.cancel();
      await mainSubscription.cancel();
      value.value = 2;
      await _turn();
      final resumedDeliveries = List<int>.of(resumed);
      final retirement = owner.dispose();
      await retirement;
      await _turn();

      expect(first, [1]);
      expect(firstDeliveries, [1]);
      expect(resumedDeliveries, [1, 2]);
      expect(done.isCompleted, isTrue);
      expect(observerBaseline, [
        'watched',
        'unwatched',
        'watched',
        'unwatched',
      ]);
    },
  );

  test(
    'bridge rejoining during computed teardown observes both dependencies',
    () async {
      final owner = VfController();
      final reopened = <int>[];
      final lifecycle = <String>[];
      late Stream<int> bridge;
      StreamSubscription<int>? rejoined;
      var shouldRejoin = true;
      final first = owner.ownSignal(
        signal<int>(
          1,
          options: SignalOptions<int>(
            watched: () => lifecycle.add('watch first'),
            unwatched: () {
              lifecycle.add('unwatch first');
              if (!shouldRejoin) return;
              shouldRejoin = false;
              rejoined = bridge.listen(reopened.add);
            },
          ),
        ),
      );
      final remaining = owner.ownSignal(
        signal<int>(
          10,
          options: SignalOptions<int>(
            watched: () => lifecycle.add('watch remaining'),
            unwatched: () => lifecycle.add('unwatch remaining'),
          ),
        ),
      );
      final source = owner.ownComputed(
        computed(() => first.value + remaining.value),
      );
      bridge = owner.ownedSignalStream(source);
      final original = <int>[];
      final listener = bridge.listen(original.add);

      await _turn();
      expect(original, [11]);
      await listener.cancel();
      remaining.value = 20;
      await _turn();
      final afterRemaining = List<int>.of(reopened);
      first.value = 2;
      await _turn();
      await rejoined?.cancel();
      await owner.dispose();

      expect(afterRemaining, [11, 21]);
      expect(reopened, [11, 21, 22]);
      expect(lifecycle, [
        'watch first',
        'watch remaining',
        'unwatch first',
        'unwatch remaining',
        'watch first',
        'watch remaining',
        'unwatch first',
        'unwatch remaining',
      ]);
    },
  );

  test(
    'bridge retirement closes listeners despite throwing unwatched',
    () async {
      final zoneErrors = <Object>[];
      final hookError = StateError('bridge unwatched failed');
      final result = await runZonedGuarded(() async {
        final owner = VfController();
        var unwatchCount = 0;
        final source = owner.ownSignal(
          signal<int>(
            1,
            options: SignalOptions<int>(
              unwatched: () {
                unwatchCount++;
                throw hookError;
              },
            ),
          ),
        );
        final events = <int>[];
        final streamErrors = <Object>[];
        var done = 0;
        final stream = owner.ownedSignalStream(source);
        final subscriptions = [
          for (var i = 0; i < 2; i++)
            stream.listen(
              events.add,
              onError: streamErrors.add,
              onDone: () => done++,
            ),
        ];
        await _turn();
        source.value = 2;
        owner.cancellation.cancel();
        await _turn();
        final doneAtRetirement = done;
        Object? disposeError;
        try {
          await owner.dispose();
        } catch (error) {
          disposeError = error;
        }
        await _turn();
        await Future.wait(
          subscriptions.map((subscription) => subscription.cancel()),
        );
        return (
          events,
          streamErrors,
          doneAtRetirement,
          unwatchCount,
          disposeError,
        );
      }, (error, _) => zoneErrors.add(error))!;

      expect(result.$1, [1, 1]);
      expect(result.$2, isEmpty);
      expect(result.$3, 2);
      expect(result.$4, 1);
      expect(zoneErrors, isEmpty);
      expect(
        result.$5,
        isA<VfFailure>()
            .having(
              (failure) => failure.code,
              'code',
              'controller_dispose_failed',
            )
            .having(
              (failure) => failure.context['errorCount'],
              'disposer errors',
              1,
            ),
      );
    },
  );

  test(
    'bridge last cancel preserves a concurrent retirement cleanup failure',
    () async {
      final owner = VfController();
      final source = owner.ownSignal(
        signal<int>(
          1,
          options: SignalOptions<int>(
            unwatched: () => throw StateError('native teardown failed'),
          ),
        ),
      );
      final listener = owner.ownedSignalStream(source).listen((_) {});
      final canceled = Completer<void>();
      owner.cancellation.onCancel(() {
        canceled.complete(listener.cancel());
      });

      owner.cancellation.cancel();
      await canceled.future;
      await expectLater(
        owner.dispose(),
        throwsA(
          isA<VfFailure>()
              .having(
                (failure) => failure.code,
                'code',
                'controller_dispose_failed',
              )
              .having(
                (failure) => failure.context['errorCount'],
                'disposer errors',
                1,
              ),
        ),
      );
    },
  );

  test(
    'retirement owns a last-cancel failure before cancellation notifications',
    () async {
      final owner = VfController();
      var unwatchCount = 0;
      final source = owner.ownSignal(
        signal<int>(
          1,
          options: SignalOptions<int>(
            unwatched: () {
              unwatchCount++;
              throw StateError('native teardown failed');
            },
          ),
        ),
      );
      final streamErrors = <Object>[];
      final listener = owner
          .ownedSignalStream(source)
          .listen((_) {}, onError: streamErrors.add);
      final activeCount = owner.debugDisposerCount;

      owner.cancellation.cancel();
      final cancellation = listener.cancel();
      Object? cancelError;
      try {
        await cancellation;
      } catch (error) {
        cancelError = error;
      }
      expect(owner.debugDisposerCount, activeCount);
      Object? disposeError;
      try {
        await owner.dispose();
      } catch (error) {
        disposeError = error;
      }

      expect(cancelError, isNull);
      expect(streamErrors, isEmpty);
      expect(unwatchCount, 1);
      expect(
        disposeError,
        isA<VfFailure>()
            .having(
              (failure) => failure.code,
              'code',
              'controller_dispose_failed',
            )
            .having(
              (failure) => failure.context['errorCount'],
              'disposer errors',
              1,
            ),
      );
      expect(owner.debugDisposerCount, 0);
    },
  );

  test('bridge stops return registrations to baseline across restarts and new bridges', () async {
    final owner = VfController();
    final source = owner.ownSignal(0.obs);
    final baseline = owner.debugDisposerCount;
    final sameBridge = owner.ownedSignalStream(source);
    final countsAfterStop = <int>[];
    for (var iteration = 0; iteration < 4; iteration++) {
      final same = sameBridge.listen((_) {});
      final another = owner.ownedSignalStream(source).listen((_) {});
      expect(owner.debugDisposerCount, baseline + 2);
      await same.cancel();
      await another.cancel();
      countsAfterStop.add(owner.debugDisposerCount);
    }
    source.value = 1;
    final values = <int>[];
    final live = sameBridge.listen(values.add);
    source.value = 2;
    await _turn();
    await live.cancel();
    await owner.dispose();

    expect(values, [1, 2]);
    expect(countsAfterStop, List.filled(4, baseline));
  });

  test(
    'stopped and externally cancelled timed reactions release registrations',
    () async {
      final owner = VfController();
      final source = owner.ownSignal(0.obs);
      final baseline = owner.debugDisposerCount;
      final countsAfterStop = <int>[];
      const interval = Duration(milliseconds: 10);
      for (var iteration = 1; iteration <= 4; iteration++) {
        final external = VfCancellationSignal();
        final stopDebounce = owner.watchDebounced(
          source,
          interval,
          (_) {},
          cancellation: external,
        );
        late EffectCleanup stopThrottle;
        stopThrottle = owner.watchThrottled(
          source,
          interval,
          (_) => stopThrottle(),
        );
        source.value = iteration;
        if (iteration.isEven) {
          external.cancel();
        } else {
          stopDebounce();
        }
        await _turn();
        countsAfterStop.add(owner.debugDisposerCount);
      }
      await owner.dispose();

      expect(countsAfterStop, List.filled(4, baseline));
    },
  );

  test('restart owns cleanup in reverse acquisition order', () async {
    final owner = VfController();
    final order = <String>[];
    final bridgeSource = owner.ownSignal(
      signal<int>(
        0,
        options: SignalOptions<int>(unwatched: () => order.add('bridge')),
      ),
    );
    final timedSource = owner.ownSignal(
      signal<int>(
        0,
        options: SignalOptions<int>(unwatched: () => order.add('timed')),
      ),
    );
    owner.ownDisposer(() => order.add('before'));
    final bridge = owner.ownedSignalStream(bridgeSource);
    final old = bridge.listen((_) {});
    await old.cancel();
    expect(order, ['bridge']);
    order.clear();
    owner.ownDisposer(() => order.add('between'));
    final done = Completer<void>();
    bridge.listen((_) {}, onDone: done.complete);
    owner.watchDebounced(timedSource, Duration.zero, (_) {});
    owner.ownDisposer(() => order.add('after'));

    await owner.dispose();
    await done.future;

    expect(order, ['after', 'timed', 'bridge', 'between', 'before']);
  });

  test(
    'releasing a snapshotted registration skips it without reordering cleanup',
    () async {
      final owner = VfController();
      final trace = <String>[];
      owner.ownDisposer(() => trace.add('oldest'));
      final skip = owner.registerReactionCleanup(() => trace.add('released'));
      final retained = owner.registerReactionCleanup(
        () => trace.add('original'),
      );
      final entered = Completer<void>();
      final proceed = Completer<void>();
      owner.ownDisposer(() async {
        trace.add('newest');
        entered.complete();
        await proceed.future;
      });

      final closed = owner.dispose();
      await entered.future;
      skip.release();
      skip.release();
      skip.replace(() => trace.add('replaced after release'));
      retained.replace(() => trace.add('replacement'));
      proceed.complete();
      await closed;

      expect(trace, ['newest', 'replacement', 'oldest']);
      expect(owner.debugDisposerCount, 0);
    },
  );

  for (final deferred in [false, true]) {
    testWidgets(
      'manual debounce stop fences ${deferred ? 'deferred' : 'timer'} delivery when unwatched throws',
      (tester) async {
        final owner = VfController();
        final failure = StateError('timed unwatched failed');
        var unwatchCount = 0;
        final scheduled = <VoidCallback>[];
        final values = <int>[];
        const delay = Duration(milliseconds: 10);
        final source = owner.ownSignal(
          signal<int>(
            0,
            options: SignalOptions<int>(
              unwatched: () {
                unwatchCount++;
                throw failure;
              },
            ),
          ),
        );
        final stop = owner.watchDebounced(
          source,
          delay,
          values.add,
          dispatch: deferred ? scheduled.add : null,
        );

        source.value = 1;
        if (deferred) {
          await tester.pump(delay);
          expect(scheduled, hasLength(1));
        }
        expect(stop, throwsA(same(failure)));
        stop();
        for (final deliver in scheduled) {
          deliver();
        }
        await tester.pump(delay);
        await owner.dispose();

        expect(values, isEmpty);
        expect(unwatchCount, 1);
      },
    );
  }

  testWidgets(
    'debounce delivers latest nullable value and stops during a callback',
    (tester) async {
      final owner = VfController();
      final source = owner.ownSignal(signal<int?>(0));
      final observed = <int?>[];
      const delay = Duration(milliseconds: 10);
      const half = Duration(milliseconds: 5);
      late EffectCleanup stop;
      stop = owner.watchDebounced(source, delay, (value) {
        observed.add(value);
        source.value = 10; // Reentrantly queues a new timer before stopping.
        stop();
      });

      source.value = 1;
      await tester.pump(half);
      source.value = null;
      await tester.pump(half);
      expect(observed, isEmpty);
      await tester.pump(half);
      expect(observed, [null]);
      source.value = 11;
      await tester.pump(delay);
      expect(observed, [null]);
      await owner.dispose();
    },
  );

  testWidgets(
    'an owned debounce can clear its set and stops delivering on retirement',
    (tester) async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      final selected = owner.ownSignal(setSignal<String>({}));
      final observed = <Set<String>>[];
      const delay = Duration(milliseconds: 10);
      owner.watchDebounced(selected, delay, (value) {
        observed.add({...value});
        if (value.isNotEmpty) selected.replaceAll(const <String>[]);
      });

      selected.add('selected');
      await tester.pump(delay);
      expect(observed, [
        {'selected'},
      ]);
      expect(selected.value, isEmpty);

      await tester.pump(delay);
      expect(observed, [
        {'selected'},
        <String>{},
      ]);
      await tester.pump(const Duration(milliseconds: 30));
      expect(observed, hasLength(2));

      selected.add('pending');
      scope.closeAdmission();
      await tester.pump(delay);
      expect(observed, hasLength(2));
      await scope.close();
      expect(scope.snapshot().activeResourceCount, 0);
    },
  );

  testWidgets(
    'delayed callbacks fence external cancellation and sibling retirement',
    (tester) async {
      final runtime = await VfRuntime.start();
      final retiredScope = runtime.root.openChild();
      final liveScope = runtime.root.openChild();
      final retired = VfController(scope: retiredScope);
      final live = VfController(scope: liveScope);
      final source = 0.obs;
      final admitted = <int>[];
      final external = VfCancellationSignal();
      final externalRuns = <int>[];
      const delay = Duration(milliseconds: 10);

      retired.watchDebounced(
        source,
        delay,
        (_) => fail('retired callback ran'),
      );
      live.watchDebounced(source, delay, (value) {
        admitted.add(value);
        external.cancel();
      });
      live.watchDebounced(
        source,
        delay,
        externalRuns.add,
        cancellation: external,
      );

      source.value = 1;
      retiredScope.closeAdmission();
      await tester.pump(delay);
      expect(admitted, [1]);
      expect(externalRuns, isEmpty);
      expect(liveScope.isOpen, isTrue);
      await retiredScope.close();
      expect(retiredScope.snapshot().activeResourceCount, 0);
      await runtime.close();
      expect(liveScope.snapshot().activeResourceCount, 0);
      source.dispose();
    },
  );

  testWidgets(
    'throttle leads by default and fences a trailing callback that retires scope',
    (tester) async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      var watched = 0;
      var unwatched = 0;
      final source = signal(
        0,
        options: SignalOptions<int>(
          watched: () => watched++,
          unwatched: () => unwatched++,
        ),
      );
      final defaults = <int>[];
      final trailing = <int>[];
      const window = Duration(milliseconds: 10);
      owner.watchThrottled(source, window, defaults.add);
      owner.watchThrottled(source, window, (value) {
        trailing.add(value);
        if (value == 3) {
          source.value = 4; // New trailing work is queued before retirement.
          scope.closeAdmission();
        }
      }, trailing: true);

      source.value = 1;
      source.value = 2;
      source.value = 3;
      expect(defaults, [1]);
      expect(trailing, [1]);
      await tester.pump(window);
      expect(trailing, [1, 3]);
      source.value = 5;
      await tester.pump(window);
      // The default watcher opened its next window on the write that
      // occurred before admission closed.
      expect(defaults, [1, 4]);
      expect(trailing, [1, 3]);
      expect((watched, unwatched), (1, 1));
      await scope.close();
      expect(scope.snapshot().activeResourceCount, 0);
      source.dispose();
      await runtime.close();
    },
  );

  testWidgets('deferred reactions recheck ownership at a Flutter frame', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final liveScope = runtime.root.openChild();
    final retiringScope = runtime.root.openChild();
    final live = VfController(scope: liveScope);
    final retiring = VfController(scope: retiringScope);
    final source = 0.obs;
    final readyForFrame = <VoidCallback>[];
    final delivered = <(String, int)>[];
    const interval = Duration(milliseconds: 10);

    live.watchDebounced(
      source,
      interval,
      (value) => delivered.add(('live', value)),
      dispatch: readyForFrame.add,
    );
    retiring.watchThrottled(
      source,
      interval,
      (value) => delivered.add(('retired', value)),
      dispatch: readyForFrame.add,
    );
    final stop = live.watchDebounced(
      source,
      interval,
      (value) => delivered.add(('stopped', value)),
      dispatch: readyForFrame.add,
    );

    source.value = 1;
    await tester.pump(interval);
    expect(readyForFrame, hasLength(3));
    expect(delivered, isEmpty);
    stop();
    retiringScope.closeAdmission();
    var frameCallbacks = 0;
    for (final callback in readyForFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        frameCallbacks++;
        callback();
        callback();
      });
    }
    tester.binding.scheduleFrame();
    await tester.pump();
    expect(frameCallbacks, 3);
    expect(delivered, [('live', 1)]);
    await runtime.close();
    expect(liveScope.snapshot().activeResourceCount, 0);
    expect(retiringScope.snapshot().activeResourceCount, 0);
    source.dispose();
  });

  testWidgets('leading throttle stops or cancels inside a callback', (
    tester,
  ) async {
    final owner = VfController();
    final source = owner.ownSignal(0.obs);
    final unrelated = owner.ownSignal(0.obs);
    final manual = <int>[];
    final canceled = <int>[];
    final cancellation = VfCancellationSignal();
    const window = Duration(milliseconds: 10);

    late EffectCleanup stop;
    stop = owner.watchThrottled(source, window, (value) {
      manual.add(value);
      stop();
    });
    owner.watchThrottled(
      source,
      window,
      (value) {
        canceled.add(value);
        cancellation.cancel();
      },
      cancellation: cancellation,
      trailing: true,
    );
    final isolated = <int>[];
    owner.watchThrottled(source, window, (_) => isolated.add(unrelated.value));

    source.value = 1;
    source.value = 2;
    await tester.pump(window);
    unrelated.value = 5;
    expect(isolated, [0]);
    expect(manual, [1]);
    expect(canceled, [1]);
    await owner.dispose();
  });

  test(
    'owned async state handles refresh, latest-wins, failure and retry',
    () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      final results = owner.ownedAsyncState<int?>();
      expect(results.state.value.isLoading, isTrue);
      expect(await results.retry(), isFalse);
      expect(await results.runLatest((_) async => null), isTrue);
      expect(results.state.value.hasValue, isTrue);
      expect(results.state.value.requireValue, isNull);

      final superseded = Completer<int?>();
      late VfCancellationSignal firstToken;
      final old = results.runLatest((token) {
        firstToken = token;
        return superseded.future;
      });
      expect(results.state.value.isRefreshing, isTrue);
      expect(results.state.value.requireValue, isNull);
      expect(await results.runLatest((_) async => null), isTrue);
      expect(firstToken.isCancelled, isTrue);
      expect(await old, isFalse);
      expect(results.state.value.isLoading, isFalse);
      superseded.completeError(StateError('late failure'));
      await _turn();

      final failure = StateError('retryable');
      var attempts = 0;
      final retryResult = Completer<int?>();
      expect(
        await results.runLatest((_) {
          if (++attempts == 1) throw failure;
          return retryResult.future;
        }),
        isFalse,
      );
      expect(results.state.value, isA<AsyncError<int?>>());
      expect(results.state.value.error, same(failure));
      final retry = results.retry();
      expect(results.state.value.isRefreshing, isTrue);
      expect(results.state.value.error, same(failure));
      retryResult.complete(7);
      expect(await retry, isTrue);
      expect(results.state.value.requireValue, 7);

      final held = Completer<int?>();
      final states = <AsyncState<int?>>[];
      final stop = results.state.subscribe(states.add);
      final pending = results.runLatest((_) => held.future);
      expect(states.length, 2);
      scope.closeAdmission();
      expect(await pending, isFalse);
      held.complete(42);
      await _turn();
      expect(states.length, 2);
      expect(await results.retry(), isFalse);
      stop();
      await scope.close();
      expect(results.state.disposed, isTrue);
      expect(scope.snapshot().activeResourceCount, 0);
      await runtime.close();
    },
  );

  test(
    'async loading observer can retire its owner before the producer starts',
    () async {
      final runtime = await VfRuntime.start();
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      final results = owner.ownedAsyncState<int>();
      await results.runLatest((_) async => 1);
      final stop = results.state.subscribe((state) {
        if (state.isRefreshing) scope.closeAdmission();
      });
      expect(
        await results.runLatest((_) async {
          fail('the producer was started after retirement');
        }),
        isFalse,
      );
      expect(results.state.value.requireValue, 1);
      stop();
      await scope.close();
      await runtime.close();
    },
  );

  test(
    'an async state observer error remains separate from producer failure',
    () async {
      final owner = VfController();
      final results = owner.ownedAsyncState<int>();
      final observerError = StateError('observer failed');
      final stop = results.state.subscribe((state) {
        if (state.hasValue) throw observerError;
      });

      await expectLater(
        results.runLatest((_) async => 1),
        throwsA(
          isA<SignalEffectException>().having(
            (failure) => failure.error,
            'cause',
            same(observerError),
          ),
        ),
      );
      expect(results.state.value.requireValue, 1);
      stop();
      await owner.dispose();
    },
  );

  test('async timeout publishes a typed error and ignores late data', () async {
    final owner = VfController();
    final results = owner.ownedAsyncState<int>();
    final held = Completer<int>();
    late VfCancellationSignal producer;
    final published = await results.runLatest((token) {
      producer = token;
      return held.future;
    }, timeout: Duration.zero);
    expect(published, isFalse);
    expect(producer.isCancelled, isTrue);
    expect(results.state.value.error, isA<TimeoutException>());
    held.complete(5);
    await _turn();
    expect(results.state.value.error, isA<TimeoutException>());
    await owner.dispose();
  });
  test(
    'throttle self-stop keeps sibling effects live when unwatched throws',
    () async {
      final owner = VfController();
      final source = owner.ownSignal(
        signal<int>(
          0,
          options: SignalOptions<int>(
            unwatched: () => throw StateError('native teardown failed'),
          ),
        ),
      );
      final sibling = 0.obs;
      final siblingValues = <int>[];
      final stopSibling = effect(() => siblingValues.add(sibling.value));
      final delivered = <int>[];
      late EffectCleanup stop;
      stop = owner.watchThrottled(source, const Duration(milliseconds: 10), (
        value,
      ) {
        delivered.add(value);
        stop();
      });

      Object? writeError;
      try {
        source.value = 1;
      } catch (error) {
        writeError = error;
      }
      await _turn();
      source.value = 2;
      sibling.value = 1;
      Object? disposeError;
      try {
        await owner.dispose();
      } catch (error) {
        disposeError = error;
      }
      stopSibling();
      sibling.dispose();

      expect(writeError, isNull);
      expect(delivered, [1]);
      expect(siblingValues, [0, 1]);
      expect(
        disposeError,
        isA<VfFailure>()
            .having(
              (failure) => failure.code,
              'code',
              'controller_dispose_failed',
            )
            .having(
              (failure) => failure.context['errorCount'],
              'disposer errors',
              1,
            ),
      );
    },
  );
  test(
    'controller reports a timed self-stop failure from another error zone',
    () async {
      final owner = VfController();
      final source = owner.ownSignal(
        signal<int>(
          0,
          options: SignalOptions<int>(
            unwatched: () => throw StateError('cross-zone timed cleanup'),
          ),
        ),
      );
      late EffectCleanup stop;
      stop = owner.watchThrottled(source, Duration.zero, (_) => stop());
      final uncaught = <Object>[];

      runZonedGuarded(
        () => source.value = 1,
        (error, _) => uncaught.add(error),
      );
      await _turn();
      await expectLater(
        owner.dispose().timeout(const Duration(milliseconds: 200)),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.context['errorCount'],
            'disposer errors',
            1,
          ),
        ),
      );
      expect(uncaught, isEmpty);
    },
  );
}

Future<void> _turn() => Future<void>.delayed(Duration.zero);

/// Captures delivery callbacks so tests can emulate already queued work
/// escaping cancellation while tracking the real subscription's cleanup.
final class _RetainedStream<T> extends Stream<T> {
  _RetainedStream({Future<void>? cancelWith})
    : _controller = StreamController<T>() {
    _controller.onCancel = () {
      cancelCount++;
      return cancelWith;
    };
  }

  final StreamController<T> _controller;
  int listenCount = 0;
  int cancelCount = 0;
  late void Function(T) data;
  late void Function(Object) error;
  late void Function() done;

  @override
  StreamSubscription<T> listen(
    void Function(T)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    listenCount++;
    data = onData!;
    error = (value) => (onError! as void Function(Object, StackTrace))(
      value,
      StackTrace.current,
    );
    done = onDone!;
    return _controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  Future<void> dispose() async {
    if (listenCount == 0) return;
    await _controller.close();
  }
}
