import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'attach_probe.dart';

const _privateToken = 'fake-machine-auth-token';
const _rawUserValue = 'raw fixture text never printed';
const _fixture = {
  'appId': 'vf_acceptance',
  'environment': 'dev',
  'instanceId': 'fixture-instance',
  'sessionId': 'fixture-session',
  'marker': 'VF-test-marker',
  'sequence': 0,
};

Future<void> main() async {
  final project = await Directory.systemTemp.createTemp('vf-attach-test-');
  try {
    await _writeFixture(project);
    await _runCase(project, 'Web success', web: true);
    await _runCase(project, 'Android success');
    await _runCase(project, 'iOS success', target: 'ios');
    await _runCase(project, 'unattached web', web: true, unattached: true);
    await _runCase(project, 'no button event', noEvent: true);
    await _runCase(project, 'event sequence gap', eventSequence: 2);
    await _runCase(project, 'private token in marker', privateMarker: true);
    await _runCase(project, 'wrong native platform', wrongPlatform: true);
    await _runCase(
      project,
      'out-of-order Web debug endpoint',
      web: true,
      debugBeforePage: true,
    );
    await _runCase(
      project,
      'wrong identity accepted',
      acceptWrongIdentity: true,
    );
    await _runCase(project, 'stale session accepted', acceptStaleSession: true);
  } finally {
    await project.delete(recursive: true);
  }
  stdout.writeln('11 attachment harness cases passed.');
}

