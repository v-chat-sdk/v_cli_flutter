import 'package:vf_contracts/vf_contracts.dart';

import '../flutter/flutter_launch_environment.dart';
import 'inspection_exception.dart';
import 'session_descriptor.dart';
import 'session_protocol.dart';
import 'session_selector.dart';
import 'session_store.dart';
import 'session_summary.dart';
import 'vm_service_session.dart';

/// Shared authorized session reader for CLI inspection, host JSONL, and MCP.
///
/// Every authorized read re-validates the `.vf/sessions` descriptor, connects
/// to the loopback debug endpoint, performs `ext.vf.session`, compares the live
/// identity against the selected descriptor, and enforces runtime MCP policy.
final class SessionReader {
  SessionReader({
    required SessionStore store,
    this._connector = connectLoopbackVmService,
    this._connectTimeout = const Duration(seconds: 5),
    this._rpcTimeout = const Duration(seconds: 8),
  }) : _selector = SessionSelector(store);

  final SessionSelector _selector;
  final VmServiceConnector _connector;
  final Duration _connectTimeout;
  final Duration _rpcTimeout;

  /// Lists token-free metadata for active local sessions matching [filter].
  ///
  /// When [verifyLive] is true, each descriptor is also verified against its
  /// live `ext.vf.session` handshake and stale/unreachable entries are omitted.
  Future<List<SessionSummary>> listSessions({
    SessionFilter filter = const SessionFilter(),
    bool verifyLive = false,
  }) async {
    if (!verifyLive) {
      return _selector.list(filter: filter);
    }
    final scan = await _selector.store.scan();
    final candidates = scan.active.where(filter.matches).toList();
    final verified = <SessionSummary>[];
    for (final descriptor in candidates) {
      try {
        final handshake = await _verifyLiveDescriptor(
          descriptor,
          SessionClientRole.cli,
        );
        verified.add(
          SessionSummary(
            recordId: descriptor.recordId,
            projectRoot: descriptor.projectRoot,
            identity: handshake.identity,
            target: descriptor.target,
            mcpAllowed: descriptor.mcpAllowed && handshake.mcpAllowed,
            createdAt: descriptor.createdAt,
            expiresAt: descriptor.expiresAt,
            deviceId: descriptor.deviceId,
            webOrigin: descriptor.webOrigin,
          ),
        );
      } on InspectionException {
        continue;
      }
    }
    return List.unmodifiable(verified);
  }

  /// Resolves and live-verifies one session, returning safe metadata.
  Future<SessionSummary> verifySession({
    SessionFilter filter = const SessionFilter(),
    SessionClientRole client = SessionClientRole.cli,
  }) async {
    final descriptor = await _selector.select(filter: filter);
    final handshake = await _verifyLiveDescriptor(descriptor, client);
    return SessionSummary(
      recordId: descriptor.recordId,
      projectRoot: descriptor.projectRoot,
      identity: handshake.identity,
      target: descriptor.target,
      mcpAllowed: descriptor.mcpAllowed && handshake.mcpAllowed,
      createdAt: descriptor.createdAt,
      expiresAt: descriptor.expiresAt,
      deviceId: descriptor.deviceId,
      webOrigin: descriptor.webOrigin,
    );
  }

  /// Reads one bounded diagnostic snapshot from the selected live session.
  Future<VfDiagnosticSnapshot> readSnapshot({
    SessionFilter filter = const SessionFilter(),
    SessionClientRole client = SessionClientRole.cli,
  }) async {
    final descriptor = await _selector.select(filter: filter);
    return _withVerifiedSession(
      descriptor,
      client: client,
      action: (session) => session.readSnapshot(
        identity: descriptor.identity,
        client: client,
        timeout: _rpcTimeout,
      ),
    );
  }

