import 'package:vf_contracts/vf_contracts.dart';

import '../flutter/flutter_launch_plan.dart';
import 'inspection_exception.dart';
import 'session_protocol.dart';
import 'session_summary.dart';

const int vfSessionDescriptorVersion = 2;

final _recordIdPattern = RegExp(r'^[a-zA-Z0-9_-]{8,128}$');

/// Private project-local session rendezvous record stored under `.vf/sessions`.
///
/// The authenticated loopback [endpoint] is kept strictly internal to host
/// tooling and never serialized into [toSummary] or [toString].
final class SessionDescriptor {
  SessionDescriptor({
    required this.recordId,
    required this.projectRoot,
    required this.identity,
    required this.target,
    required Uri endpoint,
    required bool mcpAllowed,
    String? projectId,
    Set<VfDiagnosticClient>? allowedClients,
    this.allowProductionDebug = false,
    required DateTime createdAt,
    required DateTime expiresAt,
    this.deviceId,
    this.webOrigin,
    this.pid,
  }) : endpoint = validateAuthenticatedLoopbackEndpoint(endpoint),
       projectId = projectId ?? identity.appId,
       allowedClients = _clientCeiling(
         identity,
         allowedClients,
         mcpAllowed: mcpAllowed,
         allowProductionDebug: allowProductionDebug,
       ),
       createdAt = createdAt.toUtc(),
       expiresAt = expiresAt.toUtc() {
    if (!_recordIdPattern.hasMatch(recordId)) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor has an invalid record identifier.',
      );
    }
    if (!isVfDiagnosticId(this.projectId) ||
        !identity.isRoleAware ||
        !identity.hasSafeIdentifiers) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor requires a role-aware identity and valid project ID.',
      );
    }
    if (projectRoot.isEmpty) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor requires a canonical project root.',
      );
    }
    if (!this.expiresAt.isAfter(this.createdAt)) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor expiry must be after its creation time.',
      );
    }
    if (webOrigin != null && !_isSafeLoopbackWebOrigin(webOrigin!)) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor webOrigin must be a clean loopback HTTP origin.',
      );
    }
  }

  factory SessionDescriptor.fromJson(
    Map<String, Object?> json, {
    required String expectedProjectRoot,
  }) {
    if (json['version'] is! int ||
        json['version'] != vfSessionDescriptorVersion) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Unsupported session descriptor version.',
      );
    }
    final recordId = json['recordId'];
    final projectRoot = json['projectRoot'];
    final projectId = json['projectId'];
    final identityRaw = json['identity'];
    final targetRaw = json['target'];
    final endpointRaw = json['endpoint'];
    final allowedClientsRaw = json['allowedClients'];
    final allowProductionDebug = json['allowProductionDebug'];
    final createdAtRaw = json['createdAt'];
    final expiresAtRaw = json['expiresAt'];
    final deviceId = json['deviceId'];
    final webOriginRaw = json['webOrigin'];
    final pid = json['pid'];
    if (recordId is! String ||
        projectRoot is! String ||
        projectId is! String ||
        identityRaw is! Map ||
        !identityRaw.keys.every((key) => key is String) ||
        targetRaw is! String ||
        endpointRaw is! String ||
        allowedClientsRaw is! List ||
        allowedClientsRaw.length > VfDiagnosticClient.values.length ||
        allowedClientsRaw.any((client) => client is! String) ||
        allowProductionDebug is! bool ||
        createdAtRaw is! String ||
        expiresAtRaw is! String ||
        (deviceId != null && deviceId is! String) ||
        (webOriginRaw != null && webOriginRaw is! String) ||
        (pid != null && (pid is! int || pid <= 0))) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor is missing required fields or has invalid types.',
      );
    }
    if (projectRoot != expectedProjectRoot) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor does not belong to the requested project.',
      );
    }
    final VfDiagnosticIdentity identity;
    final FlutterLaunchTarget target;
    final Set<VfDiagnosticClient> allowedClients;
    try {
      identity = VfDiagnosticIdentity.fromJson(
        Map<String, Object?>.from(identityRaw),
      );
      target = FlutterLaunchTarget.values.byName(targetRaw);
      allowedClients = {
        for (final client in allowedClientsRaw.cast<String>())
          VfDiagnosticClient.values.byName(client),
      };
    } on FormatException {
      throw _invalidAuthority;
    } on ArgumentError {
      throw _invalidAuthority;
    }
    if (!identity.isRoleAware ||
        allowedClients.length != allowedClientsRaw.length ||
        _clientCeiling(
              identity,
              allowedClients,
              mcpAllowed: true,
              allowProductionDebug: allowProductionDebug,
            ).length !=
            allowedClients.length) {
      throw _invalidAuthority;
    }

    final endpoint = validateAuthenticatedLoopbackEndpoint(
      Uri.tryParse(endpointRaw),
    );
    final createdAt = DateTime.tryParse(createdAtRaw);
    final expiresAt = DateTime.tryParse(expiresAtRaw);
    if (createdAt == null || expiresAt == null) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor timestamps are invalid.',
      );
    }
    final webOrigin = webOriginRaw is String
        ? Uri.tryParse(webOriginRaw)
        : null;
    if (webOriginRaw != null && webOrigin == null) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor webOrigin is malformed.',
      );
    }
    return SessionDescriptor(
      recordId: recordId,
      projectRoot: projectRoot,
      projectId: projectId,
      identity: identity,
      target: target,
      endpoint: endpoint,
      mcpAllowed: allowedClients.contains(VfDiagnosticClient.mcp),
      allowedClients: allowedClients,
      allowProductionDebug: allowProductionDebug,
      createdAt: createdAt,
      expiresAt: expiresAt,
      deviceId: deviceId as String?,
      webOrigin: webOrigin,
      pid: pid as int?,
    );
  }

  final String recordId;
  final String projectRoot;
  final String projectId;
  final VfDiagnosticIdentity identity;
  final FlutterLaunchTarget target;
  final Uri endpoint;

  /// Local ceiling evaluated with the current authenticated runtime handshake.
  final Set<VfDiagnosticClient> allowedClients;
  final bool allowProductionDebug;

  bool get mcpAllowed => allowedClients.contains(VfDiagnosticClient.mcp);
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? deviceId;
  final Uri? webOrigin;
  final int? pid;

  /// The authentication token segment from [endpoint], used only for redaction.
  String get privateAuthToken => endpoint.pathSegments.first;

  bool isExpiredAt(
    DateTime now, {
    Duration maxClockSkew = const Duration(minutes: 5),
  }) {
    final utcNow = now.toUtc();
    return !utcNow.isBefore(expiresAt) ||
        createdAt.isAfter(utcNow.add(maxClockSkew));
  }

  /// Returns token-free public metadata for CLI/MCP listing and reporting.
  SessionSummary toSummary() => SessionSummary(
    recordId: recordId,
    projectRoot: projectRoot,
    identity: identity,
    target: target,
    mcpAllowed: mcpAllowed,
    createdAt: createdAt,
    expiresAt: expiresAt,
    deviceId: deviceId,
    webOrigin: webOrigin,
  );

  /// Serializes the full private descriptor for mode-0600 storage only.
  Map<String, Object?> toPrivateRecordJson() => {
    'version': vfSessionDescriptorVersion,
    'recordId': recordId,
    'projectRoot': projectRoot,
    'projectId': projectId,
    'identity': identity.toJson(),
    'target': target.name,
    'endpoint': endpoint.toString(),
    'allowedClients': [
      for (final client in VfDiagnosticClient.values)
        if (allowedClients.contains(client)) client.name,
    ],
    'allowProductionDebug': allowProductionDebug,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    if (deviceId != null) 'deviceId': deviceId,
    if (webOrigin != null) 'webOrigin': webOrigin.toString(),
    if (pid != null) 'pid': pid,
  };

  @override
  String toString() =>
      'SessionDescriptor(recordId: $recordId, appId: ${identity.appId}, '
      'env: ${identity.environment}, sessionId: ${identity.sessionId})';
}

