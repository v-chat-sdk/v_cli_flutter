import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vm_service/vm_service.dart';

import 'package:vf_cli/src/command_context.dart';
import 'package:vf_cli/src/command_result.dart';
import 'package:vf_cli/src/commands/diagnose_command.dart';
import 'package:vf_cli/src/commands/inspect_command.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/inspection/session_descriptor.dart';
import 'package:vf_cli/src/inspection/session_protocol.dart';
import 'package:vf_cli/src/inspection/session_reader.dart';
import 'package:vf_cli/src/inspection/session_store.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';

const _first = VfDiagnosticIdentity(
  appId: 'com.example.demo',
  environment: 'dev',
  instanceId: 'instance-a',
  sessionId: 'session-a',
  role: VfDiagnosticRole.development,
  buildMode: VfDiagnosticBuildMode.debug,
);
const _second = VfDiagnosticIdentity(
  appId: 'com.example.demo',
  environment: 'dev',
  instanceId: 'instance-b',
  sessionId: 'session-b',
  role: VfDiagnosticRole.development,
  buildMode: VfDiagnosticBuildMode.debug,
);
const _token = 'fixture-auth-token=';
const _address = 'ws://127.0.0.1:41400/$_token/ws';
const _secondAddress = 'ws://127.0.0.1:41401/$_token/ws';

