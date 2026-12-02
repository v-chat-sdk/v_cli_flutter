/// Machine-readable error categories surfaced by the VF DevTools extension.
enum VfDevtoolsErrorCode {
  invalidArguments,
  sessionNotFound,
  ambiguousSession,
  staleSession,
  unauthorized,
  unavailable,
  protocolError,
  transportFailed,
  timeout,
}

/// Sanitized, read-only inspection failure safe to render in the DevTools UI.
final class VfDevtoolsException implements Exception {
  const VfDevtoolsException(this.code, this.message, {this.remoteErrorCode});

  final VfDevtoolsErrorCode code;
  final String message;
  final String? remoteErrorCode;

  @override
  String toString() => 'VfDevtoolsException(${code.name}): $message';
}
