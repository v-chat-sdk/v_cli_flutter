import 'dart:convert';
import 'dart:io';

Future<Map<String, Object?>> runNativeCrash({
  required Directory fixture,
  required Directory evidence,
  required String device,
  required Future<String> Function(List<String>, Directory, String) run,
}) async {
  const bundle = 'com.example.vf1SessionProbe';
  final devices = jsonDecode(
    await run(
      ['xcrun', 'simctl', 'list', 'devices', 'booted', '-j'],
      fixture,
      'booted',
    ),
  ) as Map<String, dynamic>;
  final booted = (devices['devices'] as Map<String, dynamic>).values
      .expand((value) => value as List<dynamic>)
      .any((value) => value['udid'] == device && value['state'] == 'Booted');
  if (!booted) throw StateError('Authorized simulator is not booted');

  final project = File('${fixture.path}/ios/Runner.xcodeproj/project.pbxproj');
  final contents = project.readAsStringSync();
  final id = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = [^;]+;');
  project.writeAsStringSync(
    contents.replaceAllMapped(id, (match) {
      final existing = match[0]!;
      return existing.contains('RunnerTests')
          ? existing
          : 'PRODUCT_BUNDLE_IDENTIFIER = $bundle;';
    }),
  );
  await run(
    ['flutter', 'build', 'ios', '--simulator', '--debug', '--no-pub'],
    fixture,
    'build-ios',
  );
  final app = Directory('${fixture.path}/build/ios/iphonesimulator/Runner.app');
  await run(
    ['xcrun', 'simctl', 'install', device, app.path],
    fixture,
    'install',
  );
  final container = (await run(
    ['xcrun', 'simctl', 'get_app_container', device, bundle, 'data'],
    fixture,
    'data-container',
  )).trim();
  final documents = Directory('$container/Documents')..createSync();
  final runId = 'vf1-2.03-${DateTime.now().microsecondsSinceEpoch}';
  File('${documents.path}/vf1-2.03-request.txt')
      .writeAsStringSync(runId, flush: true);
  final state = Directory('${documents.path}/$runId');
  final marker = File('${state.path}/barrier.json');

  final stages = <Map<String, Object?>>[];
  var appRunning = false;
  try {
    for (final stage in ['write_submitted', 'retirement_committed', 'passed']) {
      final launch = await run(
        ['xcrun', 'simctl', 'launch', device, bundle],
        fixture,
        'launch-$stage',
      );
      appRunning = true;
      final evidenceRow = await _awaitStage(marker, stage);
      final appPid = int.parse(launch.trim().split(':').last.trim());
      if (evidenceRow['pid'] != appPid ||
          stages.any((row) => row['pid'] == appPid)) {
        throw StateError('Unverified app process at $stage');
      }
      stages.add(evidenceRow);
      File('${evidence.path}/$stage.json')
          .writeAsStringSync(jsonEncode(evidenceRow));
      if (stage == 'write_submitted') {
        final competitor = await Process.run('/usr/bin/sqlite3', [
          '-batch',
          '${state.path}/writer.sqlite',
          "BEGIN EXCLUSIVE; SELECT count(*) FROM writer_guard;",
        ]);
        final detail = {
          'exit': competitor.exitCode,
          'stdout': '${competitor.stdout}',
          'stderr': '${competitor.stderr}',
        };
        File('${evidence.path}/live-competitor.json')
            .writeAsStringSync(jsonEncode(detail));
        if (competitor.exitCode == 0 ||
            !'${competitor.stderr}'.contains('database is locked')) {
          throw StateError('Competing process did not encounter SQLite busy');
        }
      }
      await run(
        ['xcrun', 'simctl', 'terminate', device, bundle],
        fixture,
        'terminate-$stage',
      );
      appRunning = false;
      await _confirmExit(appPid);
    }
  } finally {
    if (appRunning) {
      await run(
        ['xcrun', 'simctl', 'terminate', device, bundle],
        fixture,
        'terminate-cleanup',
      );
    }
  }
  final sqlitePhysical = await run(
    [
      '/usr/bin/sqlite3',
      '-batch',
      '${state.path}/store.sqlite',
      "SELECT count(*) FROM records WHERE key LIKE 'generation:1:%'; "
          "SELECT value FROM records WHERE key = 'public:sentinel';",
    ],
    fixture,
    'reopened-store-rows',
  );
  if (sqlitePhysical.trim() != '0\npreserved') {
    throw StateError('Reopened store does not show purge and public retention');
  }
  final footprint = await run(
    ['/usr/bin/du', '-sk', app.path, state.path],
    fixture,
    'footprint',
  );
  final linked = await run(
    ['/usr/bin/otool', '-L', '${app.path}/Runner'],
    fixture,
    'linked-libraries',
  );
  final bundledSqlite = app
      .listSync(recursive: true)
      .where(
        (item) => item.uri.pathSegments.last.toLowerCase().contains('sqlite'),
      )
      .map((item) => item.path)
      .toList();
  if (bundledSqlite.isNotEmpty) {
    throw StateError('Unexpected bundled SQLite library');
  }
  return {
    'stageEvidence': stages,
    'competingProcess': 'session_owner_conflict',
    'reopenedRows': sqlitePhysical.trim().split('\n'),
    'footprintKiB': footprint.trim(),
    'systemSqlite': bundledSqlite.isEmpty,
    'linkedLibraryEvidence': linked.isNotEmpty,
    'platformCredentialProvider': 'blocked_unproven',
  };
}

Future<Map<String, Object?>> _awaitStage(File marker, String stage) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (DateTime.now().isBefore(deadline)) {
    if (marker.existsSync()) {
      final decoded =
          jsonDecode(marker.readAsStringSync()) as Map<String, Object?>;
      if (decoded['stage'] == stage) return decoded;
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  throw StateError('Simulator app did not reach $stage');
}

Future<void> _confirmExit(int pid) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    final result = await Process.run('/bin/ps', ['-p', '$pid', '-o', 'pid=']);
    if (result.exitCode != 0 && '${result.stdout}'.trim().isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Process $pid did not exit');
}
