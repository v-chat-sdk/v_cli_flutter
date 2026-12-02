import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';

const session = VfDiagnosticIdentity(
  appId: 'demo',
  environment: 'dev',
  instanceId: 'instance-1',
  sessionId: 'session-1',
);

final time = DateTime.utc(2026, 11, 25, 18);

void main() {
  test('event JSON round-trips with scoped correlation and nested values', () {
    final event = VfDiagnosticEvent(
      identity: session,
      sequence: 3,
      time: time,
      category: 'lifecycle',
      severity: 'info',
      operation: 'scope.closed',
      scopeId: 'scope-2',
      moduleId: 'runtime',
      traceId: 'trace-1',
      data: {
        'cancelled': 2,
        'types': ['factory', 'singleton'],
      },
    );

    final next = VfDiagnosticEvent.fromJson(
      jsonDecode(jsonEncode(event.toJson())) as Map<String, Object?>,
    );

    expect(next.toJson(), event.toJson());
    expect(next.identity.instanceId, 'instance-1');
    expect(next.traceId, 'trace-1');
  });

  test('snapshot accepts additive fields at the same protocol version', () {
    final snapshot = VfDiagnosticSnapshot(
      identity: session,
      sequence: 0,
      time: time,
      partial: true,
      sections: {'scopes': const <Object?>[]},
    );

    final input = snapshot.toJson();
    input['added'] = true;
    final parsed = VfDiagnosticSnapshot.fromJson(input);

    expect(parsed.toJson(), snapshot.toJson());
    expect(parsed.partial, isTrue);
  });

  test('unsupported versions and malformed wire identity fail explicitly', () {
    final json = VfDiagnosticSnapshot(
      identity: session,
      sequence: 1,
      time: time,
      sections: const <String, Object?>{},
    ).toJson();

    expect(
      () => VfDiagnosticSnapshot.fromJson({...json, 'version': 2}),
      throwsFormatException,
    );
    expect(
      () => VfDiagnosticSnapshot.fromJson({
        ...json,
        'identity': {'appId': 7},
      }),
      throwsFormatException,
    );
    expect(
      () => VfDiagnosticSnapshot.fromJson({...json, 'sequence': -1}),
      throwsFormatException,
    );
  });

  test(
    'signal fences new work immediately and can be cancelled twice',
    () async {
      final cancellation = VfCancellationSignal();
      expect(cancellation.isCancelled, isFalse);

      cancellation.cancel();
      expect(cancellation.isCancelled, isTrue);
      cancellation.cancel();
      await cancellation.cancelled;
    },
  );

  test(
    'detaches completed work and notifies active and late listeners once',
    () async {
      final signal = VfCancellationSignal();
      var detachedCalls = 0;
      final detached = signal.onCancel(() => detachedCalls++);
      await detached.cancel();

      var activeCalls = 0;
      final active = signal.onCancel(() => activeCalls++);
      final activeDone = active.asFuture<void>();
      signal.cancel();
      signal.cancel();
      await activeDone;
      expect(detachedCalls, 0);
      expect(activeCalls, 1);

      var lateCalls = 0;
      final late = signal.onCancel(() => lateCalls++);
      await late.asFuture<void>();
      expect(lateCalls, 1);
    },
  );
}
