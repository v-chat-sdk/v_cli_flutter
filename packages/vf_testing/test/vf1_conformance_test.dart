import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_testing/vf_testing.dart';

final class _Clocked {
  _Clocked(this.clock);
  final TestClock clock;
  int changes = 0;
  bool disposed = false;
}

void main() {
  test(
    'public provider isolation observes owned teardown and independent clocks',
    () async {
      const key = VfKey<_Clocked>();
      await verifyVfProviderIsolation(
        key: key,
        start: (clock) => VfTestRuntime.start(
          registrations: [
            VfRegistration<_Clocked>.singleton(
              key,
              (_) => _Clocked(clock),
              dispose: (value) => value.disposed = true,
            ),
          ],
        ),
        observe: (provider) =>
            (count: provider.changes, time: provider.clock.now),
        mutateFirst: (provider) {
          provider.changes++;
          provider.clock.advance(const Duration(seconds: 1));
        },
        verifyDisposed: (provider) => expect(provider.disposed, isTrue),
        equivalent: (a, b) => a == b,
      );
    },
  );

  test(
    'public cancellation fixture reuses the actual scope resolver',
    () async {
      const key = VfKey<Object>();
      final started = Completer<void>();
      final completion = Completer<Object>();
      final runtime = await VfTestRuntime.start(
        registrations: [
          VfRegistration<Object>.singleton(key, (_) {
            started.complete();
            return completion.future;
          }),
        ],
      );
      addTearDown(runtime.close);
      await verifyVfStaleCancellation(
        request: (owner) async => runtime.resolve(key, cancellation: owner),
        entered: () => started.future,
        release: () => completion.complete(Object()),
        failureCode: 'cancelled',
      );
      expect(await runtime.resolve(key), isNotNull);
    },
  );
}
