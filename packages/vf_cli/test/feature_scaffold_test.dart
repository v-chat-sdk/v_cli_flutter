import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/command_context.dart';
import 'package:vf_cli/src/command_result.dart';
import 'package:vf_cli/src/commands/generate_command.dart';
import 'package:vf_cli/src/project/feature_scaffold.dart';
import 'package:vf_cli/src/project/generated_file_transaction.dart';

const _pagePath = 'lib/features/scope_probe/scope_probe_page.dart';
const _testPath = 'test/features/scope_probe/scope_probe_page_test.dart';

void main() {
  test('dry-run returns the ordered JSON plan with zero writes', () async {
    final project = _createProject();
    final starter = _file(project, 'lib/main.dart');
    final original = starter.readAsBytesSync();
    final result = await _run(project, [
      'generate',
      'feature',
      'scope_probe',
      '--dry-run',
      '--json',
    ]);

    expect(result.exitCode, 0);
    expect(result.stderr, isNull);
    expect(result.stdout, isNot(contains('\n')));
    expect(jsonDecode(result.stdout!), {
      'schemaVersion': 1,
      'status': 'ok',
      'featureName': 'scope_probe',
      'projectDirectory': project.path,
      'dryRun': true,
      'generatedFiles': [_pagePath, _testPath],
    });
    expect(starter.readAsBytesSync(), original);
    expect(_directory(project, 'lib/features').existsSync(), isFalse);
    expect(_directory(project, 'test').existsSync(), isFalse);
  });

  test('generates only the page and public-import widget test', () async {
    final project = _createProject();
    final starter = _file(project, 'lib/main.dart');
    final pubspec = _file(project, 'pubspec.yaml');
    final originalStarter = starter.readAsBytesSync();
    final originalPubspec = pubspec.readAsBytesSync();
    final result = await _run(project, [
      '--json',
      'generate',
      'feature',
      'scope_probe',
    ]);

    expect(result.exitCode, 0);
    expect(jsonDecode(result.stdout!), containsPair('dryRun', false));
    final page = _file(project, _pagePath);
    final pageTest = _file(project, _testPath);
    expect(
      page.readAsStringSync(),
      contains('package:material_ui/material_ui.dart'),
    );
    expect(
      page.readAsStringSync(),
      contains('class ScopeProbePage extends StatelessWidget'),
    );
    expect(
      pageTest.readAsStringSync(),
      contains(
        "package:example_app/features/scope_probe/scope_probe_page.dart",
      ),
    );
    expect(
      pageTest.readAsStringSync(),
      contains("const title = 'Scope Probe';"),
    );
    expect(starter.readAsBytesSync(), originalStarter);
    expect(pubspec.readAsBytesSync(), originalPubspec);
    final otherProject = _createProject();
    await FeatureScaffold(project: otherProject).generate('scope_probe');
    expect(
      _file(otherProject, _pagePath).readAsBytesSync(),
      page.readAsBytesSync(),
    );
    expect(
      _file(otherProject, _testPath).readAsBytesSync(),
      pageTest.readAsBytesSync(),
    );
  });

  test('an identical repeat leaves both generated files untouched', () async {
    final project = _createProject();
    final scaffold = FeatureScaffold(project: project);
    await scaffold.generate('scope_probe');
    final paths = [_file(project, _pagePath), _file(project, _testPath)];
    final old = DateTime.utc(2020);
    for (final file in paths) {
      file.setLastModifiedSync(old);
    }
    await scaffold.generate('scope_probe');
    expect(
      paths.map((file) => file.lastModifiedSync().toUtc()),
      everyElement(old),
    );
  });

  test('scaffolds are formatter-clean across name lengths', () async {
    final project = _createProject();
    final scaffold = FeatureScaffold(project: project);
    for (final name in ['scope_probe', 'a' * 57, 'a' * 66, 'a' * 100]) {
      await scaffold.generate(name);
    }
    final result = await Process.run(Platform.resolvedExecutable, [
      'format',
      '--language-version',
      '3.14',
      '--output=none',
      '--set-exit-if-changed',
      'lib/features',
      'test/features',
    ], workingDirectory: project.path);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  test(
    'conflicting content in the second file leaves the first absent',
    () async {
      final project = _createProject();
      final existing = _file(project, _testPath)
        ..createSync(recursive: true)
        ..writeAsBytesSync([0xff, 0x00]);

      for (final options in [
        <String>[],
        ['--dry-run', '--json'],
      ]) {
        final result = await _run(project, [
          'generate',
          'feature',
          'scope_probe',
          ...options,
        ]);
        expect(result.exitCode, 1);
        expect(result.stdout, isNull);
        expect(
          result.stderr,
          allOf(contains(_testPath), contains('Choose a different name')),
        );
        expect(existing.readAsBytesSync(), [0xff, 0x00]);
        expect(_directory(project, 'lib/features').existsSync(), isFalse);
      }
    },
  );

  test(
    'validates the name before touching paths and requires a project root',
    () async {
      final empty = _createDirectory();
      for (final name in [
        '../escape',
        'other/app',
        r'other\app',
        'ScopeProbe',
        ' ',
        'scope__probe',
      ]) {
        final result = await _run(empty, ['generate', 'feature', name]);
        expect(result.exitCode, 64, reason: name);
        expect(result.stderr, contains('snake_case'));
      }
      final result = await _run(empty, ['generate', 'feature', 'scope_probe']);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('Flutter project root'));
      expect(empty.listSync(), isEmpty);
    },
  );

  test('dry-run rejects a non-file destination before writing', () async {
    final project = _createProject();
    final target = _directory(project, _testPath)..createSync(recursive: true);

    await expectLater(
      FeatureScaffold(project: project).generate('scope_probe', dryRun: true),
      throwsA(
        isA<TransactionException>().having(
          (e) => e.message,
          'message',
          contains('is not a regular file'),
        ),
      ),
    );
    expect(target.existsSync(), isTrue);
    expect(_directory(project, 'lib/features').existsSync(), isFalse);
  });

  test('rejects a file blocking a destination parent', () async {
    final project = _createProject();
    final blockingFile = _file(project, 'lib/features')
      ..writeAsStringSync('keep');
    final result = await _run(project, ['generate', 'feature', 'scope_probe']);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('"lib/features" is not a directory'));
    expect(blockingFile.readAsStringSync(), 'keep');
    expect(_directory(project, 'test').existsSync(), isFalse);
  });

  test(
    'rejects a symbolic link pointing outside the project',
    () async {
      final project = _createProject();
      final outside = _createDirectory();
      Link(_directory(project, 'lib/features').path).createSync(outside.path);
      final result = await _run(project, [
        'generate',
        'feature',
        'scope_probe',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('"lib/features" is a symbolic link'));
      expect(outside.listSync(), isEmpty);
      expect(_directory(project, 'test').existsSync(), isFalse);
    },
    skip: Platform.isWindows
        ? 'Symbolic link creation may require elevation.'
        : false,
  );

  test(
    'rolls back a partial second write and keeps pre-existing folders',
    () async {
      final project = _createProject();
      final features = _directory(project, 'lib/features')..createSync();
      final existing = _file(project, 'lib/features/keep.dart')
        ..writeAsStringSync('keep');
      final scaffold = FeatureScaffold(
        project: project,
        writeFile: (file, content) async {
          if (file.path.endsWith('_test.dart')) {
            await file.writeAsString('partial');
            throw const FileSystemException('simulated disk full');
          }
          await file.writeAsString(content);
        },
      );
      await expectLater(
        scaffold.generate('scope_probe'),
        throwsA(
          isA<TransactionException>()
              .having((e) => e.rolledBack, 'rolledBack', isTrue)
              .having(
                (e) => e.message,
                'message',
                contains('simulated disk full'),
              ),
        ),
      );

      expect(features.listSync().map((e) => e.path), [existing.path]);
      expect(existing.readAsStringSync(), 'keep');
      expect(_directory(project, 'test').existsSync(), isFalse);
      await FeatureScaffold(project: project).generate('scope_probe');
      expect(_file(project, _pagePath).existsSync(), isTrue);
      expect(_file(project, _testPath).existsSync(), isTrue);
    },
  );

  test('preserves a destination that appears after preflight', () async {
    final project = _createProject();
    final newDestination = _file(project, _testPath);
    final scaffold = FeatureScaffold(
      project: project,
      writeFile: (file, content) async {
        await file.writeAsString(content);
        newDestination
          ..createSync(recursive: true)
          ..writeAsStringSync('user file');
      },
    );
    await expectLater(
      scaffold.generate('scope_probe'),
      throwsA(
        isA<TransactionException>().having(
          (e) => e.rolledBack,
          'rolledBack',
          isTrue,
        ),
      ),
    );
    expect(newDestination.readAsStringSync(), 'user file');
    expect(_directory(project, 'lib/features').existsSync(), isFalse);
  });

  test(
    'reports incomplete rollback and still cleans up other writes',
    () async {
      final project = _createProject();
      final replacement = _directory(project, _testPath);
      final scaffold = FeatureScaffold(
        project: project,
        writeFile: (file, content) async {
          if (file.path.endsWith('_test.dart')) {
            await file.delete();
            replacement.createSync();
            throw const FileSystemException('simulated failed write');
          }
          await file.writeAsString(content);
        },
      );
      await expectLater(
        scaffold.generate('scope_probe'),
        throwsA(
          isA<TransactionException>()
              .having((e) => e.rolledBack, 'rolledBack', isFalse)
              .having(
                (e) => e.message,
                'message',
                allOf(contains('Rollback was incomplete'), contains(_testPath)),
              ),
        ),
      );
      expect(replacement.existsSync(), isTrue);
      expect(_directory(project, 'lib/features').existsSync(), isFalse);
    },
  );
}

Directory _createDirectory() {
  final directory = Directory.systemTemp.createTempSync('vf feature test ');
  addTearDown(() => directory.deleteSync(recursive: true));
  return directory;
}

Directory _createProject() {
  final project = _createDirectory();
  _file(project, 'pubspec.yaml').writeAsStringSync('''name: example_app
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^1.1.0
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
  _file(project, 'lib/main.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('void main() {}\n');
  return project;
}

File _file(Directory project, String path) =>
    File.fromUri(project.uri.resolve(path));

Directory _directory(Directory project, String path) =>
    Directory.fromUri(project.uri.resolve(path));

Future<CommandResult> _run(Directory project, List<String> arguments) async {
  final context = CommandContext(
    workingDirectory: project.path,
    writeOut: (message) => fail('Unexpected context stdout: $message'),
    writeError: (message) => fail('Unexpected context stderr: $message'),
    directoryExists: (path) => Directory(path).exists(),
    runProcess: (
      executable,
      arguments, {
      required workingDirectory,
      required timeout,
    }) => fail('Feature generation must not run $executable.'),
  );
  final runner = CommandRunner<CommandResult>('vf', 'VF command test');
  runner.argParser.addFlag('json', negatable: false);
  runner.addCommand(GenerateCommand(context));
  return (await runner.run(arguments))!;
}
