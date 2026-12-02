import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';

const String kDefaultClientName = 'vf_p3_5_mcp_stdio_client';
const String kDefaultClientVersion = '0.0.1-probe';
const String kDefaultToolName = 'vf_probe_marker';
const String kDefaultExpectedMarker = 'VF-P3.5-MCP-STDIO-PROBE-v1';
const int kDefaultMaxInputBytes = 4096;
const int kDefaultMaxResponseBytes = 65536;
const int kMaxCapturedStderrBytes = 8192;
const Duration kDefaultStepTimeout = Duration(seconds: 10);
const Duration kDefaultExitTimeout = Duration(seconds: 5);

/// Exception thrown when an MCP STDIO probe fails or violates safety bounds.
final class McpStdioProbeException implements Exception {
  const McpStdioProbeException(this.message, {this.stderrOutput = ''});

  final String message;
  final String stderrOutput;

  @override
  String toString() {
    if (stderrOutput.isEmpty) {
      return 'McpStdioProbeException: $message';
    }
    return 'McpStdioProbeException: $message\nChild stderr:\n$stderrOutput';
  }
}

/// Configuration for running an independent MCP STDIO probe against a peer.
///
/// Defaults to the disposable P3.5 peer script, and supports launching an
/// arbitrary local binary and argument list (e.g. `vf mcp serve` in P6)
/// without shell expansion.
final class McpStdioProbeConfig {
  const McpStdioProbeConfig({
    required this.executable,
    required this.arguments,
    this.workingDirectory,
    this.toolName = kDefaultToolName,
    this.toolArguments = const <String, Object?>{},
    this.expectedMarker,
    this.stepTimeout = kDefaultStepTimeout,
    this.exitTimeout = kDefaultExitTimeout,
    this.maxInputBytes = kDefaultMaxInputBytes,
    this.maxResponseBytes = kDefaultMaxResponseBytes,
    this.requireReadOnlyTool = true,
  });

  final String executable;
  final List<String> arguments;
  final String? workingDirectory;
  final String toolName;
  final Map<String, Object?> toolArguments;
  final String? expectedMarker;
  final Duration stepTimeout;
  final Duration exitTimeout;
  final int maxInputBytes;
  final int maxResponseBytes;
  final bool requireReadOnlyTool;
}

/// Structured result produced by [McpStdioProbeClient.run].
final class McpStdioProbeResult {
  const McpStdioProbeResult({
    required this.protocolVersion,
    required this.serverName,
    required this.serverVersion,
    required this.listedTools,
    required this.calledTool,
    required this.readOnlyHint,
    required this.responseText,
    required this.stdoutBytesRead,
    required this.childExitCode,
  });

  final String protocolVersion;
  final String serverName;
  final String serverVersion;
  final List<String> listedTools;
  final String calledTool;
  final bool? readOnlyHint;
  final String responseText;
  final int stdoutBytesRead;
  final int childExitCode;

  Map<String, Object?> toJson() => <String, Object?>{
    'protocolVersion': protocolVersion,
    'serverName': serverName,
    'serverVersion': serverVersion,
    'listedTools': listedTools,
    'calledTool': calledTool,
    'readOnlyHint': readOnlyHint,
    'responseText': responseText,
    'stdoutBytesRead': stdoutBytesRead,
    'childExitCode': childExitCode,
  };
}

/// Independent MCP STDIO client helper using `package:dart_mcp`.
final class McpStdioProbeClient {
  const McpStdioProbeClient();

