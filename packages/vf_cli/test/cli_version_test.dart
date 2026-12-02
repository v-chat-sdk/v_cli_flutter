import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final manifest = File('pubspec.yaml').readAsStringSync();
  final packageVersion = RegExp(
    r'^version:[ \t]*(\S+)',
    multiLine: true,
  ).firstMatch(manifest)!.group(1);

  test('version prints the manifest version alone', () async {
    final result = await _runVf(['--version']);

    expect(result.exitCode, 0);
    expect(result.stdout, '$packageVersion\n');
    expect(result.stderr, isEmpty);
  });

  test('JSON version prints one ANSI-free object and no stderr', () async {
    final result = await _runVf(['--version', '--json']);
    final output = result.stdout as String;

    expect(result.exitCode, 0);
    expect(result.stderr, isEmpty);
    expect(output, isNot(contains('\x1b')));
    expect(const LineSplitter().convert(output), hasLength(1));
    expect(jsonDecode(output), {'schemaVersion': 1, 'version': packageVersion});
  });
}

Future<ProcessResult> _runVf(List<String> arguments) {
  return Process.run(Platform.resolvedExecutable, [
    'bin/vf.dart',
    ...arguments,
  ], runInShell: false);
}
