import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_mcp/vf_mcp.dart';

const _stepTimeout = Duration(seconds: 10);
const _exitTimeout = Duration(seconds: 5);

Future<String> _resolvePackageConfigPath() async {
  final uri = await Isolate.packageConfig;
  if (uri == null) {
    throw StateError('Unable to resolve active Dart package_config.json URI.');
  }
  return File.fromUri(uri).path;
}

Future<({Directory tempDir, String scriptPath})> _writePeerHarness() async {
  final tempDir = await Directory.systemTemp.createTemp('vf_mcp_stdio_test_');
  final script = File.fromUri(tempDir.uri.resolve('peer.dart'));
  await script.writeAsString(_peerHarnessSource);
  return (tempDir: tempDir, scriptPath: script.path);
}

Future<void> _shutdownProcess(MCPClient client, Process process) async {
  try {
    await client.shutdown();
  } catch (_) {}
  try {
    await process.stdin.close();
  } catch (_) {}
}

void main() {
  late Directory harnessDir;
  late String peerScriptPath;
  late String packageConfigPath;

  setUpAll(() async {
    packageConfigPath = await _resolvePackageConfigPath();
    final created = await _writePeerHarness();
    harnessDir = created.tempDir;
    peerScriptPath = created.scriptPath;
  });

  tearDownAll(() async {
    if (await harnessDir.exists()) {
      await harnessDir.delete(recursive: true);
    }
  });

  Future<Process> startPeer(List<String> peerArgs) => Process.start(
    Platform.resolvedExecutable,
    <String>['--packages=$packageConfigPath', peerScriptPath, ...peerArgs],
    runInShell: false,
  );

  test('completes independent STDIO initialize, tools/list, bounded reads, framing checks, and clean exit', () async {
    final process = await startPeer(const <String>[
      '--mode=normal',
      '--session=sess-stdio-1',
    ]);
    final stderrBuffer = StringBuffer();
    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .listen(stderrBuffer.write);
    final rawStdoutController = StreamController<List<int>>();
    final rawStdoutBytes = <int>[];
    final stdoutSub = process.stdout.listen(
      (chunk) {
        rawStdoutBytes.addAll(chunk);
        rawStdoutController.add(chunk);
      },
      onError: rawStdoutController.addError,
      onDone: rawStdoutController.close,
    );

    final client = MCPClient(
      Implementation(name: 'vf_mcp_stdio_test_client', version: '0.0.1'),
    );
    try {
      final channel = stdioChannel(
        input: rawStdoutController.stream,
        output: process.stdin,
      );
      final connection = client.connectServer(channel);
      final initResult = await connection
          .initialize(
            InitializeRequest(
              protocolVersion: ProtocolVersion.latestSupported,
              capabilities: client.capabilities,
              clientInfo: client.implementation,
            ),
          )
          .timeout(_stepTimeout);
      expect(initResult.protocolVersion, isNotNull);
      expect(initResult.protocolVersion!.isSupported, isTrue);
      expect(initResult.serverInfo.name, vfMcpServerName);
      expect(initResult.serverInfo.version, vfMcpServerVersion);
      connection.notifyInitialized();

      final listResult = await connection
          .listTools(ListToolsRequest())
          .timeout(_stepTimeout);
      expect(listResult.tools.map((tool) => tool.name).toList(), [
        vfMcpSnapshotToolName,
        vfMcpEventsToolName,
      ]);
      for (final tool in listResult.tools) {
        final annotations = tool.toolAnnotations;
        expect(annotations, isNotNull);
        expect(annotations!.readOnlyHint, isTrue);
        expect(annotations.destructiveHint, isFalse);
        expect(annotations.idempotentHint, isTrue);
        expect(annotations.openWorldHint, isFalse);
      }

      final snapCall = await connection
          .callTool(
            CallToolRequest(
              name: vfMcpSnapshotToolName,
              arguments: const <String, Object?>{},
            ),
          )
          .timeout(_stepTimeout);
      expect(snapCall.isError, isNot(isTrue));
      final snapText = (snapCall.content.single as TextContent).text;
      expect(snapText, isNot(contains('secret-stdio-token')));
      final snapshot = VfDiagnosticSnapshot.fromJson(
        jsonDecode(snapText) as Map<String, Object?>,
      );
      expect(snapshot.identity.sessionId, 'sess-stdio-1');
      expect(snapshot.sequence, 1);

      final secondSnapCall = await connection
          .callTool(
            CallToolRequest(
              name: vfMcpSnapshotToolName,
              arguments: const <String, Object?>{},
            ),
          )
          .timeout(_stepTimeout);
      final secondSnap = VfDiagnosticSnapshot.fromJson(
        jsonDecode((secondSnapCall.content.single as TextContent).text)
            as Map<String, Object?>,
      );
      expect(secondSnap.sequence, 2);

      final eventsPage1 = await connection
          .callTool(
            CallToolRequest(
              name: vfMcpEventsToolName,
              arguments: const <String, Object?>{'after': 0, 'limit': 1},
            ),
          )
          .timeout(_stepTimeout);
      expect(eventsPage1.isError, isNot(isTrue));
      final page1Json = jsonDecode(
        (eventsPage1.content.single as TextContent).text,
      ) as Map<String, Object?>;
      expect(page1Json['version'], vfDiagnosticProtocolVersion);
      expect(page1Json['sessionId'], 'sess-stdio-1');
      expect(page1Json['status'], 'current');
      expect(page1Json['nextSequence'], 1);
      expect(page1Json['events'], hasLength(1));

      final eventsPage2 = await connection
          .callTool(
            CallToolRequest(
              name: vfMcpEventsToolName,
              arguments: const <String, Object?>{'after': 1, 'limit': 5},
            ),
          )
          .timeout(_stepTimeout);
      expect(eventsPage2.isError, isNot(isTrue));
      final page2Json = jsonDecode(
        (eventsPage2.content.single as TextContent).text,
      ) as Map<String, Object?>;
      expect(page2Json['status'], 'current');
      expect(page2Json['nextSequence'], 2);
      expect(page2Json['events'], hasLength(1));

      final unknownCall = await connection
          .callTool(
            CallToolRequest(
              name: 'vf_eval_mutation',
              arguments: const <String, Object?>{'code': 'rm -rf'},
            ),
          )
          .timeout(_stepTimeout);
      expect(unknownCall.isError, isTrue);
      final unknownJson = jsonDecode(
        (unknownCall.content.single as TextContent).text,
      ) as Map<String, Object?>;
      expect(unknownJson['error'], 'unknown_tool');
      expect(jsonEncode(unknownJson), isNot(contains('rm -rf')));

      await _shutdownProcess(client, process);
      final code = await process.exitCode.timeout(_exitTimeout);
      expect(code, 0, reason: 'stderr: $stderrBuffer');
    } finally {
      await _shutdownProcess(client, process);
      await stdoutSub.cancel();
      await stderrSub.cancel();
    }

    // Every non-empty stdout line must be strict JSON-RPC 2.0 protocol JSON.
    final stdoutString = utf8.decode(rawStdoutBytes);
    expect(stdoutString, isNot(contains('\x1B[')));
    final lines = LineSplitter.split(stdoutString)
        .where((line) => line.isNotEmpty)
        .toList();
    expect(lines, isNotEmpty);
    for (final line in lines) {
      final decoded = jsonDecode(line);
      expect(decoded, isA<Map<String, Object?>>());
      expect((decoded as Map<String, Object?>)['jsonrpc'], '2.0');
    }
  });

  test('enforces production denial, release/session absence, stale restart, and timeouts over STDIO', () async {
    for (final scenario in const [
      (mode: 'prod_denied', expectedError: 'mcp_denied'),
      (mode: 'release_absent', expectedError: 'session_not_found'),
      (mode: 'stale_session', expectedError: 'stale_session'),
      (mode: 'timeout', expectedError: 'timeout'),
    ]) {
      final process = await startPeer(<String>[
        '--mode=${scenario.mode}',
        '--session=sess-stdio-1',
      ]);
      final stderrSub = process.stderr.drain<void>();
      final client = MCPClient(
        Implementation(name: 'vf_mcp_stdio_error_client', version: '0.0.1'),
      );
      try {
        final channel = stdioChannel(
          input: process.stdout,
          output: process.stdin,
        );
        final connection = client.connectServer(channel);
        final init = await connection
            .initialize(
              InitializeRequest(
                protocolVersion: ProtocolVersion.latestSupported,
                capabilities: client.capabilities,
                clientInfo: client.implementation,
              ),
            )
            .timeout(_stepTimeout);
        expect(init.protocolVersion?.isSupported, isTrue);
        connection.notifyInitialized();

        final result = await connection
            .callTool(
              CallToolRequest(
                name: vfMcpSnapshotToolName,
                arguments: const <String, Object?>{},
              ),
            )
            .timeout(_stepTimeout);
        expect(result.isError, isTrue, reason: scenario.mode);
        final payload = jsonDecode(
          (result.content.single as TextContent).text,
        ) as Map<String, Object?>;
        expect(payload['version'], vfDiagnosticProtocolVersion);
        expect(payload['error'], scenario.expectedError);
        expect(jsonEncode(payload), isNot(contains('#0')));

        await _shutdownProcess(client, process);
        final exitCode = await process.exitCode.timeout(_exitTimeout);
        expect(exitCode, 0, reason: scenario.mode);
      } finally {
        await _shutdownProcess(client, process);
        await stderrSub;
      }
    }
  });

  test(
    'closes cleanly when an incoming STDIO frame exceeds maxIncomingFrameBytes',
    () async {
      final process = await startPeer(const <String>[
        '--mode=normal',
        '--session=sess-stdio-1',
        '--max-frame-bytes=256',
      ]);
      final stdoutFuture = process.stdout.drain<void>();
      final stderrFuture = process.stderr.drain<void>();
      process.stdin.writeln('{"jsonrpc":"2.0","pad":"${'x' * 512}"}');
      await process.stdin.flush();
      await process.stdin.close();
      final exitCode = await process.exitCode.timeout(_exitTimeout);
      await stdoutFuture;
      await stderrFuture;
      expect(exitCode, 0);
    },
  );
}

