import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

import 'diagnostic_registry.dart';
import 'snapshot_registry.dart';

/// Disabled diagnostics implementation that retains no events or inspectors.
final class VfNoOpDiagnostics implements VfDiagnostics {
  VfNoOpDiagnostics({required this.identity, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  @override
  final VfDiagnosticIdentity identity;

  @override
  bool get isEnabled => false;

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const <String, Object?>{},
  }) {}

  @override
  VfInspectorRegistration registerInspector({
    required String namespace,
    required String ownerId,
    required VfSnapshotInspector inspector,
    Set<String> allowedKeys = const <String>{},
  }) => VfInspectorRegistration.noop(namespace: namespace, ownerId: ownerId);

  @override
  int unregisterOwner(String ownerId) => 0;

  @override
  VfDiagnosticPage readEvents({
    required String sessionId,
    int after = 0,
    int limit = 50,
  }) {
    if (after < 0) {
      throw RangeError.value(after, 'after', 'Must be nonnegative.');
    }
    if (limit <= 0) {
      throw RangeError.value(limit, 'limit', 'Must be positive.');
    }
    if (sessionId != identity.sessionId || after > 0) {
      return (
        events: const <VfDiagnosticEvent>[],
        status: VfCursorStatus.staleSession,
        nextSequence: null,
      );
    }
    return (
      events: const <VfDiagnosticEvent>[],
      status: VfCursorStatus.current,
      nextSequence: 0,
    );
  }

  @override
  FutureOr<VfDiagnosticSnapshot> snapshot() => VfDiagnosticSnapshot(
    identity: identity,
    sequence: 0,
    time: _clock().toUtc(),
    partial: false,
    sections: const <String, Object?>{},
  );

  @override
  void dispose() {}
}
