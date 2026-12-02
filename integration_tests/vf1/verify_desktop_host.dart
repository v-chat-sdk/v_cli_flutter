import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.length != 3 ||
      !const {'windows', 'linux', 'macos'}.contains(args.first)) {
    stderr.writeln('Usage: verify_desktop_host.dart HOST SDK NEW_EVIDENCE_DIR');
    exitCode = 64;
    return;
  }
  final [host, sdk, evidence] = args;
  if (host != Platform.operatingSystem) {
    stderr.writeln('The selected native host is unavailable.');
    exitCode = 78;
    return;
  }
  final suite = File.fromUri(Platform.script).parent;
  final repo = suite.parent.parent;
  final out = Directory(evidence).absolute;
  final comparison = Platform.isWindows
      ? out.uri.path.toLowerCase()
      : out.uri.path;
  final repository = Platform.isWindows
      ? repo.uri.path.toLowerCase()
      : repo.uri.path;
  if (comparison.startsWith(repository) ||
      FileSystemEntity.typeSync(out.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
    stderr.writeln('Choose a new evidence directory outside the repository.');
    exitCode = 64;
    return;
  }
  final windows = Platform.isWindows;
  final dart = Platform.resolvedExecutable;
  final flutter = '$sdk/bin/flutter${windows ? '.bat' : ''}';
  final flutterSnapshot = '$sdk/bin/cache/flutter_tools.snapshot';
  final flutterPackages =
      '$sdk/packages/flutter_tools/.dart_tool/package_config.json';
  final environment = Map<String, String>.of(Platform.environment)
    ..remove('FLUTTER_ROOT')
    ..addAll({
      'CI': 'true',
      'DART_SUPPRESS_ANALYTICS': 'true',
      'FLUTTER_SUPPRESS_ANALYTICS': 'true',
      'VF_FLUTTER': flutter,
    });
  await out.create(recursive: true);
  final results = <String, Map<String, Object?>>{};

  Future<ProcessResult> step(
    String id,
    String executable,
    List<String> arguments, {
    Directory? cwd,
    Map<String, String> extra = const {},
    int expected = 0,
  }) async {
    final result = await Process.run(
      executable,
      arguments,
      environment: {...environment, ...extra},
      includeParentEnvironment: false,
      workingDirectory: (cwd ?? repo).path,
    );
    final file = '$id.log';
    await File('${out.path}/$file')
        .writeAsString('${result.stdout}\n${result.stderr}');
    results[id] = {
      'exitCode': result.exitCode,
      'expected': expected,
      'status': result.exitCode == expected
          ? 'pass'
          : result.exitCode == 78
          ? 'blocked'
          : 'fail',
      'artifact': file,
    };
    return result;
  }

  Future<ProcessResult> flutterStep(
    String id,
    List<String> arguments, {
    Directory? cwd,
  }) => step(
    id,
    dart,
    [
      '--packages=$flutterPackages',
      flutterSnapshot,
      '--no-version-check',
      ...arguments,
    ],
    cwd: cwd,
    extra: {'FLUTTER_ROOT': sdk},
  );

  try {
    if (![
      flutter,
      flutterSnapshot,
      flutterPackages,
    ].every((path) => File(path).existsSync())) {
      results['toolchain'] = {
        'status': 'blocked',
        'reason': 'Select an initialized Flutter SDK.',
      };
      return;
    }
    await flutterStep('toolchain', ['--version', '--machine']);
    if ((await step(
          'workspace-pub',
          dart,
          ['pub', 'get', '--offline', '--enforce-lockfile'],
          extra: {'FLUTTER_ROOT': sdk},
        )).exitCode !=
        0) {
      return;
    }
    final cliOut = '${out.path}/host-cli';
    final nativeCli = await step('standalone-cli', dart, [
      '${suite.path}/host_command_matrix.dart',
      '--host',
      host,
      '--out',
      cliOut,
    ]);
    await flutterStep('framework', [
      'test',
      '--no-pub',
      '--reporter',
      'expanded',
      'packages/vf_router/test/nested_navigation_test.dart',
      'packages/vf_state/test/reactive_ownership_test.dart',
    ]);
    if (nativeCli.exitCode != 0) return;
    final binary = '$cliOut/vf${windows ? '.exe' : ''}';
    await step('commands', binary, ['commands', '--json']);
    final stage = await step('staged-sources', dart, [
      '${repo.path}/compatibility_tests/standalone_cli/stage_local_sources.dart',
      out.path,
      'v_cli_flutter',
    ]);
    if (stage.exitCode != 0) return;
    final packages =
        (jsonDecode(stage.stdout as String) as Map)['packages'] as Map;
    final created = await step('generated-app', binary, [
      'create',
      'vf_host_contract',
      '--composition',
      'full',
      '--non-interactive',
      '--no-git',
      '--platforms',
      host,
      '--flutter',
      flutter,
      '--output',
      out.path,
      '--json',
    ]);
    if (created.exitCode != 0) return;
    final app = Directory('${out.path}/vf_host_contract');
    final manifest = File('${app.path}/pubspec.yaml');
    final source = await manifest.readAsString();
    final dependency = RegExp(r'^  v_cli_flutter: .+$', multiLine: true);
    if (dependency.allMatches(source).length != 1) {
      throw StateError('Unexpected generated umbrella dependency.');
    }
    await manifest.writeAsString(
      source.replaceFirst(
        dependency,
        '  v_cli_flutter:\n    path: ${jsonEncode(packages['v_cli_flutter'])}',
      ),
    );
    if ((await flutterStep('app-pub', [
          'pub',
          'get',
          '--offline',
        ], cwd: app)).exitCode !=
        0) {
      return;
    }
    await flutterStep('app-analysis', ['analyze', '--no-pub'], cwd: app);
    await step('app-tests', binary, [
      'test',
      '--flutter',
      flutter,
      '--json',
    ], cwd: app);
    await step(
      'desktop-artifacts',
      dart,
      [
        '${suite.path}/run_desktop.dart',
        '--target',
        host,
        '--out',
        '${out.path}/app-artifacts',
      ],
      extra: {'VF_PROJECT': app.path, 'VF_BINARY': binary},
    );

    final inspected = await step(
      'inspection-storage',
      binary,
      ['inspect', '--list', '--json'],
      cwd: app,
      expected: 1,
    );
    final data = jsonDecode(inspected.stdout as String) as Map;
    final code = (data['error'] as Map?)?['code'];
    if (inspected.exitCode == 1 && code == 'platform_mismatch') {
      results['inspection-storage']!.addAll({
        'status': 'blocked',
        'reason': 'This candidate refuses host-private capture on the selected platform.',
        'safeRefusalObserved': true,
      });
    } else {
      results['inspection-storage']!.addAll({
        'status': 'blocked',
        'reason':
            'Provide the native opened-handle permission and ACL witness.',
        'observedCode': code,
      });
    }
    final parentEvidence = Platform.environment['VF_RELEASE_EVIDENCE'];
    if (parentEvidence == null) {
      results['release-gate'] = {
        'status': 'blocked',
        'reason': 'Set VF_RELEASE_EVIDENCE to the common candidate packet.',
      };
    } else {
      await step('release-gate', dart, [
        '${suite.path}/verify_evidence.dart',
        '--cases',
        '${suite.path}/cases.json',
        '--evidence',
        parentEvidence,
        '--release-gate',
      ]);
    }
    if (host == 'linux' &&
        !(environment.containsKey('DISPLAY') ||
            environment.containsKey('WAYLAND_DISPLAY'))) {
      results['desktop-debug-runtime'] = {
        'status': 'blocked',
        'reason': 'A graphical Linux desktop session is required.',
      };
      results['desktop-release-runtime'] = results['desktop-debug-runtime']!;
    } else {
      await _runDebug(binary, flutter, host, app, environment, results);
      if (host == 'windows' || host == 'linux') {
        await _runRelease(host, app, results);
      }
    }
  } on Object catch (error) {
    results['runner'] = {
      'status': 'fail',
      'errorType': error.runtimeType.toString(),
    };
  } finally {
    final states = results.values.map((result) => result['status']);
    exitCode = states.contains('fail')
        ? 1
        : states.contains('blocked')
        ? 78
        : 0;
    await File('${out.path}/host-verification.json').writeAsString(
      '${const JsonEncoder.withIndent('  ').convert({'schemaVersion': 1, 'runner': host, 'dartVersion': Platform.version, 'status': exitCode == 0
          ? 'pass'
          : exitCode == 78
          ? 'blocked'
          : 'fail', 'steps': results})}\n',
    );
  }
}