  Future<McpStdioProbeResult> run(McpStdioProbeConfig config) async {
    _validateConfig(config);
    final encodedInputBytes = utf8.encode(jsonEncode(config.toolArguments));
    if (encodedInputBytes.length > config.maxInputBytes) {
      throw McpStdioProbeException(
        'Tool input size (${encodedInputBytes.length} bytes) exceeds '
        'maxInputBytes (${config.maxInputBytes}).',
      );
    }
    final process = await Process.start(
      config.executable,
      config.arguments,
      workingDirectory: config.workingDirectory,
      runInShell: false,
    );
    final stderrBuffer = StringBuffer();
    var stderrBytes = 0;
    final stderrSub = process.stderr.listen((chunk) {
      if (stderrBytes >= kMaxCapturedStderrBytes) {
        return;
      }
      final remaining = kMaxCapturedStderrBytes - stderrBytes;
      final slice = chunk.length <= remaining
          ? chunk
          : chunk.sublist(0, remaining);
      stderrBytes += slice.length;
      stderrBuffer.write(utf8.decode(slice, allowMalformed: true));
    });
    var stdoutBytesRead = 0;
    McpStdioProbeException? responseCapError;
    final cappedStdout = process.stdout.transform(
      StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (chunk, sink) {
          stdoutBytesRead += chunk.length;
          if (stdoutBytesRead > config.maxResponseBytes) {
            responseCapError ??= McpStdioProbeException(
              'Server stdout exceeded maxResponseBytes '
              '(${config.maxResponseBytes}).',
            );
            sink.close();
            return;
          }
          sink.add(chunk);
        },
      ),
    );
    final client = MCPClient(
      Implementation(name: kDefaultClientName, version: kDefaultClientVersion),
    );
    ServerConnection? connection;
    var shutdownComplete = false;
    try {
      final channel = stdioChannel(input: cappedStdout, output: process.stdin);
      connection = client.connectServer(channel);
      final initResult = await connection
          .initialize(
            InitializeRequest(
              protocolVersion: ProtocolVersion.latestSupported,
              capabilities: client.capabilities,
              clientInfo: client.implementation,
            ),
          )
          .timeout(
            config.stepTimeout,
            onTimeout: () => throw McpStdioProbeException(
              'Timed out waiting for MCP initialize response after '
              '${config.stepTimeout.inMilliseconds}ms.',
            ),
          );
      final negotiatedVersion = initResult.protocolVersion;
      if (negotiatedVersion == null || !negotiatedVersion.isSupported) {
        throw McpStdioProbeException(
          'Unsupported MCP protocol version: '
          '${negotiatedVersion?.versionString ?? 'null'}.',
        );
      }
      connection.notifyInitialized();
      final listResult = await connection
          .listTools(ListToolsRequest())
          .timeout(
            config.stepTimeout,
            onTimeout: () => throw McpStdioProbeException(
              'Timed out waiting for tools/list after '
              '${config.stepTimeout.inMilliseconds}ms.',
            ),
          );
      final matchedTools = listResult.tools
          .where((tool) => tool.name == config.toolName)
          .toList(growable: false);
      if (matchedTools.isEmpty) {
        throw McpStdioProbeException(
          'Tool "${config.toolName}" not listed by server. '
          'Available: ${listResult.tools.map((t) => t.name).toList()}.',
        );
      }
      final targetTool = matchedTools.single;
      final annotations = targetTool.toolAnnotations;
      if (config.requireReadOnlyTool) {
        if (annotations?.readOnlyHint == false ||
            annotations?.destructiveHint == true) {
          throw McpStdioProbeException(
            'Tool "${config.toolName}" is not marked read-only safe.',
          );
        }
      }
      final callResult = await connection
          .callTool(
            CallToolRequest(
              name: config.toolName,
              arguments: config.toolArguments,
            ),
          )
          .timeout(
            config.stepTimeout,
            onTimeout: () => throw McpStdioProbeException(
              'Timed out waiting for tools/call "${config.toolName}" after '
              '${config.stepTimeout.inMilliseconds}ms.',
            ),
          );
      if (callResult.isError == true) {
        final errorDetail = _extractText(callResult.content);
        throw McpStdioProbeException(
          'Tool "${config.toolName}" returned isError=true: $errorDetail',
        );
      }
      final responseText = _extractText(callResult.content);
      final responseByteLength = utf8.encode(responseText).length;
      if (responseByteLength > config.maxResponseBytes) {
        throw McpStdioProbeException(
          'Tool response size ($responseByteLength bytes) exceeds '
          'maxResponseBytes (${config.maxResponseBytes}).',
        );
      }
      final expectedMarker = config.expectedMarker;
      if (expectedMarker != null && !responseText.contains(expectedMarker)) {
        throw McpStdioProbeException(
          'Tool "${config.toolName}" response did not contain expected marker '
          '"$expectedMarker".',
        );
      }
      await _closeClientAndStdin(client, process);
      shutdownComplete = true;
      final exitCode = await _awaitCleanExit(process, config.exitTimeout);
      await stderrSub.cancel();
      if (exitCode != 0) {
        throw McpStdioProbeException(
          'MCP peer exited with non-zero status $exitCode.',
          stderrOutput: stderrBuffer.toString().trim(),
        );
      }
      return McpStdioProbeResult(
        protocolVersion: negotiatedVersion.versionString,
        serverName: initResult.serverInfo.name,
        serverVersion: initResult.serverInfo.version,
        listedTools: listResult.tools
            .map((tool) => tool.name)
            .toList(growable: false),
        calledTool: config.toolName,
        readOnlyHint: annotations?.readOnlyHint,
        responseText: responseText,
        stdoutBytesRead: stdoutBytesRead,
        childExitCode: exitCode,
      );
    } on McpStdioProbeException catch (error) {
      await _cleanupAfterFailure(
        client: client,
        process: process,
        stderrSub: stderrSub,
        shutdownComplete: shutdownComplete,
        exitTimeout: config.exitTimeout,
      );
      if (error.stderrOutput.isNotEmpty || stderrBuffer.isEmpty) {
        rethrow;
      }
      throw McpStdioProbeException(
        error.message,
        stderrOutput: stderrBuffer.toString().trim(),
      );
    } catch (error) {
      await _cleanupAfterFailure(
        client: client,
        process: process,
        stderrSub: stderrSub,
        shutdownComplete: shutdownComplete,
        exitTimeout: config.exitTimeout,
      );
      if (responseCapError != null) {
        throw McpStdioProbeException(
          responseCapError!.message,
          stderrOutput: stderrBuffer.toString().trim(),
        );
      }
      throw McpStdioProbeException(
        'MCP STDIO probe failed: $error',
        stderrOutput: stderrBuffer.toString().trim(),
      );
    }
  }

  void _validateConfig(McpStdioProbeConfig config) {
    if (config.executable.trim().isEmpty) {
      throw const McpStdioProbeException('Executable path must not be empty.');
    }
    if (config.toolName.trim().isEmpty) {
      throw const McpStdioProbeException('Tool name must not be empty.');
    }
    if (config.maxInputBytes <= 0 || config.maxResponseBytes <= 0) {
      throw const McpStdioProbeException(
        'maxInputBytes and maxResponseBytes must be positive integers.',
      );
    }
    if (config.stepTimeout <= Duration.zero ||
        config.exitTimeout <= Duration.zero) {
      throw const McpStdioProbeException(
        'stepTimeout and exitTimeout must be positive durations.',
      );
    }
  }

  String _extractText(List<Content> contents) {
    final buffer = StringBuffer();
    for (final content in contents) {
      if (content.isText) {
        buffer.write((content as TextContent).text);
      }
    }
    return buffer.toString();
  }

  Future<void> _closeClientAndStdin(MCPClient client, Process process) async {
    try {
      await client.shutdown();
    } catch (_) {
      // Best-effort shutdown before forcing stdin close.
    }
    try {
      await process.stdin.close();
    } catch (_) {
      // Stdin may already be closed by channel shutdown.
    }
  }

  Future<int> _awaitCleanExit(Process process, Duration timeout) async {
    try {
      return await process.exitCode.timeout(timeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigterm);
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -9,
        );
      }
      throw McpStdioProbeException(
        'MCP peer did not exit cleanly within ${timeout.inMilliseconds}ms.',
      );
    }
  }

  Future<void> _cleanupAfterFailure({
    required MCPClient client,
    required Process process,
    required StreamSubscription<List<int>> stderrSub,
    required bool shutdownComplete,
    required Duration exitTimeout,
  }) async {
    if (!shutdownComplete) {
      await _closeClientAndStdin(client, process);
    }
    try {
      await process.exitCode.timeout(exitTimeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigterm);
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -9,
        );
      }
    }
    await stderrSub.cancel();
  }
}

