import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/vf_cli.dart';
import 'package:vf_cli/src/project/module_selection.dart';

void main() {
  const all = ['state', 'router', 'http', 'storage', 'cache', 'i18n'];
  for (final (options, composition, modules) in [
    (<String>[], 'full', all),
    (['--minimal'], 'minimal', <String>[]),
    (
      ['--exclude=http,router'],
      'custom',
      ['state', 'storage', 'cache', 'i18n'],
    ),
    (['--minimal', '--include=http,state'], 'custom', ['state', 'http']),
    (['--include=cache', '--include=state'], 'custom', ['state', 'cache']),
    (['--include=storage.preferences'], 'custom', ['storage.preferences']),
    (
      ['--exclude=storage.native_secure'],
      'custom',
      ['state', 'router', 'http', 'storage.preferences', 'cache', 'i18n'],
    ),
    (['--exclude=${all.join(',')}'], 'custom', <String>[]),
  ]) {
    test('dry run selects $composition $modules for $options', () async {
      final (code, out, error) = await _dryRun(options);
      expect(code, 0, reason: error);
      final summary = jsonDecode(out) as Map;
      expect(summary['composition'], composition);
      expect(summary['modules'], modules);
    });
  }
  test('storage declarations share one direct package dependency', () {
    final preferences = ModuleSelection(include: ['storage.preferences']);
    final secure = ModuleSelection(include: ['storage.native_secure']);
    final both = ModuleSelection(
      include: ['storage.preferences', 'storage.native_secure'],
    );
    expect(preferences.packages, ['vf_flutter', 'vf_contracts', 'vf_storage']);
    expect(secure.packages, preferences.packages);
    expect(both.packages, preferences.packages);
  });
  for (final (options, remedy) in [
    (['--include=unknown'], 'Choose from'),
    (['--exclude=cache,cache'], 'only once'),
    (['--exclude=storage,storage.preferences'], 'only once'),
    (['--include='], 'Choose from'),
    (['--exclude=http,'], 'Choose from'),
    (['--include=router', '--exclude=router'], 'use --include'),
    (['--minimal', '--exclude=http'], 'use --include'),
  ]) {
    test('rejects $options before invoking Flutter', () async {
      final (code, out, error) = await _dryRun(options);
      expect(code, 64);
      expect(error, isEmpty);
      final result = jsonDecode(out) as Map;
      expect(out.trim().split('\n'), hasLength(1));
      expect(result['schemaVersion'], 1);
      expect(result['status'], 'error');
      expect(result['message'], contains(remedy));
    });
  }
  test(
    'invalid human selection reports an actionable stderr message',
    () async {
      final (code, out, error) = await _dryRun([
        '--include=unknown',
      ], json: false);
      expect(code, 64);
      expect(out, isEmpty);
      expect(error, contains('Choose from'));
    },
  );
}

Future<(int, String, String)> _dryRun(
  List<String> options, {
  bool json = true,
}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final temp = Directory.systemTemp.createTempSync('vf_selection_');
  addTearDown(() => temp.deleteSync(recursive: true));
  final context = CommandContext(
    workingDirectory: temp.path,
    writeOut: out.writeln,
    writeError: err.writeln,
    directoryExists: (path) => Directory(path).exists(),
    fileExists: (path) => File(path).exists(),
    runProcess: (_, _, {required workingDirectory, required timeout}) =>
        fail('Unexpected Flutter invocation'),
  );
  final code = await runVf([
    'create',
    'some_app',
    ...options,
    '--dry-run',
    if (json) '--json',
  ], context: context);
  expect(temp.listSync(), isEmpty);
  return (code, out.toString(), err.toString());
}