void main() {
  late Directory project;
  late String root;
  late DateTime now;
  late SessionStore store;
  late List<Uri> connections;
  late List<Map<String, Object?>> requests;
  late VfDiagnosticIdentity liveIdentity;
  late String debugTarget;
  late Map<String, Object?>? readResponse;
  late Map<String, Object?>? eventResponse;
  late int disconnected;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('vf-inspect-');
    root = await project.resolveSymbolicLinks();
    final manifest = EnvironmentManifest.defaults(projectName: 'demo');
    await File('$root/vf.yaml').writeAsString(
      manifest.renderVfYaml().replaceFirst(
        'environments:\n  dev:',
        'default_environment: dev\nenvironments:\n  dev:\n    role: development',
      ),
    );
    await Directory('$root/config').create();
    for (final environment in manifest.environments) {
      await File('$root/${environment.envFile}')
          .writeAsString(manifest.renderEnvFile(environment));
    }
    now = DateTime.utc(2026, 11, 25);
    store = SessionStore(projectRoot: root, clock: () => now);
    connections = [];
    requests = [];
    liveIdentity = _first;
    debugTarget = 'web';
    readResponse = null;
    eventResponse = null;
    disconnected = 0;
  });

  tearDown(() => project.delete(recursive: true));

  Future<void> publish(VfDiagnosticIdentity identity) async {
    await store.write(
      SessionDescriptor(
        recordId: 'record-${identity.sessionId}',
        projectRoot: root,
        identity: identity,
        target: FlutterLaunchTarget.web,
        endpoint: Uri.parse(identity == _first ? _address : _secondAddress),
        mcpAllowed: false,
        createdAt: now,
        expiresAt: now.add(const Duration(minutes: 5)),
        webOrigin: Uri.parse('http://127.0.0.1:5171'),
      ),
    );
  }

  Future<CommandResult> inspect(
    List<String> args, {
    bool globalJson = false,
    String command = 'inspect',
  }) async {
    final reader = SessionReader(
      store: store,
      connector: (endpoint, {required timeout}) async {
        connections.add(endpoint);
        return _fakeVm((method, params) {
          requests.add({'method': method, ...params});
          return switch (method) {
            'getVM' => {
              'type': 'VM',
              'targetCPU': debugTarget == 'web' ? 'Web' : 'arm64',
              'hostCPU': debugTarget == 'web' ? 'DWDS' : 'arm64',
              'operatingSystem': debugTarget == 'web' ? 'macos' : debugTarget,
              'isolates': [
                {'type': '@Isolate', 'id': 'isolates/main', 'name': 'main'},
              ],
            },
            'getIsolate' => {
              'type': 'Isolate',
              'id': params['isolateId'],
              'extensionRPCs': [
                vfSessionExtension,
                vfSnapshotExtension,
                vfEventsExtension,
              ],
            },
            vfSessionExtension => VfDiagnosticHandshake(
              projectId: liveIdentity.appId,
              identity: liveIdentity,
              inspectionEnabled: true,
              mcpEnabled: false,
              automaticCaptureEnabled: true,
            ).toJson(),
            vfSnapshotExtension =>
              readResponse ??
                  _snapshotPage(liveIdentity, now, [
                    _section('vf.flutter', {
                      'scopeId': 'scope-root',
                      'scopeState': 'open',
                    }),
                    _section('vf.scopes', {
                      'activeScopes': 2,
                      'debugEndpoint': _address,
                    }),
                    if (liveIdentity == _second)
                      _section('vf.dependencies', {'count': 3}),
                    _section(
                      'vf.controllers',
                      const {},
                      status: VfDiagnosticSectionStatus.unavailable,
                      reason: 'inspector_timeout',
                    ),
                    _section('vf.router', {'routeCount': 1}),
                    _section('unrelated.provider', {
                      'matchMarker': 'unclassified-plaintext-fixture',
                      'endpoint': _address,
                      'token': _token,
                    }),
                  ]),
            vfEventsExtension =>
              eventResponse ??
                  readResponse ??
                  vfDiagnosticEventPageToJson((
                    identity: liveIdentity,
                    time: now,
                    events: [
                      VfDiagnosticEvent(
                        identity: liveIdentity,
                        sequence: 5,
                        time: now,
                        category: 'probe',
                        severity: 'debug',
                        operation: 'marker',
                        data: {
                          'count': 1,
                          'marker': 'unclassified-plaintext-fixture',
                          'authToken': _token,
                          'note': 'address $_address',
                        },
                      ),
                    ],
                    status: VfDiagnosticPageStatus.retentionGap,
                    gap: (first: 3, last: 4),
                    nextCursor: (
                      identity: liveIdentity,
                      filter: const VfDiagnosticEventFilter(),
                      after: 5,
                    ),
                    oversized: false,
                    droppedCount: 2,
                  )),
            _ => throw StateError('Unexpected fake VM method $method.'),
          };
        }, () => disconnected++);
      },
    );
    final context = CommandContext(
      workingDirectory: root,
      writeOut: (_) =>
          fail('Command results should be returned to the runner.'),
      writeError: (_) =>
          fail('Command results should be returned to the runner.'),
      directoryExists: (_) async => true,
      runProcess: (_, _, {required workingDirectory, required timeout}) =>
          throw StateError('Inspect must not start another process.'),
    );
    final runner = CommandRunner<CommandResult>('vf', 'Test inspector.')
      ..argParser.addFlag('json', negatable: false);
    runner.addCommand(InspectCommand(context, reader: reader));
    runner.addCommand(DiagnoseCommand(context, reader: reader));
    return (await runner.run([if (globalJson) '--json', command, ...args]))!;
  }

  test(
    'diagnose links bounded findings and separates cleanup heuristics',
    () async {
      await publish(_first);
      readResponse = _snapshotPage(_first, now, [
        _section('vf.scopes', {
          'items': [
            {
              'scopeId': 'scope-closing',
              'state': 'closing',
              'activeResourceCount': 1,
              'pendingCreations': 0,
            },
          ],
        }),
      ]);
      eventResponse = vfDiagnosticEventPageToJson((
        identity: _first,
        time: now,
        status: VfDiagnosticPageStatus.current,
        gap: null,
        oversized: false,
        droppedCount: 0,
        nextCursor: null,
        events: [
          VfDiagnosticEvent(
            identity: _first,
            sequence: 1,
            time: now,
            category: 'runtime',
            severity: 'error',
            operation: 'registration_missing',
            scopeId: 'scope-fixture',
          ),
          VfDiagnosticEvent(
            identity: _first,
            sequence: 2,
            time: now,
            category: 'sync',
            severity: 'info',
            operation: 'journal_progress',
            scopeId: 'scope-sync',
            data: {'state': 'conflict'},
          ),
          VfDiagnosticEvent(
            identity: _first,
            sequence: 3,
            time: now,
            category: 'navigation',
            severity: 'info',
            operation: 'route_detach_pending',
            scopeId: 'scope-closing',
          ),
        ],
      ));
      final result = await inspect(['--json'], command: 'diagnose');
      expect(result.exitCode, 0);
      final data = jsonDecode(result.stdout!) as Map<String, Object?>;
      final findings = (data['findings']! as List).cast<Map<String, Object?>>();
      expect(findings.map((row) => row['reason']), [
        'route_detach_pending',
        'conflict',
        'registration_missing',
      ]);
      expect(findings.map((row) => row['ownerId']), [
        'scope-closing',
        'scope-sync',
        'scope-fixture',
      ]);
      expect(
        (data['heuristics']! as List).single,
        containsPair('reason', 'scope_cleanup_in_progress'),
      );
      expect(data['eventCoverage'], containsPair('count', 3));
    },
    skip: !Platform.isMacOS
        ? 'The current private registry is qualified on macOS.'
        : null,
  );

  test('lists only verified safe metadata by exact identity', () async {
    await publish(_first);
    await publish(_second);
    liveIdentity = _second;

    final result = await inspect([
      '--list',
      '--app',
      _second.appId,
      '--env',
      _second.environment,
      '--instance',
      _second.instanceId,
      '--session',
      _second.sessionId,
    ], globalJson: true);
    final json = _decode(result, exit: 0);
    final sessions = json['sessions']! as List;
    expect(sessions, hasLength(1));
    expect(sessions.single['identity'], _second.toJson());
    expect(sessions.single['target'], 'web');
    expect(result.stdout, isNot(contains('127.0.0.1')));
    expect(connections, [Uri.parse(_secondAddress)]);
    expect(disconnected, 1);
  });

  test('reports an empty list in machine and human output', () async {
    expect(
      _decode(await inspect(['--list', '--json']), exit: 0)['sessions'],
      isEmpty,
    );
    final text = await inspect(['--list']);
    expect(text.exitCode, 0);
    expect(text.stdout, contains('No active VF sessions'));
    expect(connections, isEmpty);
  });

  test(
    'refuses ambiguity and reads sanitized providers after selection',
    () async {
      await publish(_first);
      await publish(_second);
      expect(_errorCode(await inspect(['--json'])), 'ambiguous_session');
      expect(connections, isEmpty);

      final result = await inspect(['--session', _first.sessionId, '--json']);
      final snapshot = _decode(result, exit: 0);
      expect(snapshot['identity'], _first.toJson());
      expect(snapshot['sequence'], 3);
      final sections = _sections(snapshot);
      expect(sections['vf.flutter']!['data'], {
        'scopeId': 'scope-root',
        'scopeState': 'open',
      });
      expect(sections['vf.scopes']!['data'], {'activeScopes': 2});
      expect(sections['vf.controllers'], containsPair('status', 'unavailable'));
      expect(
        sections['vf.controllers'],
        containsPair('reason', 'inspector_timeout'),
      );
      expect(sections['unrelated.provider']!['data'], isEmpty);
      expect(result.stdout, isNot(contains('unclassified-plaintext-fixture')));
      expect(connections, [Uri.parse(_address), Uri.parse(_address)]);
      expect(disconnected, 2);
      expect(
        requests
            .where((request) => request['method'] == vfSnapshotExtension)
            .single,
        containsPair('client', 'cli'),
      );

      liveIdentity = _second;
      final selected = _decode(
        await inspect(['--instance', _second.instanceId, '--json']),
        exit: 0,
      );
      expect(selected['identity'], _second.toJson());
      expect(_sections(selected)['vf.dependencies']!['data'], {'count': 3});
      expect(connections, [
        Uri.parse(_address),
        Uri.parse(_address),
        Uri.parse(_secondAddress),
        Uri.parse(_secondAddress),
      ]);
      expect(disconnected, 4);
    },
  );

  test('returns one bounded event page with cursor metadata', () async {
    await publish(_first);
    final json = _decode(
      await inspect([
        '--session',
        _first.sessionId,
        '--events',
        '--after',
        '2',
        '--limit',
        '1',
        '--json',
      ]),
      exit: 0,
    );
    expect(json['identity'], _first.toJson());
    expect(json['status'], VfDiagnosticPageStatus.retentionGap.name);
    expect(json['gap'], {'first': 3, 'last': 4});
    expect((json['nextCursor'] as Map)['after'], 5);
    expect((json['events']! as List).single['data'], {'count': 1});
    final request = requests
        .where((request) => request['method'] == vfEventsExtension)
        .single;
    expect((jsonDecode(request['cursor'] as String) as Map)['after'], 2);
    expect(request, containsPair('limit', '1'));
    expect(disconnected, 2);
  });

  test('rejects a debugger page exceeding the requested limit', () async {
    await publish(_first);
    readResponse = {
      'version': vfDiagnosticHandshakeVersion,
      'identity': _first.toJson(),
      'time': now.toIso8601String(),
      'status': VfDiagnosticPageStatus.current.name,
      'oversized': false,
      'droppedCount': 0,
      'events': [{}, {}],
    };
    final result = await inspect(['--events', '--limit', '1', '--json']);
    expect(_errorCode(result), 'protocol_error');
    expect(disconnected, 2);
  });

  test('bounds deeply nested provider output at serialization', () async {
    await publish(_first);
    Object value = 'unexported-leaf';
    for (var depth = 0; depth < 40; depth++) {
      value = [value];
    }
    readResponse = _snapshotPage(_first, now, [
      _section('vf.state', {'observed': value}),
    ]);
    final result = await inspect(['--session', _first.sessionId, '--json']);
    final snapshot = _decode(result, exit: 0);
    expect(_sections(snapshot)['vf.state']!['data'], isEmpty);
    expect(result.stdout, isNot(contains('unexported-leaf')));
  });

  test(
    'rejects unsafe selectors and invalid mode or cursor options before I/O',
    () async {
      for (final args in [
        ['--session', _address],
        ['--env', ''],
        ['--app', '../demo'],
        ['--list', '--events'],
        ['--list', '--limit', '1'],
        ['--events', '--after=-1'],
        ['--events', '--after', '9007199254740992'],
        ['--events', '--limit', '101'],
        ['--events', '--limit', '0'],
        ['../invalid'],
      ]) {
        expect(
          _errorCode(await inspect([...args, '--json']), exit: 64),
          'invalid_arguments',
        );
      }
      await expectLater(
        inspect(['--endpoint', _address, '--json']),
        throwsA(isA<UsageException>()),
      );
      expect(connections, isEmpty);
      expect(requests, isEmpty);
    },
  );

  test(
    'rejects wrong selectors, restarted sessions, and wrong target',
    () async {
      await publish(_first);
      for (final filters in [
        ['--app', 'com.example.other'],
        ['--env', 'staging'],
        ['--instance', _second.instanceId],
        ['--session', _second.sessionId],
      ]) {
        expect(
          _errorCode(await inspect([...filters, '--json'])),
          'session_not_found',
        );
      }
      expect(connections, isEmpty);

      liveIdentity = _second;
      expect(
        _errorCode(await inspect(['--session', _first.sessionId, '--json'])),
        'stale_session',
      );
      liveIdentity = _first;
      debugTarget = 'android';
      expect(
        _errorCode(await inspect(['--session', _first.sessionId, '--json'])),
        'platform_mismatch',
      );
      expect(disconnected, 2);
      expect(
        requests.map((request) => request['method']),
        isNot(contains(vfSnapshotExtension)),
      );
    },
  );

  test('rejects expired sessions before opening a debugger', () async {
    await publish(_first);
    now = now.add(const Duration(minutes: 5));
    expect(
      _errorCode(await inspect(['--session', _first.sessionId, '--json'])),
      'stale_session',
    );
    expect(connections, isEmpty);
  });

  test(
    'returns host-authored errors for unauthorized and unknown remote failures',
    () async {
      await publish(_first);
      for (final (error, expected) in [
        ('unauthorized', 'authorization_denied'),
        ('private-remote-marker', 'protocol_error'),
      ]) {
        readResponse = {'version': 1, 'error': error, 'message': _address};
        final result = await inspect(['--session', _first.sessionId, '--json']);
        expect(_errorCode(result), expected);
        expect(result.stdout, isNot(contains(error)));
        final text = await inspect(['--session', _first.sessionId]);
        expect(text.exitCode, 1);
        expect(text.stderr, isNot(contains(error)));
        expect(text.stderr, isNot(contains(_token)));
      }
      expect(disconnected, 8);
    },
  );
}

