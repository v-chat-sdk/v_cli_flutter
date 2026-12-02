import 'package:vf_contracts/vf_contracts.dart';

import 'mcp_tool_error.dart';

/// A session whose exact project and identity the host has verified as MCP.
typedef VfMcpSessionBinding = ({
  String projectId,
  VfDiagnosticIdentity identity,
  VfRoleAwareDiagnosticReader reader,
});

/// Authorized identities returned by the project-scoped discovery callback.
typedef VfMcpSessionList = ({
  List<VfDiagnosticIdentity> identities,
  bool truncated,
});

/// Default MCP server name advertised during STDIO initialization.
const String vfMcpServerName = 'vf_mcp';

/// Default MCP server version advertised during STDIO initialization.
const String vfMcpServerVersion = '0.1.0-dev.1';

/// Read-only MCP tool name for bounded diagnostic snapshots.
const String vfMcpSnapshotToolName = 'vf_snapshot';

/// Read-only MCP tool name for bounded diagnostic events.
const String vfMcpEventsToolName = 'vf_events';

/// Default event sequence cursor when omitted.
const int vfMcpDefaultEventsAfter = 0;

/// Default maximum number of events returned per `vf_events` call.
const int vfMcpDefaultEventsLimit = 50;

/// Hard upper bound on events returned per `vf_events` call.
const int vfMcpMaxEventsLimit = 100;

/// Maximum exact JSON integer sequence cursor supported across VM and Web.
const int vfMcpMaxAfterSequence = 9007199254740991;

/// Default UTF-8 byte cap for JSON-encoded tool request arguments.
const int vfMcpDefaultMaxRequestBytes = 4096;

/// Default UTF-8 byte cap for JSON-encoded tool response payloads.
const int vfMcpDefaultMaxResponseBytes = 65536;

/// Default UTF-8 byte cap for a single newline-delimited incoming STDIO frame.
const int vfMcpDefaultMaxIncomingFrameBytes = 65536;

/// Default timeout applied to each injected diagnostic reader call.
const Duration vfMcpDefaultToolTimeout = Duration(seconds: 10);

/// Maximum character length permitted for a session identifier.
const int vfMcpMaxSessionIdLength = 128;

final RegExp _sessionIdPattern = RegExp(r'^[A-Za-z0-9._:-]+$');

/// Configuration and strict safety bounds for `VfMcpServer` and
/// `VfInspectionTools`.
final class VfMcpServerConfig {
  /// Creates a bounded MCP server configuration.
  const VfMcpServerConfig({
    this.serverName = vfMcpServerName,
    this.serverVersion = vfMcpServerVersion,
    this.sessionId,
    this.maxRequestBytes = vfMcpDefaultMaxRequestBytes,
    this.maxResponseBytes = vfMcpDefaultMaxResponseBytes,
    this.maxIncomingFrameBytes = vfMcpDefaultMaxIncomingFrameBytes,
    this.maxEventsLimit = vfMcpMaxEventsLimit,
    this.defaultEventsLimit = vfMcpDefaultEventsLimit,
    this.toolTimeout = vfMcpDefaultToolTimeout,
    this.errorMapper,
  });

  /// Server name advertised in `initialize` responses.
  final String serverName;

  /// Server version advertised in `initialize` responses.
  final String serverVersion;

  /// Optional exact diagnostic session ID bound when the server starts.
  final String? sessionId;

  /// Maximum UTF-8 bytes accepted for JSON-encoded tool arguments.
  final int maxRequestBytes;

  /// Maximum UTF-8 bytes emitted in a single tool response payload.
  final int maxResponseBytes;

  /// Maximum UTF-8 bytes accepted for one incoming STDIO JSON-RPC line.
  final int maxIncomingFrameBytes;

  /// Maximum `limit` allowed for `vf_events` calls (must be 1..100).
  final int maxEventsLimit;

  /// Default `limit` applied when `vf_events` omits `limit`.
  final int defaultEventsLimit;

  /// Per-call timeout applied to `VfDiagnosticReader` reads.
  final Duration toolTimeout;

  /// Optional host mapper converting injected reader errors to safe MCP errors.
  final VfMcpErrorMapper? errorMapper;

  /// Validates all configuration bounds before starting the server.
  void validate() {
    if (serverName.trim().isEmpty) {
      throw ArgumentError.value(serverName, 'serverName', 'Must not be empty.');
    }
    if (serverVersion.trim().isEmpty) {
      throw ArgumentError.value(
        serverVersion,
        'serverVersion',
        'Must not be empty.',
      );
    }
    final boundSessionId = sessionId;
    if (boundSessionId != null && !isValidVfMcpSessionId(boundSessionId)) {
      throw ArgumentError.value(
        boundSessionId,
        'sessionId',
        'Must be 1..$vfMcpMaxSessionIdLength safe ASCII characters.',
      );
    }
    _requirePositive(maxRequestBytes, 'maxRequestBytes');
    _requirePositive(maxResponseBytes, 'maxResponseBytes');
    _requirePositive(maxIncomingFrameBytes, 'maxIncomingFrameBytes');
    if (maxEventsLimit < 1 || maxEventsLimit > vfMcpMaxEventsLimit) {
      throw RangeError.range(
        maxEventsLimit,
        1,
        vfMcpMaxEventsLimit,
        'maxEventsLimit',
      );
    }
    if (defaultEventsLimit < 1 || defaultEventsLimit > maxEventsLimit) {
      throw RangeError.range(
        defaultEventsLimit,
        1,
        maxEventsLimit,
        'defaultEventsLimit',
      );
    }
    if (toolTimeout <= Duration.zero) {
      throw RangeError.value(
        toolTimeout.inMicroseconds,
        'toolTimeout',
        'Must be positive.',
      );
    }
  }

  static void _requirePositive(int value, String name) {
    if (value <= 0) {
      throw RangeError.value(value, name, 'Must be positive.');
    }
  }
}

/// Returns whether [value] is a well-formed, bounded diagnostic session ID.
bool isValidVfMcpSessionId(String value) =>
    value.isNotEmpty &&
    value.length <= vfMcpMaxSessionIdLength &&
    _sessionIdPattern.hasMatch(value);
