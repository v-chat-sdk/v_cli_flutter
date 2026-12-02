import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

const service = VfKey<String>();
const qualified = VfKey<String>(qualifier: 'private-qualifier');
const ownerView = VfKey<({String value})>();

Matcher failure(String code) =>
    isA<VfFailure>().having((error) => error.code, 'code', code);

void main() {
  test(
    'logical cancellation fences the subtree before acquired cleanup',
    () async {
      final runtime = await VfRuntime.start(
        registrations: [VfRegistration.value(service, 'root')],
      );
      addTearDown(runtime.close);
      final parent = runtime.root.openChild();
      final child = parent.openChild();
      var disposed = false;
      child.own(Object(), dispose: (_) => disposed = true);

      parent.cancellation.cancel();
      expect(child.isOpen, isFalse);
      await expectLater(
        child.resolve(service),
        throwsA(failure('scope_closed')),
      );
      expect(disposed, isFalse);

      await parent.close();
      expect(disposed, isTrue);
      expect(await runtime.root.resolve(service), 'root');
    },
  );

  test(
    'qualified resolution and overrides follow the nearest visible scope',
    () async {
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.value(service, 'root'),
          VfRegistration.value(qualified, 'qualified root'),
          VfRegistration.singleton(ownerView, (context) async {
            return (value: await context.resolve(service));
          }),
        ],
      );
      final left = runtime.root.openChild(
        registrations: [
          VfRegistration.value(service, 'left', overrideInherited: true),
        ],
      );
      final right = runtime.root.openChild();
      final leaf = left.openChild();

      expect(await leaf.resolve(service), 'left');
      expect(await leaf.resolve(qualified), 'qualified root');
      expect(await right.resolve(service), 'root');
      expect(await leaf.resolve(ownerView), (value: 'root'));
      await runtime.close();
    },
  );

  test(
    'duplicates, implicit shadowing, and missing overrides are rejected',
    () async {
      final runtime = await VfRuntime.start(
        registrations: [VfRegistration.value(service, 'root')],
      );
      expect(
        () => runtime.root.openChild(
          registrations: [VfRegistration.value(service, 'implicit')],
        ),
        throwsA(failure('override_required')),
      );
      expect(
        () => runtime.root.openChild(
          registrations: [
            VfRegistration.value(qualified, 'absent', overrideInherited: true),
          ],
        ),
        throwsA(failure('override_missing')),
      );
      expect(
        () => runtime.root.openChild(
          registrations: [
            VfRegistration.value(service, 'first', overrideInherited: true),
            VfRegistration.value(service, 'second', overrideInherited: true),
          ],
        ),
        throwsA(failure('registration_duplicate')),
      );
      await runtime.close();
    },
  );
  test('an inherited factory reads the requesting overrides with its module identity', () async {
    const secret = VfKey<int>(qualifier: 'module-private');
    final runtime = await VfRuntime.start(
      registrations: [VfRegistration.value(service, 'root')],
      modules: [
        VfModule(
          'feature',
          registrations: [
            VfRegistration.value(secret, 7, modulePrivate: true),
            VfRegistration.factory(ownerView, (context) async {
              final current = await context.resolve(service);
              return (value: '$current-${await context.resolve(secret)}');
            }),
          ],
        ),
      ],
    );
    final child = runtime.root.openChild(
      registrations: [
        VfRegistration.value(service, 'child', overrideInherited: true),
      ],
    );
    expect(await child.resolve(ownerView), (value: 'child-7'));
    expect(await runtime.root.resolve(ownerView), (value: 'root-7'));
    await expectLater(
      child.resolve(secret),
      throwsA(failure('registration_missing')),
    );
    await runtime.close();
  });

  test('singleton creation cannot see a shorter-lived child binding', () async {
    const local = VfKey<int>();
    final runtime = await VfRuntime.start(
      registrations: [
        VfRegistration.singleton(ownerView, (context) async {
          return (value: '${await context.resolve(local)}');
        }),
      ],
    );
    final child = runtime.root.openChild(
      registrations: [VfRegistration.value(local, 1)],
    );
    await expectLater(
      child.resolve(ownerView),
      throwsA(failure('registration_missing')),
    );
    expect(await child.resolve(local), 1);
    await runtime.close();
  });

  test(
    'independent runtimes can select and close explicit overrides concurrently',
    () async {
      final runtimes = await Future.wait([
        for (var i = 0; i < 2; i++)
          VfRuntime.start(
            registrations: [VfRegistration.value(qualified, 'root-$i')],
          ),
      ]);
      final left = runtimes[0].root.openChild(
        registrations: [
          VfRegistration.value(qualified, 'left', overrideInherited: true),
        ],
      );
      final right = runtimes[1].root.openChild(
        registrations: [
          VfRegistration.value(qualified, 'right', overrideInherited: true),
        ],
      );
      expect(
        await Future.wait([left.resolve(qualified), right.resolve(qualified)]),
        ['left', 'right'],
      );
      await left.close();
      expect(await runtimes[0].root.resolve(qualified), 'root-0');
      expect(await right.resolve(qualified), 'right');
      await Future.wait(runtimes.map((runtime) => runtime.close()));
    },
  );

  test(
    'independently started singleton attempts detect a wait-for cycle',
    () async {
      const first = VfKey<Object>(qualifier: 'first');
      const second = VfKey<Object>(qualifier: 'second');
      final enter = Completer<void>();
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.singleton(first, (context) async {
            await enter.future;
            return context.resolve(second);
          }),
          VfRegistration.singleton(second, (context) async {
            await enter.future;
            return context.resolve(first);
          }),
        ],
      );
      final cycle = failure('resolution_cycle').havingContextPath();
      final one = expectLater(runtime.root.resolve(first), throwsA(cycle));
      final two = expectLater(runtime.root.resolve(second), throwsA(cycle));
      enter.complete();
      await Future.wait([one, two]);
      await runtime.close();
    },
  );

  test('recursive factories fail instead of starting a second copy', () async {
    final runtime = await VfRuntime.start(
      registrations: [
        VfRegistration.factory(service, (context) => context.resolve(service)),
      ],
    );
    await expectLater(
      runtime.root.resolve(service),
      throwsA(failure('resolution_cycle')),
    );
    await runtime.close();
  });

  test(
    'snapshot omits qualifiers and values and never resolves lazy bindings',
    () async {
      const lazy = VfKey<int>();
      const ordinary = VfKey<List<String>>();
      var lazyCalls = 0;
      final runtime = await VfRuntime.start(
        snapshotLimit: 3,
        registrations: [
          VfRegistration.value(qualified, 'secret-result'),
          VfRegistration.singleton(lazy, (_) => ++lazyCalls),
          VfRegistration.factory(ordinary, (_) => ['factory-secret']),
        ],
      );
      final child = runtime.root.openChild(
        registrations: [
          VfRegistration.value(
            qualified,
            'secret-override',
            overrideInherited: true,
          ),
        ],
      );
      expect(await child.resolve(qualified), 'secret-override');
      final first = child.snapshot();
      expect(first.registrations.first['overridesBindingId'], isNotNull);
      expect(first.recentResolutions.single['scopePath'], [child.id]);
      for (var i = 0; i < 15; i++) {
        expect(await child.resolve(ordinary), ['factory-secret']);
      }
      final snapshot = child.snapshot();
      expect(snapshot.creations, 15);
      expect(snapshot.activeResourceCount, 0);
      expect(snapshot.recentResolutions, hasLength(3));
      expect(snapshot.recentResolutions.last['scopePath'], [
        child.id,
        runtime.root.id,
      ]);
      expect(lazyCalls, 0);
      final json = jsonEncode([
        snapshot.registrations,
        snapshot.recentResolutions,
      ]);
      for (final secret in [
        'private-qualifier',
        'secret-result',
        'secret-override',
        'factory-secret',
      ]) {
        expect(json, isNot(contains(secret)));
      }
      await child.close();
      expect(child.snapshot().registrations.first['state'], 'closed');
      await runtime.close();
    },
  );
}

extension on Matcher {
  Matcher havingContextPath() => allOf(
    this,
    isA<VfFailure>().having(
      (error) => error.context['path'],
      'path',
      hasLength(3),
    ),
  );
}
