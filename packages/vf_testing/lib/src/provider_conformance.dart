import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'test_clock.dart';
import 'test_runtime.dart';

/// Drives an actual provider against two independent runtimes. Register a
/// fresh provider in [start] and use [observe] to read its public behavior.
Future<void> verifyVfProviderIsolation<T extends Object, S>({
  required VfKey<T> key,
  required Future<VfTestRuntime> Function(TestClock clock) start,
  required FutureOr<S> Function(T provider) observe,
  required FutureOr<void> Function(T provider) mutateFirst,
  required FutureOr<void> Function(T provider) verifyDisposed,
  required bool Function(S first, S second) equivalent,
}) async {
  VfTestRuntime? first;
  VfTestRuntime? second;
  try {
    first = await start(TestClock());
    second = await start(TestClock());
    final a = await first.resolve(key);
    final b = await second.resolve(key);
    if (identical(a, b)) {
      throw StateError('Provider instances are shared across runtimes.');
    }
    final baseline = await observe(b);
    await mutateFirst(a);
    if (!equivalent(baseline, await observe(b))) {
      throw StateError('The first runtime changed the second runtime.');
    }
    await first.close();
    await verifyDisposed(a);
    if (!equivalent(baseline, await observe(b))) {
      throw StateError('Closing one runtime affected the remaining runtime.');
    }
  } finally {
    try {
      await second?.close();
    } finally {
      if (first?.isOpen == true) await first?.close();
    }
  }
}

/// Proves a provider's public asynchronous read rejects a retired owner.
/// The caller controls completion order and can then exercise a live read.
Future<void> verifyVfStaleCancellation({
  required Future<void> Function(VfCancellationSignal owner) request,
  required Future<void> Function() entered,
  required void Function() release,
  required String failureCode,
}) async {
  final owner = VfCancellationSignal();
  final observed = Future<void>.sync(() => request(owner))
      .then<Object?>((_) => null, onError: (Object error) => error);
  try {
    await entered().timeout(const Duration(seconds: 5));
    owner.cancel();
    final error = await observed.timeout(const Duration(seconds: 5));
    if (error is! VfFailure || error.code != failureCode) {
      throw StateError(
        'The retired request did not report the expected typed failure.',
      );
    }
  } finally {
    release();
  }
}
