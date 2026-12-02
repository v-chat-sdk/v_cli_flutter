import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vm_service/vm_service.dart';

import '../flutter/flutter_launch_plan.dart';
import 'inspection_exception.dart';
import 'session_protocol.dart';

const Duration _defaultConnectTimeout = Duration(seconds: 5);
const Duration _defaultRpcTimeout = Duration(seconds: 8);
const Duration _defaultPollInterval = Duration(milliseconds: 200);
// DWDS includes the app's library references when discovering each isolate.
// That metadata can exceed the limit for a VF diagnostic response.
const int _maxWebSocketPayloadBytes = 1024 * 1024;
const int _maxDiagnosticPayloadBytes = 256 * 1024;

/// Opens a [VmService] connection to a validated loopback WebSocket endpoint.
typedef VmServiceConnector = Future<VmService> Function(
  Uri endpoint, {
  required Duration timeout,
});

/// Default direct loopback WebSocket connector used for Android, iOS, and DWDS.
Future<VmService> connectLoopbackVmService(
  Uri endpoint, {
  required Duration timeout,
}) async {
  final validated = validateAuthenticatedLoopbackEndpoint(endpoint);
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  WebSocket? connected;
  var transferred = false;
  try {
    final socket = await WebSocket.connect(
      validated.toString(),
      customClient: client,
      maxPayloadLength: _maxWebSocketPayloadBytes,
    ).timeout(timeout);
    socket.done.ignore();
    connected = socket;
    final service = VmService(
      socket.handleError((Object _) {}),
      socket.add,
      disposeHandler: () async {
        await socket.close();
      },
    );
    transferred = true;
    return service;
  } on InspectionException {
    rethrow;
  } on TimeoutException {
    throw const InspectionException(
      InspectionErrorCode.timeout,
      'Timed out connecting to the local Flutter debugger.',
    );
  } catch (_) {
    throw const InspectionException(
      InspectionErrorCode.transportFailed,
      'Could not connect to the local Flutter debugger.',
    );
  } finally {
    client.close(force: true);
    if (!transferred) {
      try {
        await connected?.close().timeout(timeout);
      } catch (_) {}
    }
  }
}

/// One VM Service inspection client supporting both native Android/iOS and
/// Web DWDS WebSocket endpoints.
final class VmServiceSession {
  VmServiceSession._(this._service, this.endpoint);

  final VmService _service;
  final Uri endpoint;
  String? _isolateId;
  bool _disposed = false;
  String? _projectId;
  VfDiagnosticIdentity? _identity;
  SessionClientRole? _client;
  VfSessionHandshake? verifiedHandshake;

  String? get isolateId => _isolateId;
  bool get isDisposed => _disposed;

  /// Connects to an authenticated loopback VM Service or DWDS endpoint.
  static Future<VmServiceSession> connect(
    Uri endpoint, {
    VmServiceConnector connector = connectLoopbackVmService,
    Duration timeout = _defaultConnectTimeout,
  }) async {
    final validated = validateAuthenticatedLoopbackEndpoint(endpoint);
    try {
      final service = await connector(validated, timeout: timeout);
      return VmServiceSession._(service, validated);
    } on InspectionException {
      rethrow;
    } on TimeoutException {
      throw const InspectionException(
        InspectionErrorCode.timeout,
        'Timed out connecting to the local Flutter debugger.',
      );
    } catch (_) {
      throw const InspectionException(
        InspectionErrorCode.transportFailed,
        'Could not connect to the local Flutter debugger.',
      );
    }
  }