const _invalidAuthority = InspectionException(
  InspectionErrorCode.malformedDescriptor,
  'Session descriptor has an invalid identity, launch target, or client grant.',
);

Set<VfDiagnosticClient> _clientCeiling(
  VfDiagnosticIdentity identity,
  Set<VfDiagnosticClient>? requested, {
  required bool mcpAllowed,
  required bool allowProductionDebug,
}) {
  if (identity.buildMode != VfDiagnosticBuildMode.debug) return const {};
  final production = identity.role == VfDiagnosticRole.production;
  if (production && !allowProductionDebug) return const {};
  final candidates =
      requested ??
      {
        VfDiagnosticClient.cli,
        VfDiagnosticClient.devtools,
        if (mcpAllowed) VfDiagnosticClient.mcp,
      };
  return Set.unmodifiable({
    for (final client in candidates)
      if ((client != VfDiagnosticClient.mcp || (mcpAllowed && !production)) &&
          (client != VfDiagnosticClient.automaticCapture || !production))
        client,
  });
}

bool _isSafeLoopbackWebOrigin(Uri uri) =>
    (uri.scheme == 'http' || uri.scheme == 'https') &&
    isLoopbackHost(uri.host) &&
    uri.userInfo.isEmpty &&
    !uri.hasQuery &&
    !uri.hasFragment &&
    (uri.path.isEmpty || uri.path == '/');
