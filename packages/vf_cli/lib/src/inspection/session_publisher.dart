import 'dart:async';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';

import '../flutter/flutter_launch_environment.dart';
import '../flutter/flutter_launch_plan.dart';
import '../flutter/flutter_machine_event.dart';
import 'inspection_exception.dart';
import 'session_descriptor.dart';
import 'session_protocol.dart';
import 'session_store.dart';
import 'session_summary.dart';
import 'vm_service_session.dart';

const Duration _defaultSessionTtl = Duration(hours: 12);

/// Publishes an authenticated `.vf/sessions` descriptor after verifying the
/// live `ext.vf.session` handshake for the active Flutter launch. Rechecks
/// that launch's endpoint for a new runtime and owns its descriptor until
/// replacement or close.
final class SessionPublisher {
  SessionPublisher({
    required this.plan,
    required this.appId,
    required this.store,
    this.connector = connectLoopbackVmService,
    this.sessionTtl = _defaultSessionTtl,
    this.connectTimeout = const Duration(seconds: 5),
    this.rpcTimeout = const Duration(seconds: 8),
    this.attachmentTimeout = const Duration(seconds: 15),
    this.pollInterval = const Duration(milliseconds: 200),
    this.reconnectInterval = const Duration(seconds: 5),
    this.onError,
    this.onPublished,
    DateTime Function()? clock,
    int? hostPid,
  }) : _clock = clock ?? _utcNow,
       _hostPid = hostPid ?? pid {
    if (!isValidLogicalAppId(appId)) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Logical appId must follow <app.org>.<app.name>.',
      );
    }
    if (reconnectInterval <= Duration.zero) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Session reconnect interval must be positive.',
      );
    }
  }

  static DateTime _utcNow() => DateTime.now().toUtc();

  final FlutterLaunchPlan plan;
  final String appId;
  final SessionStore store;
  final VmServiceConnector connector;
  final Duration sessionTtl;
  final Duration connectTimeout;
  final Duration rpcTimeout;
  final Duration attachmentTimeout;
  final Duration pollInterval;

  /// Delay between a completed check and the next single handshake attempt.
  final Duration reconnectInterval;

  /// Receives safe check failures. Consecutive identical errors are suppressed.
  final void Function(InspectionException error)? onError;

  /// Receives token-free metadata after each initial or replacement write.
  final void Function(SessionSummary summary)? onPublished;

  final DateTime Function() _clock;
  final int _hostPid;

  String? _flutterAppId;
  Uri? _endpoint;
  bool _webReady = false;
  bool _started = false;
  bool _closed = false;
  Future<void>? _closeTask;
  Future<SessionSummary?>? _publishTask;
  Future<SessionSummary?>? _pendingCheck;
  Timer? _reconnectTimer;
  VmServiceSession? _activeSession;
  OwnedSessionRecord? _ownedRecord;
  InspectionException? _lastError;

  /// The latest published token-free summary, which readers verify live.
  SessionSummary? get publishedSummary => _ownedRecord?.descriptor.toSummary();

  /// The latest check's safe error, cleared by a successful check.
  InspectionException? get lastError => _lastError;

  /// Once discovery triggers publishing, tracks the first attachment attempt.
  /// Later publications are available via [onPublished] and [publishedSummary].
  Future<SessionSummary?>? get publishFuture => _publishTask;

  /// Consumes one machine event from [FlutterProcess] for [plan].
  void onMachineEvent(FlutterMachineEvent event) {
    if (_closed) return;
    if (event.kind == FlutterMachineEventKind.start && _flutterAppId == null) {
      _flutterAppId = event.appId;
      return;
    }
    if (event.appId != _flutterAppId) return;
    switch (event.kind) {
      case FlutterMachineEventKind.webLaunchUrl:
        if (plan.webOrigin != null && event.webUrl == plan.webOrigin) {
          _webReady = true;
        }
      case FlutterMachineEventKind.started:
        _started = true;
      case FlutterMachineEventKind.debugPort:
        final endpoint = event.privateDebugEndpoint;
        if (_endpoint == null &&
            endpoint != null &&
            (plan.webOrigin == null || _webReady)) {
          _endpoint = endpoint;
        }
      case FlutterMachineEventKind.stop:
        close().ignore();
        return;
      case FlutterMachineEventKind.start:
        return;
    }
    if (_started && _endpoint != null && _publishTask == null) {
      _publishTask = _startCheck(_endpoint!, attachmentTimeout);
    }
  }

  /// Removes the exact owned session descriptor and stops future publication.
  Future<void> close() => _closeTask ??= _close();

  Future<void> _close() async {
    _closed = true;
    _reconnectTimer?.cancel();
    await _activeSession?.dispose();
    final pending = _pendingCheck;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    await _removeOwnedIfPresent();
  }

  Future<SessionSummary?> _startCheck(Uri endpoint, Duration attachmentWindow) {
    final pending = _check(endpoint, attachmentWindow).whenComplete(() {
      if (_closed || _lastError?.code == InspectionErrorCode.invalidEndpoint) {
        return;
      }
      _reconnectTimer = Timer(reconnectInterval, () {
        unawaited(_startCheck(endpoint, Duration.zero));
      });
    });
    _pendingCheck = pending;
    pending.ignore();
    return pending;
  }

  Future<SessionSummary?> _check(
    Uri endpoint,
    Duration attachmentWindow,
  ) async {
    final SessionSummary? summary;
    try {
      summary = await _publishIfChanged(endpoint, attachmentWindow);
    } on InspectionException catch (error) {
      _reportError(error);
      return null;
    } catch (_) {
      _reportError(
        const InspectionException(
          InspectionErrorCode.transportFailed,
          'Could not publish the local VF inspection session.',
        ),
      );
      return null;
    }
    if (_closed) return null;
    _lastError = null;
    if (summary != null) onPublished?.call(summary);
    return summary;
  }

  Future<SessionSummary?> _publishIfChanged(
    Uri rawEndpoint,
    Duration attachmentWindow,
  ) async {
    final String projectId;
    final FlutterLaunchEnvironment current;
    try {
      projectId = await loadProjectAppId(plan.workingDirectory);
      current = await FlutterLaunchEnvironment.load(
        plan.workingDirectory,
        plan.environment,
      );
    } on Object {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'Could not verify the current launch inspection policy.',
      );
    }
    final role = current.managedMapping?.role;
    final debugEnabled = current.defines['VF_DEBUG_INSPECTION'] == 'true';
    final mcpEnabled = current.defines['VF_MCP_ENABLED'] == 'true';
    if (role == null ||
        projectId != appId ||
        plan.mode != FlutterBuildMode.debug ||
        !debugEnabled ||
        !plan.arguments.contains('--dart-define=VF_ENV_ROLE=${role.name}') ||
        !plan.arguments.contains('--dart-define=VF_DEBUG_INSPECTION=true') ||
        !plan.arguments.contains('--dart-define=VF_MCP_ENABLED=$mcpEnabled')) {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'The selected launch does not match the current managed inspection policy.',
      );
    }
    final expectedRole = VfDiagnosticRole.values.byName(role.name);
    final production = expectedRole == VfDiagnosticRole.production;
    final session = await VmServiceSession.connect(
      rawEndpoint,
      connector: connector,
      timeout: connectTimeout,
    );
    _activeSession = session;
    final VfSessionHandshake handshake;
    try {
      if (_closed) return null;
      handshake = await session.handshake(
        appId: appId,
        environment: plan.environment,
        projectId: projectId,
        client: SessionClientRole.cli,
        expectedTarget: plan.target,
        rpcTimeout: rpcTimeout,
        attachmentTimeout: attachmentWindow,
        pollInterval: pollInterval,
      );
    } finally {
      await session.dispose();
      _activeSession = null;
    }
    if (_closed) return null;
    if (handshake.identity.role != expectedRole ||
        handshake.identity.buildMode?.name != plan.mode.name) {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'Live runtime role or build mode did not match the selected launch.',
      );
    }
    final allowedClients = <VfDiagnosticClient>{
      VfDiagnosticClient.cli,
      VfDiagnosticClient.devtools,
      if (!production && mcpEnabled && handshake.claims.mcpEnabled)
        VfDiagnosticClient.mcp,
      if (!production && handshake.claims.automaticCaptureEnabled)
        VfDiagnosticClient.automaticCapture,
    };
    final denial = handshake.claims.denialFor(
      client: VfDiagnosticClient.cli,
      authenticatedLocalConnection: true,
      expectedProjectId: projectId,
      expectedIdentity: handshake.identity,
      allowedClients: allowedClients,
      allowProductionDebug: production && debugEnabled,
    );
    if (denial != null) {
      throw const InspectionException(
        InspectionErrorCode.authorizationDenied,
        'Live runtime denied inspection for the selected launch.',
      );
    }

    final previous = _ownedRecord;
    final createdAt = _clock();
    final sameRuntime =
        previous != null &&
        identitiesMatch(previous.descriptor.identity, handshake.identity) &&
        previous.descriptor.projectId == projectId &&
        previous.descriptor.allowProductionDebug ==
            (production && debugEnabled) &&
        previous.descriptor.allowedClients.length == allowedClients.length &&
        previous.descriptor.allowedClients.containsAll(allowedClients);
    if (sameRuntime &&
        previous.descriptor.expiresAt.isAfter(
          createdAt.add(reconnectInterval),
        )) {
      return null;
    }

    final canonicalRoot = await Directory(plan.workingDirectory)
        .resolveSymbolicLinks();
    if (_closed) return null;
    final descriptor = SessionDescriptor(
      recordId: SessionStore.generateRecordId(),
      projectRoot: canonicalRoot,
      identity: handshake.identity,
      target: plan.target,
      endpoint: session.endpoint,
      mcpAllowed: allowedClients.contains(VfDiagnosticClient.mcp),
      projectId: projectId,
      allowedClients: allowedClients,
      allowProductionDebug: production && debugEnabled,
      createdAt: createdAt,
      expiresAt: createdAt.add(sessionTtl),
      deviceId: plan.deviceId,
      webOrigin: plan.webOrigin,
      pid: _hostPid,
    );
    // Keep the existing descriptor if writing the replacement fails.
    _ownedRecord = await store.write(descriptor);
    if (previous != null) await store.removeOwned(previous);
    return sameRuntime ? null : descriptor.toSummary();
  }

  void _reportError(InspectionException error) {
    if (_closed) return;
    final previous = _lastError;
    _lastError = error;
    if (previous?.code == error.code && previous?.message == error.message) {
      return;
    }
    onError?.call(error);
  }

  Future<void> _removeOwnedIfPresent() async {
    final owned = _ownedRecord;
    if (owned == null) return;
    _ownedRecord = null;
    await store.removeOwned(owned);
  }
}
