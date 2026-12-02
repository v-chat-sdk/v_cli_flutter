import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.length != 4 ||
      args[0] != '--host' ||
      args[2] != '--out' ||
      !const {'macos', 'windows', 'linux'}.contains(args[1])) {
    stderr.writeln(
      'Usage: host_command_matrix.dart --host macos|windows|linux --out <new-directory>',
    );
    exitCode = 64;
    return;
  }
  final output = Directory(args[3]).absolute;
  final root = File.fromUri(Platform.script).parent.parent.parent;
  final outputPath = output.uri.path;
  final rootPath = root.uri.path;
  if (output.existsSync() ||
      (Platform.isWindows
          ? outputPath.toLowerCase().startsWith(rootPath.toLowerCase())
          : outputPath.startsWith(rootPath))) {
    exitCode = 64;
    return;
  }
  await output.create(recursive: true);
  final result = <String, Object?>{
    'schemaVersion': 1,
    'id': 'desktop.cli.${args[1]}',
    'runner': Platform.operatingSystem,
    'target': args[1],
    'mode': 'aot',
    'sdk': Platform.version.split(' ').first,
  };
  try {
    if (Platform.operatingSystem != args[1]) {
      result.addAll({
        'status': 'blocked',
        'reason': 'Requested host unavailable.',
      });
      exitCode = 78;
      return;
    }
    final binary = '${output.path}/vf${Platform.isWindows ? '.exe' : ''}';
    final compilation = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'exe',
      '${root.path}/packages/vf_cli/bin/vf.dart',
      '-o',
      binary,
    ], workingDirectory: root.path);
    await File('${output.path}/compile.log')
        .writeAsString('${compilation.stdout}\n${compilation.stderr}');
    if (compilation.exitCode != 0) throw StateError('AOT compilation failed.');
    final env = Map<String, String>.of(Platform.environment)
      ..remove('FLUTTER_ROOT')
      ..remove('DART_SDK')
      ..['PATH'] = Platform.isWindows
          ? '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32'
          : '/usr/bin:/bin';
    final sandboxApp = Directory('${output.path}/empty space ü')..createSync();
    Future<ProcessResult> invoke(List<String> arguments) => Process.run(
      binary,
      arguments,
      environment: env,
      includeParentEnvironment: false,
      workingDirectory: sandboxApp.path,
    );
    final version = await invoke(['--version', '--json']);
    final help = await invoke(['help', 'create']);
    if (version.exitCode != 0 ||
        help.exitCode != 0 ||
        !(help.stdout as String).contains('Usage: vf create')) {
      throw StateError('Standalone version or nested help failed.');
    }
    final versionJson = jsonDecode(version.stdout as String);
    if (versionJson is! Map<String, Object?> ||
        versionJson['schemaVersion'] != 1 ||
        versionJson['version'] is! String) {
      throw StateError('Standalone version JSON is invalid.');
    }
    await File('${output.path}/version.json')
        .writeAsString(version.stdout as String);
    await File('${output.path}/help.txt').writeAsString(help.stdout as String);
    final observed = await invoke(['commands', '--json']);
    if (observed.exitCode != 0) {
      throw StateError('Standalone command schema failed.');
    }
    final decoded = jsonDecode(observed.stdout as String);
    final commands = decoded is Map<String, Object?>
        ? decoded['commands']
        : null;
    if (commands is! List<Object?> || commands.isEmpty) {
      throw StateError('Standalone command schema is empty.');
    }
    final failure = await invoke(['test', '--integration', '--json']);
    if (failure.exitCode != 64) {
      throw StateError('Expected exact missing-device refusal.');
    }
    await File('${output.path}/commands.json')
        .writeAsString(observed.stdout as String);
    await File('${output.path}/negative.json')
        .writeAsString(failure.stdout as String);
    result.addAll({
      'status': 'pass',
      'version': versionJson['version'],
      'commandCount': commands.length,
      'missingDeviceExit': failure.exitCode,
    });
  } on Object catch (error) {
    result.addAll({'status': 'fail', 'reason': error.toString()});
    exitCode = 1;
  } finally {
    await File(
      '${output.path}/case.json',
    ).writeAsString('${const JsonEncoder.withIndent('  ').convert(result)}\n');
  }
}
