import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'inspection_tools.dart';
import 'mcp_config.dart';

/// Local read-only STDIO MCP server backed by an injected diagnostic reader.
///
/// Only bounded, sanitized snapshot and event inspection tools are exposed.
/// All stdout output is reserved strictly for newline-delimited JSON-RPC 2.0
/// protocol frames produced by `package:dart_mcp`.
final class VfMcpServer extends MCPServer with ToolsSupport {
  VfMcpServer._(
    super.channel, {
    required this._tools,
    required VfMcpServerConfig config,
    super.protocolLogSink,
  }) : super.fromStreamChannel(
         implementation: Implementation(
           name: config.serverName,
           version: config.serverVersion,
         ),
         instructions: _tools.isRoleAware
             ? 'Read-only VF diagnostic inspection server for authorized '
                   'debug sessions in the configured project.'
             : 'Read-only VF diagnostic inspection server. Exposes bounded '
                   'snapshot and event reads for one pre-selected authorized debug '
                   'session.',
       );

  /// Creates an MCP server wired to byte streams (defaults to process STDIO).
  factory VfMcpServer.stdio({
    required VfDiagnosticReader reader,
    VfMcpServerConfig config = const VfMcpServerConfig(),
    Stream<List<int>>? input,
    StreamSink<List<int>>? output,
    Sink<String>? protocolLogSink,
  }) {
    config.validate();
    final tools = VfInspectionTools(reader: reader, config: config);
    final boundedInput = _boundIncomingFrames(
      input ?? stdin,
      config.maxIncomingFrameBytes,
    );
    final channel = stdioChannel(input: boundedInput, output: output ?? stdout);
    return VfMcpServer._(
      channel,
      tools: tools,
      config: config,
      protocolLogSink: protocolLogSink,
    );
  }

  /// Starts a local read-only STDIO MCP server and awaits clean shutdown.
  static Future<void> serveStdio({
    required VfDiagnosticReader reader,
    VfMcpServerConfig config = const VfMcpServerConfig(),
    Stream<List<int>>? input,
    StreamSink<List<int>>? output,
    Sink<String>? protocolLogSink,
  }) async {
    final server = VfMcpServer.stdio(
      reader: reader,
      config: config,
      input: input,
      output: output,
      protocolLogSink: protocolLogSink,
    );
    await server.done;
  }

  /// Serves targeted reads for an already verified session or explicit project
  /// discovery. A discovery host supplies both callbacks and reauthorizes the
  /// exact selected session through the returned reader on every read.
  /// Each input line carries one JSON-RPC object. If provided,
  /// [protocolLogSink] receives only outgoing frame byte counts.
  static Future<void> serveRoleAwareStdio({
    required String projectId,
    VfMcpSessionBinding? boundSession,
    FutureOr<VfMcpSessionBinding> Function(String sessionId)? resolveSession,
    FutureOr<VfMcpSessionList> Function()? discoverSessions,
    VfMcpServerConfig config = const VfMcpServerConfig(),
    Stream<List<int>>? input,
    StreamSink<List<int>>? output,
    Sink<String>? protocolLogSink,
  }) async {
    final tools = VfInspectionTools.roleAware(
      projectId: projectId,
      config: config,
      boundSession: boundSession,
      resolveSession: resolveSession,
      discoverSessions: discoverSessions,
    );
    final frames = StreamController<List<int>>(sync: true);
    final destination = output ?? stdout;
    final lines = frames.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final forwarding = destination.addStream(
      lines.map((line) {
        final bytes = utf8.encode('${_safeRpcFrame(line)}\n');
        protocolLogSink?.add('>>> JSON-RPC frame (${bytes.length} bytes)\n');
        return bytes;
      }),
    );
    final server = VfMcpServer._(
      stdioChannel(
        input: _roleIncomingFrames(
          input ?? stdin,
          config.maxIncomingFrameBytes,
        ),
        output: frames.sink,
      ),
      tools: tools,
      config: config,
    );
    try {
      await Future.wait([server.done, forwarding], eagerError: true);
    } finally {
      await server.shutdown();
      await destination.close();
    }
  }

