import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:yaml/yaml.dart';

const _labels = {
  'dev': 'Development',
  'staging': 'Staging',
  'prod': 'Production',
};
const _hosts = {'dev': '127.0.0.1', 'staging': 'localhost', 'prod': '::1'};
const _devices = {
  'apk': 'android-fixture:5555',
  'ios': 'IOS-FIXTURE',
  'web': 'web-server',
};

Future<void> main(List<String> arguments) async {
  if (![2, 4].contains(arguments.length) ||
      arguments.first != '--project' ||
      (arguments.length == 4 && arguments[2] != '--vf')) {
    stderr.writeln(
      'Usage: dart run integration_tests/mvp/environment_workflows.dart '
      '--project <generated outside-workspace directory> [--vf <installed executable>]',
    );
    exitCode = 64;
    return;
  }
  if (Platform.isWindows) {
    stderr.writeln(
      'BLOCKED workflow preflight. Use a POSIX host with GNU Make and xmllint.',
    );
    exitCode = 1;
    return;
  }

  try {
    final workspace = File.fromUri(Platform.script).parent.parent.parent;
    final input = Directory(arguments[1]);
    _require(
      input.existsSync(),
      'Generate a fresh project outside the checkout and pass its directory to --project.',
    );
    final project = Directory(input.resolveSymbolicLinksSync());
    final workspaceUri = Directory(workspace.resolveSymbolicLinksSync()).uri;
    _require(
      !project.uri.toString().startsWith(workspaceUri.toString()),
      'Use a generated project outside the VF checkout.',
    );

    final manifest = loadYaml(_read(project, 'vf.yaml'));
    _require(
      manifest is YamlMap && manifest['environments'] is YamlMap,
      'Generate a project with environments in vf.yaml.',
    );
    final environments = (manifest as YamlMap)['environments'] as YamlMap;
    _require(
      environments.keys.toSet().containsAll(_labels.keys) &&
          environments.length == _labels.length,
      'Use a generated project with dev, staging and prod environments.',
    );
    await _checkIdeFiles(project, environments);
    stdout.writeln(
      'PASS VS Code JSON and IntelliJ XML. Parsed Native and Web arguments for dev, staging and prod.',
    );

    final installedVf = arguments.length == 4
        ? File(arguments[3]).absolute
        : null;
    _require(
      installedVf == null || installedVf.existsSync(),
      'Point --vf at the installed VF executable from this checkout.',
    );
    final packageConfig = (await Isolate.packageConfig)?.toFilePath();
    _require(
      installedVf != null || packageConfig != null,
      'Resolve the VF workspace or pass --vf with an installed CLI executable.',
    );
    final recorder = Directory.systemTemp.createTempSync(
      'vf workflow recorder ',
    );
    final recorded = File.fromUri(recorder.uri.resolve('argv'));
    final environment = {
      'PATH': '${recorder.path}:${Platform.environment['PATH'] ?? ''}',
      'DEVICE': '',
      'MAKEFLAGS': '',
      'MAKEFILES': '',
      'GNUMAKEFLAGS': '',
      'VF_WORKFLOW_ARGV': recorded.path,
      'VF_WORKFLOW_CLI': installedVf?.path ?? Platform.resolvedExecutable,
      'VF_WORKFLOW_PACKAGES': installedVf == null ? packageConfig! : '',
      'VF_WORKFLOW_SOURCE': File.fromUri(
        workspace.uri.resolve('packages/vf_cli/bin/vf.dart'),
      ).path,
      'VF_WORKFLOW_RECORD_ONLY': '',
    };
    await _installRecorder(recorder);
    await _checkCommands(project, environments, environment, recorded);
    stdout.writeln(
      'PASS GNU Make dry-runs, literal device input, and VF delegation to a Flutter argv recorder.',
    );
    stdout.writeln(
      'BLOCKED live VS Code and IntelliJ launches. Select a matching device for each Native entry. For IntelliJ Web, run the generated Shell Script entry and open the emitted loopback URL in Playwright.',
    );
    stdout.writeln(
      'BLOCKED live platform and app checks. Reuse the integrated P5.2a consumer to check identity, API, mode independence and rejection of invalid settings on the selected target.',
    );
    stdout.writeln('Recorder fixture: ${recorder.path}');
  } on ProcessException catch (error) {
    stderr.writeln(
      'BLOCKED workflow preflight. Check that ${error.executable} is installed and executable. ${error.message}',
    );
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln(
      'BLOCKED workflow preflight. Check project and recorder file access. ${error.message}',
    );
    exitCode = 1;
  } on FormatException catch (error) {
    stderr.writeln('FAIL workflow preflight. ${error.message}');
    exitCode = 1;
  }
}

