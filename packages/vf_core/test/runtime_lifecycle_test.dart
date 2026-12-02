import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'scope_resolution_test.dart' show failure;

void main() {
  test(
    'module readiness uses lexical order among eligible declarations',
    () async {
      final starts = <String>[];
      final runtime = await VfRuntime.start(
        modules: [
          VfModule(
            'a',
            dependencies: {'c'},
            initialize: (_) => starts.add('a'),
          ),
          VfModule('d', initialize: (_) => starts.add('d')),
          VfModule('b', initialize: (_) => starts.add('b')),
          VfModule('c', initialize: (_) => starts.add('c')),
        ],
      );
      expect(starts, ['b', 'c', 'a', 'd']);
      await runtime.close();
    },
  );

  test(
    'root close fences every child before awaiting a child disposer',
    () async {
      final runtime = await VfRuntime.start();
      final left = runtime.root.openChild();
      final right = runtime.root.openChild();
      final entered = Completer<void>();
      final released = Completer<void>();
      right.own(
        Object(),
        dispose: (_) {
          entered.complete();
          return released.future;
        },
      );
      final closing = runtime.close();
      expect(runtime.close(), same(closing));
      await entered.future;
      expect(() => left.openChild(), throwsA(failure('scope_closed')));
      expect(() => runtime.root.openChild(), throwsA(failure('scope_closed')));
      released.complete();
      await closing;
    },
  );
  test(
    'module and binding conflicts are rejected before running any callback',
    () async {
      var callbacks = 0;
      void initialize(VfResolution _) {
        callbacks++;
      }

      const binding = VfKey<int>();
      const navigation = VfCapability('navigation');
      final original = VfModule(
        'original',
        capabilities: [navigation],
        initialize: initialize,
      );
      VfModule replacement(String id) => VfModule(
        id,
        capabilities: [navigation],
        replaces: {'navigation': 'original'},
        initialize: initialize,
      );

      final cases = <(List<VfModule>, String)>[
        (
          [original, replacement('one'), replacement('two')],
          'capability_conflict',
        ),
        (
          [
            original,
            VfModule('duplicate', capabilities: [navigation]),
          ],
          'capability_conflict',
        ),
        (
          [
            original,
            VfModule('missing', dependencies: {'other'}),
          ],
          'module_missing',
        ),
        (
          [
            VfModule('left', dependencies: {'right'}, initialize: initialize),
            VfModule('right', dependencies: {'left'}, initialize: initialize),
          ],
          'module_cycle',
        ),
        (
          [
            VfModule(
              'one',
              registrations: [VfRegistration.value(binding, 1)],
              initialize: initialize,
            ),
            VfModule(
              'two',
              registrations: [VfRegistration.value(binding, 2)],
              initialize: initialize,
            ),
          ],
          'registration_duplicate',
        ),
      ];
      for (final (modules, code) in cases) {
        await expectLater(
          VfRuntime.start(modules: modules),
          throwsA(failure(code)),
        );
      }
      expect(callbacks, 0);
    },
  );

  test('explicit capability replacement and required capabilities determine readiness', () async {
    const capability = VfCapability('navigation', targets: {'test'});
    final starts = <String>[];
    final modules = [
      VfModule(
        'original',
        capabilities: [capability],
        initialize: (_) => starts.add('original'),
      ),
      VfModule(
        'replacement',
        capabilities: [capability],
        replaces: {'navigation': 'original'},
        initialize: (_) => starts.add('replacement'),
      ),
      VfModule(
        'dependent',
        requiresCapabilities: {'navigation'},
        initialize: (_) => starts.add('dependent'),
      ),
    ];
    final runtime = await VfRuntime.start(modules: modules, target: 'test');
    expect(starts, ['replacement', 'dependent']);
    await runtime.close();
    await expectLater(
      VfRuntime.start(modules: modules, target: 'unsupported'),
      throwsA(failure('capability_unsupported')),
    );
    await expectLater(
      VfRuntime.start(
        modules: modules,
        disabledModules: {'original', 'replacement'},
      ),
      throwsA(failure('capability_missing')),
    );
  });

  test(
    'startup awaits readiness and rolls back only the acquired resources',
    () async {
      const completed = VfKey<Object>(qualifier: 'transferred');
      const external = VfKey<Object>(qualifier: 'external');
      final sequence = <String>[];
      final entered = Completer<void>();
      final fail = Completer<void>();
      final stopped = Completer<void>();
      final boot = VfRuntime.start(
        registrations: [
          VfRegistration.value(
            completed,
            Object(),
            ownership: VfOwnership.scope,
            dispose: (_) => sequence.add('transferred'),
          ),
          VfRegistration.value(external, Object()),
        ],
        modules: [
          VfModule(
            'a',
            initialize: (context) {
              context.own(
                Object(),
                dispose: (_) {
                  sequence.add('required');
                  stopped.complete();
                  throw StateError('shutdown secret');
                },
              );
            },
          ),
          VfModule(
            'b',
            dependencies: {'a'},
            initialize: (context) async {
              context.own(
                Object(),
                dispose: (_) {
                  sequence.add('partial');
                  throw StateError('rollback secret');
                },
              );
              entered.complete();
              await fail.future;
              throw StateError('startup secret');
            },
          ),
          VfModule(
            'c',
            dependencies: {'b'},
            initialize: (_) => sequence.add('unstarted'),
          ),
        ],
      );
      final failureResult = expectLater(
        boot,
        throwsA(
          isA<VfFailure>()
              .having((error) => error.code, 'primary', 'initialization_failed')
              .having(
                (error) => error.context['rollbackFailures'],
                'attempt rollback',
                hasLength(1),
              )
              .having(
                (error) => error.context['shutdownFailures'],
                'runtime rollback',
                hasLength(1),
              )
              .having(
                (error) => error.context.toString(),
                'safe context',
                isNot(contains('secret')),
              ),
        ),
      );
      await entered.future;
      expect(sequence, isEmpty);
      fail.complete();
      await stopped.future;
      await failureResult;
      expect(sequence, ['partial', 'required', 'transferred']);
    },
  );

  test(
    'concurrent close awaits dependents and continues after cleanup fails',
    () async {
      const basis = VfKey<Object>(qualifier: 'basis');
      const dependent = VfKey<Object>(qualifier: 'dependent');
      final steps = <String>[];
      final entered = Completer<void>();
      final release = Completer<void>();
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.singleton(
            basis,
            (_) => Object(),
            dispose: (_) => steps.add('dependency'),
          ),
          VfRegistration.singleton(
            dependent,
            (context) async {
              await context.resolve(basis);
              return Object();
            },
            dispose: (_) async {
              steps.add('dependent-start');
              entered.complete();
              await release.future;
              steps.add('dependent-fail');
              throw StateError('private disposer text');
            },
          ),
        ],
      );
      await runtime.root.resolve(dependent);
      runtime.root.own(Object(), dispose: (_) => steps.add('independent'));
      final child = runtime.root.openChild();
      child.own(Object(), dispose: (_) => steps.add('child'));

      final close = runtime.close();
      final concurrent = runtime.root.close();
      expect(concurrent, same(close));
      final result = expectLater(
        close,
        throwsA(
          isA<VfFailure>()
              .having((error) => error.code, 'code', 'cleanup_failed')
              .having(
                (error) => error.context['failures'],
                'failures',
                hasLength(1),
              )
              .having(
                (error) => error.context.toString(),
                'safe context',
                isNot(contains('private')),
              ),
        ),
      );
      await entered.future;
      expect(steps, ['child', 'independent', 'dependent-start']);
      release.complete();
      await result;
      expect(steps, [
        'child',
        'independent',
        'dependent-start',
        'dependent-fail',
        'dependency',
      ]);
      expect(runtime.close(), same(close));
    },
  );

  for (final separateZone in [false, true]) {
    test(
      'nested close aggregates disposer failures (separate zone: $separateZone)',
      () async {
        final runtime = await VfRuntime.start(snapshotLimit: 8);
        final root = runtime.root;
        final sibling = root.openChild();
        final branch = root.openChild();
        final child = branch.openChild();
        final childStarted = Completer<void>();
        final releaseChild = Completer<void>();
        final rootStarted = Completer<void>();
        final releaseRoot = Completer<void>();
        final steps = <String>[];
        final zoneErrors = <Object>[];

        child.own(Object(), dispose: (_) => steps.add('child survivor'));
        child.own(
          Object(),
          dispose: (_) async {
            steps.add('child failing');
            childStarted.complete();
            await releaseChild.future;
            throw StateError('private child disposer details');
          },
        );
        branch.own(Object(), dispose: (_) => steps.add('branch survivor'));
        sibling.own(Object(), dispose: (_) => steps.add('sibling survivor'));
        root.own(
          Object(),
          dispose: (_) async {
            steps.add('root survivor');
            rootStarted.complete();
            await releaseRoot.future;
          },
        );
        root.own(
          Object(),
          dispose: (_) {
            steps.add('root failing');
            throw StateError('private root disposer details');
          },
        );
        final childResource = child.snapshot().resources.last;
        final rootResource = root.snapshot().resources.last;

        var rootSettled = false;
        final observedRoot = root.whenClosed.then((_) {
          rootSettled = true;
          expect(root.snapshot().state, 'closed');
          expect(root.snapshot().activeResourceCount, 0);
          expect(root.snapshot().disposals, 2);
          expect(root.snapshotTree().scopes.map((scope) => scope['scopeId']), [
            root.id,
          ]);
        });
        final observedChild = child.whenClosed.then((_) => child.snapshot());

        Future<Object?> capture(Future<void> close) => close.then<Object?>(
          (_) => null,
          onError: (Object error, StackTrace _) => error,
        );

        Future<Object?>? childResult;
        if (separateZone) {
          runZonedGuarded(() {
            final closing = child.close();
            expect(child.close(), same(closing));
            childResult = capture(closing);
          }, (error, _) => zoneErrors.add(error));
          await childStarted.future;
        }
        final closing = root.close();
        expect(runtime.close(), same(closing));
        final result = capture(closing);
        await childStarted.future;
        expect(steps, ['child failing']);
        expect(rootSettled, isFalse);
        releaseChild.complete();

        // An early failure should show its error instead of waiting for a
        // disposer that the broken close path never gets to run.
        final first = await Future.any<Object?>([
          rootStarted.future.then((_) => null),
          result,
        ]).timeout(const Duration(seconds: 2));
        expect(first, isNull);
        expect(rootSettled, isFalse);
        expect(root.snapshot().state, 'closing');
        final childSnapshot = await observedChild;
        expect(childSnapshot.state, 'closed');
        expect(childSnapshot.activeResourceCount, 0);
        expect(childSnapshot.disposals, 2);
        expect(childSnapshot.disposalFailures, 1);
        if (childResult case final childClose?) {
          expect(await childClose, failure('cleanup_failed'));
        }
        expect(steps, [
          'child failing',
          'child survivor',
          'branch survivor',
          'sibling survivor',
          'root failing',
          'root survivor',
        ]);
        expect(branch.snapshot().activeResourceCount, 0);
        expect(sibling.snapshot().activeResourceCount, 0);
        releaseRoot.complete();
        final error = await result;
        expect(error, failure('cleanup_failed'));
        final causes = (error as VfFailure).context['failures'];
        expect(causes, isA<List<Map<String, Object?>>>());
        expect(causes, [
          {
            'code': 'disposal_failed',
            'scopeId': child.id,
            'resourceId': childResource,
          },
          {
            'code': 'disposal_failed',
            'scopeId': root.id,
            'resourceId': rootResource,
          },
        ]);
        expect(() => (causes as List).clear(), throwsUnsupportedError);
        await observedRoot;
        expect(rootSettled, isTrue);
        expect(zoneErrors, isEmpty);
      },
    );
  }

  test(
    'a disposer receives an already-closing sibling failure across error zones',
    () async {
      final runtime = await VfRuntime.start(snapshotLimit: 8);
      final root = runtime.root;
      final failing = root.openChild();
      final waiting = root.openChild();
      final failingStarted = Completer<void>();
      final waitingStarted = Completer<void>();
      final releaseFailure = Completer<void>();
      final receivedByDisposer = Completer<VfFailure>();
      final uncaught = <Object>[];
      final cleanups = <String>[];

      failing.own(
        Object(),
        dispose: (_) => cleanups.add('failing sibling survivor'),
      );
      failing.own(
        Object(),
        dispose: (_) async {
          failingStarted.complete();
          await releaseFailure.future;
          await expectLater(
            waiting.close(),
            throwsA(failure('close_dependency_cycle')),
          );
          throw StateError('private sibling disposer details');
        },
      );
      waiting.own(
        Object(),
        dispose: (_) => cleanups.add('waiting sibling survivor'),
      );
      waiting.own(
        Object(),
        dispose: (_) async {
          await expectLater(
            waiting.close(),
            throwsA(failure('close_reentrant')),
          );
          waitingStarted.complete();
          try {
            await failing.close();
          } on VfFailure catch (error) {
            receivedByDisposer.complete(error);
            rethrow;
          }
        },
      );
      root.own(Object(), dispose: (_) => cleanups.add('root survivor'));

      final failingResource = failing.snapshot().resources.last;
      final waitingResource = waiting.snapshot().resources.last;

      Future<Object?> capture(Future<void> close) => close.then<Object?>(
        (_) => null,
        onError: (Object error, StackTrace _) => error,
      );

      final original = runZonedGuarded(() {
        final close = failing.close();
        expect(failing.close(), same(close));
        expect(runZoned(failing.close), same(close));
        return (close: close, result: capture(close));
      }, (error, _) => uncaught.add(error))!;

      await failingStarted.future;
      final closingRoot = runtime.close();
      expect(root.close(), same(closingRoot));
      final rootResult = capture(closingRoot);
      await waitingStarted.future;
      final foreignClose = failing.close();
      expect(failing.close(), same(foreignClose));
      expect(runZoned(failing.close), same(foreignClose));
      final foreignResult = capture(foreignClose);
      releaseFailure.complete();

      final originalError = await original.result;
      expect(originalError, failure('cleanup_failed'));
      final rootError = await rootResult.timeout(const Duration(seconds: 2));
      expect(rootError, failure('cleanup_failed'));
      expect(foreignClose, isNot(same(original.close)));
      expect(failing.close(), same(foreignClose));
      expect(await foreignResult, same(originalError));
      expect(await receivedByDisposer.future, same(originalError));

      final causes = (rootError as VfFailure).context['failures'];
      expect(causes, [
        {
          'code': 'disposal_failed',
          'scopeId': waiting.id,
          'resourceId': waitingResource,
          'causeCode': 'cleanup_failed',
        },
        {
          'code': 'disposal_failed',
          'scopeId': failing.id,
          'resourceId': failingResource,
        },
      ]);
      expect(cleanups, [
        'failing sibling survivor',
        'waiting sibling survivor',
        'root survivor',
      ]);
      for (final scope in [failing, waiting, root]) {
        await scope.whenClosed;
        expect(scope.snapshot().state, 'closed');
        expect(scope.snapshot().activeResourceCount, 0);
      }
      expect(uncaught, isEmpty);
    },
  );

  test(
    'disposers cannot await their own or an ancestor close after suspension',
    () async {
      final runtime = await VfRuntime.start();
      final child = runtime.root.openChild();
      final entered = Completer<void>();
      final resume = Completer<void>();
      child.own(
        Object(),
        dispose: (_) async {
          entered.complete();
          await resume.future;
          await expectLater(child.close(), throwsA(failure('close_reentrant')));
          await expectLater(
            runtime.close(),
            throwsA(failure('close_reentrant')),
          );
        },
      );
      final closing = child.close();
      await entered.future;
      expect(child.close(), same(closing));
      resume.complete();
      await closing;
      expect(runtime.root.isOpen, isTrue);
      await runtime.close();
    },
  );

  test('a throwing diagnostic observer cannot veto readiness, resolution, or close', () async {
    const key = VfKey<int>();
    final runtime = await VfRuntime.start(
      diagnostics: ThrowingWriter(),
      registrations: [VfRegistration.value(key, 7)],
      modules: [VfModule('ready', initialize: (_) {})],
    );
    expect(await runtime.root.resolve(key), 7);
    await runtime.close();
  });
  test(
    'a disposer can close another already fenced subtree without stalling root',
    () async {
      final runtime = await VfRuntime.start();
      final left = runtime.root.openChild();
      final right = runtime.root.openChild();
      final steps = <String>[];
      left.own(Object(), dispose: (_) => steps.add('left'));
      right.own(
        Object(),
        dispose: (_) async {
          steps.add('right-start');
          expect(left.cancellation.isCancelled, isTrue);
          await left.close();
          steps.add('right-end');
        },
      );
      await runtime.close();
      expect(steps, ['right-start', 'left', 'right-end']);
    },
  );

  test(
    'an optional capability for another target does not prevent startup',
    () async {
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          VfModule(
            'navigation',
            capabilities: [
              const VfCapability('navigation'),
              const VfCapability('native-gesture', targets: {'android'}),
            ],
          ),
        ],
      );
      await runtime.close();
    },
  );
}

final class ThrowingWriter implements VfDiagnosticWriter {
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
    if (operation == 'module_ready') throw StateError('sync observer failure');
    scheduleMicrotask(() => throw StateError('async observer failure'));
  }
}
