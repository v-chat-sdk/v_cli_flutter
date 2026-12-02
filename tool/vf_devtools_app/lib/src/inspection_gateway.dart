import 'package:vf_contracts/vf_contracts.dart';

import 'events_page.dart';
import 'inspection_protocol.dart';
import 'session_handshake.dart';

/// Read-only transport abstraction over the DevTools-authorized VM Service.
abstract interface class VfInspectionGateway {
  /// Returns true when at least one live isolate exposes `ext.vf.session`.
  Future<bool> hasVfInspectionExtension({
    Duration timeout = const Duration(seconds: 8),
  });

  /// Executes `ext.vf.session` against eligible isolates for [appId] and
  /// [environment].
  Future<VfSessionHandshake> handshake({
    required String appId,
    required String environment,
    Duration timeout = const Duration(seconds: 8),
  });

  /// Reads one bounded diagnostic snapshot via `ext.vf.snapshot`.
  Future<VfDiagnosticSnapshot> readSnapshot({
    required VfDiagnosticIdentity identity,
    required String isolateId,
    Duration timeout = const Duration(seconds: 8),
  });

  /// Reads one bounded diagnostic event page via `ext.vf.events`.
  Future<VfEventsPage> readEvents({
    required VfDiagnosticIdentity identity,
    required String isolateId,
    int after = 0,
    int limit = vfDefaultEventsLimit,
    Duration timeout = const Duration(seconds: 8),
  });
}