Future<void> _checkIdeFiles(Directory project, YamlMap environments) async {
  final launches = _entries(
    project,
    '.vscode/launch.json',
    'configurations',
    6,
  );
  final tasks = _entries(project, '.vscode/tasks.json', 'tasks', 6);
  _require(
    File.fromUri(project.uri.resolve('lib/main.dart')).existsSync(),
    'Missing generated lib/main.dart.',
  );
  for (final MapEntry(:key, :value) in _labels.entries) {
    final env = environments[key] as YamlMap;
    final host = _hosts[key]!;
    final origin = Uri(
      scheme: 'http',
      host: host,
      port: env['web_port'] as int,
    );
    final defineFile = '--dart-define-from-file=${env['env_file']}';
    final nativeDefines = [
      defineFile,
      '--dart-define=VF_NATIVE_FLAVOR=${env['flavor']}',
    ];
    final webArgs = [
      defineFile,
      '--web-hostname=$host',
      '--web-port=${env['web_port']}',
      '--dart-define=VF_WEB_ORIGIN=$origin',
    ];
    _require(
      env['flavor'] == env['ios_scheme'],
      'The generated Native IDE entries require the same Android flavor and iOS scheme for $key.',
    );
    final task = _one(
      tasks.where((task) => task['label'] == 'vf: run $key'),
      'VS Code task for $key',
    );
    final options = task['options'];
    _require(
      task['type'] == 'process' &&
          task['command'] == 'vf' &&
          options is Map &&
          options['cwd'] == r'${workspaceFolder}' &&
          _equal(task['args'], ['run', key, r'--device=${input:vfDevice}']),
      'Fix the VS Code run task for $key to pass one device argument to vf.',
    );

    final xml = File.fromUri(project.uri.resolve('.run/$value.run.xml'));
    _require(
      xml.existsSync(),
      'Regenerate the missing IntelliJ configuration for $key.',
    );
    final ideOptions = <String>[];
    for (final platform in ['Native', 'Web']) {
      final web = platform == 'Web';
      final launch = _one(
        launches.where((launch) {
          final name = launch['name'];
          return name is String && name.endsWith('($value — $platform)');
        }),
        'VS Code $value $platform configuration',
      );
      final expected = web
          ? webArgs
          : ['--flavor', env['flavor'], ...nativeDefines];
      _require(
        launch['type'] == 'dart' &&
            launch['request'] == 'launch' &&
            launch['program'] == r'${workspaceFolder}/lib/main.dart' &&
            launch['cwd'] == r'${workspaceFolder}' &&
            launch['args'] == null &&
            launch['deviceId'] == null &&
            _equal(launch['toolArgs'], expected),
        'Fix the VS Code $value $platform configuration and its Flutter toolArgs.',
      );

      const component = '/component[@name="ProjectRunConfigurationManager"]';
      const projectDir = r'$PROJECT_DIR$';
      if (web) {
        ideOptions.add(
          'count($component/configuration[@name="$value (Web)" '
          'and @type="ShConfigurationType" '
          'and option[@name="SCRIPT_TEXT" and @value="vf run $key --device web-server"] '
          'and option[@name="SCRIPT_WORKING_DIRECTORY" and @value="$projectDir"] '
          'and option[@name="EXECUTE_IN_TERMINAL" and @value="true"] '
          'and option[@name="EXECUTE_SCRIPT_FILE" and @value="false"]]) = 1',
        );
        continue;
      }
      final configuration =
          '$component/configuration[@name="$value (Native)" '
          'and @type="FlutterRunConfigurationType" and @factoryName="Flutter"]';
      const mainFile = '$projectDir/lib/main.dart';
      final flavor =
          'option[@name="buildFlavor" and @value="${env['flavor']}"]';
      final additional = nativeDefines.join(' ');
      ideOptions.add(
        'count($configuration[option[@name="filePath" and @value="$mainFile"] '
        'and option[@name="additionalArgs" and @value="$additional"] and $flavor]) = 1',
      );
    }
    final parsed = await Process.run('xmllint', [
      '--nonet',
      '--xpath',
      ideOptions.join(' and '),
      xml.path,
    ]);
    _require(
      parsed.exitCode == 0 && (parsed.stdout as String).trim() == 'true',
      'Regenerate the IntelliJ $value Native and Web options. Check the native Flutter arguments and Web Shell Script command.',
    );
  }
}

