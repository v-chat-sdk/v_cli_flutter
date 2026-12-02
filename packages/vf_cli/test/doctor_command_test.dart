import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  test('doctor reports both toolchain versions on stdout', () async {
    final result = await invokeDoctor([]);

    expect(result.code, 0);
    expect(result.out, contains('3.14.0'));
    expect(result.out, contains('3.50.0'));
    expect(result.error, isEmpty);
  });

  test('doctor emits one machine result for a missing Android tool', () async {
    final result = await invokeDoctor(['--target=android', '--json'], (
      executable,
      args,
    ) {
      if (executable == 'adb') throw ProcessException(executable, args);
      return standardOutput(executable);
    });

    expect(result.code, 1);
    expect(result.error, isEmpty);
    final json = jsonDecode(result.out) as Map<String, dynamic>;
    expect(json['schemaVersion'], 1);
    expect(json['status'], 'fail');
    final android = (json['checks'] as List).cast<Map<String, dynamic>>().last;
    expect(android['id'], 'adb');
    expect(android['status'], 'fail');
    expect(android['message'], contains('Android platform-tools'));
  });

  test('doctor rejects unsupported and malformed SDK versions', () async {
    final result = await invokeDoctor(['--json'], (executable, _) {
      if (executable == 'dart') {
        return (exitCode: 0, stdout: '', stderr: 'Dart SDK version: 3.13.0');
      }
      return (exitCode: 0, stdout: '{invalid', stderr: '');
    });

    expect(result.code, 1);
    final checks = (jsonDecode(result.out) as Map)['checks'] as List;
    expect(checks.map((check) => check['status']), ['fail', 'fail']);
    expect(result.out, contains('3.14.0'));
    expect(result.out, contains('valid Flutter version'));
  });

  test('doctor treats a timed out iOS tool as a failed check', () async {
    final result = await invokeDoctor(['--target', 'ios'], (executable, _) {
      if (executable == 'xcodebuild') throw TimeoutException('test');
      return standardOutput(executable);
    });

    expect(result.code, 1);
    expect(result.out, contains('timed out'));
    expect(result.out, contains('Xcode'));
  });

  test('doctor validates the requested project and preserves spaces', () async {
    final parent = Directory.systemTemp.path;
    final workspace = Directory('$parent${Platform.pathSeparator}vf test app');
    final seen = <String>[];
    final result = await runDoctor(
      ['--project', workspace.path],
      projectExists: (path) async {
        seen.add(path);
        return path == workspace.path;
      },
      fileExists: (path) async => path.endsWith('pubspec.yaml'),
    );

    expect(result.code, 0);
    expect(seen, [workspace.path]);
    expect(result.out, contains('vf test app'));

    final missing = await runDoctor([
      '--project',
      workspace.path,
    ], projectExists: (_) async => false);
    expect(missing.code, 1);
    expect(missing.out, contains('pubspec.yaml'));
  });

  test('doctor rejects an unknown target before probing tools', () async {
    final result = await invokeDoctor(['--target=desktop'], (_, _) {
      fail('Unexpected tool invocation');
    });

    expect(result.code, 64);
    expect(result.out, isEmpty);
    expect(result.error, contains('desktop'));
  });
}

Future<({int code, String out, String error})> invokeDoctor(
  List<String> arguments, [
  ProcessOutput Function(String, List<String>)? respond,
]) => runDoctor(arguments, respond: respond);

Future<({int code, String out, String error})> runDoctor(
  List<String> arguments, {
  ProcessOutput Function(String, List<String>)? respond,
  Future<bool> Function(String)? projectExists,
  Future<bool> Function(String)? fileExists,
}) async {
  final out = StringBuffer();
  final error = StringBuffer();
  final invocation = CommandContext(
    workingDirectory: Directory.current.path,
    writeOut: out.writeln,
    writeError: error.writeln,
    directoryExists: projectExists ?? (_) async => true,
    fileExists: fileExists ?? (_) async => false,
    runProcess:
        (tool, args, {required workingDirectory, required timeout}) async {
          return respond?.call(tool, args) ?? standardOutput(tool);
        },
  );
  final code = await runVf(['doctor', ...arguments], context: invocation);
  return (code: code, out: out.toString(), error: error.toString());
}

ProcessOutput standardOutput(String tool) => switch (tool) {
  'dart' => (exitCode: 0, stdout: '', stderr: 'Dart SDK version: 3.14.0'),
  'flutter' => (
    exitCode: 0,
    stdout: '{"frameworkVersion":"3.50.0"}',
    stderr: '',
  ),
  _ => (exitCode: 0, stdout: '$tool installed', stderr: ''),
};
