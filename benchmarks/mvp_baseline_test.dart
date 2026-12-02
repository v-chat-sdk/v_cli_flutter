import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.length > 1 ||
      (arguments.isNotEmpty && !arguments.single.startsWith('--out='))) {
    throw ArgumentError('Usage: mvp_baseline_test.dart [--out=<mvp>]');
  }
  final output = arguments.isEmpty
      ? Platform.environment['VF_EVIDENCE_ROOT'] != null
            ? '${Platform.environment['VF_EVIDENCE_ROOT']}/VF1-1.00/mvp'
            : throw ArgumentError('Supply --out=<mvp> or VF_EVIDENCE_ROOT.')
      : arguments.single.substring('--out='.length);
  final driver = Platform.script.resolve('run_mvp_baseline.dart').toFilePath();
  final scratch = Directory(
    Directory.systemTemp
        .createTempSync('vf-mvp-integrity-')
        .resolveSymbolicLinksSync(),
  );
  try {
    await _expectVerification(driver, output, accepted: true);
    stdout.writeln(
      'PASS accepts the pinned source index and captured checkout',
    );

    final manifest = File('$output/source-manifest.json');
    final stagedManifest = manifest.copySync(
      '${scratch.path}/source-manifest.json',
    );
    stagedManifest.writeAsStringSync('\n', mode: FileMode.append);
    await _expectVerification(
      driver,
      scratch.path,
      accepted: false,
      diagnostic: 'Source manifest SHA-256 mismatch',
    );
    stdout.writeln('PASS refuses changed source index bytes');

    manifest.copySync(stagedManifest.path);
    final data =
        jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>;
    final entries = data['entries'] as Map<String, dynamic>;
    final checkout = Directory('${scratch.path}/checkout')..createSync();
    for (final path in entries.keys) {
      final target = File('${checkout.path}/$path');
      target.parent.createSync(recursive: true);
      File('$output/checkout/$path').copySync(target.path);
    }

    final lock = File('${checkout.path}/pubspec.lock');
    lock.writeAsStringSync('\n', mode: FileMode.append);
    await _expectVerification(
      driver,
      scratch.path,
      accepted: false,
      diagnostic: 'Captured file changed: pubspec.lock',
    );
    File('$output/checkout/pubspec.lock').copySync(lock.path);
    stdout.writeln('PASS refuses a changed workspace lockfile');

    final fixturePath = 'packages/vf_router/test/navigation_contract_test.dart';
    final fixture = File('${checkout.path}/$fixturePath');
    fixture.writeAsStringSync('\n', mode: FileMode.append);
    await _expectVerification(
      driver,
      scratch.path,
      accepted: false,
      diagnostic: 'Captured file changed: $fixturePath',
    );
    File('$output/checkout/$fixturePath').copySync(fixture.path);
    stdout.writeln('PASS refuses a changed captured router fixture');

    fixture.deleteSync();
    await _expectVerification(
      driver,
      scratch.path,
      accepted: false,
      diagnostic: 'Missing captured files: [$fixturePath]',
    );
    stdout.writeln('PASS refuses a missing captured file');

    final link = Link(fixture.path)
      ..createSync('$output/checkout/$fixturePath');
    await _expectVerification(
      driver,
      scratch.path,
      accepted: false,
      diagnostic: 'Unexpected checkout entry: $fixturePath',
    );
    link.deleteSync();
    File('$output/checkout/$fixturePath').copySync(fixture.path);
    stdout.writeln('PASS refuses a symlink to the original captured bytes');

    final extra = File('${checkout.path}/uncaptured.dart')
      ..writeAsStringSync('void main() {}');
    await _expectVerification(
      driver,
      scratch.path,
      accepted: false,
      diagnostic: 'Unexpected checkout entry: uncaptured.dart',
    );
    extra.deleteSync();
    stdout.writeln('PASS refuses an unindexed checkout source file');

    await _checkWriteBoundaries(driver, scratch, checkout);
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

Future<void> _checkWriteBoundaries(
  String driver,
  Directory scratch,
  Directory checkout,
) async {
  final failures = <String>[];
  void check(bool passed, String description) {
    stdout.writeln('${passed ? 'PASS' : 'FAIL'} $description');
    if (!passed) failures.add(description);
  }

  final run = scratch.createTempSync('controlled-');
  const original = 'existing evidence must be preserved';
  final result = File('${run.path}/runtime-raw.json')
    ..writeAsStringSync(original);
  Future<ProcessResult> invokeWorker(String destination) => Process.run(
    Platform.resolvedExecutable,
    [driver, '--runtime-worker', destination],
    workingDirectory: checkout.path,
  );
  final existing = await invokeWorker(result.path);
  check(
    existing.exitCode != 0 &&
        (existing.stderr as String).contains(
          'does not accept an output path',
        ) &&
        result.readAsStringSync() == original,
    'preserves existing runtime evidence',
  );

  final arbitrary = File('${scratch.path}/arbitrary.json')
    ..writeAsStringSync(original);
  final arbitraryResult = await invokeWorker(arbitrary.path);
  check(
    arbitraryResult.exitCode != 0 &&
        (arbitraryResult.stderr as String).contains(
          'does not accept an output path',
        ) &&
        arbitrary.readAsStringSync() == original,
    'refuses an arbitrary worker destination',
  );

  final aliasedRun = Link('${scratch.path}/controlled-A1b2C3')
    ..createSync(run.path);
  final aliasedResult = await invokeWorker(
    '${aliasedRun.path}/runtime-raw.json',
  );
  check(
    aliasedResult.exitCode != 0 &&
        (aliasedResult.stderr as String).contains(
          'does not accept an output path',
        ) &&
        result.readAsStringSync() == original,
    'refuses a worker output path through a symlink',
  );
  aliasedRun.deleteSync();

  final stagingTarget = Directory('${scratch.path}/staging-target')
    ..createSync();
  final dartTool = Directory('${checkout.path}/.dart_tool')..createSync();
  final stagingLink = Link('${dartTool.path}/vf_mvp_baseline')
    ..createSync(stagingTarget.path);
  final staging = await Process.run(Platform.resolvedExecutable, [
    driver,
    '--out',
    scratch.path,
  ]);
  check(
    staging.exitCode != 0 &&
        (staging.stderr as String).contains(
          'Expected an ordinary directory: ${stagingLink.path}',
        ) &&
        stagingTarget.listSync().isEmpty,
    'refuses symlinked navigation staging before writing',
  );
  stagingLink.deleteSync();

  if (failures.isNotEmpty) {
    throw StateError('Write boundary checks failed: $failures');
  }
}

Future<void> _expectVerification(
  String driver,
  String output, {
  required bool accepted,
  String? diagnostic,
}) async {
  final result = await Process.run(Platform.resolvedExecutable, [
    driver,
    '--out',
    output,
    '--verify-only',
  ]);
  final combined = '${result.stdout}${result.stderr}';
  if (accepted ? result.exitCode != 0 : result.exitCode == 0) {
    throw StateError(
      'Unexpected verification exit ${result.exitCode}: $combined',
    );
  }
  if (diagnostic != null && !combined.contains(diagnostic)) {
    throw StateError('Expected "$diagnostic", got: $combined');
  }
}
