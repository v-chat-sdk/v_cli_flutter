import 'diagnostic_field_policy.dart';
import 'diagnostic_identity.dart';

/// The authorization handshake version, separate from retained record encoding.
const int vfDiagnosticHandshakeVersion = 2;

enum VfDiagnosticClient { cli, devtools, mcp, automaticCapture }

enum VfDiagnosticDenial {
  unverifiedConnection,
  identityMismatch,
  nonDebug,
  inspectionDisabled,
  productionDenied,
  clientDisabled,
}

/// Runtime claims from the same authenticated connection used for live reads.
/// Decoding the payload does not grant access.
final class VfDiagnosticHandshake {
  VfDiagnosticHandshake({
    required this.projectId,
    required this.identity,
    required this.inspectionEnabled,
    required this.mcpEnabled,
    required this.automaticCaptureEnabled,
  }) {
    if (!isVfDiagnosticId(projectId) ||
        !identity.isRoleAware ||
        !identity.hasSafeIdentifiers) {
      throw const FormatException('Invalid role-aware diagnostic identity.');
    }
  }

  factory VfDiagnosticHandshake.fromJson(Map<String, Object?> json) {
    if (json['version'] is! int ||
        json['version'] != vfDiagnosticHandshakeVersion) {
      throw const FormatException('Unsupported diagnostic handshake version.');
    }
    return VfDiagnosticHandshake(
      projectId: wireString(json, 'projectId'),
      identity: VfDiagnosticIdentity.fromJson(wireMap(json, 'identity')),
      inspectionEnabled: _wireFlag(json, 'inspectionEnabled'),
      mcpEnabled: _wireFlag(json, 'mcpEnabled'),
      automaticCaptureEnabled: _wireFlag(json, 'automaticCaptureEnabled'),
    );
  }

  final String projectId;
  final VfDiagnosticIdentity identity;
  final bool inspectionEnabled;
  final bool mcpEnabled;
  final bool automaticCaptureEnabled;

  Map<String, Object?> toJson() => {
    'version': vfDiagnosticHandshakeVersion,
    'projectId': projectId,
    'identity': identity.toJson(),
    'inspectionEnabled': inspectionEnabled,
    'mcpEnabled': mcpEnabled,
    'automaticCaptureEnabled': automaticCaptureEnabled,
  };

  /// Evaluates a named read against trusted local policy and matched live claims.
  /// Set [authenticatedLocalConnection] only after the transport has verified
  /// the connection that will perform the read. Descriptor policy can restrict
  /// the runtime claims through [allowedClients] and [allowProductionDebug].
  VfDiagnosticDenial? denialFor({
    required VfDiagnosticClient client,
    required bool authenticatedLocalConnection,
    required String expectedProjectId,
    required VfDiagnosticIdentity expectedIdentity,
    required Set<VfDiagnosticClient> allowedClients,
    bool allowProductionDebug = false,
  }) {
    if (!authenticatedLocalConnection) {
      return VfDiagnosticDenial.unverifiedConnection;
    }
    if (projectId != expectedProjectId || identity != expectedIdentity) {
      return VfDiagnosticDenial.identityMismatch;
    }
    if (identity.buildMode != VfDiagnosticBuildMode.debug) {
      return VfDiagnosticDenial.nonDebug;
    }
    if (identity.role == VfDiagnosticRole.production &&
        (!allowProductionDebug ||
            client == VfDiagnosticClient.mcp ||
            client == VfDiagnosticClient.automaticCapture)) {
      return VfDiagnosticDenial.productionDenied;
    }
    if (!inspectionEnabled) return VfDiagnosticDenial.inspectionDisabled;
    if (!allowedClients.contains(client) ||
        (client == VfDiagnosticClient.mcp && !mcpEnabled) ||
        (client == VfDiagnosticClient.automaticCapture &&
            !automaticCaptureEnabled)) {
      return VfDiagnosticDenial.clientDisabled;
    }
    return null;
  }
}

bool _wireFlag(Map<String, Object?> json, String name) {
  final value = json[name];
  if (value is bool) return value;
  throw FormatException('Expected a diagnostic handshake flag for $name.');
}
