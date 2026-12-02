import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/flutter/flutter_launch_environment.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/flutter/flutter_process.dart';

void main() {
  late Directory project;
  late FlutterLaunchEnvironment environment;
  late StreamController<List<int>> terminal;
  late List<String> output;
  late List<String> errors;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('vf_restart_control_');
    addTearDown(() => project.delete(recursive: true));
    await Directory('${project.path}/config').create();
    await File('${project.path}/config/dev.env').writeAsString('''
VF_ENV=dev
VF_APP_NAME=Fixture
VF_API_URL=https://example.invalid
VF_WEB_ORIGIN=http://127.0.0.1:5171
VF_STORAGE_NAMESPACE=fixture_dev
VF_LOG_LEVEL=debug
''');
    await File('${project.path}/vf.yaml').writeAsString('''
schema_version: 1
environments:
  dev:
    flavor: dev
    ios_scheme: dev
    web_port: 5171
    env_file: config/dev.env
''');
    await File('${project.path}/child.dart').writeAsString(_childScript);
    environment = await FlutterLaunchEnvironment.load(project.path, 'dev');
    terminal = StreamController<List<int>>();
    addTearDown(() => terminal.close().ignore());
    output = [];
    errors = [];
  });

  void type(String data) => terminal.add(utf8.encode(data));

  Future<FlutterProcess> launch(
    FlutterLaunchTarget target,
    String scenario, {
    Duration restartTimeout = const Duration(seconds: 5),
  }) async {
    final device = target == FlutterLaunchTarget.web ? 'web-server' : 'phone';
    final session = await FlutterProcess.start(
      FlutterLaunchPlan.run(
        workingDirectory: project.path,
        environment: environment,
        target: target,
        deviceId: device,
      ),
      writeOut: output.add,
      writeError: errors.add,
      terminalInput: terminal.stream,
      restartTimeout: restartTimeout,
      startProcess: (_, _, {required workingDirectory}) => Process.start(
        Platform.resolvedExecutable,
        ['child.dart', device, scenario],
        workingDirectory: workingDirectory,
      ),
    );
    addTearDown(session.stop);
    await _until(() => output.contains('starting'));
    return session;
  }

  Future<void> allow(String marker) => File('${project.path}/$marker').create();

  Iterable<Map<String, Object?>> requests() => output
      .where((line) => line.startsWith('request '))
      .map(
        (line) =>
            (jsonDecode(line.substring(8)) as List<Object?>).single
                as Map<String, Object?>,
      );

  test('native controls correlate replies and keep private failure data out', () async {
    final session = await launch(FlutterLaunchTarget.android, 'responses');
    type('r\n');
    await _until(() => errors.any((line) => line.contains('start the app')));
    expect(requests(), isEmpty);

    await allow('ready');
    await _until(() => output.contains('owned ready'));
    type('[{"method":"daemon.shutdown"}]\nrr\nr \n${'x' * (70 * 1024)}r\n');
    type('r');
    type('\r\n');
    await _until(() => output.contains('wrong reply sent'));
    expect(
      output,
      isNot(contains('Flutter completed the hot reload request.')),
    );
    type('R\n');
    await _until(
      () => errors.any((line) => line.contains('already in progress')),
    );
    expect(requests(), hasLength(1));

    await allow('reply');
    await _until(
      () => output.contains('Flutter completed the hot reload request.'),
    );
    type('R\n');
    await _until(
      () => errors.any((line) => line.contains('hot restart request failed')),
    );
    type('r\n');
    expect(await session.exitCode.timeout(const Duration(seconds: 5)), 23);
    expect(
      errors,
      contains(
        'Flutter hot reload request failed. Check Flutter output for details.',
      ),
    );
    expect(
      [...output, ...errors].join('\n'),
      isNot(contains('private-reply-data')),
    );
    expect(requests().map((request) => request['id']).toSet(), hasLength(3));
    expect(
      requests().map((request) => request['method']),
      everyElement('app.restart'),
    );
    expect(requests().map((request) => request['params']), [
      {'appId': 'owned', 'fullRestart': false},
      {'appId': 'owned', 'fullRestart': true},
      {'appId': 'owned', 'fullRestart': false},
    ]);
    expect(terminal.hasListener, isFalse);
  });

  test(
    'an unsupported app advertises no controls and receives no request',
    () async {
      final session = await launch(FlutterLaunchTarget.android, 'unsupported');
      await allow('ready');
      await _until(() => output.contains('owned ready'));
      expect(
        output.any((line) => line.startsWith('Flutter controls:')),
        isFalse,
      );
      type('R\n');
      await _until(
        () =>
            errors.any((line) => line.contains('does not support hot restart')),
      );
      await allow('quit');
      expect(await session.exitCode.timeout(const Duration(seconds: 5)), 0);
      expect(requests(), isEmpty);
    },
  );

  test(
    'web-server times out, ignores late replies and accepts another command',
    () async {
      final session = await launch(
        FlutterLaunchTarget.web,
        'timeout',
        restartTimeout: const Duration(milliseconds: 750),
      );
      await allow('ready');
      await _until(() => output.contains('owned ready'));
      type('r\n');
      await _until(() => errors.any((line) => line.contains('timed out')));
      type('R\n');
      expect(await session.exitCode.timeout(const Duration(seconds: 5)), 0);
      expect(output, contains('Flutter completed the hot restart request.'));
      expect(
        output,
        isNot(contains('Flutter completed the hot reload request.')),
      );
      expect(requests().map((request) => request['params']), [
        {'appId': 'owned', 'fullRestart': false},
        {'appId': 'owned', 'fullRestart': true},
      ]);
    },
  );

  test(
    'app stop settles the pending request and ignores its late reply',
    () async {
      final session = await launch(FlutterLaunchTarget.android, 'stop');
      await allow('ready');
      await _until(() => output.contains('owned ready'));
      type('R\n');
      expect(await session.exitCode.timeout(const Duration(seconds: 5)), 0);
      expect(requests(), hasLength(1));
      expect(errors, [
        'Flutter hot restart request ended when the app stopped.',
      ]);
      expect(
        output,
        isNot(contains('Flutter completed the hot restart request.')),
      );
      expect(terminal.hasListener, isFalse);
    },
  );
}

