import 'package:vf_contracts/vf_contracts.dart';

import '../flutter/flutter_launch_plan.dart';

/// Public, token-free metadata describing one discovered local VF session.
final class SessionSummary {
  const SessionSummary({
    required this.recordId,
    required this.projectRoot,
    required this.identity,
    required this.target,
    required this.mcpAllowed,
    required this.createdAt,
    required this.expiresAt,
    this.deviceId,
    this.webOrigin,
  });

  final String recordId;
  final String projectRoot;
  final VfDiagnosticIdentity identity;
  final FlutterLaunchTarget target;
  final bool mcpAllowed;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? deviceId;
  final Uri? webOrigin;

  Map<String, Object?> toJson() => {
    'version': vfDiagnosticProtocolVersion,
    'recordId': recordId,
    'projectRoot': projectRoot,
    'identity': identity.toJson(),
    'target': target.name,
    'mcpAllowed': mcpAllowed,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    if (deviceId != null) 'deviceId': deviceId,
    if (webOrigin != null) 'webOrigin': webOrigin.toString(),
  };

  @override
  String toString() =>
      'SessionSummary(appId: ${identity.appId}, env: ${identity.environment}, '
      'instanceId: ${identity.instanceId}, sessionId: ${identity.sessionId}, '
      'target: ${target.name})';
}
