import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/commands/build_command.dart';
import 'package:vf_cli/src/commands/run_command.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/flutter/flutter_machine_event.dart';
import 'package:vf_cli/src/flutter/flutter_process.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  late Directory project;
  late List<FlutterLaunchPlan> plans;
  late CommandRunner<CommandResult> runner;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('vf launch plan ');
    addTearDown(() => project.delete(recursive: true));
    final manifest = EnvironmentManifest.defaults(projectName: 'launch_demo');
    await File('${project.path}/vf.yaml').writeAsString(
      manifest.renderVfYaml().replaceFirst(
        'ios_scheme: dev',
        'ios_scheme: testing',
      ),
    );
    await Directory('${project.path}/config').create();
    for (final environment in manifest.environments) {
      await File('${project.path}/${environment.envFile}')
          .writeAsString(manifest.renderEnvFile(environment));
    }
    await Directory('${project.path}/lib').create();
    await File('${project.path}/lib/attachment probe.dart').create();

    plans = [];
    final context = CommandContext(
      workingDirectory: project.path,
      writeOut: (_) {},
      writeError: (_) {},
      directoryExists: (path) => Directory(path).exists(),
      runProcess:
          (_, args, {required workingDirectory, required timeout}) async {
            expect(workingDirectory, project.path);
            final operation = args.sublist(args.length - 2);
            if (operation.join(' ') == '--version --machine') {
              return (
                exitCode: 0,
                stdout: '{"frameworkVersion":"3.50.0"}',
                stderr: '',
              );
            }
            expect(operation, ['devices', '--machine']);
            expect(args[args.length - 3], '--no-version-check');
            return (
              exitCode: 0,
              stdout:
                  '[{"id":"android-id","targetPlatform":"android-arm64",'
                  '"isSupported":true,"emulator":false},'
                  '{"id":"ios-id","targetPlatform":"ios","isSupported":true,'
                  '"emulator":false},'
                  '{"id":"ios-simulator-id","targetPlatform":"ios",'
                  '"isSupported":true,"emulator":true},'
                  '{"id":"unsupported-ios","targetPlatform":"ios",'
                  '"isSupported":false,"emulator":false}]',
              stderr: '',
            );
          },
    );
    Future<int> launch(
      FlutterLaunchPlan plan, {
      required void Function(String) writeOut,
      required void Function(String) writeError,
    }) async {
      plans.add(plan);
      return 23;
    }

    runner = CommandRunner<CommandResult>('vf', 'Test command dispatch')
      ..addCommand(RunCommand(context, execute: launch))
      ..addCommand(BuildCommand(context, execute: launch));
  });

  test(
    'native run uses the Android flavor or iOS scheme and preserves exit',
    () async {
      for (final (device, flavor) in [
        ('android-id', 'dev'),
        ('ios-id', 'testing'),
      ]) {
        final result = await runner.run([
          'run',
          'dev',
          '--device',
          device,
          '--debug',
          '--target',
          'lib/attachment probe.dart',
        ]);
        expect(result?.exitCode, 23);
        final plan = plans.last;
        expect(plan.workingDirectory, project.path);
        expect(plan.arguments, [
          'run',
          '--machine',
          '-d',
          device,
          '--debug',
          '--flavor',
          flavor,
          '--target',
          'lib/attachment probe.dart',
          ..._defines('dev'),
          '--dart-define=VF_NATIVE_FLAVOR=$flavor',
        ]);
      }
    },
  );

  test(
    'run accepts the exact ID of an already-running iOS simulator',
    () async {
      final result = await runner.run([
        'run',
        'dev',
        '--device',
        'ios-simulator-id',
        '--debug',
      ]);

      expect(result?.exitCode, 23);
      final plan = plans.single;
      expect(plan.target, FlutterLaunchTarget.ios);
      expect(plan.deviceId, 'ios-simulator-id');
      expect(plan.arguments, [
        'run',
        '--machine',
        '-d',
        'ios-simulator-id',
        '--debug',
        '--flavor',
        'testing',
        ..._defines('dev'),
        '--dart-define=VF_NATIVE_FLAVOR=testing',
      ]);
    },
  );

  test(
    'Web run binds the selected origin without starting a browser',
    () async {
      await runner.run([
        'run',
        'staging',
        '-d',
        'web-server',
        '--web-hostname=localhost',
        '--web-port=5960',
      ]);
      expect(plans.single.webOrigin, Uri.parse('http://localhost:5960'));
      expect(plans.single.arguments, [
        'run',
        '--machine',
        '-d',
        'web-server',
        '--debug',
        '--web-hostname=localhost',
        '--web-port=5960',
        ..._defines('staging').map(
          (value) => value.startsWith('--dart-define=VF_WEB_ORIGIN=')
              ? '--dart-define=VF_WEB_ORIGIN=http://localhost:5960'
              : value,
        ),
      ]);
    },
  );

  test('cached Web run forwards both explicit Flutter flags', () async {
    final result = await runner.run([
      'run',
      'dev',
      '--device=web-server',
      '--no-pub',
      '--no-web-resources-cdn',
    ]);
    expect(result?.exitCode, 23);
    expect(
      plans.single.arguments,
      containsAll(['--no-pub', '--no-web-resources-cdn']),
    );
  });

  test('build modes and environment identities are independent', () async {
    final cases = <(String, String, List<String>, List<String>)>[
      ('apk', 'dev', ['--release'], ['--release', '--flavor', 'dev']),
      if (Platform.isMacOS)
        (
          'ios',
          'dev',
          ['--debug', '--simulator'],
          ['--debug', '--flavor', 'testing', '--simulator'],
        ),
      if (Platform.isMacOS)
        (
          'ios',
          'staging',
          ['--release', '--no-codesign'],
          ['--release', '--flavor', 'staging', '--no-codesign'],
        ),
      if (Platform.isMacOS)
        (
          'ios',
          'dev',
          ['--debug', '--no-codesign'],
          ['--debug', '--flavor', 'testing', '--no-codesign'],
        ),
      ('web', 'prod', ['--debug'], ['--debug']),
      ('web', 'dev', [], ['--release']),
    ];
    for (final (target, environment, options, forwarded) in cases) {
      final flavorIndex = forwarded.indexOf('--flavor');
      final result = await runner.run([
        'build',
        target,
        '--env=$environment',
        ...options,
      ]);
      expect(result?.exitCode, 23);
      expect(plans.last.arguments, [
        'build',
        target,
        ...forwarded,
        ..._defines(environment),
        if (flavorIndex != -1)
          '--dart-define=VF_NATIVE_FLAVOR=${forwarded[flavorIndex + 1]}',
      ]);
    }
  });

  test('build uses the same explicit fixture entry point as run', () async {
    final result = await runner.run([
      'build',
      'web',
      '--env=dev',
      '--release',
      '--target',
      'lib/attachment probe.dart',
    ]);
    expect(result?.exitCode, 23);
    expect(
      plans.single.arguments,
      containsAllInOrder([
        'web',
        '--release',
        '--target',
        'lib/attachment probe.dart',
      ]),
    );
  });

  test('invalid selections have actionable errors before launch', () async {
    final cases = <(List<String>, String)>[
      (['run', 'missing', '-d', 'web-server'], 'dev, staging, prod'),
      (['run', 'dev'], '--device'),
      (['run', 'dev', '-d', 'android'], 'exact device ID'),
      (['run', 'dev', '-d', 'all'], 'one exact ID'),
      (['run', 'dev', '-d', 'unsupported-ios'], 'supported'),
      (['run', 'dev', '-d', 'ios-id', '--web-port=5000'], 'web-server'),
      (['run', 'dev', '-d', 'ios-id', '--no-web-resources-cdn'], 'web-server'),
      (
        ['run', 'dev', '-d', 'web-server', '--web-hostname=0.0.0.0'],
        'loopback',
      ),
      (['run', 'dev', '-d', 'web-server', '--web-port=80'], '1024'),
      (['run', 'dev', '-d', 'web-server', '--target=missing.dart'], '--target'),
      (
        ['build', 'apk', '--env=dev', '--debug', '--release'],
        'Pass only one of --debug',
      ),
      if (Platform.isMacOS)
        (['build', 'ios', '--env=dev', '--simulator'], '--debug'),
      if (Platform.isMacOS)
        (['build', 'ipa', '--env=dev', '--debug', '--no-codesign'], 'IPA'),
      (['build', 'web', '--env=dev', '--no-codesign'], 'iOS'),
    ];
    for (final (args, message) in cases) {
      final result = await runner.run(args);
      expect(result?.exitCode, 64, reason: args.join(' '));
      expect(result?.stderr, contains(message), reason: args.join(' '));
    }
    expect(plans, isEmpty);
  });

  test('a launch failure returns a safe, actionable error', () async {
    final result = await runnerWithExecutor(
      runner.commands['run']! as RunCommand,
      (_, {required writeOut, required writeError}) async {
        throw ProcessException('flutter', [], 'private diagnostic');
      },
    ).run(['run', 'dev', '-d', 'web-server']);
    expect(result?.exitCode, 1);
    expect(result?.stderr, contains('flutter is on PATH'));
    expect(result?.stderr, isNot(contains('private diagnostic')));
  });

  test(
    'the child streams output, bounds long lines, and preserves its exit',
    () async {
      await runner.run(['build', 'web', '--env=dev']);
      final out = <String>[];
      final errors = <String>[];
      final started = Completer<void>();
      final session = await FlutterProcess.start(
        plans.single,
        writeOut: (line) {
          out.add(line);
          if (line == 'started') started.complete();
        },
        writeError: errors.add,
        startProcess: await _dartChild(project, plans.single, r'''
import 'dart:io';

Future<void> main() async {
  stdout.writeln('started');
  await stdout.flush();
  final gate = File('proceed');
  while (!gate.existsSync()) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  stdout.writeln('x' * (70 * 1024));
  stdout.write('tail');
  stderr.writeln('build error details');
  exitCode = 41;
}
'''),
      );
      addTearDown(session.stop);
      await started.future.timeout(const Duration(seconds: 5));
      expect(out, ['started']);
      await File('${project.path}/proceed').create();
      expect(await session.exitCode.timeout(const Duration(seconds: 5)), 41);
      expect(out, ['started', '[Flutter output line exceeded 64 KiB]', 'tail']);
      expect(errors, ['build error details']);
    },
  );

  test(
    'machine events expose the Web origin and a separate private endpoint',
    () async {
      await runner.run(['run', 'dev', '-d', 'web-server']);
      final out = <String>[];
      final errors = <String>[];
      final events = <FlutterMachineEvent>[];
      final session = await FlutterProcess.start(
        plans.single,
        writeOut: out.add,
        writeError: errors.add,
        onEvent: events.add,
        startProcess: await _dartChild(project, plans.single, r'''
import 'dart:io';

Future<void> main() async {
  // Machine-mode Flutter must retain stdin until its owner stops the child.
  final keepInputOpen = stdin.listen((_) {});
  stdout.writeln('[{"event":"app.start","params":{"appId":"owned","deviceId":"web-server"}}]');
  stdout.writeln('[{"event":"app.webLaunchUrl","params":{"url":"http://127.0.0.1:5171/"} }]');
  stdout.writeln('[{"event":"app.webLaunchUrl","params":{"url":"http://127.0.0.1:9999/","launched":false}}]');
  stdout.writeln('[{"event":"app.webLaunchUrl","params":{"url":"http://127.0.0.1:5171/?secret=hidden","launched":false}}]');
  stdout.writeln('Debug service listening on ws://127.0.0.1:8181/private-test-token=/ws');
  stdout.writeln('[{"event":"app.debugPort","params":{"appId":"other","port":8181,"wsUri":"ws://127.0.0.1:8181/wrong-test-token=/ws"}}]');
  stdout.writeln('[{"event":"app.debugPort","params":{"appId":"owned","port":8181,"wsUri":"ws://127.0.0.1:8181/ws"}}]');
  stdout.writeln('[{"event":"app.debugPort","params":{"appId":"owned","port":8181,"wsUri":"ws://0.0.0.0:8181/private-test-token=/ws"}}]');
  stdout.writeln('[{"event":"app.debugPort","params":{"appId":"owned","port":8181,"wsUri":"ws://127.0.0.1:8181/private-test-token=/ws"}}]');
  stdout.writeln('[{"event":"app.started","params":{"appId":"owned"}}]');
  stdout.writeln('[{"event":"app.log","params":{"appId":"owned","log":"Private auth private-test-token="}}]');
  stdout.writeln('[{"event":"daemon.logMessage","params":{"level":"error","message":"Flutter argument error"}}]');
  stdout.writeln('[{"event":"app.stop","params":{"appId":"owned"}}]');
  stdout.writeln('[{"event":"app.debugPort","params":{"appId":"owned","wsUri":"malformed-secret');
  stderr.writeln('DevTools: http://localhost:9100/?uri=ws%3A%2F%2Flocalhost%2Fprivate-test-token');
  await keepInputOpen.cancel();
  exitCode = 7;
}
'''),
      );
      addTearDown(session.stop);
      expect(await session.exitCode.timeout(const Duration(seconds: 5)), 7);
      expect(events.map((event) => event.kind), [
        FlutterMachineEventKind.start,
        FlutterMachineEventKind.webLaunchUrl,
        FlutterMachineEventKind.debugPort,
        FlutterMachineEventKind.started,
        FlutterMachineEventKind.stop,
      ]);
      expect(events.map((event) => event.appId).toSet(), {'owned'});
      expect(events[1].webUrl, Uri.parse('http://127.0.0.1:5171'));
      expect(
        events[2].privateDebugEndpoint,
        Uri.parse('ws://127.0.0.1:8181/private-test-token=/ws'),
      );
      expect(out, [
        'Web app: http://127.0.0.1:5171',
        'Debug service listening on [redacted URL]',
        'Private auth [redacted]',
      ]);
      expect(
        errors,
        unorderedEquals(['Flutter argument error', 'DevTools: [redacted URL]']),
      );
    },
  );

  test('stop is idempotent and bounds an unresponsive child', () async {
    await runner.run(['run', 'dev', '-d', 'web-server']);
    final started = Completer<void>();
    final session = await FlutterProcess.start(
      plans.single,
      writeOut: (_) => started.complete(),
      writeError: (_) {},
      shutdownGrace: const Duration(milliseconds: 150),
      startProcess: await _dartChild(project, plans.single, r'''
import 'dart:async';
import 'dart:io';

void main() {
  ProcessSignal.sigterm.watch().listen((_) {});
  stdout.writeln('ready');
  Timer.periodic(const Duration(hours: 1), (_) {});
}
'''),
    );
    addTearDown(session.stop);
    await started.future.timeout(const Duration(seconds: 5));
    final first = session.stop();
    expect(identical(first, session.stop()), isTrue);
    await first.timeout(const Duration(seconds: 5));
    expect(await session.exitCode.timeout(const Duration(seconds: 5)), -9);
  }, skip: Platform.isWindows ? 'Requires POSIX signals.' : false);

  test(
    'a child exit is bounded when a descendant inherits its pipes',
    () async {
      await runner.run(['build', 'web', '--env=dev']);
      final childPid = Completer<int>();
      final session = await FlutterProcess.start(
        plans.single,
        writeOut: (line) {
          final pid = int.tryParse(line);
          if (pid != null) childPid.complete(pid);
        },
        writeError: (_) {},
        drainTimeout: const Duration(milliseconds: 100),
        startProcess: await _dartChild(project, plans.single, r'''
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty) {
    await Future<void>.delayed(const Duration(seconds: 4));
    return;
  }
  final grandchild = await Process.start(
    Platform.resolvedExecutable, [Platform.script.toFilePath(), 'hold'],
    mode: ProcessStartMode.inheritStdio,
  );
  stdout.writeln(grandchild.pid);
  await stdout.flush();
  exit(19);
}
'''),
      );
      addTearDown(session.stop);
      final pid = await childPid.future.timeout(const Duration(seconds: 3));
      addTearDown(() => Process.killPid(pid));
      expect(await session.exitCode.timeout(const Duration(seconds: 2)), 19);
    },
    skip: Platform.isWindows
        ? 'Requires a POSIX pipe inheritance check.'
        : false,
  );

  test(
    'duplicate native mappings and escaped env files fail before launch',
    () async {
      final file = File('${project.path}/vf.yaml');
      final original = await file.readAsString();
      await file.writeAsString(
        original.replaceFirst('ios_scheme: testing', 'ios_scheme: staging'),
      );
      final duplicate = await runner.run(['build', 'ios', '--env=dev']);
      expect(duplicate?.exitCode, 64);
      expect(duplicate?.stderr, contains('environments.dev.ios_scheme'));

      await file.writeAsString(
        original.replaceFirst('config/.env.dev', 'config/../.env.dev'),
      );
      final escape = await runner.run(['build', 'ios', '--env=dev']);
      expect(escape?.exitCode, 64);
      expect(escape?.stderr, contains('environments.dev.env_file'));
      expect(plans, isEmpty);
    },
  );

  test('public values are literal and secret-like keys are rejected', () async {
    final file = File('${project.path}/config/.env.dev');
    await file.writeAsString(
      r'PUBLIC_EXAMPLE="value, with = and $()" # description'
      '\n',
      mode: FileMode.append,
    );
    await runner.run(['build', 'web', '--env=dev']);
    expect(
      plans.single.arguments.last,
      r'--dart-define=PUBLIC_EXAMPLE=value, with = and $()',
    );

    await file.writeAsString(
      'API_TOKEN=unforwarded-value\n',
      mode: FileMode.append,
    );
    final rejected = await runner.run(['build', 'web', '--env=dev']);
    expect(rejected?.exitCode, 64);
    expect(rejected?.stderr, contains('API_TOKEN'));
    expect(rejected?.stderr, isNot(contains('unforwarded-value')));
    expect(plans, hasLength(1));
  });

  test('logging switches are independent public boolean defines', () async {
    final file = File('${project.path}/config/.env.dev');
    final defaults = await file.readAsString();
    await file.writeAsString(
      '${defaults}VF_LOG_CONSOLE=false\nVF_LOG_EXPORT=true\n',
    );
    final accepted = await runner.run(['build', 'web', '--env=dev']);
    expect(accepted?.exitCode, 23);
    expect(
      plans.single.arguments,
      containsAll([
        '--dart-define=VF_LOG_CONSOLE=false',
        '--dart-define=VF_LOG_EXPORT=true',
      ]),
    );

    await file.writeAsString('${defaults}VF_LOG_EXPORT=maybe\n');
    final rejected = await runner.run(['build', 'web', '--env=dev']);
    expect(rejected?.exitCode, 64);
    expect(rejected?.stderr, contains('Set VF_LOG_EXPORT to true or false.'));
    expect(plans, hasLength(1));
  });

  test(
    'the public env file cannot override the selected native flavor',
    () async {
      final file = File('${project.path}/config/.env.dev');
      await file.writeAsString(
        'VF_NATIVE_FLAVOR=other\n',
        mode: FileMode.append,
      );

      final result = await runner.run(['build', 'ios', '--env=dev']);

      expect(result?.exitCode, 64);
      expect(result?.stderr, contains('VF_NATIVE_FLAVOR'));
      expect(plans, isEmpty);
    },
  );

  test('invalid env identity fails without echoing untrusted values', () async {
    final file = File('${project.path}/config/.env.dev');
    await file.writeAsString(
      (await file.readAsString()).replaceFirst(
        'VF_ENV=dev',
        'VF_ENV=private-value',
      ),
    );
    final result = await runner.run(['run', 'dev', '-d', 'web-server']);
    expect(result?.exitCode, 64);
    expect(result?.stderr, contains('VF_ENV'));
    expect(result?.stderr, isNot(contains('private-value')));
    expect(plans, isEmpty);
  });
}

List<String> _defines(String name) =>
    EnvironmentManifest.defaults(projectName: 'launch_demo')
        .environmentByName(name)
        .toPublicEnvMap()
        .entries
        .map((entry) => '--dart-define=${entry.key}=${entry.value}')
        .toList();

CommandRunner<CommandResult> runnerWithExecutor(
  RunCommand command,
  FlutterExecutor execute,
) =>
    CommandRunner<CommandResult>('vf', 'Test command dispatch')
      ..addCommand(RunCommand(command.context, execute: execute));

Future<FlutterProcessStarter> _dartChild(
  Directory project,
  FlutterLaunchPlan plan,
  String contents,
) async {
  final entry = await File('${project.path}/test_child.dart')
      .writeAsString(contents);
  return (executable, arguments, {required workingDirectory}) {
    expect(executable, plan.executable);
    expect(arguments, plan.invocationArguments);
    expect(workingDirectory, project.path);
    return Process.start(
      Platform.resolvedExecutable,
      [entry.path],
      workingDirectory: workingDirectory,
      runInShell: false,
    );
  };
}
