import 'dart:convert';
import 'dart:io';

import 'mcp_stdio_client.dart';
import 'verify_devtools_discovery.dart';

Future<void> main() async {
  final workspaceRoot = Directory.current.absolute;
  final inspectionDir = Directory.fromUri(
    workspaceRoot.uri.resolve('compatibility_tests/inspection/'),
  );
  final peerScript = File.fromUri(
    inspectionDir.uri.resolve('mcp_stdio_probe_peer.dart'),
  ).path;
  final clientScript = File.fromUri(
    inspectionDir.uri.resolve('mcp_stdio_client.dart'),
  ).path;
  final verifyScript = File.fromUri(
    inspectionDir.uri.resolve('verify_devtools_discovery.dart'),
  ).path;
  final devtoolsProbeDir = Directory.fromUri(
    inspectionDir.uri.resolve('devtools_probe/'),
  );
  var passed = 0;

  Future<void> runCase(String name, Future<void> Function() body) async {
    await body();
    passed++;
    stdout.writeln('PASS: $name');
  }

  await runCase(
    'MCP STDIO client handshake, list, read-only call, clean exit',
    () async {
      final result = await const McpStdioProbeClient().run(
        McpStdioProbeConfig(
          executable: Platform.resolvedExecutable,
          arguments: <String>['run', peerScript],
          expectedMarker: kDefaultExpectedMarker,
        ),
      );
      _expect(
        result.protocolVersion.isNotEmpty,
        'Expected negotiated protocolVersion.',
      );
      _expect(
        result.listedTools.contains(kDefaultToolName),
        'Expected $kDefaultToolName in listed tools: ${result.listedTools}',
      );
      _expect(result.readOnlyHint == true, 'Expected readOnlyHint == true.');
      _expect(result.childExitCode == 0, 'Expected clean child exit code 0.');
      final payload = jsonDecode(result.responseText) as Map<String, Object?>;
      _expect(
        payload['marker'] == kDefaultExpectedMarker,
        'Unexpected marker payload: $payload',
      );
      _expect(payload['readOnly'] == true, 'Expected readOnly == true.');
    },
  );

  await runCase(
    'MCP STDIO client CLI standalone invocation with custom args',
    () async {
      const customMarker = 'VF-P3.5-CUSTOM-MARKER-v1';
      final runResult = await Process.run(
        Platform.resolvedExecutable,
        <String>[
          'run',
          clientScript,
          '--executable',
          Platform.resolvedExecutable,
          '--arg',
          'run',
          '--arg',
          peerScript,
          '--arg',
          '--marker=$customMarker',
          '--arg',
          '--session=probe-session-1',
          '--expected-marker',
          customMarker,
          '--json',
        ],
        workingDirectory: workspaceRoot.path,
        runInShell: false,
      );
      _expect(
        runResult.exitCode == 0,
        'Expected CLI exit 0, got ${runResult.exitCode}: ${runResult.stderr}',
      );
      final summary =
          jsonDecode(runResult.stdout as String) as Map<String, Object?>;
      _expect(
        summary['childExitCode'] == 0,
        'Expected childExitCode 0 in JSON summary.',
      );
      final payload =
          jsonDecode(summary['responseText'] as String) as Map<String, Object?>;
      _expect(
        payload['marker'] == customMarker,
        'Expected custom marker in response.',
      );
      _expect(
        payload['session'] == 'probe-session-1',
        'Expected session in response.',
      );
    },
  );

  await runCase(
    'MCP STDIO client rejects oversized input before launch',
    () async {
      var threw = false;
      try {
        await const McpStdioProbeClient().run(
          McpStdioProbeConfig(
            executable: Platform.resolvedExecutable,
            arguments: <String>['run', peerScript],
            toolArguments: <String, Object?>{'oversized': 'x' * 512},
            maxInputBytes: 64,
          ),
        );
      } on McpStdioProbeException catch (error) {
        threw = error.message.contains('maxInputBytes');
      }
      _expect(threw, 'Expected maxInputBytes McpStdioProbeException.');
    },
  );

  await runCase(
    'MCP STDIO client enforces response byte cap cleanly',
    () async {
      var threw = false;
      try {
        await const McpStdioProbeClient().run(
          McpStdioProbeConfig(
            executable: Platform.resolvedExecutable,
            arguments: <String>['run', peerScript],
            maxResponseBytes: 64,
          ),
        );
      } on McpStdioProbeException catch (error) {
        threw = error.message.contains('maxResponseBytes');
      }
      _expect(threw, 'Expected maxResponseBytes McpStdioProbeException.');
    },
  );

  await runCase('MCP STDIO peer rejects unexpected tool arguments', () async {
    var threw = false;
    try {
      await const McpStdioProbeClient().run(
        McpStdioProbeConfig(
          executable: Platform.resolvedExecutable,
          arguments: <String>['run', peerScript],
          toolArguments: <String, Object?>{'unexpected': 'nope'},
        ),
      );
    } on McpStdioProbeException catch (error) {
      threw = error.message.contains('isError=true');
    }
    _expect(threw, 'Expected schema validation rejection from peer.');
  });

  await runCase(
    'Stock DevTools discovery in fresh isolated conventional Flutter app',
    () async {
      final tempRoot = await Directory.systemTemp.createTemp(
        'vf_p3_5_devtools_consumer_',
      );
      try {
        final appDir = Directory.fromUri(
          tempRoot.uri.resolve('conventional_flutter_app/'),
        );
        await appDir.create(recursive: true);
        final libDir = Directory.fromUri(appDir.uri.resolve('lib/'));
        await libDir.create(recursive: true);
        final probePath = devtoolsProbeDir.absolute.path;
        await File.fromUri(appDir.uri.resolve('pubspec.yaml')).writeAsString('''
name: conventional_flutter_app
description: Disposable conventional Flutter consumer for P3.5 DevTools discovery.
publish_to: none
version: 0.0.1

environment:
  sdk: '>=3.14.0 <4.0.0'

dependencies:
  flutter:
    sdk: flutter

dev_dependencies:
  vf_devtools_probe:
    path: '$probePath'
''');
        await File.fromUri(libDir.uri.resolve('main.dart')).writeAsString('''
import 'package:flutter/widgets.dart';

void main() {
  runApp(const SizedBox.shrink());
}
''');
        final pubGet = await Process.run(
          'flutter',
          <String>['pub', 'get', '--offline'],
          workingDirectory: appDir.path,
          runInShell: false,
        );
        _expect(
          pubGet.exitCode == 0,
          'flutter pub get --offline failed (${pubGet.exitCode}): '
          '${pubGet.stdout}\n${pubGet.stderr}',
        );
        final discoveryResult = await verifyDevToolsDiscovery(
          projectPath: appDir.path,
        );
        _expect(
          discoveryResult.extensionName == kDefaultExtensionName,
          'Unexpected extension name: ${discoveryResult.extensionName}',
        );
        _expect(
          discoveryResult.version == '0.0.1',
          'Unexpected extension version: ${discoveryResult.version}',
        );
        _expect(
          discoveryResult.materialIconCodePoint == 0xe86f,
          'Unexpected materialIconCodePoint: '
          '${discoveryResult.materialIconCodePoint}',
        );
        _expect(
          discoveryResult.markerMatched,
          'Expected static HTML marker match.',
        );
        _expect(
          discoveryResult.declaredInDevDependenciesOnly,
          'Expected dev_dependencies-only declaration.',
        );
        final cliRun = await Process.run(
          Platform.resolvedExecutable,
          <String>['run', verifyScript, '--project', appDir.path, '--json'],
          workingDirectory: workspaceRoot.path,
          runInShell: false,
        );
        _expect(
          cliRun.exitCode == 0,
          'verify_devtools_discovery.dart failed (${cliRun.exitCode}): '
          '${cliRun.stderr}',
        );
        final cliJson =
            jsonDecode(cliRun.stdout as String) as Map<String, Object?>;
        _expect(
          cliJson['extensionName'] == kDefaultExtensionName,
          'CLI JSON mismatch: $cliJson',
        );
        _expect(
          cliJson['markerMatched'] == true,
          'CLI JSON markerMatched mismatch: $cliJson',
        );
      } finally {
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      }
    },
  );

  stdout.writeln('All $passed P3.5 MCP and DevTools fixture tests passed.');
}

void _expect(bool condition, String message) {
  if (!condition) {
    throw StateError(message);
  }
}
