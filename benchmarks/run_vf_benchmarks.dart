import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.length != 4 || args[0] != '--baseline' || args[2] != '--out') {
    stderr.writeln(
      'Usage: run_vf_benchmarks.dart --baseline <baseline-run> --out <new-directory>',
    );
    exitCode = 64;
    return;
  }
  final out = Directory(args[3]);
  if (out.existsSync()) {
    exitCode = 64;
    return;
  }
  final root = File.fromUri(Platform.script).parent.parent;
  final baseline = File('${args[1]}/runtime-raw.json');
  if (!baseline.existsSync()) {
    await out.create(recursive: true);
    await File('${out.path}/blocked.txt')
        .writeAsString('Exact retained MVP runtime-raw.json is required.\n');
    exitCode = 78;
    return;
  }

  await out.create(recursive: true);
  try {
    final measure = await Process.run(Platform.resolvedExecutable, [
      '${root.path}/benchmarks/run_mvp_baseline.dart',
      '--runtime-worker',
    ], workingDirectory: root.path);
    await File('${out.path}/runtime-worker.stderr')
        .writeAsString(measure.stderr as String);
    if (measure.exitCode != 0) {
      throw StateError('Runtime worker exited ${measure.exitCode}.');
    }
    final raw = measure.stdout as String;
    final legacy =
        jsonDecode(await baseline.readAsString()) as Map<String, Object?>;
    final candidate = jsonDecode(raw) as Map<String, Object?>;
    await File('${out.path}/runtime-raw.json').writeAsString(raw);
    final output = File('${out.path}/comparison.json');
    final comparison = <String, Object?>{
      'schemaVersion': 1,
      'host': Platform.operatingSystem,
      'dartVersion': Platform.version,
      'mode': 'jit',
      'baseline': baseline.absolute.path,
      'workload': 'unchanged MVP runtime worker, 10 warmups and 30 trials',
      'caseResults': {
        for (final (name, operations) in [('startup', 1), ('lookup', 100)])
          name: {
            'baseline': _summary(legacy, name, operations),
            'candidate': _summary(candidate, name, operations),
          },
      },
      'unit': 'microseconds per operation',
      'deferred': ['device and equivalent engine cells'],
    };
    await _captureNavigation(root, Directory(args[1]), out, comparison);
    await output.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(comparison)}\n',
    );
    stdout.writeln(output.path);
    if (comparison['navigationStatus'] == 'fail') exitCode = 1;
    if (comparison['navigationStatus'] == 'blocked') exitCode = 78;
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

Future<void> _captureNavigation(
  Directory root,
  Directory baseline,
  Directory out,
  Map<String, Object?> comparison,
) async {
  final fixture = File('${baseline.path}/generated-navigation-input.dart.txt');
  final raw = File('${baseline.path}/navigation-raw.json');
  final bin = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final flutter = File(
    Platform.environment['VF_FLUTTER'] ?? '${bin.path}/flutter',
  );
  if (!fixture.existsSync() || !raw.existsSync() || !flutter.existsSync()) {
    comparison['navigationStatus'] = 'blocked';
    comparison['navigationReason'] =
        'Retained navigation fixture or pinned Flutter unavailable.';
    return;
  }
  final parent = Directory('${root.path}/.dart_tool/vf1-bench')
    ..createSync(recursive: true);
  final stage = await parent.createTemp('nav-');
  final test = await fixture.copy('${stage.path}/navigation_test.dart');
  final file = File('${out.absolute.path}/navigation-raw.json');
  final run = await Process.run(flutter.path, [
    '--no-version-check',
    'test',
    '--no-pub',
    '--reporter',
    'expanded',
    '--dart-define=VF_MVP_NAVIGATION_OUTPUT=${file.path}',
    test.path,
  ], workingDirectory: '${root.path}/packages/vf_router');
  await File('${out.path}/navigation.log')
      .writeAsString('${run.stdout}\n${run.stderr}');
  if (run.exitCode != 0 || !file.existsSync()) {
    comparison['navigationStatus'] = 'fail';
    comparison['navigationReason'] =
        'Controlled Flutter navigation workload did not pass.';
    return;
  }
  final before = jsonDecode(await raw.readAsString()) as Map<String, Object?>;
  final after = jsonDecode(await file.readAsString()) as Map<String, Object?>;
  comparison['navigationStatus'] = 'pass';
  comparison['navigation'] = {
    'mode': 'Flutter widget test',
    'baseline': _summary(before, 'pushPopPairs', 100),
    'candidate': _summary(after, 'pushPopPairs', 100),
  };
}

Map<String, double> _summary(
  Map<String, Object?> run,
  String key,
  int operations,
) {
  final hz = run['stopwatchFrequencyHz'] as int;
  final rows = (run[key] as List).cast<Map<String, Object?>>();
  if (rows.length != 40 ||
      hz <= 0 ||
      rows.take(10).any((row) => row['phase'] != 'warmup') ||
      rows.skip(10).any((row) => row['phase'] != 'measured')) {
    throw const FormatException('Mismatched controlled runtime measurement.');
  }
  final measured = [
    for (final row in rows.skip(10))
      (row['ticks'] as int) * 1e6 / hz / operations,
  ]..sort();
  return {
    'p50': (measured[14] + measured[15]) / 2,
    'p95': measured[28],
    'min': measured.first,
    'max': measured.last,
  };
}
