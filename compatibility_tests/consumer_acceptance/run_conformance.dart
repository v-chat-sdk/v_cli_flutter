import 'dart:io';

/// Runs exact independent graph and reference consumer lanes with ordinary
/// standalone resolution. The staged paths are local source inputs.
Future<void> main(List<String> args) async {
  if (args.length != 2 || args.first != '--out') {
    stderr.writeln('Usage: dart run_conformance.dart --out <new-directory>');
    exitCode = 64;
    return;
  }
  final root = File.fromUri(Platform.script).parent.parent.parent;
  final out = Directory(args.last).absolute;
  if (await FileSystemEntity.type(out.path, followLinks: false) !=
          FileSystemEntityType.notFound ||
      out.path.startsWith('${root.path}/')) {
    exitCode = 64;
    return;
  }
  await out.create(recursive: true);
  final env = Map<String, String>.of(Platform.environment)
    ..remove('FLUTTER_ROOT');
  final lanes = await Future.wait([
    for (final (name, script) in [
      ('graphs', 'compatibility_tests/composition/run_graph_matrix.dart'),
      ('commerce', 'integration_tests/vf1/run_consumers.dart'),
    ])
      Process.run(
        Platform.resolvedExecutable,
        [script, '--out', '${out.path}/$name'],
        workingDirectory: root.path,
        environment: env,
        includeParentEnvironment: false,
      ),
  ]);
  for (var index = 0; index < lanes.length; index++) {
    final lane = lanes[index];
    await File('${out.path}/lane-${index + 1}.log')
        .writeAsString('exit ${lane.exitCode}\n${lane.stdout}\n${lane.stderr}');
  }
  final codes = lanes.map((lane) => lane.exitCode).toSet();
  exitCode = codes.every((code) => code == 0)
      ? 0
      : codes.any((code) => code == 1)
      ? 1
      : 78;
}
