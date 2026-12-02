import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/stdio.dart';

const String kProbeServerName = 'vf_p3_5_probe_peer';
const String kProbeServerVersion = '0.0.1-probe';
const String kProbeToolName = 'vf_probe_marker';
const String kDefaultProbeMarker = 'VF-P3.5-MCP-STDIO-PROBE-v1';
const int kMaxMarkerLength = 128;
const int kMaxRequestArgumentsBytes = 2048;
const int kMaxResponsePayloadBytes = 4096;

final RegExp _safeMarkerPattern = RegExp(r'^[A-Za-z0-9._:-]+$');

/// Disposable local-host MCP STDIO server peer for P3.5 feasibility checks.
///
/// Exposes one strictly read-only immutable marker tool over standard STDIO
/// framing from `package:dart_mcp`.
final class McpStdioProbePeer extends MCPServer with ToolsSupport {
  McpStdioProbePeer._(
    super.channel, {
    required this._marker,
    required this._sessionId,
  }) : super.fromStreamChannel(
         implementation: Implementation(
           name: kProbeServerName,
           version: kProbeServerVersion,
         ),
         instructions:
             'Disposable P3.5 read-only probe peer exposing $kProbeToolName.',
       );

  factory McpStdioProbePeer.stdio({
    String marker = kDefaultProbeMarker,
    String? sessionId,
  }) {
    final channel = stdioChannel(input: stdin, output: stdout);
    return McpStdioProbePeer._(channel, marker: marker, sessionId: sessionId);
  }

  final String _marker;
  final String? _sessionId;

  @override
  FutureOr<InitializeResult> initialize(InitializeRequest request) async {
    registerTool(
      Tool(
        name: kProbeToolName,
        title: 'Read P3.5 probe marker',
        description:
            'Returns the immutable P3.5 read-only STDIO probe marker payload.',
        inputSchema: ObjectSchema(
          properties: const <String, Schema>{},
          additionalProperties: false,
        ),
        annotations: ToolAnnotations(
          title: 'Read P3.5 probe marker',
          readOnlyHint: true,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
      ),
      _handleMarkerTool,
      validateArguments: true,
    );
    return super.initialize(request);
  }

  CallToolResult _handleMarkerTool(CallToolRequest request) {
    final encodedArgs = utf8.encode(
      jsonEncode(request.arguments ?? const <String, Object?>{}),
    );
    if (encodedArgs.length > kMaxRequestArgumentsBytes) {
      return CallToolResult(
        isError: true,
        content: <Content>[
          Content.text(
            text:
                'Request arguments exceed $kMaxRequestArgumentsBytes byte cap.',
          ),
        ],
      );
    }
    final payload = <String, Object?>{
      'marker': _marker,
      'protocol': 'mcp-stdio',
      'readOnly': true,
      'serverName': kProbeServerName,
      'serverVersion': kProbeServerVersion,
      if (_sessionId != null) 'session': _sessionId,
    };
    final text = jsonEncode(payload);
    if (utf8.encode(text).length > kMaxResponsePayloadBytes) {
      return CallToolResult(
        isError: true,
        content: <Content>[
          Content.text(
            text:
                'Response payload exceeds $kMaxResponsePayloadBytes byte cap.',
          ),
        ],
      );
    }
    return CallToolResult(content: <Content>[Content.text(text: text)]);
  }
}

Future<void> main(List<String> args) async {
  final parsed = _parseArgs(args);
  final peer = McpStdioProbePeer.stdio(
    marker: parsed.marker,
    sessionId: parsed.sessionId,
  );
  await peer.done;
}

({String marker, String? sessionId}) _parseArgs(List<String> args) {
  var marker = kDefaultProbeMarker;
  String? sessionId;
  for (var index = 0; index < args.length; index++) {
    final arg = args[index];
    if (arg == '--marker') {
      if (index + 1 >= args.length) {
        _failUsage('Missing value for --marker.');
      }
      marker = _validateMarker(args[++index], '--marker');
    } else if (arg.startsWith('--marker=')) {
      marker = _validateMarker(arg.substring('--marker='.length), '--marker');
    } else if (arg == '--session') {
      if (index + 1 >= args.length) {
        _failUsage('Missing value for --session.');
      }
      sessionId = _validateMarker(args[++index], '--session');
    } else if (arg.startsWith('--session=')) {
      sessionId = _validateMarker(
        arg.substring('--session='.length),
        '--session',
      );
    } else {
      _failUsage('Unsupported argument: $arg');
    }
  }
  return (marker: marker, sessionId: sessionId);
}

String _validateMarker(String value, String flagName) {
  if (value.isEmpty ||
      value.length > kMaxMarkerLength ||
      !_safeMarkerPattern.hasMatch(value)) {
    _failUsage(
      'Invalid $flagName value: expected 1..$kMaxMarkerLength safe ASCII chars.',
    );
  }
  return value;
}

Never _failUsage(String message) {
  stderr.writeln(message);
  exit(64);
}
