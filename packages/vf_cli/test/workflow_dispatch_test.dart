import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  test(
    'workflow discovery publishes the supported modes and formats',
    () async {
      final root = _project();
      for (final (name, formats) in [
        ('run', ['jsonl']),
        ('build', ['json']),
        ('test', ['json']),
      ]) {
        final reply = await _invoke(root, ['commands', name, '--json']);
        expect(reply.code, 0, reason: reply.output);
        final command = (reply.frames.single['commands'] as List).single as Map;
        expect(command['path'], [name]);
        expect(command['machineFormats'], formats);
        expect(command['access'], 'tool_execution');
        if (name == 'build') {
          expect(command['mutuallyExclusiveOptions'], [
            ['debug', 'profile', 'release'],
          ]);
        }
      }
    },
  );

  test(
    'run returns one JSONL usage result before choosing any device',
    () async {
      final root = _project();
      final reply = await _invoke(root, ['run', '--jsonl']);
      expect(reply.code, 64, reason: reply.output);
      expect(reply.frames.single, containsPair('type', 'result'));
      expect(reply.frames.single, containsPair('operation', 'run'));
      expect(reply.frames.single['message'], contains('--device'));
    },
  );

  test(
    'a Flutter test path cannot be reinterpreted as runner query syntax',
    () async {
      final root = _project();
      const path = 'test/case?param_test.dart';
      Directory.fromUri(root.uri.resolve('test/')).createSync();
      File.fromUri(root.uri.resolve('test/case%3Fparam_test.dart'))
          .writeAsStringSync('void main() {}');
      final reply = await _invoke(root, ['test', path, '--json']);
      expect(reply.code, 64, reason: reply.output);
      final error = reply.frames.single['message'] as String;
      expect(error, anyOf(contains('literal'), contains('relative path')));
    },
    skip: Platform.isWindows,
  );

  test(
    'native integration without an explicit device fails before dispatch',
    () async {
      final root = _project();
      final reply = await _invoke(root, ['test', '--integration', '--json']);
      expect(reply.code, 64, reason: reply.output);
      expect(reply.frames.single['message'], contains('--device'));
    },
  );
}

Directory _project() {
  final temporary = Directory.systemTemp.createTempSync('vf_workflow_test_');
  addTearDown(() => temporary.deleteSync(recursive: true));
  final root = Directory(temporary.resolveSymbolicLinksSync());
  File.fromUri(root.uri.resolve('pubspec.yaml')).writeAsStringSync('''
name: workflow_fixture
dependencies:
  flutter:
    sdk: flutter
''');
  return root;
}

Future<({int code, String output, List<Map<String, Object?>> frames})> _invoke(
  Directory root,
  List<String> args,
) async {
  final output = StringBuffer();
  final code = await runVf(
    args,
    context: CommandContext(
      workingDirectory: root.path,
      writeOut: output.writeln,
      writeError: (_) {},
      directoryExists: (path) async => Directory(path).existsSync(),
      runProcess: (
        executable,
        _, {
        required workingDirectory,
        required timeout,
      }) async => throw StateError('Unexpected child process $executable'),
    ),
  );
  final text = output.toString();
  return (
    code: code,
    output: text,
    frames: const LineSplitter()
        .convert(text)
        .map((line) => jsonDecode(line) as Map<String, Object?>)
        .toList(),
  );
}