  final VfInspectionTools _tools;
  bool _toolsRegistered = false;

  @override
  FutureOr<InitializeResult> initialize(InitializeRequest request) async {
    if (!_toolsRegistered) {
      _toolsRegistered = true;
      for (final tool in _tools.tools) {
        registerTool(
          tool,
          (call) => switch (tool.name) {
            vfMcpSnapshotToolName => _tools.callSnapshot(call.arguments),
            vfMcpEventsToolName => _tools.callEvents(call.arguments),
            _ => _tools.callSessions(call.arguments),
          },
          validateArguments: false,
        );
      }
    }
    return super.initialize(request);
  }

  @override
  Future<CallToolResult> callTool(CallToolRequest request) async {
    try {
      if (_tools.isRoleAware) {
        // CallToolRequest.arguments collapses explicit null into absence.
        final params = request as Map<String, Object?>;
        if (params case {'arguments': final Object? arguments}
            when arguments is! Map<String, Object?>) {
          await shutdown();
          return CallToolResult(content: const [], isError: true);
        }
        if (!ready) return _tools.notReadyError();
      }
      if (!_tools.hasTool(request.name)) return _tools.unknownToolError();
      return await super.callTool(request);
    } catch (error) {
      return _tools.mapUnexpectedError(error);
    }
  }

  @override
  Future<void> shutdown() {
    _tools.close();
    return super.shutdown();
  }
}

Stream<List<int>> _boundIncomingFrames(
  Stream<List<int>> input,
  int maxFrameBytes,
) {
  var currentLineBytes = 0;
  var exceeded = false;
  return input.transform(
    StreamTransformer<List<int>, List<int>>.fromHandlers(
      handleData: (chunk, sink) {
        if (exceeded) {
          return;
        }
        for (final byte in chunk) {
          if (byte == 0x0A) {
            currentLineBytes = 0;
          } else {
            currentLineBytes++;
            if (currentLineBytes > maxFrameBytes) {
              exceeded = true;
              sink.close();
              return;
            }
          }
        }
        sink.add(chunk);
      },
    ),
  );
}

// The pinned RPC SDK includes original requests and internal stacks in
// generated errors. Keep its standard status code and correlation ID only.
String _safeRpcFrame(String text) {
  if (!text.contains('"error":')) return text;
  final frame = jsonDecode(text);
  if (frame is! Map || frame['error'] is! Map) return text;
  final error = frame['error'] as Map;
  final code = error['code'];
  final message = switch (code) {
    -32700 => 'Parse error.',
    -32600 => 'Invalid request.',
    -32601 => 'Method not found.',
    -32602 => 'Invalid parameters.',
    -32603 => 'Internal error.',
    _ => 'Request failed.',
  };
  return jsonEncode({
    'jsonrpc': '2.0',
    'id': frame['id'],
    'error': {'code': code, 'message': message},
  });
}

// Deliver complete UTF-8 lines only. The package's LineSplitter also accepts
// a lone CR and an unterminated tail, neither of which is a STDIO frame here.
Stream<List<int>> _roleIncomingFrames(
  Stream<List<int>> input,
  int maxFrameBytes,
) async* {
  final line = <int>[];
  try {
    await for (final chunk in input) {
      for (final byte in chunk) {
        if (byte == 0x0A) {
          if (line.indexOf(0x0D) case final cr
              when cr != -1 && cr != line.length - 1) {
            return;
          }
          // The pinned SDK also accepts JSON-RPC arrays. Exclude them before
          // it can assemble an aggregate response from multiple requests.
          if (!utf8.decode(line).trimLeft().startsWith('{')) return;
          yield [...line, byte];
          line.clear();
        } else {
          if (line.length == maxFrameBytes) return;
          line.add(byte);
        }
      }
    }
  } on Object {
    // A failed byte source or invalid UTF-8 is terminal for this connection.
    // EOF lets the SDK close normally and cancel the active reads.
    return;
  }
}
