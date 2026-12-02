import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vm_service/vm_service.dart';

import 'events_page.dart';
import 'inspection_error.dart';
import 'inspection_gateway.dart';
import 'inspection_protocol.dart';
import 'role_page_codec.dart';
import 'session_handshake.dart';

/// Read-only VF inspection gateway backed by DevTools' authorized [VmService].
final class VmServiceInspectionGateway implements VfInspectionGateway {
  const VmServiceInspectionGateway(this._service);

  final VmService _service;

  @override
  Future<bool> hasVfInspectionExtension({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final isolates = await _loadIsolateRefs(timeout: timeout);
    for (final isolateRef in isolates) {
      final id = isolateRef.id;
      if (id == null) continue;
      final Isolate details;
      try {
        details = await _callVm(() => _service.getIsolate(id).timeout(timeout));
      } on SentinelException {
        continue;
      }
      final rpcs = details.extensionRPCs;
      if (rpcs != null && rpcs.contains(vfSessionExtension)) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<VfSessionHandshake> handshake({
    required String appId,
    required String environment,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final trimmedAppId = appId.trim();
    final trimmedEnv = environment.trim();
    if (trimmedAppId.isEmpty || trimmedEnv.isEmpty) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.invalidArguments,
        'Enter both App ID and Environment to attach to a VF session.',
      );
    }
    final isolates = await _loadIsolateRefs(timeout: timeout);
    final matches = <VfSessionHandshake>[];
    var sawVfExtension = false;
    VfDevtoolsException? lastNotFound;
    for (final isolateRef in isolates) {
      final id = isolateRef.id;
      if (id == null) continue;
      final Isolate details;
      try {
        details = await _callVm(() => _service.getIsolate(id).timeout(timeout));
      } on SentinelException {
        continue;
      }
      final rpcs = details.extensionRPCs;
      if (rpcs == null || !rpcs.contains(vfSessionExtension)) continue;
      sawVfExtension = true;
      try {
        final json = await _callExtension(
          vfSessionExtension,
          isolateId: id,
          args: {
            'projectId': trimmedAppId,
            'appId': trimmedAppId,
            'environment': trimmedEnv,
            'client': 'devtools',
          },
          timeout: timeout,
        );
        matches.add(
          _parseRoleHandshake(
            json,
            isolateId: id,
            expectedAppId: trimmedAppId,
            expectedEnvironment: trimmedEnv,
          ),
        );
      } on VfDevtoolsException catch (error) {
        if (error.code == VfDevtoolsErrorCode.sessionNotFound) {
          lastNotFound = error;
          continue;
        }
        rethrow;
      }
    }
    if (!sawVfExtension) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.unavailable,
        'No VF debug inspection extension (ext.vf.session) is registered on '
        'this Flutter app.',
      );
    }
    if (matches.length > 1) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.ambiguousSession,
        'Multiple isolates matched the requested VF app and environment.',
      );
    }
    if (matches.isEmpty) {
      throw lastNotFound ??
          const VfDevtoolsException(
            VfDevtoolsErrorCode.sessionNotFound,
            'No live VF session matched the selected app and environment.',
          );
    }
    return matches.single;
  }

  @override
  Future<VfDiagnosticSnapshot> readSnapshot({
    required VfDiagnosticIdentity identity,
    required String isolateId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final json = await _callExtension(
      vfSnapshotExtension,
      isolateId: isolateId,
      args: {
        'projectId': identity.appId,
        'client': 'devtools',
        'appId': identity.appId,
        'environment': identity.environment,
        'instanceId': identity.instanceId,
        'sessionId': identity.sessionId,
      },
      timeout: timeout,
    );
    return _parseRolePage(() => readRoleSnapshot(json, identity));
  }

  @override
  Future<VfEventsPage> readEvents({
    required VfDiagnosticIdentity identity,
    required String isolateId,
    int after = 0,
    int limit = vfDefaultEventsLimit,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (after < 0 || limit < 1 || limit > vfMaxEventsLimit) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.invalidArguments,
        'Event pagination requires after >= 0 and 1 <= limit <= 100.',
      );
    }
    final json = await _callExtension(
      vfEventsExtension,
      isolateId: isolateId,
      args: {
        'projectId': identity.appId,
        'client': 'devtools',
        'appId': identity.appId,
        'environment': identity.environment,
        'instanceId': identity.instanceId,
        'sessionId': identity.sessionId,
        'after': '$after',
        'limit': '$limit',
      },
      timeout: timeout,
    );
    return _parseRolePage(
      () => readRoleEvents(json, identity, after: after, limit: limit),
    );
  }

  static VfSessionHandshake _parseRoleHandshake(
    Map<String, Object?> json, {
    required String isolateId,
    required String expectedAppId,
    required String expectedEnvironment,
  }) => _parseRolePage(() {
    final handshake = VfDiagnosticHandshake.fromJson(json);
    final identity = handshake.identity;
    if (identity.appId != expectedAppId ||
        identity.environment != expectedEnvironment) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.staleSession,
        'Diagnostics belong to another runtime.',
      );
    }
    final denial = handshake.denialFor(
      client: VfDiagnosticClient.devtools,
      // The connection is provided by the authorized DevTools parent.
      authenticatedLocalConnection: true,
      expectedProjectId: expectedAppId,
      expectedIdentity: identity,
      allowedClients: const {VfDiagnosticClient.devtools},
      // The runtime has already checked its explicit production debug opt-in.
      allowProductionDebug: true,
    );
    if (denial != null) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.unauthorized,
        'The runtime denied inspection access for this session.',
      );
    }
    return VfSessionHandshake(
      identity: identity,
      mcpAllowed: handshake.mcpEnabled,
      protocolVersion: vfDiagnosticHandshakeVersion,
      isolateId: isolateId,
    );
  });

  static T _parseRolePage<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.protocolError,
        'The runtime returned malformed v2 diagnostics.',
      );
    }
  }

  Future<List<IsolateRef>> _loadIsolateRefs({required Duration timeout}) async {
    final vm = await _callVm(() => _service.getVM().timeout(timeout));
    final isolates = vm.isolates ?? const <IsolateRef>[];
    if (isolates.length > vfMaxIsolateScanCount) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.protocolError,
        'Debugger isolate scan limit exceeded.',
      );
    }
    return isolates;
  }

  Future<T> _callVm<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on SentinelException {
      rethrow;
    } on VfDevtoolsException {
      rethrow;
    } on TimeoutException {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.timeout,
        'Timed out waiting for the Flutter debugger.',
      );
    } on RPCError catch (error) {
      if (error.code == RPCErrorKind.kInvalidParams.code) {
        throw const VfDevtoolsException(
          VfDevtoolsErrorCode.invalidArguments,
          'The Flutter debugger rejected the inspection parameters.',
        );
      }
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.transportFailed,
        'The Flutter debugger returned an RPC error.',
      );
    } catch (_) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.transportFailed,
        'Communication with the Flutter debugger failed.',
      );
    }
  }

  Future<Map<String, Object?>> _callExtension(
    String method, {
    required String isolateId,
    required Map<String, String> args,
    required Duration timeout,
  }) async {
    final response = await _callVm(
      () => _service
          .callServiceExtension(method, isolateId: isolateId, args: args)
          .timeout(timeout),
    );
    final raw = response.json;
    if (raw == null) {
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.protocolError,
        'Runtime returned an empty inspection response.',
      );
    }
    final data = Map<String, Object?>.from(raw);
    final remoteError = extractRemoteErrorCode(data);
    if (remoteError != null) {
      throw mapRemoteErrorCode(remoteError);
    }
    if (data['code'] is int && data['message'] is String) {
      final code = data['code'] as int;
      if (code == RPCErrorKind.kInvalidParams.code) {
        throw const VfDevtoolsException(
          VfDevtoolsErrorCode.invalidArguments,
          'The runtime rejected the inspection parameters.',
        );
      }
      throw const VfDevtoolsException(
        VfDevtoolsErrorCode.protocolError,
        'The runtime returned an unexpected RPC error result.',
      );
    }
    return data;
  }
}