Future<void> _checkCommands(
  Directory project,
  YamlMap environments,
  Map<String, String> environment,
  File recorded,
) async {
  Future<ProcessResult> run(
    String tool,
    List<String> args, {
    bool recordOnly = false,
  }) async {
    // Clear the previous invocation before starting another command.
    recorded.writeAsStringSync('');
    return Process.run(
      tool == 'vf' ? File.fromUri(recorded.uri.resolve('vf')).path : tool,
      args,
      workingDirectory: project.path,
      environment: {
        ...environment,
        if (recordOnly) 'VF_WORKFLOW_RECORD_ONLY': '1',
      },
    );
  }

  final missing = await run('make', ['run-dev', 'DEVICE=']);
  _require(
    missing.exitCode != 0 &&
        (missing.stderr as String).contains('Set DEVICE') &&
        recorded.lengthSync() == 0,
    'Make must explain a missing DEVICE before invoking VF.',
  );
  const literal = r'''dev $(subst x,y,x) "$HOME" ' ;''';
  final literalRun = await run('make', [
    'run-dev',
    'DEVICE=$literal',
  ], recordOnly: true);
  _require(
    literalRun.exitCode == 0 &&
        _equal(_argv(recorded), ['run', 'dev', '--device=$literal']),
    'Make must deliver DEVICE literally as one VF argument.',
  );

  for (final key in _labels.keys) {
    final env = environments[key] as YamlMap;
    final settings = _publicSettings(project, env['env_file'] as String);
    final dryRun = await run('make', ['-n', 'run-$key', 'DEVICE=web-server']);
    _require(
      dryRun.exitCode == 0 &&
          (dryRun.stdout as String).contains('vf run $key --device=') &&
          recorded.lengthSync() == 0,
      'Fix the Make run-$key dry-run recipe.',
    );
    final port = env['web_port'] as int;
    final host = _hosts[key]!;
    final origin = Uri(scheme: 'http', host: host, port: port);
    final webSettings = {...settings, 'VF_WEB_ORIGIN': origin.toString()};
    for (final (tool, args) in [
      ('vf', ['run', key, '--device=web-server']),
      ('make', ['run-$key', 'DEVICE=web-server']),
    ]) {
      final result = await run(tool, args);
      _checkArgv(result, recorded, '$tool run $key (Web)', [
        'run',
        '--machine',
        '-d',
        'web-server',
        '--debug',
        '--web-hostname=$host',
        '--web-port=$port',
      ], webSettings);
    }
    for (final MapEntry(key: target, value: device) in _devices.entries) {
      final flavor = switch (target) {
        'apk' => env['flavor'] as String,
        'ios' => env['ios_scheme'] as String,
        _ => null,
      };
      final native = [
        if (flavor != null) ...['--flavor', flavor],
      ];
      final targetSettings = {...settings, 'VF_NATIVE_FLAVOR': ?flavor};
      if (flavor != null) {
        final result = await run('make', ['run-$key', 'DEVICE=$device']);
        _checkArgv(result, recorded, 'Make run $key ($target)', [
          'run',
          '--machine',
          '-d',
          device,
          '--debug',
          ...native,
        ], targetSettings);
      }
      final result = await run('make', ['build-$target-$key']);
      _checkArgv(result, recorded, 'Make build $key ($target)', [
        'build',
        target,
        '--release',
        ...native,
      ], targetSettings);
    }
    final debug = await run('vf', ['build', 'web', '--env=$key', '--debug']);
    _checkArgv(debug, recorded, 'VF debug build $key (Web)', [
      'build',
      'web',
      '--debug',
    ], settings);
  }
}