Future<void> _until(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      fail('Timed out waiting for synthetic child output.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

const _childScript = r'''
import 'dart:convert';
import 'dart:io';

void emit(Map<String, Object?> item) => stdout.writeln(jsonEncode([item]));

void event(String name, Map<String, Object?> params) =>
    emit({'event': 'app.$name', 'params': params});

void success(Object? id) => emit({'id': id, 'result': {'code': 0, 'message': 'ok'}});

Future<void> waitFor(String marker) async {
  await stdout.flush();
  while (!File(marker).existsSync()) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> main(List<String> args) async {
  final [device, scenario] = args;
  event('start', {'appId': 'wrong', 'deviceId': 'wrong', 'mode': 'debug', 'supportsRestart': true});
  event('started', {'appId': 'wrong'});
  event('start', {'appId': 'owned', 'deviceId': device, 'mode': 'debug', 'supportsRestart': scenario != 'unsupported'});
  event('started', {'appId': 'wrong'});
  stdout.writeln('starting');
  await waitFor('ready');
  event('started', {'appId': 'owned'});
  stdout.writeln('owned ready');
  await stdout.flush();

  if (scenario == 'unsupported') {
    final subscription = stdin.listen((_) => exit(99));
    await waitFor('quit');
    await subscription.cancel();
    return;
  }

  Object? firstId;
  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    stdout.writeln('request $line');
    final request = (jsonDecode(line) as List<Object?>).single as Map<String, Object?>;
    final id = request['id'];
    if (scenario == 'stop') {
      event('stop', {'appId': 'owned'});
      success(id);
      break;
    }
    if (firstId == null) {
      firstId = id;
      if (scenario == 'timeout') continue;
      success('wrong-id');
      stdout.writeln('wrong reply sent');
      await waitFor('reply');
      success(id);
    } else if (scenario == 'timeout') {
      success(firstId);
      success(id);
      break;
    } else if ((request['params'] as Map<String, Object?>)['fullRestart'] == true) {
      emit({'id': id, 'result': {'code': 1, 'message': 'private-reply-data'}});
    } else {
      emit({'id': id, 'error': 'private-reply-data', 'trace': 'ws://127.0.0.1:1234/private-reply-data'});
      exitCode = 23;
      break;
    }
  }
  await stdout.flush();
}
''';
