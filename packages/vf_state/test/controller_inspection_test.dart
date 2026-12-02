import 'package:flutter_test/flutter_test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

void main() {
  test(
    'registered route controller inherits the enabled state observer',
    () async {
      final key = const VfKey<VfController>(qualifier: 'fixture.controller');
      final samples = <VfControllerMetadata>[];
      final owners = <VfScope>[];
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          VfStateModule.declare(
            observe: (owner) {
              owners.add(owner);
              return samples.add;
            },
          ),
        ],
      );
      addTearDown(runtime.close);
      final child = runtime.root.openChild(
        registrations: [VfController.registration(key, (_) => VfController())],
      );
      final controller = await child.findAsync(key);
      await controller.initialize();
      final count = controller.ownSignal(0.obs);
      controller.updateIfActive(count, (previous) => previous + 1);
      expect(samples.last.writeCount, 1);
      expect(owners, [child]);
      await child.close();
      expect(samples.last.lifecycle, 'disposed');
    },
  );

  test(
    'opt-in reports lifecycle and owned counts without reading signals',
    () async {
      final runtime = await VfRuntime.start();
      final updates = <VfControllerMetadata>[];
      final controller = VfController(
        scope: runtime.root,
        observe: (scope) {
          expect(scope, same(runtime.root));
          return updates.add;
        },
      );
      var reads = 0;
      final signal = controller.ownSignal('synthetic-private-value'.obs);
      controller.ownComputed(vfComputed(() => ++reads));
      await controller.initialize();
      expect(updates.map((u) => u.lifecycle), [
        'created',
        'created',
        'created',
        'initializing',
        'ready',
      ]);
      expect(updates.last.signalCount, 1);
      expect(updates.last.computedCount, 1);
      signal.value = 'direct write';
      expect(updates.last.writeCount, 0);
      controller.writeIfActive(signal, 'next');
      controller.updateIfActive(signal, (s) => s);
      controller.mutateIfActive(signal, (_) {});
      expect(updates.last.writeCount, 3);
      await runtime.close();
      expect(controller.writeIfActive(signal, 'late'), isFalse);
      expect(updates.last.writeCount, 3);
      expect(updates.map((u) => u.lifecycle).skip(8), [
        'disposing',
        'disposed',
      ]);
      expect(reads, 0);
    },
  );

  test(
    'observer failures do not interrupt controller ownership or disposal',
    () async {
      final runtime = await VfRuntime.start();
      final controller = VfController(
        scope: runtime.root,
        observe: (_) =>
            (_) => throw StateError('observer'),
      );
      await controller.initialize();
      await runtime.close();
      expect(controller.lifecycle, VfControllerLifecycle.disposed);
    },
  );
}