Future<void> _runRelease(
  String host,
  Directory app,
  Map<String, Map<String, Object?>> results,
) async {
  const step = 'desktop-release-runtime';
  final build = Directory('${app.path}/build/$host');
  final executable = host == 'windows'
      ? 'vf_host_contract.exe'
      : 'vf_host_contract';
  final candidates = build.existsSync()
      ? build
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) {
              final segments = file.uri.pathSegments;
              return segments.last == executable &&
                  segments.any((part) => part.toLowerCase() == 'release');
            })
            .toList()
      : <File>[];
  if (candidates.length != 1) {
    results[step] = {
      'status': 'blocked',
      'reason': 'The selected host needs one qualified release bundle.',
    };
    return;
  }
  final artifact = candidates.single;
  final child = await Process.start(
    artifact.path,
    const [],
    workingDirectory: artifact.parent.path,
  );
  unawaited(child.stdout.drain<void>());
  unawaited(child.stderr.drain<void>());
  final early = await child.exitCode
      .then<int?>((code) => code)
      .timeout(const Duration(seconds: 3), onTimeout: () => null);
  if (early == null) {
    child.kill();
    await child.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        child.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }
  results[step] = {
    'status': early == null ? 'blocked' : 'fail',
    'processSurvivedStartup': early == null,
    'exitCode': ?early,
    'reason':
        'Record rendering and interaction from the release desktop window.',
  };
}

