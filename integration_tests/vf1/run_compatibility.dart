import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';

Future<void> main(List<String> args) async {
  if (args.length != 6 ||
      args[0] != '--sdk-lane' ||
      args[2] != '--host' ||
      args[4] != '--out' ||
      !const {'pinned', 'newer-stable'}.contains(args[1]) ||
      !const {'macos', 'windows', 'linux'}.contains(args[3])) {
    stderr.writeln(
      'Usage: run_compatibility.dart --sdk-lane pinned|newer-stable '
      '--host macos|windows|linux --out <new-directory>',
    );
    exitCode = 64;
    return;
  }
  final root = File.fromUri(Platform.script).parent.parent.parent;
  final output = Directory(args[5]).absolute;
  if (await FileSystemEntity.type(output.path, followLinks: false) !=
          FileSystemEntityType.notFound ||
      output.path.startsWith('${root.path}${Platform.pathSeparator}')) {
    exitCode = 64;
    return;
  }

  Map<String, Object?>? toolchain;
  if (args[1] == 'newer-stable') {
    toolchain = args[3] == Platform.operatingSystem
        ? await _newerStable(Platform.environment['VF_FLUTTER'])
        : null;
    if (toolchain == null) {
      await output.create(recursive: true);
      final blocked = {
        'schemaVersion': 1,
        'id': 'desktop.cli.${args[3]}',
        'runner': Platform.operatingSystem,
        'target': args[3],
        'sdk': Platform.version.split(' ').first,
        'sdkLane': args[1],
        'mode': 'aot',
        'status': 'blocked',
        'reason':
            'Use the selected host and run this command with the Dart '
            'bundled in a separate stable Flutter SDK newer than 3.50.0. '
            'Set VF_FLUTTER to that SDK tool.',
      };
      await File('${output.path}/case.json').writeAsString(jsonEncode(blocked));
      exitCode = 78;
      return;
    }
  }

  final runner = File.fromUri(Platform.script).parent.uri
      .resolve('host_command_matrix.dart');
  final result = await Process.run(Platform.resolvedExecutable, [
    runner.toFilePath(),
    ...args.skip(2),
  ]);
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  if (toolchain != null && await output.exists()) {
    await File('${output.path}/sdk.json').writeAsString(jsonEncode(toolchain));
  }
  exitCode = result.exitCode;
}

Future<Map<String, Object?>?> _newerStable(String? flutter) async {
  if (flutter == null ||
      File(flutter).absolute.path != flutter ||
      !await File(flutter).exists()) {
    return null;
  }
  try {
    final sdkBin = File(flutter).parent;
    final selectedDart = File(
      '${sdkBin.path}/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}',
    );
    if (await selectedDart.resolveSymbolicLinks() !=
        await File(Platform.resolvedExecutable).resolveSymbolicLinks()) {
      return null;
    }
    final launcher = File('${sdkBin.path}/cache/flutter_tools.snapshot');
    if (!await launcher.exists()) return null;
    final environment = Map<String, String>.of(Platform.environment)
      ..remove('FLUTTER_ROOT')
      ..['FLUTTER_ROOT'] = sdkBin.parent.path;
    final observed = await Process.run(
      Platform.resolvedExecutable,
      [launcher.path, '--no-version-check', '--version', '--machine'],
      environment: environment,
      includeParentEnvironment: false,
    );
    if (observed.exitCode != 0) return null;
    final data = jsonDecode(observed.stdout as String) as Map<String, Object?>;
    final version = data['frameworkVersion'];
    if (version is! String ||
        data['channel'] != 'stable' ||
        Version.parse(version) <= Version(3, 50, 0)) {
      return null;
    }
    return {
      'sdkLane': 'newer-stable',
      'flutterVersion': version,
      'dartVersion': Platform.version.split(' ').first,
      'channel': 'stable',
      'frameworkRevision': data['frameworkRevision'],
    };
  } on Object {
    return null;
  }
}