  /// Reads bounded diagnostic events from the selected live session.
  Future<VfEventsResponse> readEvents({
    SessionFilter filter = const SessionFilter(),
    int after = vfDefaultEventsAfter,
    int limit = vfDefaultEventsLimit,
    SessionClientRole client = SessionClientRole.cli,
  }) async {
    if (after < 0 || limit < 1 || limit > vfMaxEventsLimit) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Events query requires after >= 0 and 1 <= limit <= 100.',
      );
    }
    final descriptor = await _selector.select(filter: filter);
    return _withVerifiedSession(
      descriptor,
      client: client,
      action: (session) => session.readEvents(
        identity: descriptor.identity,
        after: after,
        limit: limit,
        client: client,
        timeout: _rpcTimeout,
      ),
    );
  }

  /// Creates a [VfDiagnosticReader] view bound to [filter] and [client].
  VfDiagnosticReader asDiagnosticReader({
    SessionFilter filter = const SessionFilter(),
    SessionClientRole client = SessionClientRole.cli,
  }) => _SessionDiagnosticReaderAdapter(
    reader: this,
    filter: filter,
    client: client,
  );

  /// Role-aware pages retain cursor, gap, status, and truncation metadata.
  VfRoleAwareDiagnosticReader asRoleAwareDiagnosticReader({
    SessionFilter filter = const SessionFilter(),
    SessionClientRole client = SessionClientRole.cli,
  }) => _RoleAwareSessionReader(this, filter, client);

  /// Runs the launcher while an authorized connection to the selected target is open.
  Future<T> withDevtoolsEndpoint<T>({
    SessionFilter filter = const SessionFilter(),
    required Future<T> Function(Uri, SessionSummary) launch,
  }) async {
    final descriptor = await _selector.select(filter: filter);
    return _withVerifiedSession(
      descriptor,
      client: SessionClientRole.devtools,
      action: (_) => launch(descriptor.endpoint, descriptor.toSummary()),
    );
  }

  Future<VfSessionHandshake> _verifyLiveDescriptor(
    SessionDescriptor descriptor,
    SessionClientRole client,
  ) => _withVerifiedSession(
    descriptor,
    client: client,
    action: (session) async => session.verifiedHandshake!,
  );

  Future<T> _withVerifiedSession<T>(
    SessionDescriptor descriptor, {
    required SessionClientRole client,
    required Future<T> Function(VmServiceSession session) action,
  }) async {
    final String projectId;
    final FlutterLaunchEnvironment environment;
    try {
      projectId = await loadProjectAppId(descriptor.projectRoot);
      environment = await FlutterLaunchEnvironment.load(
        descriptor.projectRoot,
        descriptor.identity.environment,
      );
    } on Object {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'Could not verify the current project inspection policy.',
      );
    }
    final role = environment.managedMapping?.role;
    final id = descriptor.identity;
    if (role == null ||
        environment.defines['VF_ENV_ROLE'] != role.name ||
        id.role?.name != role.name ||
        id.buildMode != VfDiagnosticBuildMode.debug ||
        descriptor.projectId != projectId ||
        id.appId != projectId) {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'The selected session does not match the trusted project role or build mode.',
      );
    }
    final debugEnabled = environment.defines['VF_DEBUG_INSPECTION'] == 'true';
    final allowProduction = descriptor.allowProductionDebug && debugEnabled;
    if (!debugEnabled ||
        (client == SessionClientRole.mcp &&
            environment.defines['VF_MCP_ENABLED'] != 'true')) {
      throw InspectionException(
        client == SessionClientRole.mcp
            ? InspectionErrorCode.mcpDenied
            : InspectionErrorCode.authorizationDenied,
        'The current project policy denies this inspection client.',
      );
    }
    final session = await VmServiceSession.connect(
      descriptor.endpoint,
      connector: _connector,
      timeout: _connectTimeout,
    );
    try {
      final handshake = await session.handshake(
        appId: id.appId,
        environment: id.environment,
        projectId: projectId,
        expectedIdentity: id,
        client: client,
        expectedTarget: descriptor.target,
        rpcTimeout: _rpcTimeout,
      );
      final denial = handshake.claims.denialFor(
        client: client.diagnosticClient,
        authenticatedLocalConnection: true,
        expectedProjectId: projectId,
        expectedIdentity: id,
        allowedClients: descriptor.allowedClients,
        allowProductionDebug: allowProduction,
      );
      if (denial != null) {
        if (denial == VfDiagnosticDenial.identityMismatch) {
          throw const InspectionException(
            InspectionErrorCode.staleSession,
            'Live runtime does not match the selected session.',
          );
        }
        final isPolicyDenial =
            denial == VfDiagnosticDenial.productionDenied ||
            denial == VfDiagnosticDenial.inspectionDisabled ||
            denial == VfDiagnosticDenial.clientDisabled;
        throw InspectionException(
          client == SessionClientRole.mcp && isPolicyDenial
              ? InspectionErrorCode.mcpDenied
              : InspectionErrorCode.authorizationDenied,
          'The live runtime or local policy denied this inspection client.',
        );
      }
      return await action(session);
    } on InspectionException catch (error) {
      final remoteCode = error.remoteErrorCode?.toLowerCase();
      if (client == SessionClientRole.mcp &&
          error.code == InspectionErrorCode.authorizationDenied &&
          (remoteCode == 'client_disabled' ||
              remoteCode == 'production_denied')) {
        throw InspectionException(
          InspectionErrorCode.mcpDenied,
          'The runtime denied MCP inspection for this session.',
          remoteErrorCode: error.remoteErrorCode,
        );
      }
      rethrow;
    } finally {
      await session.dispose();
    }
  }
}