Future<void> _runDebug(
  String binary,
  String flutter,
  String host,
  Directory app,
  Map<String, String> environment,
  Map<String, Map<String, Object?>> results,
) async {
  final child = await Process.start(
    binary,
    ['run', 'dev', '--device', host, '--flutter', flutter, '--jsonl'],
    workingDirectory: app.path,
    environment: environment,
    includeParentEnvironment: false,
  );
  final events = <String>[];
  final outcome = Completer<bool>();
  void finish(bool ready) {
    if (!outcome.isCompleted) outcome.complete(ready);
  }

  unawaited(child.stderr.drain<void>());
  final lines = child.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) {
        try {
          final frame = jsonDecode(line);
          if (frame is! Map) return;
          final name = frame['event'];
          if (name is String && events.length < 16) events.add(name);
          if (name == 'ready') finish(true);
        } on FormatException {
          finish(false);
        }
      });
  unawaited(child.exitCode.then((_) => finish(false)));
  final ready = await outcome.future.timeout(
    const Duration(minutes: 3),
    onTimeout: () => false,
  );
  if (Platform.isWindows) {
    await Process.run('taskkill.exe', ['/PID', '${child.pid}', '/T', '/F']);
  } else {
    child.kill(ProcessSignal.sigint);
  }
  final stopped = await child.exitCode.timeout(
    const Duration(seconds: 15),
    onTimeout: () {
      child.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
  await lines.cancel();
  results['desktop-debug-runtime'] = {
    'status': ready && stopped != -1 ? 'pass' : 'fail',
    'device': host,
    'events': events,
    'exitCode': stopped,
  };
}
