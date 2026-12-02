import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

/// Machine-readable, safe error returned inside an MCP tool error payload.
final class VfMcpToolError {
  /// Creates a sanitized MCP tool error with a stable [code] and [message].
  const VfMcpToolError({required this.code, required this.message});

  /// Stable snake_case error code included in the JSON error envelope.
  final String code;

  /// Human-readable error description safe for MCP clients.
  final String message;
}

/// Optional host-supplied mapper from domain exceptions to [VfMcpToolError].
typedef VfMcpErrorMapper = VfMcpToolError? Function(Object error);

/// Maps [error] to a safe [VfMcpToolError] without exposing stack traces.
VfMcpToolError mapVfMcpError(Object error, {VfMcpErrorMapper? customMapper}) {
  if (customMapper != null) {
    final mapped = customMapper(error);
    if (mapped != null) {
      return mapped;
    }
  }
  if (error is VfFailure) {
    return VfMcpToolError(code: error.code, message: error.message);
  }
  if (error is TimeoutException) {
    return const VfMcpToolError(
      code: 'timeout',
      message: 'Inspection request timed out.',
    );
  }
  if (error is FormatException) {
    return const VfMcpToolError(
      code: 'protocol_error',
      message: 'Diagnostic reader returned an invalid payload.',
    );
  }
  if (error is RangeError || error is ArgumentError) {
    return const VfMcpToolError(
      code: 'invalid_arguments',
      message: 'Invalid inspection arguments.',
    );
  }
  return const VfMcpToolError(
    code: 'inspection_failed',
    message: 'Diagnostic inspection failed.',
  );
}