final class _SessionDiagnosticReaderAdapter implements VfDiagnosticReader {
  const _SessionDiagnosticReaderAdapter({
    required this.reader,
    required this.filter,
    required this.client,
  });

  final SessionReader reader;
  final SessionFilter filter;
  final SessionClientRole client;

  @override
  Future<VfDiagnosticSnapshot> snapshot() =>
      reader.readSnapshot(filter: filter, client: client);

  @override
  Future<VfDiagnosticPage> readEvents({
    required String sessionId,
    int after = vfDefaultEventsAfter,
    int limit = vfDefaultEventsLimit,
  }) async {
    if (filter.sessionId != null && filter.sessionId != sessionId) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'Requested sessionId does not match the bound session filter.',
      );
    }
    final response = await reader.readEvents(
      filter: SessionFilter(
        appId: filter.appId,
        environment: filter.environment,
        instanceId: filter.instanceId,
        sessionId: sessionId,
      ),
      after: after,
      limit: limit,
      client: client,
    );
    return response.toPage();
  }
}

final class _RoleAwareSessionReader implements VfRoleAwareDiagnosticReader {
  const _RoleAwareSessionReader(this.reader, this.filter, this.client);
  final SessionReader reader;
  final SessionFilter filter;
  final SessionClientRole client;

  Future<SessionDescriptor> _select(VfDiagnosticIdentity identity) async {
    final descriptor = await reader._selector.select(filter: filter);
    if (descriptor.identity != identity) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'Requested identity does not match the selected session.',
      );
    }
    return descriptor;
  }

  void _checkCancellation(VfCancellationSignal? cancellation) {
    if (cancellation?.isCancelled ?? false) {
      throw const InspectionException(
        InspectionErrorCode.captureUnavailable,
        'The diagnostic read was cancelled.',
      );
    }
  }

  @override
  Future<VfDiagnosticEventPage> readEventPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticEventFilter filter = const VfDiagnosticEventFilter(),
    VfDiagnosticCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) async {
    _checkCancellation(cancellation);
    final descriptor = await _select(identity);
    return reader._withVerifiedSession(
      descriptor,
      client: client,
      action: (session) async {
        _checkCancellation(cancellation);
        final page = await session.readEventPage(
          identity: identity,
          client: client,
          filter: filter,
          cursor: cursor,
          limit: limit,
          maxBytes: maxBytes,
          timeout: reader._rpcTimeout,
        );
        _checkCancellation(cancellation);
        return page;
      },
    );
  }

  @override
  Future<VfDiagnosticSnapshotPage> readSnapshotPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticSnapshotFilter filter = vfDiagnosticAllSnapshotSections,
    VfDiagnosticSnapshotCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) async {
    _checkCancellation(cancellation);
    final descriptor = await _select(identity);
    return reader._withVerifiedSession(
      descriptor,
      client: client,
      action: (session) async {
        _checkCancellation(cancellation);
        final page = await session.readSnapshotPage(
          identity: identity,
          client: client,
          filter: filter,
          cursor: cursor,
          limit: limit,
          maxBytes: maxBytes,
          timeout: reader._rpcTimeout,
        );
        _checkCancellation(cancellation);
        return page;
      },
    );
  }
}
