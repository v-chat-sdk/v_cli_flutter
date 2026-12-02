import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.length != 2 || args.first != '--out') {
    stderr.writeln(
      'Usage: dart integration_tests/vf1/run_consumers.dart --out <new-directory>',
    );
    exitCode = 64;
    return;
  }

  final root = File.fromUri(Platform.script).parent.parent.parent;
  final out = Directory(args.last).absolute;
  final sdkBin = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final flutter = File(
    Platform.environment['VF_FLUTTER'] ??
        '${sdkBin.path}/flutter${Platform.isWindows ? '.bat' : ''}',
  );
  if (!flutter.existsSync()) {
    stderr.writeln(
      'BLOCKED: select the qualified Flutter SDK with VF_FLUTTER.',
    );
    exitCode = 78;
    return;
  }
  if (await FileSystemEntity.type(out.path, followLinks: false) !=
          FileSystemEntityType.notFound ||
      out.path.startsWith('${root.path}/')) {
    stderr.writeln('Choose a new evidence directory outside the checkout.');
    exitCode = 64;
    return;
  }

  final environment = Map<String, String>.of(Platform.environment)
    ..remove('FLUTTER_ROOT')
    ..addAll({
      'CI': 'true',
      'DART_SUPPRESS_ANALYTICS': 'true',
      'FLUTTER_SUPPRESS_ANALYTICS': 'true',
    });
  await out.create(recursive: true);
  final cli = '${root.path}/packages/vf_cli/bin/vf.dart';

  Future<String> run(
    String id,
    String executable,
    List<String> arguments,
    Directory cwd,
  ) async {
    final result = await Process.run(
      executable,
      arguments,
      workingDirectory: cwd.path,
      environment: environment,
      includeParentEnvironment: false,
      runInShell: Platform.isWindows,
    );
    await File('${out.path}/$id.log')
        .writeAsString('${result.stdout}\n${result.stderr}');
    await File('${out.path}/commands.jsonl').writeAsString(
      '${jsonEncode({
        'id': id,
        'argv': [executable, ...arguments],
        'exitCode': result.exitCode,
      })}\n',
      mode: FileMode.append,
    );
    if (result.exitCode != 0) {
      throw StateError('$id exited ${result.exitCode}.');
    }
    return result.stdout as String;
  }

  try {
    final stage = jsonDecode(
      await run('stage', Platform.resolvedExecutable, [
        '${root.path}/compatibility_tests/standalone_cli/stage_local_sources.dart',
        out.path,
        'v_cli_flutter',
      ], root),
    ) as Map<String, Object?>;
    final packages = stage['packages'] as Map<String, Object?>;
    await run('create', Platform.resolvedExecutable, [
      cli,
      'create',
      'vf_commerce',
      '--composition',
      'full',
      '--non-interactive',
      '--no-git',
      '--no-appearance',
      '--platforms',
      'web',
      '--flutter',
      flutter.path,
      '--output',
      out.path,
      '--json',
    ], root);
    final app = Directory('${out.path}/vf_commerce');
    final template = Directory('${root.path}/examples/ecommerce');
    for (final folder in ['lib', 'test', 'integration_test', 'assets']) {
      final source = Directory('${template.path}/$folder');
      if (!source.existsSync()) continue;
      await for (final entity in source.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final relative = entity.path.substring(template.path.length + 1);
        final file = File('${app.path}/$relative');
        await file.parent.create(recursive: true);
        await entity.copy(file.path);
      }
    }
    final stockTest = File('${app.path}/test/widget_test.dart');
    if (await stockTest.exists()) {
      await stockTest.rename(
        '${out.path}/original-flutter-widget-test.dart.txt',
      );
    }
    final pubspec = File('${template.path}/pubspec.yaml')
        .readAsStringSync()
        .replaceFirst(
          RegExp(r'^resolution: workspace\r?\n', multiLine: true),
          '',
        )
        .replaceAllMapped(
          RegExp(
            r'^  ((?:vf_[a-z_]+|v_cli_flutter)): [^\n]+$',
            multiLine: true,
          ),
          (match) {
            final path = packages[match[1]!];
            if (path is! String) {
              throw StateError('Missing staged package ${match[1]}.');
            }
            return '  ${match[1]}:\n    path: ${jsonEncode(path)}';
          },
        );
    await File('${app.path}/pubspec.yaml').writeAsString(pubspec);
    await run('resolve', flutter.path, [
      '--no-version-check',
      'pub',
      'get',
      '--offline',
    ], app);
    await run('locked', flutter.path, [
      '--no-version-check',
      'pub',
      'get',
      '--offline',
      '--enforce-lockfile',
    ], app);
    await run('fix', Platform.resolvedExecutable, ['fix', '--apply'], app);
    await run('format', Platform.resolvedExecutable, ['format', '.'], app);
    await run('analyze', flutter.path, [
      '--no-version-check',
      'analyze',
      '--no-pub',
    ], app);
    await run('journey', flutter.path, [
      '--no-version-check',
      'test',
      '--no-pub',
      '--reporter',
      'expanded',
      'test',
    ], app);
    stdout.writeln('Commerce consumer passed. Generated app ${app.path}');
  } on Object catch (error) {
    stderr.writeln('Consumer verification failed. $error Logs in ${out.path}.');
    exitCode = 1;
  }
}