  /// Performs `ext.vf.session` handshake to select one live VF runtime matching
  /// [appId] and [environment].
  Future<VfSessionHandshake> handshake({
    required String appId,
    required String environment,
    String? projectId,
    VfDiagnosticIdentity? expectedIdentity,
    SessionClientRole client = SessionClientRole.cli,
    FlutterLaunchTarget? expectedTarget,
    Duration rpcTimeout = _defaultRpcTimeout,
    Duration attachmentTimeout = Duration.zero,
    Duration pollInterval = _defaultPollInterval,
  }) async {
    _ensureOpen();
    if (appId.isEmpty || environment.isEmpty) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Session handshake requires non-empty appId and environment values.',
      );
    }
    final elapsed = Stopwatch()..start();
    while (true) {
      _ensureOpen();
      final vm = await _callVm(
        'getVM',
        () => _service.getVM().timeout(rpcTimeout),
      );
      if (expectedTarget != null) {
        _verifyTargetPlatform(vm, expectedTarget);
      }
      final isolates = vm.isolates ?? const <IsolateRef>[];
      if (isolates.length > vfMaxIsolateScanCount) {
        throw const InspectionException(
          InspectionErrorCode.protocolError,
          'Debugger isolate discovery limit exceeded.',
        );
      }
      final matches = <(String, VfSessionHandshake)>[];
      InspectionException? lastRemoteError;
      for (final isolateRef in isolates) {
        final id = isolateRef.id;
        if (id == null) continue;
        final Isolate details;
        try {
          details = await _callVm(
            'getIsolate',
            () => _service.getIsolate(id).timeout(rpcTimeout),
          );
        } on SentinelException {
          continue;
        }
        final rpcs = details.extensionRPCs;
        if (rpcs == null || !rpcs.contains(vfSessionExtension)) continue;
        try {
          final json = await _callExtension(
            vfSessionExtension,
            isolateId: id,
            args: {
              'projectId': projectId ?? appId,
              'appId': appId,
              'environment': environment,
              'client': client.wireName,
              if (expectedIdentity != null)
                'instanceId': expectedIdentity.instanceId,
              if (expectedIdentity != null)
                'sessionId': expectedIdentity.sessionId,
            },
            timeout: rpcTimeout,
          );
          final handshake = VfSessionHandshake.fromJson(json);
          final token = endpoint.pathSegments.first;
          rejectInspectionPrivateToken(handshake.claims.toJson(), token);
          if (handshake.projectId != (projectId ?? appId) ||
              handshake.identity.appId != appId ||
              handshake.identity.environment != environment ||
              (expectedIdentity != null &&
                  handshake.identity != expectedIdentity)) {
            throw const InspectionException(
              InspectionErrorCode.staleSession,
              'Runtime handshake identity did not match the requested app and environment.',
            );
          }
          matches.add((id, handshake));
        } on InspectionException catch (error) {
          if (error.code == InspectionErrorCode.sessionNotFound) {
            lastRemoteError = error;
            continue;
          }
          rethrow;
        }
      }
      if (matches.length > 1) {
        throw const InspectionException(
          InspectionErrorCode.ambiguousSession,
          'Multiple isolates matched the requested VF app and environment.',
        );
      }
      if (matches.length == 1) {
        _isolateId = matches.single.$1;
        _projectId = matches.single.$2.projectId;
        _identity = matches.single.$2.identity;
        _client = client;
        verifiedHandshake = matches.single.$2;
        return matches.single.$2;
      }
      if (elapsed.elapsed >= attachmentTimeout) {
        throw lastRemoteError ??
            const InspectionException(
              InspectionErrorCode.sessionNotFound,
              'No live VF inspection extension matched the requested app and environment.',
            );
      }
      await Future<void>.delayed(pollInterval);
    }
  }

  /// Reads one bounded diagnostic snapshot via `ext.vf.snapshot`.
  Future<VfDiagnosticSnapshot> readSnapshot({
    required VfDiagnosticIdentity identity,
    SessionClientRole client = SessionClientRole.cli,
    Duration timeout = _defaultRpcTimeout,
  }) async {
    _ensureOpen();
    final isolate = _requireIsolateId();
    _requireBinding(identity, client);
    final json = await _callExtension(
      vfSnapshotExtension,
      isolateId: isolate,
      args: {
        'projectId': _projectId!,
        'appId': identity.appId,
        'environment': identity.environment,
        'instanceId': identity.instanceId,
        'sessionId': identity.sessionId,
        'client': client.wireName,
      },
      timeout: timeout,
    );
    final VfDiagnosticSnapshot snapshot;
    try {
      if (json['version'] == vfDiagnosticHandshakeVersion) {
        final page = parseRoleSnapshotPage(
          json,
          identity: identity,
          filter: vfDiagnosticAllSnapshotSections,
          cursor: null,
          limit: vfDiagnosticDefaultPageSize,
          privateToken: endpoint.pathSegments.first,
        );
        if (page.status != VfDiagnosticPageStatus.current || page.oversized) {
          throw const FormatException();
        }
        snapshot = VfDiagnosticSnapshot(
          identity: identity,
          sequence: page.sequence,
          time: page.time,
          partial:
              page.nextCursor != null || page.sections.any((s) => s.truncated),
          sections: {
            for (final section in page.sections)
              '${section.namespace}:${section.ownerId ?? ''}': {
                'status': section.status.name,
                'data': section.data,
                if (section.reason != null) 'reason': section.reason,
              },
          },
        );
      } else {
        final original = VfDiagnosticSnapshot.fromJson(json);
        snapshot = VfDiagnosticSnapshot(
          identity: original.identity,
          sequence: original.sequence,
          time: original.time,
          partial: true,
          sections: projectInspectionFields(
            original.sections,
            privateToken: endpoint.pathSegments.first,
          ),
        );
      }
    } on FormatException {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime returned an invalid diagnostic snapshot payload.',
      );
    }
    if (!identitiesMatch(snapshot.identity, identity)) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'Runtime snapshot identity did not match the selected session.',
      );
    }
    rejectInspectionPrivateToken(
      snapshot.toJson(),
      endpoint.pathSegments.first,
    );
    return snapshot;
  }

  /// Reads bounded diagnostic events via `ext.vf.events`.
  Future<VfEventsResponse> readEvents({
    required VfDiagnosticIdentity identity,
    int after = vfDefaultEventsAfter,
    int limit = vfDefaultEventsLimit,
    SessionClientRole client = SessionClientRole.cli,
    Duration timeout = _defaultRpcTimeout,
  }) async {
    _ensureOpen();
    final isolate = _requireIsolateId();
    if (after < 0 || limit < 1 || limit > vfMaxEventsLimit) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Events query requires after >= 0 and 1 <= limit <= 100.',
      );
    }
    _requireBinding(identity, client);
    final json = await _callExtension(
      vfEventsExtension,
      isolateId: isolate,
      args: {
        'projectId': _projectId!,
        'appId': identity.appId,
        'environment': identity.environment,
        'instanceId': identity.instanceId,
        'sessionId': identity.sessionId,
        'client': client.wireName,
        'after': '$after',
        'limit': '$limit',
      },
      timeout: timeout,
    );
    if (json['version'] == vfDiagnosticHandshakeVersion) {
      final page = parseRoleEventPage(
        json,
        identity: identity,
        filter: const VfDiagnosticEventFilter(),
        after: after,
        limit: limit,
        privateToken: endpoint.pathSegments.first,
      );
      if (page.oversized ||
          (page.status != VfDiagnosticPageStatus.current &&
              page.status != VfDiagnosticPageStatus.retentionGap &&
              page.status != VfDiagnosticPageStatus.staleCursor)) {
        throw const InspectionException(
          InspectionErrorCode.protocolError,
          'This diagnostic page cannot be represented by the legacy reader.',
        );
      }
      return VfEventsResponse(
        identity: identity,
        status: switch (page.status) {
          VfDiagnosticPageStatus.current => VfCursorStatus.current,
          VfDiagnosticPageStatus.retentionGap => VfCursorStatus.retentionGap,
          _ => VfCursorStatus.staleSession,
        },
        nextSequence: page.nextCursor?.after,
        events: page.events,
      );
    }
    return VfEventsResponse.fromJson(
      json,
      expectedIdentity: identity,
      maxEvents: limit,
      privateToken: endpoint.pathSegments.first,
    );
  }

  void _requireBinding(
    VfDiagnosticIdentity identity,
    SessionClientRole client,
  ) {
    if (_projectId == null || _identity != identity || _client != client) {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'The diagnostic read is not bound to this connection and client.',
      );
    }
  }

  Future<VfDiagnosticEventPage> readEventPage({
    required VfDiagnosticIdentity identity,
    required SessionClientRole client,
    VfDiagnosticEventFilter filter = const VfDiagnosticEventFilter(),
    VfDiagnosticCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    Duration timeout = _defaultRpcTimeout,
  }) async {
    _ensureOpen();
    _requireBinding(identity, client);
    if (!filter.isSafe ||
        limit < 1 ||
        limit > vfDiagnosticMaxPageSize ||
        maxBytes < 1 ||
        maxBytes > vfDiagnosticMaxPageBytes ||
        (cursor != null &&
            (cursor.identity != identity || cursor.filter != filter))) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Invalid event page selection.',
      );
    }
    final json = await _callExtension(
      vfEventsExtension,
      isolateId: _requireIsolateId(),
      args: {
        'projectId': _projectId!,
        'appId': identity.appId,
        'environment': identity.environment,
        'instanceId': identity.instanceId,
        'sessionId': identity.sessionId,
        'client': client.wireName,
        'filter': jsonEncode(filter.toJson()),
        if (cursor != null)
          'cursor': jsonEncode({
            'identity': cursor.identity.toJson(),
            'filter': cursor.filter.toJson(),
            'after': cursor.after,
          }),
        'limit': '$limit',
        'maxBytes': '$maxBytes',
      },
      timeout: timeout,
      maxResponseBytes: maxBytes,
    );
    return parseRoleEventPage(
      json,
      identity: identity,
      filter: filter,
      after: cursor?.after ?? 0,
      limit: limit,
      privateToken: endpoint.pathSegments.first,
    );
  }

  Future<VfDiagnosticSnapshotPage> readSnapshotPage({
    required VfDiagnosticIdentity identity,
    required SessionClientRole client,
    VfDiagnosticSnapshotFilter filter = vfDiagnosticAllSnapshotSections,
    VfDiagnosticSnapshotCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    Duration timeout = _defaultRpcTimeout,
  }) async {
    _ensureOpen();
    _requireBinding(identity, client);
    if (limit < 1 ||
        limit > vfDiagnosticMaxPageSize ||
        maxBytes < 1 ||
        maxBytes > vfDiagnosticMaxPageBytes ||
        (cursor != null &&
            (cursor.identity != identity || cursor.filter != filter))) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Invalid snapshot page selection.',
      );
    }
    final filterJson = {
      'namespace': ?filter.namespace,
      'ownerId': ?filter.ownerId,
    };
    try {
      vfDiagnosticSnapshotFilterFromJson(filterJson);
    } on FormatException {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Invalid snapshot page filter.',
      );
    }
    final json = await _callExtension(
      vfSnapshotExtension,
      isolateId: _requireIsolateId(),
      args: {
        'projectId': _projectId!,
        'appId': identity.appId,
        'environment': identity.environment,
        'instanceId': identity.instanceId,
        'sessionId': identity.sessionId,
        'client': client.wireName,
        'filter': jsonEncode(filterJson),
        if (cursor != null)
          'cursor': jsonEncode({
            'identity': cursor.identity.toJson(),
            'filter': filterJson,
            'revision': cursor.revision,
            'after': cursor.after,
          }),
        'limit': '$limit',
        'maxBytes': '$maxBytes',
      },
      timeout: timeout,
      maxResponseBytes: maxBytes,
    );
    return parseRoleSnapshotPage(
      json,
      identity: identity,
      filter: filter,
      cursor: cursor,
      limit: limit,
      privateToken: endpoint.pathSegments.first,
    );
  }

  /// Disposes the underlying [VmService] connection. Idempotent.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _service.dispose();
    } catch (_) {}
  }

  void _ensureOpen() {
    if (_disposed) {
      throw const InspectionException(
        InspectionErrorCode.transportFailed,
        'Inspection session has already been closed.',
      );
    }
  }

  String _requireIsolateId() {
    final id = _isolateId;
    if (id == null) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Complete the session handshake before reading diagnostics.',
      );
    }
    return id;
  }

  void _verifyTargetPlatform(VM vm, FlutterLaunchTarget expectedTarget) {
    final isWeb = vm.targetCPU == 'Web' && vm.hostCPU == 'DWDS';
    final matches = expectedTarget == FlutterLaunchTarget.web
        ? isWeb
        : !isWeb && vm.operatingSystem == expectedTarget.name;
    if (!matches) {
      throw const InspectionException(
        InspectionErrorCode.platformMismatch,
        'Connected debugger platform did not match the expected launch target.',
      );
    }
  }

  Future<T> _callVm<T>(String method, Future<T> Function() action) async {
    try {
      return await action();
    } on SentinelException {
      rethrow;
    } on InspectionException {
      rethrow;
    } on TimeoutException {
      throw const InspectionException(
        InspectionErrorCode.timeout,
        'Timed out waiting for the local Flutter debugger.',
      );
    } on RPCError catch (error) {
      if (error.code == RPCErrorKind.kInvalidParams.code) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'The local Flutter debugger rejected the request parameters.',
        );
      }
      throw InspectionException(
        InspectionErrorCode.transportFailed,
        'The local Flutter debugger returned an RPC error for $method (${error.code}).',
      );
    } catch (_) {
      throw const InspectionException(
        InspectionErrorCode.transportFailed,
        'Communication with the local Flutter debugger failed.',
      );
    }
  }

  Future<Map<String, Object?>> _callExtension(
    String method, {
    required String isolateId,
    required Map<String, String> args,
    required Duration timeout,
    int? maxResponseBytes,
  }) async {
    final response = await _callVm(
      method,
      () => _service
          .callServiceExtension(method, isolateId: isolateId, args: args)
          .timeout(timeout),
    );
    final raw = response.json;
    if (raw == null) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime returned an empty inspection response.',
      );
    }
    final responseBytes = utf8.encode(jsonEncode(raw)).length;
    if (responseBytes > _maxDiagnosticPayloadBytes) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime inspection response exceeded the diagnostic size limit.',
      );
    }
    if (maxResponseBytes != null && responseBytes > maxResponseBytes) {
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'Runtime diagnostic page exceeded the requested byte limit.',
      );
    }
    final data = Map<String, Object?>.from(raw);
    final remoteError = extractProtocolErrorCode(data);
    if (remoteError != null) {
      throw mapRemoteErrorCode(remoteError);
    }
    // DWDS can surface a JSON-RPC error object inside the result map.
    if (data['code'] is int && data['message'] is String) {
      final code = data['code'] as int;
      if (code == RPCErrorKind.kInvalidParams.code) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'The runtime rejected the inspection parameters.',
        );
      }
      throw const InspectionException(
        InspectionErrorCode.protocolError,
        'The runtime returned an unexpected RPC error result.',
      );
    }
    return data;
  }
}
