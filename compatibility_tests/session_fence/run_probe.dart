import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'integration_test/native_crash_test.dart';
import 'integration_test/web_restart_test.dart';

enum LaneDisposition { passed, blocked }

const _iosDevice = '3C2B23D6-5303-4C19-92A1-2E29C2B3B6C9';
const _originPort = 8789;
const _apiPort = 8790;

Future<void> main(List<String> args) async {
  if (args.contains('--serve-only')) {
    final root = Directory(_option(args, '--root')).absolute;
    final port = int.parse(_option(args, '--port'));
    final fixture = await serveWebFixture(root, port, _apiPort);
    stdout.writeln('Serving release fixture at http://127.0.0.1:$port/');
    await ProcessSignal.sigint.watch().first;
    await fixture.stop();
    return;
  }

  if (args.contains('--prepare-only')) {
    await stageFixture(
      File.fromUri(Platform.script).parent,
      Directory(_option(args, '--out')).absolute,
    );
    return;
  }
  final lane = _option(args, '--lane');
  final target = _option(args, '--target');
  final device = _option(args, '--device');
  final out = Directory(_option(args, '--out')).absolute;
  if (out.existsSync() && out.listSync().isNotEmpty) {
    throw StateError('Use an empty lane evidence destination');
  }
  out.createSync(recursive: true);
  final source = File.fromUri(Platform.script).parent;
  final evidence = out.parent;
  Future<String> run(List<String> command, Directory cwd, String label) =>
      _run(command, cwd, out, label);

  var disposition = LaneDisposition.blocked;
  var gate = lane == 'web-release' ? 'WEB_RESTART' : 'NATIVE_CRASH';
  Map<String, Object?> details;
  try {
    switch ((lane, target, device)) {
      case ('native', 'ios', _iosDevice):
        final fixture = await stageFixture(source, evidence);
        details = await runNativeCrash(
          fixture: fixture,
          evidence: out,
          device: device,
          run: run,
        );
      case ('web-release', 'web', 'web-server'):
        if (_option(args, '--browser') != 'playwright-mcp') {
          throw ArgumentError(
            'The Web lane requires the installed Playwright MCP server',
          );
        }
        final fixture = await stageFixture(source, evidence);
        gate = 'WEB_RELEASE';
        await run(
          [
            'flutter',
            'build',
            'web',
            '--release',
            '--no-pub',
            '--no-web-resources-cdn',
          ],
          fixture,
          'build-web-release',
        );
        final build = Directory('${fixture.path}/build/web');
        await run(['/usr/bin/du', '-sk', build.path], fixture, 'footprint');
        gate = 'WEB_RESTART';
        details = await runWebRestart(
          root: build,
          evidence: out,
          originPort: _originPort,
          apiPort: _apiPort,
        );
      default:
        throw ArgumentError('Unsupported lane, target or authorized device');
    }
    disposition = LaneDisposition.passed;
  } catch (error, stack) {
    details = {'reason': '$error'};
    File('${out.path}/error.log').writeAsStringSync('$error\n$stack\n');
    stderr.writeln('$gate BLOCKED: $error');
  }
  final result = {
    'gate': gate,
    'disposition': disposition.name,
    'details': details,
  };
  File('${out.path}/disposition.json')
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(result));
  stdout.writeln(jsonEncode(result));
  if (disposition == LaneDisposition.blocked) exitCode = 2;
}

Future<Directory> stageFixture(Directory source, Directory evidence) async {
  final fixture = Directory('${evidence.path}/fixture');
  if (File('${evidence.path}/fixture-ready').existsSync()) return fixture;
  if (fixture.existsSync()) {
    throw StateError('Staged fixture exists without a ready marker');
  }
  final stage = Directory('${evidence.path}/stage')
    ..createSync(recursive: true);
  final dart = await _run(['dart', '--version'], source, stage, 'dart-version');
  final flutter = jsonDecode(
    await _run(
      ['flutter', '--version', '--machine'],
      source,
      stage,
      'flutter-version',
    ),
  ) as Map<String, dynamic>;
  if (!dart.startsWith('Dart SDK version: 3.14.0 ') ||
      flutter['frameworkVersion'] != '3.50.0' ||
      flutter['dartSdkVersion'] != '3.14.0') {
    throw StateError('Expected installed Dart 3.14.0 and Flutter 3.50.0');
  }
  await _run(['/bin/df', '-h', evidence.path], source, stage, 'disk');
  await _run(
    [
      'flutter',
      'create',
      '--no-pub',
      '--platforms=ios,web',
      '--org',
      'com.example',
      '--project-name',
      'vf1_session_probe',
      fixture.path,
    ],
    source,
    stage,
    'scaffold',
  );
  final generatedTest = File('${fixture.path}/test/widget_test.dart');
  if (generatedTest.existsSync()) generatedTest.deleteSync();
  for (final path in [
    'pubspec.yaml',
    'lib/main.dart',
    'lib/native_fence_probe.dart',
    'lib/web_fence_probe.dart',
    'web/index.html',
    'web/probe_service_worker.js',
    'test/fence_conformance_test.dart',
    'integration_test/native_crash_test.dart',
    'integration_test/web_restart_test.dart',
    'run_probe.dart',
  ]) {
    final target = File('${fixture.path}/$path');
    target.parent.createSync(recursive: true);
    File('${source.path}/$path').copySync(target.path);
  }
  await _run(
    ['flutter', 'pub', 'get', '--offline'],
    fixture,
    stage,
    'offline-pub-get',
  );
  await _run(
    ['flutter', 'pub', 'deps', '--json'],
    fixture,
    stage,
    'resolved-closure',
  );
  File('${evidence.path}/fixture-ready').writeAsStringSync('${fixture.path}\n');
  return fixture;
}

Future<String> _run(
  List<String> command,
  Directory cwd,
  Directory logs,
  String label,
) async {
  stdout.writeln('[$label] ${command.join(' ')}');
  final result = await Process.run(
    command.first,
    command.sublist(1),
    workingDirectory: cwd.path,
    environment: {'CI': 'true', 'FLUTTER_SUPPRESS_ANALYTICS': 'true'},
  );
  final merged = '${result.stdout}${result.stderr}';
  File('${logs.path}/$label.log').writeAsStringSync(merged);
  File('${logs.path}/commands.jsonl').writeAsStringSync(
    '${jsonEncode({'command': command, 'cwd': cwd.path, 'exit': result.exitCode, 'output': '$label.log'})}\n',
    mode: FileMode.append,
  );
  if (result.exitCode != 0) {
    throw StateError('$label exited ${result.exitCode}');
  }
  return merged;
}

String _option(List<String> args, String name) {
  final index = args.indexOf(name);
  if (index < 0 || index == args.length - 1) {
    throw ArgumentError('Missing $name');
  }
  return args[index + 1];
}