/// Resolves the default disposable peer script adjacent to this client script.
String resolveDefaultPeerScriptPath() {
  final scriptFile = File.fromUri(Platform.script);
  final sibling = File.fromUri(
    scriptFile.parent.uri.resolve('mcp_stdio_probe_peer.dart'),
  );
  if (sibling.existsSync()) {
    return sibling.path;
  }
  return File('compatibility_tests/inspection/mcp_stdio_probe_peer.dart')
      .absolute
      .path;
}

Future<void> main(List<String> args) async {
  final parsed = _parseCliArgs(args);
  if (parsed.showHelp) {
    stdout.writeln(_usage);
    return;
  }
  try {
    final result = await const McpStdioProbeClient().run(parsed.config);
    if (parsed.jsonOutput) {
      stdout.writeln(jsonEncode(result.toJson()));
    } else {
      stdout.writeln(
        'MCP STDIO probe passed: protocol=${result.protocolVersion}, '
        'server=${result.serverName}@${result.serverVersion}, '
        'tool=${result.calledTool}, exit=${result.childExitCode}',
      );
      stdout.writeln('Response: ${result.responseText}');
    }
  } on McpStdioProbeException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

const String _usage =
    '''
Usage: dart run compatibility_tests/inspection/mcp_stdio_client.dart [options] [-- <extra-peer-args>]

Options:
  --executable <path>        Peer binary to launch (defaults to Dart SDK running mcp_stdio_probe_peer.dart).
  --arg <value>              Repeatable argument passed to the peer binary (no shell).
  --session <id>             Session ID forwarded to the default disposable peer.
  --tool <name>              Read-only MCP tool to call (default: $kDefaultToolName).
  --args-json <json>         JSON object passed as tool call arguments (default: {}).
  --expected-marker <text>   Require tool response text to contain this marker.
  --no-expected-marker       Disable the default expected marker check.
  --timeout-ms <ms>          Per-step timeout in milliseconds (default: 10000).
  --exit-timeout-ms <ms>     Clean child exit timeout in milliseconds (default: 5000).
  --max-input-bytes <n>      Maximum UTF-8 bytes allowed for tool arguments (default: $kDefaultMaxInputBytes).
  --max-response-bytes <n>   Maximum UTF-8 bytes allowed from peer stdout/response (default: $kDefaultMaxResponseBytes).
  --json                     Print structured JSON output.
  --help                     Show this usage message.
''';

({McpStdioProbeConfig config, bool jsonOutput, bool showHelp}) _parseCliArgs(
  List<String> args,
) {
  String? executable;
  final peerArgs = <String>[];
  String? sessionId;
  var toolName = kDefaultToolName;
  var toolArguments = const <String, Object?>{};
  String? expectedMarker;
  var disableExpectedMarker = false;
  var stepTimeout = kDefaultStepTimeout;
  var exitTimeout = kDefaultExitTimeout;
  var maxInputBytes = kDefaultMaxInputBytes;
  var maxResponseBytes = kDefaultMaxResponseBytes;
  var jsonOutput = false;
  var showHelp = false;
  for (var index = 0; index < args.length; index++) {
    final arg = args[index];
    if (arg == '--') {
      peerArgs.addAll(args.sublist(index + 1));
      break;
    }
    if (arg == '--help' || arg == '-h') {
      showHelp = true;
    } else if (arg == '--json') {
      jsonOutput = true;
    } else if (arg == '--no-expected-marker') {
      disableExpectedMarker = true;
    } else if (arg == '--executable') {
      executable = _nextValue(args, ++index, '--executable');
    } else if (arg.startsWith('--executable=')) {
      executable = arg.substring('--executable='.length);
    } else if (arg == '--arg') {
      peerArgs.add(_nextValue(args, ++index, '--arg'));
    } else if (arg.startsWith('--arg=')) {
      peerArgs.add(arg.substring('--arg='.length));
    } else if (arg == '--session') {
      sessionId = _nextValue(args, ++index, '--session');
    } else if (arg.startsWith('--session=')) {
      sessionId = arg.substring('--session='.length);
    } else if (arg == '--tool') {
      toolName = _nextValue(args, ++index, '--tool');
    } else if (arg.startsWith('--tool=')) {
      toolName = arg.substring('--tool='.length);
    } else if (arg == '--args-json') {
      toolArguments = _parseJsonObject(
        _nextValue(args, ++index, '--args-json'),
      );
    } else if (arg.startsWith('--args-json=')) {
      toolArguments = _parseJsonObject(arg.substring('--args-json='.length));
    } else if (arg == '--expected-marker') {
      expectedMarker = _nextValue(args, ++index, '--expected-marker');
    } else if (arg.startsWith('--expected-marker=')) {
      expectedMarker = arg.substring('--expected-marker='.length);
    } else if (arg == '--timeout-ms') {
      stepTimeout = Duration(
        milliseconds: _parsePositiveInt(
          _nextValue(args, ++index, '--timeout-ms'),
          '--timeout-ms',
        ),
      );
    } else if (arg.startsWith('--timeout-ms=')) {
      stepTimeout = Duration(
        milliseconds: _parsePositiveInt(
          arg.substring('--timeout-ms='.length),
          '--timeout-ms',
        ),
      );
    } else if (arg == '--exit-timeout-ms') {
      exitTimeout = Duration(
        milliseconds: _parsePositiveInt(
          _nextValue(args, ++index, '--exit-timeout-ms'),
          '--exit-timeout-ms',
        ),
      );
    } else if (arg.startsWith('--exit-timeout-ms=')) {
      exitTimeout = Duration(
        milliseconds: _parsePositiveInt(
          arg.substring('--exit-timeout-ms='.length),
          '--exit-timeout-ms',
        ),
      );
    } else if (arg == '--max-input-bytes') {
      maxInputBytes = _parsePositiveInt(
        _nextValue(args, ++index, '--max-input-bytes'),
        '--max-input-bytes',
      );
    } else if (arg.startsWith('--max-input-bytes=')) {
      maxInputBytes = _parsePositiveInt(
        arg.substring('--max-input-bytes='.length),
        '--max-input-bytes',
      );
    } else if (arg == '--max-response-bytes') {
      maxResponseBytes = _parsePositiveInt(
        _nextValue(args, ++index, '--max-response-bytes'),
        '--max-response-bytes',
      );
    } else if (arg.startsWith('--max-response-bytes=')) {
      maxResponseBytes = _parsePositiveInt(
        arg.substring('--max-response-bytes='.length),
        '--max-response-bytes',
      );
    } else {
      stderr.writeln('Unsupported argument: $arg');
      exit(64);
    }
  }
  final usingDefaultPeer = executable == null;
  final resolvedExecutable = executable ?? Platform.resolvedExecutable;
  final resolvedArgs = usingDefaultPeer
      ? <String>[
          'run',
          resolveDefaultPeerScriptPath(),
          if (sessionId != null) ...<String>['--session', sessionId],
          ...peerArgs,
        ]
      : peerArgs;
  final resolvedMarker = disableExpectedMarker
      ? null
      : (expectedMarker ?? (usingDefaultPeer ? kDefaultExpectedMarker : null));
  return (
    config: McpStdioProbeConfig(
      executable: resolvedExecutable,
      arguments: resolvedArgs,
      toolName: toolName,
      toolArguments: toolArguments,
      expectedMarker: resolvedMarker,
      stepTimeout: stepTimeout,
      exitTimeout: exitTimeout,
      maxInputBytes: maxInputBytes,
      maxResponseBytes: maxResponseBytes,
    ),
    jsonOutput: jsonOutput,
    showHelp: showHelp,
  );
}

String _nextValue(List<String> args, int index, String flag) {
  if (index >= args.length) {
    stderr.writeln('Missing value for $flag.');
    exit(64);
  }
  return args[index];
}

int _parsePositiveInt(String raw, String flag) {
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed <= 0) {
    stderr.writeln('Invalid positive integer for $flag: $raw');
    exit(64);
  }
  return parsed;
}

Map<String, Object?> _parseJsonObject(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      stderr.writeln('Expected JSON object for --args-json.');
      exit(64);
    }
    return decoded;
  } on FormatException catch (error) {
    stderr.writeln('Invalid JSON for --args-json: ${error.message}');
    exit(64);
  }
}