VmService _fakeVm(
  Map<String, Object?> Function(String method, Map<String, Object?> params)
  handle,
  void Function() onDispose,
) {
  final incoming = StreamController<Object?>();
  return VmService(
    incoming.stream,
    (request) {
      final frame = jsonDecode(request) as Map<String, Object?>;
      final result = handle(
        frame['method']! as String,
        (frame['params'] as Map<String, Object?>?) ?? const {},
      );
      incoming.add(
        jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
      );
    },
    disposeHandler: () async {
      onDispose();
      await incoming.close();
    },
  );
}

Map<String, Object?> _decode(CommandResult result, {required int exit}) {
  expect(result.exitCode, exit);
  expect(result.stderr, isNull);
  expect(result.stdout, isNot(contains(RegExp(r'[\x1b\n]'))));
  expect(result.stdout, isNot(contains(_token)));
  expect(result.stdout, isNot(contains(_address)));
  final json = jsonDecode(result.stdout!) as Map<String, Object?>;
  expect(json['version'], vfDiagnosticHandshakeVersion);
  return json;
}

VfDiagnosticSnapshotSection _section(
  String namespace,
  Map<String, Object?> data, {
  VfDiagnosticSectionStatus status = VfDiagnosticSectionStatus.populated,
  String? reason,
}) => (
  namespace: namespace,
  ownerId: null,
  status: status,
  reason: reason,
  data: data,
  truncated: false,
);

Map<String, Object?> _snapshotPage(
  VfDiagnosticIdentity identity,
  DateTime time,
  List<VfDiagnosticSnapshotSection> sections,
) => vfDiagnosticSnapshotPageToJson((
  identity: identity,
  time: time,
  sequence: 3,
  revision: 1,
  sections: sections,
  status: VfDiagnosticPageStatus.current,
  nextCursor: null,
  oversized: false,
));

Map<String, Map<String, Object?>> _sections(Map<String, Object?> response) => {
  for (final row in (response['sections'] as List).cast<Map<String, Object?>>())
    row['namespace'] as String: row,
};

String _errorCode(CommandResult result, {int exit = 1}) {
  final error = _decode(result, exit: exit)['error']! as Map;
  expect(error['message'], isNotEmpty);
  return error['code']! as String;
}
