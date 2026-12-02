import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

void main() {
  test(
    'admits synchronously before notifying observers or invoking the task',
    () async {
      final owner = VfController();
      addTearDown(owner.dispose);
      final first = Completer<void>();
      final inputs = <String>[];
      late Future<bool> taskReentry;
      late final VfOwnedAction<String> save;
      save = owner.ownedAction((input, _) {
        inputs.add(input);
        if (input != 'first') return Future<void>.value();
        taskReentry = save.run('task reentry');
        return first.future;
      });
      final ReadonlySignal<bool> busy = save.busy;
      final phases = <bool>[];
      late Future<bool> observerReentry;
      final stop = effect(() {
        final value = busy.value;
        phases.add(value);
        if (value && phases.length == 2) {
          observerReentry = save.run('observer reentry');
        }
      });
      addTearDown(stop);

      final pending = save.run('first');
      expect(busy.value, isTrue);
      expect(inputs, ['first']);
      expect(await observerReentry, isFalse);
      expect(await taskReentry, isFalse);
      expect(await save.run('duplicate'), isFalse);
      first.complete();
      expect(await pending, isTrue);
      expect(busy.value, isFalse);
      expect(await save.run('second'), isTrue);
      expect(inputs, ['first', 'second']);
      expect(phases, [false, true, false, true, false]);
    },
  );

  test(
    'active failures propagate and release admission without retry',
    () async {
      final owner = VfController();
      addTearDown(owner.dispose);
      final failure = StateError('save failed');
      final inputs = <int>[];
      final save = owner.ownedAction<int>((input, _) {
        inputs.add(input);
        if (input == 1) throw failure;
        if (input == 2) return Future<void>.error(failure);
        return Future<void>.value();
      });

      await expectLater(save.run(1), throwsA(same(failure)));
      expect(save.busy.value, isFalse);
      await expectLater(save.run(2), throwsA(same(failure)));
      expect(save.busy.value, isFalse);
      expect(await save.run(3), isTrue);
      expect(inputs, [1, 2, 3]);
    },
  );

  test(
    'scope retirement settles a held task and consumes its late failure',
    () async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final parent = runtime.root.openChild();
      final scope = parent.openChild();
      final owner = VfController.forRegistration(scope: scope);
      addTearDown(owner.dispose);
      final producer = Completer<void>();
      late VfCancellationSignal token;
      var calls = 0;
      final save = owner.ownedAction<int>((_, cancellation) {
        calls++;
        token = cancellation;
        return producer.future;
      });

      final pending = save.run(1);
      parent.closeAdmission();
      expect(owner.isDisposed, isFalse);
      expect(await save.run(2), isFalse);
      expect(await pending.timeout(const Duration(seconds: 1)), isFalse);
      expect(token.isCancelled, isTrue);
      expect(calls, 1);

      producer.completeError(StateError('late save failure'));
      await Future<void>.delayed(Duration.zero);
    },
  );

  test('manual disposal settles a held task before its late success', () async {
    final owner = VfController();
    addTearDown(owner.dispose);
    final producer = Completer<void>();
    late VfCancellationSignal token;
    final save = owner.ownedAction<String>((_, cancellation) {
      token = cancellation;
      return producer.future;
    });

    final pending = save.run('draft');
    await owner.dispose().timeout(const Duration(seconds: 1));
    expect(await pending.timeout(const Duration(seconds: 1)), isFalse);
    expect(token.isCancelled, isTrue);
    expect(await save.run('next draft'), isFalse);

    producer.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'retirement during the busy notification prevents task invocation',
    () async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final scope = runtime.root.openChild();
      final owner = VfController(scope: scope);
      var calls = 0;
      final save = owner.ownedAction<String>((_, _) async {
        calls++;
      });
      final stop = effect(() {
        if (save.busy.value) scope.closeAdmission();
      });
      addTearDown(stop);

      expect(await save.run('draft'), isFalse);
      expect(calls, 0);
    },
  );
}
