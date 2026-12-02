/// Stable machine-readable error codes for host inspection operations.
enum InspectionErrorCode {
  invalidArguments('invalid_arguments'),
  invalidEndpoint('invalid_endpoint'),
  insecurePermissions('insecure_permissions'),
  symlinkRejected('symlink_rejected'),
  malformedDescriptor('malformed_descriptor'),
  sessionNotFound('session_not_found'),
  ambiguousSession('ambiguous_session'),
  staleSession('stale_session'),
  mcpDenied('mcp_denied'),
  authorizationDenied('authorization_denied'),
  captureUnavailable('capture_unavailable'),
  platformMismatch('platform_mismatch'),
  transportFailed('transport_failed'),
  protocolError('protocol_error'),
  timeout('timeout');

  const InspectionErrorCode(this.wireCode);

  final String wireCode;
}

/// Safe host-authored inspection failure that never exposes debug tokens.
final class InspectionException implements Exception {
  const InspectionException(this.code, this.message, {this.remoteErrorCode});

  final InspectionErrorCode code;
  final String message;
  final String? remoteErrorCode;

  @override
  String toString() => 'InspectionException(${code.wireCode}): $message';
}