Map<String, String> _publicSettings(Directory project, String path) {
  final settings = <String, String>{};
  for (final raw in const LineSplitter().convert(_read(project, path))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final delimiter = line.indexOf('=');
    _require(delimiter > 0, 'Use generated KEY=VALUE assignments in $path.');
    settings[line.substring(0, delimiter)] = line.substring(delimiter + 1);
  }
  return settings;
}

void _checkArgv(
  ProcessResult result,
  File recorded,
  String label,
  List<String> prefix,
  Map<String, String> settings,
) {
  _require(
    result.exitCode == 0,
    '$label failed before reaching the recorder. Check the generated configuration and vf executable.',
  );
  final args = _argv(recorded);
  final nativeFlavor = settings['VF_NATIVE_FLAVOR'];
  _require(
    nativeFlavor == null ||
        args.contains('--dart-define=VF_NATIVE_FLAVOR=$nativeFlavor'),
    '$label is missing the VF_NATIVE_FLAVOR define matching --flavor. Use the integrated VF CLI.',
  );
  final defines = settings.entries
      .map((entry) => '--dart-define=${entry.key}=${entry.value}')
      .toSet();
  _require(
    _equal(args.take(prefix.length).toList(), prefix) &&
        args.length == prefix.length + defines.length &&
        args.skip(prefix.length).toSet().containsAll(defines),
    '$label did not forward the expected platform, build mode and public settings.',
  );
}

List<String> _argv(File recorded) =>
    recorded.readAsStringSync().split('\x00')..removeLast();

Future<void> _installRecorder(Directory recorder) async {
  const scripts = {
    'vf': r'''
#!/bin/sh
if [ "$VF_WORKFLOW_RECORD_ONLY" = 1 ]; then
  printf '%s\0' "$@" > "$VF_WORKFLOW_ARGV"
elif [ -n "$VF_WORKFLOW_PACKAGES" ]; then
  exec "$VF_WORKFLOW_CLI" "--packages=$VF_WORKFLOW_PACKAGES" "$VF_WORKFLOW_SOURCE" "$@"
else
  exec "$VF_WORKFLOW_CLI" "$@"
fi
''',
    'flutter': r'''
#!/bin/sh
printf '%s\0' "$@" > "$VF_WORKFLOW_ARGV"
if [ "$1" = devices ]; then
  printf '%s\n' '[{"id":"android-fixture:5555","targetPlatform":"android-arm64","isSupported":true},{"id":"IOS-FIXTURE","targetPlatform":"ios","isSupported":true}]'
fi
''',
  };
  for (final entry in scripts.entries) {
    final file = File.fromUri(recorder.uri.resolve(entry.key));
    file.writeAsStringSync(entry.value.trimLeft());
    final chmod = await Process.run('chmod', ['700', file.path]);
    _require(
      chmod.exitCode == 0,
      'Cannot make the task-owned ${entry.key} recorder executable.',
    );
  }
}

String _read(Directory project, String path) {
  final file = File.fromUri(project.uri.resolve(path));
  _require(
    file.existsSync(),
    'Missing $path. Generate a fresh project with the current VF CLI.',
  );
  return file.readAsStringSync();
}

List<Map<String, Object?>> _entries(
  Directory project,
  String path,
  String key,
  int count,
) {
  final decoded = jsonDecode(_read(project, path));
  _require(decoded is Map && decoded[key] is List, 'Missing $key in $path.');
  final entries = (decoded[key] as List)
      .whereType<Map<String, Object?>>()
      .toList();
  _require(
    entries.length == count,
    'Expected $count $key entries in $path. Regenerate with the current VF CLI.',
  );
  return entries;
}

Map<String, Object?> _one(
  Iterable<Map<String, Object?>> entries,
  String label,
) {
  _require(
    entries.length == 1,
    'Expected one $label. Regenerate with the current VF CLI.',
  );
  return entries.single;
}

bool _equal(Object? value, List<Object?> expected) =>
    value is List &&
    value.length == expected.length &&
    expected.indexed.every((entry) => value[entry.$1] == entry.$2);

void _require(bool valid, String message) {
  if (!valid) throw FormatException(message);
}
