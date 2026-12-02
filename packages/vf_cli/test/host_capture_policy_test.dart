import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/inspection/inspection_exception.dart';
import 'package:vf_cli/src/inspection/session_descriptor.dart';
import 'package:vf_cli/src/inspection/session_protocol.dart';
import 'package:vf_cli/src/inspection/session_store.dart';
import 'package:vf_cli/vf_cli.dart';
import 'package:vf_contracts/vf_contracts.dart';

const _identity = VfDiagnosticIdentity(
  appId: 'com.example.capture_fixture',
  environment: 'dev',
  instanceId: 'capture-instance',
  sessionId: 'capture-session',
  role: VfDiagnosticRole.development,
  buildMode: VfDiagnosticBuildMode.debug,
);

void main() {
  test('retained v1 handshake cannot establish live authority', () {
    expect(
      () => VfSessionHandshake.fromJson({
        'version': vfDiagnosticProtocolVersion,
        'identity': _identity.toJson(),
        'mcpAllowed': true,
      }),
      throwsA(anyOf(isA<InspectionException>(), isA<FormatException>())),
    );
  });

  test('portable v2 claims keep exact role-aware identity', () {
    final wire = VfDiagnosticHandshake(
      projectId: _identity.appId,
      identity: _identity,
      inspectionEnabled: true,
      mcpEnabled: false,
      automaticCaptureEnabled: true,
    );
    expect(VfSessionHandshake.fromJson(wire.toJson()).identity, _identity);
  });

  test('opened-handle storage refuses an insecure existing directory without repairing it', () async {
    final root = await Directory.systemTemp.createTemp('vf-authorized-host-');
    addTearDown(() => root.delete(recursive: true));
    final sessions = Directory('${root.path}/.vf/sessions');
    await sessions.create(recursive: true);
    final permissions = await Process.run('/bin/chmod', ['755', sessions.path]);
    expect(permissions.exitCode, 0);
    final now = DateTime.now().toUtc();
    final descriptor = SessionDescriptor(
      recordId: 'unsafe-mode-fixture',
      projectRoot: await root.resolveSymbolicLinks(),
      identity: _identity,
      target: FlutterLaunchTarget.web,
      endpoint: Uri.parse('ws://127.0.0.1:5179/privateFixture_/ws'),
      mcpAllowed: false,
      createdAt: now,
      expiresAt: now.add(const Duration(minutes: 1)),
    );
    await expectLater(
      SessionStore(projectRoot: root.path).write(descriptor),
      throwsA(
        isA<InspectionException>().having(
          (error) => error.code,
          'code',
          InspectionErrorCode.insecurePermissions,
        ),
      ),
    );
    expect((await sessions.stat()).mode & 0x1ff, 0x1ed);
    expect(await sessions.list().isEmpty, isTrue);
  }, skip: !Platform.isMacOS || Abi.current() != Abi.macosArm64);

  test('command discovery exposes the bounded host diagnostics', () async {
    final root = await Directory.systemTemp.createTemp('vf-diagnostic-schema-');
    addTearDown(() => root.delete(recursive: true));
    final output = StringBuffer();
    final result = await runVf(
      ['commands', '--json'],
      context: CommandContext(
        workingDirectory: root.path,
        writeOut: output.writeln,
        writeError: (_) {},
        directoryExists: (path) => Directory(path).exists(),
        runProcess: (
          _,
          _, {
          required workingDirectory,
          required timeout,
        }) async => throw StateError('Discovery must not launch a tool.'),
      ),
    );
    expect(result, 0);
    final commands = (jsonDecode(output.toString()) as Map)['commands'] as List;
    final paths = commands.map(
      (command) => (command['path'] as List).join(' '),
    );
    expect(
      paths,
      containsAll([
        'inspect',
        'logs',
        'trace',
        'diagnose',
        'report',
        'devtools',
      ]),
    );
    final trace = commands.singleWhere(
      (command) => (command['path'] as List).join(' ') == 'trace',
    ) as Map;
    expect(
      (trace['arguments'] as List).single,
      containsPair('name', 'operation-id'),
    );
    expect((trace['arguments'] as List).single, containsPair('required', true));
    final session = (trace['options'] as List).singleWhere(
      (option) => option['name'] == 'session',
    );
    expect(session, containsPair('required', true));
  });
}
