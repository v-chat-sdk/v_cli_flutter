import 'dart:convert';
import 'dart:io';

/// Artifact lanes use a previously generated, offline-resolved app and exact
/// CLI/Flutter executable selected by the operator. Nothing is installed.
Future<void> main(List<String> args) async {
  final options = <String, String>{};
  if (args.length.isEven) {
    for (var i = 0; i < args.length; i += 2) {
      options[args[i]] = args[i + 1];
    }
  }
  final target = options['--target'];
  final path = options['--out'];
  if (path == null ||
      !const {
        'web',
        'android',
        'ios',
        'macos',
        'linux',
        'windows',
      }.contains(target)) {
    stderr.writeln(
      'Usage: run_primary.dart --target <target> --out <new-directory> [--device <id>] [--lane <lane>]',
    );
    exitCode = 64;
    return;
  }
  final out = Directory(path).absolute;
  final root = File.fromUri(Platform.script).parent.parent.parent;
  if (out.existsSync() || out.path.startsWith('${root.path}/')) {
    exitCode = 64;
    return;
  }
  await out.create(recursive: true);
  final result = <String, Object?>{
    'schemaVersion': 1,
    'id': 'app.$target.artifacts',
    'runner': Platform.operatingSystem,
    'target': target,
    'sdk': Platform.version.split(' ').first,
    'lane': options['--lane'] ?? 'stock',
  };
  final env = Map<String, String>.of(Platform.environment)
    ..remove('FLUTTER_ROOT');
  final project = env['VF_PROJECT'];
  final binary = env['VF_BINARY'];
  final flutter = env['VF_FLUTTER'];
  final device = options['--device'];
  final signedIos = target == 'ios' && options['--lane'] == 'physical-signed';
  try {
    final canBuild = switch (target) {
      'ios' =>
        Platform.isMacOS &&
            device != null &&
            (signedIos
                ? flutter != null &&
                      await _hasPhysicalDevice(flutter, device, 'ios')
                : options['--lane'] == 'simulator-unsigned' &&
                      await _hasBootedSimulator(device)),
      'android' =>
        device != null &&
            flutter != null &&
            await _hasPhysicalDevice(flutter, device, 'android'),
      'macos' => Platform.isMacOS,
      'windows' => Platform.isWindows,
      'linux' => Platform.isLinux,
      _ => true,
    };
    if (!canBuild ||
        project == null ||
        binary == null ||
        flutter == null ||
        !File('$project/vf.yaml').existsSync() ||
        !File(binary).existsSync() ||
        !File(flutter).existsSync()) {
      result.addAll({
        'status': 'blocked',
        'reason': 'Requires exact VF_PROJECT, VF_BINARY, VF_FLUTTER, and the qualified target resource.',
      });
      exitCode = 78;
      return;
    }
    final rows = <Map<String, Object?>>[];
    final artifact = signedIos
        ? 'ipa'
        : target == 'android'
        ? 'apk'
        : target!;
    final modes = target == 'ios'
        ? [signedIos ? 'release' : 'debug']
        : target == 'web' || target == 'android'
        ? ['profile', 'release']
        : ['debug', 'release'];
    for (final mode in modes) {
      final observed = await Process.run(
        binary,
        [
          'build',
          artifact,
          '--$mode',
          if (target == 'ios' && !signedIos) '--simulator',
          if (signedIos) ...['--env', 'prod'],
          '--flutter',
          flutter,
          '--json',
        ],
        workingDirectory: project,
        environment: env,
        includeParentEnvironment: false,
      );
      final filename = '$mode.json';
      await File('${out.path}/$filename')
          .writeAsString(observed.stdout as String);
      await File('${out.path}/$mode.stderr.log')
          .writeAsString(observed.stderr as String);
      final data = jsonDecode(observed.stdout as String);
      final pass =
          data is Map<String, Object?> &&
          observed.exitCode == 0 &&
          data['mode'] == mode &&
          data['artifact'] == artifact &&
          data['artifactStatus'] == 'changed';
      rows.add({
        'mode': mode,
        'exitCode': observed.exitCode,
        'status': pass ? 'pass' : 'fail',
        'file': filename,
      });
    }
    result['artifacts'] = rows;
    final pass = rows.every((row) => row['status'] == 'pass');
    result['status'] = pass ? 'pass' : 'fail';
    // Runtime is an independent receipt, even when every artifact passed.
    result['runtime'] = 'separate';
    if (!pass) exitCode = 1;
  } on Object catch (error) {
    result.addAll({'status': 'fail', 'reason': error.runtimeType.toString()});
    exitCode = 1;
  } finally {
    await File(
      '${out.path}/case.json',
    ).writeAsString('${const JsonEncoder.withIndent('  ').convert(result)}\n');
  }
}

Future<bool> _hasBootedSimulator(String device) async {
  try {
    final result = await Process.run('xcrun', [
      'simctl',
      'list',
      'devices',
      'booted',
      '-j',
    ]);
    if (result.exitCode != 0) return false;
    final rows =
        (jsonDecode(result.stdout as String) as Map<String, Object?>)['devices']
            as Map;
    return rows.values
        .whereType<List>()
        .expand((lane) => lane)
        .whereType<Map>()
        .any((row) => row['udid'] == device && row['state'] == 'Booted');
  } on Object {
    return false;
  }
}

Future<bool> _hasPhysicalDevice(
  String flutter,
  String device,
  String target,
) async {
  try {
    final result = await Process.run(flutter, [
      '--no-version-check',
      'devices',
      '--machine',
    ]);
    if (result.exitCode != 0) return false;
    return (jsonDecode(result.stdout as String) as List).whereType<Map>().any(
      (row) =>
          row['id'] == device &&
          row['emulator'] == false &&
          row['isSupported'] == true &&
          (row['targetPlatform'] == target ||
              row['targetPlatform'].toString().startsWith('$target-')),
    );
  } on Object {
    return false;
  }
}