const String _peerHarnessSource = r'''
import 'dart:async';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_mcp/vf_mcp.dart';

final _time = DateTime.utc(2026, 11, 25, 12, 0, 0);

final class _FixtureError implements Exception {
  const _FixtureError(this.code, this.message);

  final String code;
  final String message;
}

final class _HarnessReader implements VfDiagnosticReader {
  _HarnessReader({required this.mode, required this.sessionId});

  final String mode;
  final String sessionId;
  int _readCount = 0;

  VfDiagnosticIdentity get _identity => VfDiagnosticIdentity(
    appId: 'com.example.vf_acceptance',
    environment: 'dev',
    instanceId: 'inst-stdio-1',
    sessionId: sessionId,
  );

  @override
  Future<VfDiagnosticSnapshot> snapshot() async {
    _readCount++;
    switch (mode) {
      case 'prod_denied':
        throw const _FixtureError(
          'mcp_denied',
          'MCP inspection is denied for production environments.',
        );
      case 'release_absent':
        throw const _FixtureError(
          'session_not_found',
          'No active VF debug session matched.',
        );
      case 'stale_session':
        throw const _FixtureError(
          'stale_session',
          'Live runtime identity no longer matches the recorded session.',
        );
      case 'timeout':
        return Completer<VfDiagnosticSnapshot>().future;
      default:
        return VfDiagnosticSnapshot(
          identity: _identity,
          sequence: _readCount,
          time: _time,
          sections: const <String, Object?>{
            'vf.flutter': <String, Object?>{
              'scopes': 2,
              'token': 'secret-stdio-token',
            },
          },
        );
    }
  }

  @override
  Future<VfDiagnosticPage> readEvents({
    required String sessionId,
    int after = 0,
    int limit = 50,
  }) async {
    final all = <VfDiagnosticEvent>[
      VfDiagnosticEvent(
        identity: _identity,
        sequence: 1,
        time: _time,
        category: 'lifecycle',
        severity: 'info',
        operation: 'bootstrap',
        data: const <String, Object?>{'token': 'secret-stdio-token', 'ok': true},
      ),
      VfDiagnosticEvent(
        identity: _identity,
        sequence: 2,
        time: _time,
        category: 'scope',
        severity: 'info',
        operation: 'open',
        scopeId: 'home',
        data: const <String, Object?>{'ok': true},
      ),
    ];
    final filtered = all.where((e) => e.sequence > after).take(limit).toList();
    return (
      events: filtered,
      status: VfCursorStatus.current,
      nextSequence: filtered.isEmpty ? after : filtered.last.sequence,
    );
  }
}

Future<void> main(List<String> args) async {
  var mode = 'normal';
  var sessionId = 'sess-stdio-1';
  var maxFrameBytes = vfMcpDefaultMaxIncomingFrameBytes;
  for (final arg in args) {
    if (arg.startsWith('--mode=')) {
      mode = arg.substring('--mode='.length);
    } else if (arg.startsWith('--session=')) {
      sessionId = arg.substring('--session='.length);
    } else if (arg.startsWith('--max-frame-bytes=')) {
      maxFrameBytes = int.parse(arg.substring('--max-frame-bytes='.length));
    }
  }
  await VfMcpServer.serveStdio(
    reader: _HarnessReader(mode: mode, sessionId: sessionId),
    config: VfMcpServerConfig(
      sessionId: sessionId,
      maxIncomingFrameBytes: maxFrameBytes,
      toolTimeout: mode == 'timeout'
          ? const Duration(milliseconds: 50)
          : vfMcpDefaultToolTimeout,
      errorMapper: (error) => error is _FixtureError
          ? VfMcpToolError(code: error.code, message: error.message)
          : null,
    ),
  );
  exit(0);
}
''';
