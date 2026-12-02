import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

void main() {
  test(
    'canonical readiness can use only the declared state capability',
    () async {
      late VfScope owner;
      late VfController created;
      final phases = <String>[];
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          VfStateModule.declare(
            observe: (scope) =>
                (metadata) => phases.add(metadata.lifecycle),
          ),
          VfModule(
            'state-consumer',
            requiredCapabilities: {VfStateModule.capability},
            initialize: (context) async {
              final create = await context.require(VfStateModule.capability);
              owner = context.scope.openChild();
              created = await create(owner);
            },
          ),
        ],
      );
      addTearDown(runtime.close);
      expect(created.scope, same(owner));
      expect(created.isInitialized, isTrue);
      expect(phases, ['created', 'initializing', 'ready']);
      await owner.close();
      expect(created.isDisposed, isTrue);
      expect(owner.snapshot().disposals, 1);
      expect(phases, [
        'created',
        'initializing',
        'ready',
        'disposing',
        'disposed',
      ]);
    },
  );

  test('resolves an optional observer for the requesting scope', () async {
    final seen = <VfScope>[];
    final phases = <String>[];
    final observed = VfStateModule.declare(
      resolveObserver: (scope, _) async {
        seen.add(scope);
        return (_) =>
            (metadata) => phases.add(metadata.lifecycle);
      },
    );
    expect(
      observed.projectDescriptor().toJson(),
      VfStateModule.declare().projectDescriptor().toJson(),
    );
    final runtime = await VfRuntime.start(modules: [observed], target: 'web');
    addTearDown(runtime.close);
    final child = runtime.root.openChild();
    final create = await runtime.require(VfStateModule.capability);
    final controller = await create(child);
    expect(seen, [child]);
    expect(controller.isInitialized, isTrue);
    await child.close();
    expect(phases, [
      'created',
      'initializing',
      'ready',
      'disposing',
      'disposed',
    ]);
  });

  test(
    'cancelled observer resolution never initializes a controller',
    () async {
      final pending = Completer<VfControllerObserver?>();
      final resolving = Completer<void>();
      final observed = <String>[];
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          VfStateModule.declare(
            resolveObserver: (_, _) {
              resolving.complete();
              return pending.future;
            },
          ),
        ],
      );
      addTearDown(runtime.close);
      final scope = runtime.root.openChild();
      final result = scope.resolve(VfStateModule.controllerKey);
      final cancelled = expectLater(result, throwsA(isA<VfFailure>()));
      await resolving.future;
      final closing = scope.close();
      pending.complete(
        (_) =>
            (metadata) => observed.add(metadata.lifecycle),
      );
      await closing;
      await cancelled;
      expect(observed, isEmpty);
    },
  );

  test(
    'state projects the typed callable and keeps the existing controller key',
    () async {
      final module = VfStateModule.declare();
      final projected = module.projectDescriptor();
      final inert = VfProviderDescriptor.fromJson(projected.toJson());
      expect(inert.providerId, 'state');
      expect(inert.targets, unorderedEquals(VfTarget.values));
      expect(inert.provides, [(id: 'state', bindingId: 'state.factory')]);
      expect(inert.bindingIds, ['state.controller', 'state.factory']);
      expect(module.providedCapabilities, {
        VfStateModule.capability: VfStateModule.factoryKey,
      });
      expect(inert.toJson(), projected.toJson());
      expect(VfStateModule.controllerKey, const VfKey<VfController>());

      final runtime = await VfRuntime.start(modules: [module], target: 'web');
      addTearDown(runtime.close);
      final observation = runtime.observeCapability(VfStateModule.capability);
      expect(observation.providerId, inert.providerId);
      expect(observation.availability, VfCapabilityAvailability.available);
      expect(
        await runtime.require(VfStateModule.capability),
        same(runtime.root.find(VfStateModule.factoryKey)),
      );
    },
  );

  test(
    'the callable and existing key create controllers owned per request',
    () async {
      final updates = <VfScope, List<String>>{};
      final runtime = await VfRuntime.start(
        modules: [
          VfStateModule.declare(
            observe: (scope) => (metadata) {
              (updates[scope] ??= []).add(metadata.lifecycle);
            },
          ),
        ],
        target: 'web',
      );
      addTearDown(runtime.close);

      final create = await runtime.require(VfStateModule.capability);
      final left = runtime.root.openChild();
      final right = runtime.root.openChild();
      final first = await create(left);
      final second = await left.resolve(const VfKey<VfController>());
      final sibling = await create(right);

      expect(first, isNot(same(second)));
      expect(first.scope, same(left));
      expect(second.scope, same(left));
      expect(sibling.scope, same(right));
      expect(
        [first, second, sibling].map((value) => value.isInitialized),
        everyElement(isTrue),
      );
      expect(updates.keys, unorderedEquals([left, right]));

      await left.close();
      expect(first.lifecycle, VfControllerLifecycle.disposed);
      expect(second.lifecycle, VfControllerLifecycle.disposed);
      expect(first.cancellation.isCancelled, isTrue);
      expect(second.cancellation.isCancelled, isTrue);
      expect(left.snapshot().disposals, 2);
      expect(sibling.isActive, isTrue);
      expect(updates[left], [
        'created',
        'initializing',
        'ready',
        'created',
        'initializing',
        'ready',
        'disposing',
        'disposed',
        'disposing',
        'disposed',
      ]);
      await expectLater(create(left), throwsA(isA<VfFailure>()));

      await runtime.close();
      expect(sibling.lifecycle, VfControllerLifecycle.disposed);
      expect(right.snapshot().disposals, 1);
      expect(updates[right], [
        'created',
        'initializing',
        'ready',
        'disposing',
        'disposed',
      ]);
    },
  );
}