Future<void> _runCase(
  Directory project,
  String label, {
  bool web = false,
  String target = 'android',
  bool unattached = false,
  bool noEvent = false,
  int eventSequence = 1,
  bool privateMarker = false,
  bool wrongPlatform = false,
  bool debugBeforePage = false,
  bool acceptWrongIdentity = false,
  bool acceptStaleSession = false,
}) async {
  final output = await project.createTemp('output-');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final acceptedSockets = <WebSocket>[];
  var requests = 0;
  var guardRejections = 0;
  var listening = false;
  var childStarts = 0;
  FakeFlutterProcess? child;
  final publicOutput = <String>[];
  var readyToClick = false;
  void writeOut(String line) {
    publicOutput.add(line);
    if (line.startsWith('Ready for Emit marker')) {
      _check(listening, 'readiness printed before streamListen');
      readyToClick = true;
    }
  }

  server.listen((request) async {
    _check(
      request.uri.path == '/$_privateToken${web ? '' : '/ws'}',
      'the host did not use the private machine endpoint',
    );
    final socket = await WebSocketTransformer.upgrade(request);
    acceptedSockets.add(socket);
    socket.cast<String>().map(jsonDecode).listen((message) {
      final frame = message as Map<String, Object?>;
      final params = frame['params'] as Map<String, Object?>;
      final method = frame['method'];
      final Object result;
      if (method == 'ext.vf.probeSnapshot') {
        _check(
          params['isolateId'] == 'isolates/probe',
          'selected wrong isolate',
        );
        final instance = params['expectedInstance'];
        final session = params['expectedSession'];
        final wrongInstance =
            instance != null && instance != _fixture['instanceId'];
        final staleSession =
            session != null && session != _fixture['sessionId'];
        if ((wrongInstance && !acceptWrongIdentity) ||
            (staleSession && !acceptStaleSession)) {
          guardRejections++;
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              // DWDS can forward the Dart error object as the RPC result.
              (web ? 'result' : 'error'): {
                'code': -32602,
                'message': 'Invalid params',
                'data': {'details': _rawUserValue},
              },
            }),
          );
          return;
        }
        requests++;
        if (readyToClick && !noEvent) {
          socket
            ..add(_event('isolates/other', marker: 'wrong-isolate-marker'))
            ..add(_event('isolates/probe', session: 'other-session'))
            ..add(_event('isolates/probe', sequence: eventSequence));
        }
        result = {
          ..._fixture,
          if (privateMarker) 'marker': _privateToken,
          'rawUserValue': _rawUserValue,
        };
      } else if (method == 'getVM') {
        result = {
          'type': 'VM',
          'operatingSystem': web
              ? 'macos'
              : wrongPlatform
              ? 'macos'
              : target,
          'targetCPU': web ? 'Web' : 'arm64',
          'hostCPU': web ? 'DWDS' : 'arm64',
          'isolates': [
            {'type': '@Isolate', 'id': 'isolates/other', 'name': 'main.dart'},
            {
              'type': '@Isolate',
              'id': 'isolates/probe',
              'name': 'web/app.dart',
            },
          ],
        };
      } else if (method == 'getIsolate') {
        final id = params['isolateId'];
        result = {
          'type': 'Isolate',
          'id': id,
          'extensionRPCs': [if (id == 'isolates/probe') 'ext.vf.probeSnapshot'],
        };
      } else if (method == 'streamListen') {
        _check(params['streamId'] == 'Extension', 'selected wrong stream');
        listening = true;
        result = {'type': 'Success'};
      } else {
        throw StateError('Unexpected VM Service RPC.');
      }
      socket.add(
        jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
      );
    });
  });

  final device = web ? 'web-server' : 'device-exact';
  final endpoint =
      'ws://127.0.0.1:${server.port}/$_privateToken'
      '${web ? '' : '/ws'}';
  const webOrigin = 'http://127.0.0.1:5271';
  try {
    final code = await runAttachProbe(
      [
        '--target',
        web ? 'web' : target,
        '--device',
        device,
        '--project',
        project.path,
        '--env',
        'dev',
        '--output-dir',
        output.path,
        if (web) ...['--web-port', '5271'],
      ],
      writeOut: writeOut,
      writeError: publicOutput.add,
      launchTimeout: const Duration(seconds: 2),
      attachmentTimeout: unattached
          ? const Duration(milliseconds: 80)
          : const Duration(seconds: 2),
      eventTimeout: noEvent
          ? const Duration(milliseconds: 80)
          : const Duration(seconds: 2),
      startProcess: (executable, arguments, {required workingDirectory}) async {
        childStarts++;
        _check(executable == 'flutter', 'unexpected executable');
        _check(
          workingDirectory == project.resolveSymbolicLinksSync(),
          'wrong cwd',
        );
        _check(
          arguments.contains('lib/inspection_probe.dart'),
          'wrong fixture target',
        );
        _check(
          arguments.contains('--machine') && arguments.contains('--debug'),
          'missing launch flags',
        );
        _check(
          !arguments.contains('--start-paused'),
          'Flutter must start running',
        );
        final active = child = FakeFlutterProcess();
        void debug(String id) => active.frame('app.debugPort', {
          'appId': id,
          'port': server.port,
          'wsUri': endpoint,
        });

        active.line('untrusted child text $_privateToken $_rawUserValue');
        active.frame('app.start', {
          'appId': 'other-app',
          'deviceId': 'other-device',
        });
        debug('other-app');
        active.frame('app.start', {
          'appId': 'selected-app',
          'deviceId': device,
        });
        if (!unattached && (!web || debugBeforePage)) debug('selected-app');
        if (web) {
          active.frame('app.webLaunchUrl', {
            'url': '$webOrigin/?private=$_privateToken',
            'launched': false,
          });
        }
        active.frame('app.started', {'appId': 'selected-app'});
        if (web && !unattached && !debugBeforePage) debug('selected-app');
        return active;
      },
    );

    final successful =
        !unattached &&
        !wrongPlatform &&
        !debugBeforePage &&
        !acceptWrongIdentity &&
        !acceptStaleSession &&
        !noEvent &&
        eventSequence == 1 &&
        !privateMarker;
    _check(code == (successful ? 0 : 1), '$label: wrong exit code');
    _check(childStarts == 1 && child!.killed == 1, '$label: child ownership');
    final captured = publicOutput.join('\n');
    for (final private in [
      _privateToken,
      _rawUserValue,
      endpoint,
      'selected-app',
      project.path,
    ]) {
      _check(!captured.contains(private), '$label: private value in output');
    }
    final captures = output.listSync().whereType<Directory>().toList();
    if (successful) {
      _check(acceptedSockets.length == 1, '$label: exactly one transport');
      _check(guardRejections == 2, '$label: wrong/stale controls must deny');
      _check(requests >= 2 && readyToClick, '$label: no concurrent read');
      _check(captures.length == 1, '$label: missing evidence directory');
      final capture = captures.single;
      final file = File('${capture.path}/event.jsonl');
      final lines = await file.readAsLines();
      _check(lines.length == 1, '$label: expected one JSONL row');
      final record = jsonDecode(lines.single) as Map<String, Object?>;
      _check(record.length == 6, '$label: event leaked non-protocol fields');
      for (final entry in {..._fixture, 'sequence': 1}.entries) {
        _check(
          record[entry.key] == entry.value,
          '$label: wrong captured ${entry.key}',
        );
      }
      _check(
        (capture.statSync().mode & 0x1ff) == 0x1c0,
        '$label: capture must be mode 0700',
      );
      _check(
        (file.statSync().mode & 0x1ff) == 0x180,
        '$label: JSONL must be mode 0600',
      );
      _check(
        captured.contains('VF-test-marker'),
        '$label: missing safe marker',
      );
      _check(
        captured.contains('event.jsonl'),
        '$label: missing evidence location',
      );
    } else {
      _check(
        captures.isEmpty && (readyToClick == (noEvent || eventSequence != 1)),
        '$label: wrong status or capture for failed proof',
      );
    }
    if (web && !debugBeforePage) {
      _check(captured.contains('Web app: $webOrigin'), '$label: wrong Web URL');
    }
    if (unattached) {
      _check(
        captured.contains('BLOCKED') && acceptedSockets.isEmpty,
        '$label: expected a blocked attachment timeout without a connection',
      );
    }
    if (noEvent) {
      _check(
        captured.contains('BLOCKED: No matching live event'),
        '$label: missing event timeout',
      );
    }
  } finally {
    for (final socket in acceptedSockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}

String _event(
  String isolate, {
  String? session,
  String? marker,
  int sequence = 1,
}) => jsonEncode({
  'jsonrpc': '2.0',
  'method': 'streamNotify',
  'params': {
    'streamId': 'Extension',
    'event': {
      'type': 'Event',
      'kind': 'Extension',
      'extensionKind': 'vf.probeEvent',
      'isolate': {'type': '@Isolate', 'id': isolate},
      'extensionData': {
        ..._fixture,
        'sessionId': ?session,
        'marker': ?marker,
        'sequence': sequence,
        'rawUserValue': _rawUserValue,
      },
    },
  },
});

Future<void> _writeFixture(Directory project) async {
  await Directory('${project.path}/config').create();
  await Directory('${project.path}/lib').create();
  await File('${project.path}/lib/inspection_probe.dart').create();
  await File('${project.path}/vf.yaml').writeAsString('''
schema_version: 1
environments:
  dev:
    flavor: dev
    ios_scheme: dev
    web_port: 5271
    env_file: config/.env.dev
''');
  await File('${project.path}/config/.env.dev').writeAsString('''
VF_ENV=dev
VF_APP_NAME=$_rawUserValue
VF_API_URL=https://example.com
VF_WEB_ORIGIN=https://example.com
VF_STORAGE_NAMESPACE=vf_acceptance_dev
VF_LOG_LEVEL=debug
VF_DEBUG_INSPECTION=true
''');
}

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

final class FakeFlutterProcess implements Process {
  final _exit = Completer<int>();
  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  int killed = 0;

  @override
  final stdin = IOSink(StreamController<List<int>>().sink);

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => _err.stream;

  @override
  int get pid => 42;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed++;
    _exit.complete(-15);
    unawaited(_out.close());
    unawaited(_err.close());
    return true;
  }

  void frame(String event, Map<String, Object?> params) {
    line(
      jsonEncode([
        {'event': event, 'params': params},
      ]),
    );
  }

  void line(String text) => _out.add(utf8.encode('$text\n'));
}
