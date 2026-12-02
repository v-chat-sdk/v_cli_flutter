import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/commands/build_command.dart';
import 'package:vf_cli/src/commands/run_command.dart';
import 'package:vf_cli/src/flutter/flutter_launch_environment.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/flutter/flutter_machine_output.dart';
import 'package:vf_cli/src/inspection/session_descriptor.dart';
import 'package:vf_cli/src/project/managed_environment_manifest.dart';
import 'package:vf_cli/vf_cli.dart';
import 'package:vf_contracts/vf_contracts.dart';

void main() {
  late Directory project;
  final legacy = EnvironmentManifest.defaults(projectName: 'launch_demo');

  setUp(() async {
    project = await Directory.systemTemp.createTemp('vf managed launch ');
    addTearDown(() => project.delete(recursive: true));
    await Directory.fromUri(project.uri.resolve('config/')).create();
  });

  Future<void> writeProject(EnvironmentManifest manifest) async {
    await File.fromUri(project.uri.resolve('vf.yaml'))
        .writeAsString(manifest.renderVfYaml());
    for (final environment in manifest.environments) {
      await File.fromUri(project.uri.resolve(environment.envFile))
          .writeAsString(manifest.renderEnvFile(environment));
    }
  }

  Future<void> writePartialManifest(String platforms, {bool webOnly = false}) {
    final manifest = legacy.renderVfYaml();
    var rows = manifest.substring(manifest.indexOf('environments:'));
    if (webOnly) {
      rows = rows.replaceAll(
        RegExp(
          r'^    (flavor|ios_scheme|android_application_id|ios_bundle_id): .*\n',
          multiLine: true,
        ),
        '',
      );
    }
    return File.fromUri(
      project.uri.resolve('vf.yaml'),
    ).writeAsString('schema_version: 1\napp:\n  platforms: $platforms\n$rows');
  }

  CommandRunner<CommandResult> captureLaunches(
    List<FlutterLaunchPlan> plans,
    List<List<String>> discoveries,
  ) {
    final context = CommandContext(
      workingDirectory: project.path,
      writeOut: (_) {},
      writeError: (_) {},
      directoryExists: (path) => Directory(path).exists(),
      runProcess:
          (
            executable,
            args, {
            required workingDirectory,
            required timeout,
          }) async {
            expect(workingDirectory, project.path);
            final operation = args.sublist(args.length - 2);
            if (operation.join(' ') == '--version --machine') {
              return (
                exitCode: 0,
                stdout: '{"frameworkVersion":"3.50.0"}',
                stderr: '',
              );
            }
            discoveries.add([executable, ...args]);
            return (
              exitCode: 0,
              stdout: '[{"id":"android-id","targetPlatform":"android-arm64","isSupported":true}]',
              stderr: '',
            );
          },
    );
    Future<int> capture(
      FlutterLaunchPlan plan, {
      required void Function(String) writeOut,
      required void Function(String) writeError,
    }) async {
      plans.add(plan);
      return 0;
    }

    return CommandRunner<CommandResult>('vf', 'Launch target tests')
      ..addCommand(RunCommand(context, execute: capture))
      ..addCommand(BuildCommand(context, execute: capture));
  }

  EnvironmentManifest managed({List<String> platforms = const ['web']}) {
    final source = legacy.renderVfYaml().replaceFirst(
      '    - android\n    - ios\n    - web\n',
      platforms.map((target) => '    - $target\n').join(),
    );
    final added = ManagedEnvironmentManifest.parse(source)
        .add('qa-west', from: 'staging', role: EnvironmentRole.staging);
    return ManagedEnvironmentManifest.parse(
      added.manifest.renderVfYaml().replaceFirst(
        'environments:',
        'default_environment: qa-west\nenvironments:',
      ),
    ).manifest;
  }

  FlutterLaunchPlan webRun(
    FlutterLaunchEnvironment environment, {
    String? hostname,
    int? port,
  }) => FlutterLaunchPlan.run(
    workingDirectory: project.path,
    environment: environment,
    target: FlutterLaunchTarget.web,
    deviceId: FlutterLaunchPlan.webServerDeviceId,
    webHostname: hostname,
    webPort: port,
  );

  test(
    'markerless Web targets constrain run and build with partial app data',
    () async {
      await writeProject(legacy);
      await writePartialManifest('[web]');
      final plans = <FlutterLaunchPlan>[];
      final discoveries = <List<String>>[];
      final runner = captureLaunches(plans, discoveries);
      const webRunArgs = ['run', 'dev', '-d', 'web-server'];
      const webBuildArgs = ['build', 'web', '--env=dev'];

      expect((await runner.run(webRunArgs))?.exitCode, 0);
      expect((await runner.run(webBuildArgs))?.exitCode, 0);
      for (final args in [
        ['run', 'dev', '-d', 'android-id'],
        ['build', 'apk', '--env=dev'],
      ]) {
        final result = await runner.run(args);
        expect(result?.exitCode, 64);
        expect(result?.stderr, contains('app.platforms'));
      }
      expect(discoveries, [
        [
          plans.first.executable,
          ...plans.first.executablePrefix,
          'devices',
          '--machine',
        ],
      ]);
      expect(plans.map((plan) => plan.target), [
        FlutterLaunchTarget.web,
        FlutterLaunchTarget.web,
      ]);

      await writePartialManifest('[web]', webOnly: true);
      expect((await runner.run(webRunArgs))?.exitCode, 0);
      expect((await runner.run(webBuildArgs))?.exitCode, 0);
    },
  );

  test(
    'malformed explicit target lists fail before Flutter child calls',
    () async {
      await writeProject(legacy);
      final plans = <FlutterLaunchPlan>[];
      final discoveries = <List<String>>[];
      final runner = captureLaunches(plans, discoveries);

      for (final platforms in [
        'null',
        'web',
        '[]',
        '[web, web]',
        '[web, 42]',
        '[web, chrome]',
        '[Web]',
      ]) {
        await writePartialManifest(platforms);
        for (final args in [
          ['run', 'dev', '-d', 'android-id'],
          ['run', 'dev', '-d', 'web-server'],
          ['build', 'apk', '--env=dev'],
        ]) {
          final result = await runner.run(args);
          expect(result?.exitCode, 64, reason: platforms);
          expect(result?.stderr, contains('app.platforms'));
        }
      }
      expect(discoveries, isEmpty);
      expect(plans, isEmpty);
    },
  );

  FlutterLaunchPlan build(
    FlutterLaunchEnvironment environment,
    FlutterLaunchTarget target,
  ) => FlutterLaunchPlan.build(
    workingDirectory: project.path,
    environment: environment,
    target: target,
    mode: FlutterBuildMode.release,
  );

  test(
    'runs and builds a managed Web-only row with its explicit role',
    () async {
      final manifest = managed();
      await writeProject(manifest);
      final row = manifest.environmentByName('qa-west');
      final environment = await FlutterLaunchEnvironment.load(project.path);
      final run = webRun(environment);
      final artifact = build(environment, FlutterLaunchTarget.web);

      expect(run.environment, 'qa-west');
      expect(environment.managedMapping?.isDefault, isTrue);
      expect(environment.managedMapping?.targets.keys, [VfTarget.web]);
      expect(run.webOrigin, Uri.parse('http://[::ffff:127.0.0.1]:5174'));
      expect(run.arguments, contains('--web-hostname=::ffff:127.0.0.1'));
      expect(run.arguments, contains('--web-port=5174'));
      expect(
        run.arguments,
        contains('--dart-define=VF_WEB_ORIGIN=${run.webOrigin}'),
      );
      expect(
        artifact.arguments,
        contains('--dart-define=VF_WEB_ORIGIN=${row.webOrigin}'),
      );
      for (final plan in [run, artifact]) {
        expect(plan.arguments, contains('--dart-define=VF_ENV=qa-west'));
        expect(plan.arguments, contains('--dart-define=VF_ENV_ROLE=staging'));
        expect(plan.arguments, isNot(contains('--flavor')));
      }
      expect(
        () => build(environment, FlutterLaunchTarget.android),
        throwsA(_formatError('app.platforms')),
      );
      final explicit = await FlutterLaunchEnvironment.load(project.path, 'dev');
      expect(explicit.managedMapping?.isDefault, isFalse);
      expect(explicit.webHostname, '127.0.0.1');
      expect(explicit.defines, isNot(contains('VF_ENV_ROLE')));
      expect(
        () => build(explicit, FlutterLaunchTarget.android),
        throwsA(_formatError('app.platforms')),
      );
    },
  );

  test(
    'managed mapped IPv6 is a safe origin and stays redacted in logs',
    () async {
      await writeProject(managed());
      final plan = webRun(await FlutterLaunchEnvironment.load(project.path));
      const token = 'fixture-private-local-token';
      final descriptor = SessionDescriptor(
        recordId: 'managed-launch',
        projectRoot: project.path,
        identity: const VfDiagnosticIdentity(
          appId: 'com.example.launch_demo',
          environment: 'qa-west',
          instanceId: 'instance-one',
          sessionId: 'session-one',
          role: VfDiagnosticRole.staging,
          buildMode: VfDiagnosticBuildMode.debug,
        ),
        target: plan.target,
        endpoint: Uri.parse('ws://127.0.0.1:8801/$token/ws'),
        webOrigin: plan.webOrigin,
        mcpAllowed: false,
        createdAt: DateTime.utc(2026),
        expiresAt: DateTime.utc(2026, 1, 2),
      );
      expect(descriptor.toSummary().webOrigin, plan.webOrigin);
      expect(
        redactFlutterOutput('DWDS at ${plan.webOrigin}/$token'),
        'DWDS at [redacted URL]',
      );
    },
  );

  test('existing run and build commands accept parsed managed mappings', () async {
    final manifest = managed();
    await writeProject(manifest);
    final yaml = File.fromUri(project.uri.resolve('vf.yaml'));
    const host = '::ffff:127.0.0.1';
    await yaml.writeAsString(
      'fixture_host: &launch_host "$host"\n'
      '${manifest.renderVfYaml().replaceFirst('web_hostname: "$host"', 'web_hostname: *launch_host')}',
    );
    final invoked = <FlutterLaunchPlan>[];
    final discoveries = <List<String>>[];
    final runner = captureLaunches(invoked, discoveries);
    expect(
      (await runner.run(['run', 'qa-west', '-d', 'web-server']))?.exitCode,
      0,
    );
    expect((await runner.run(['build', 'web', '--env=qa-west']))?.exitCode, 0);
    expect(discoveries, isEmpty);
    expect(invoked.first.arguments, contains('--web-hostname=$host'));
    expect(invoked.last.arguments.take(3), ['build', 'web', '--release']);
    for (final plan in invoked) {
      expect(plan.arguments, contains('--dart-define=VF_ENV_ROLE=staging'));
    }
  });

  test('native-only launch uses its flavor and application ID', () async {
    final manifest = managed(platforms: ['android']);
    await writeProject(manifest);
    await File.fromUri(project.uri.resolve('config/.env.staging')).delete();
    final row = manifest.environmentByName('qa-west');
    final environment = await FlutterLaunchEnvironment.load(project.path);
    final run = FlutterLaunchPlan.run(
      workingDirectory: project.path,
      environment: environment,
      target: FlutterLaunchTarget.android,
      deviceId: 'android-id',
    );
    final artifact = build(environment, FlutterLaunchTarget.android);

    expect(environment.managedMapping?.targets, {
      VfTarget.android: {
        'flavor': row.flavor,
        'android_application_id': row.androidApplicationId,
      },
    });
    for (final plan in [run, artifact]) {
      final flavorIndex = plan.arguments.indexOf('--flavor');
      expect(flavorIndex, isNonNegative);
      expect(plan.arguments[flavorIndex + 1], row.flavor);
      expect(
        plan.arguments,
        contains('--dart-define=VF_NATIVE_FLAVOR=${row.flavor}'),
      );
      expect(plan.arguments, contains('--dart-define=VF_ENV=qa-west'));
    }
    expect(() => webRun(environment), throwsA(_formatError('app.platforms')));
  });

  test(
    'uses the declared host and accepts a valid explicit Web port',
    () async {
      await writeProject(managed());
      final environment = await FlutterLaunchEnvironment.load(project.path);
      final run = webRun(
        environment,
        hostname: environment.webHostname,
        port: 7400,
      );

      expect(run.webOrigin, Uri.parse('http://[::ffff:127.0.0.1]:7400'));
      expect(run.arguments, contains('--web-hostname=::ffff:127.0.0.1'));
      expect(run.arguments, contains('--web-port=7400'));
      for (final equivalent in ['::ffff:7f00:1', '0:0:0:0:0:FFFF:7f00:1']) {
        final alternate = webRun(environment, hostname: equivalent, port: 7400);
        expect(alternate.webOrigin, run.webOrigin);
        expect(alternate.arguments, run.arguments);
      }
      expect(
        () => webRun(environment, hostname: 'localhost'),
        throwsA(_formatError('environments.qa-west.web_hostname')),
      );
      for (final invalid in [
        '127.1',
        '127.0.0.1.evil.example',
        '127.0.0.1:7400',
        'http://127.0.0.1',
        '0.0.0.0',
        '::',
        '[::1]',
        '::1%lo0',
        '::ffff:192.0.2.1',
      ]) {
        expect(
          () => webRun(environment, hostname: invalid),
          throwsA(_formatError('--web-hostname must be')),
          reason: invalid,
        );
      }
    },
  );

  test(
    'rejects a managed public file that points to another row',
    () async {
      final manifest = managed(platforms: EnvironmentManifest.defaultPlatforms);
      await writeProject(manifest);
      final row = manifest.environmentByName('qa-west');
      final path = project.uri.resolve(row.envFile);
      await File.fromUri(path).delete();
      await Link.fromUri(path)
          .create(project.uri.resolve('config/.env.dev').toFilePath());

      await expectLater(
        FlutterLaunchEnvironment.load(project.path, 'qa-west'),
        throwsA(_formatError('env_file')),
      );
    },
    skip: Platform.isWindows
        ? 'Windows symlink qualification is separate.'
        : false,
  );

  test(
    'distinguishes missing unselected files from shared files',
    () async {
      await writeProject(managed());
      final other = project.uri.resolve('config/.env.prod');
      await File.fromUri(other).delete();
      expect(
        (await FlutterLaunchEnvironment.load(project.path)).name,
        'qa-west',
      );
      await Link.fromUri(other)
          .create(project.uri.resolve('config/.env.qa-west').toFilePath());

      await expectLater(
        FlutterLaunchEnvironment.load(project.path),
        throwsA(_formatError('distinct public file')),
      );
    },
    skip: Platform.isWindows
        ? 'Windows symlink qualification is separate.'
        : false,
  );

  test(
    'rejects invalid managed paths and hosts through the manifest',
    () async {
      final manifest = managed();
      await writeProject(manifest);
      final yaml = File.fromUri(project.uri.resolve('vf.yaml'));
      final original = manifest.renderVfYaml();
      for (final invalid in ['config/../public.env', 'config/.ENV.DEV']) {
        await yaml.writeAsString(
          original.replaceFirst('config/.env.qa-west', invalid),
        );
        await expectLater(
          FlutterLaunchEnvironment.load(project.path),
          throwsA(_formatError('environments.qa-west.env_file')),
        );
      }
      await yaml.writeAsString(
        original.replaceFirst('::ffff:127.0.0.1', '127.bad'),
      );
      await expectLater(
        FlutterLaunchEnvironment.load(project.path),
        throwsA(_formatError('environments.qa-west.web_hostname')),
      );
    },
  );

  test(
    'rejects credential drift from a managed public URL without values',
    () async {
      final manifest = managed(platforms: EnvironmentManifest.defaultPlatforms);
      await writeProject(manifest);
      final row = manifest.environmentByName('qa-west');
      final dotenv = File.fromUri(project.uri.resolve(row.envFile));
      const sentinel = 'private-value-in-public-url';
      await dotenv.writeAsString(
        manifest
            .renderEnvFile(row)
            .replaceFirst(
              'VF_API_URL=${row.apiUrl}',
              'VF_API_URL=${row.apiUrl}?accessToken=$sentinel',
            ),
      );

      await expectLater(
        FlutterLaunchEnvironment.load(project.path, 'qa-west'),
        throwsA(
          _formatError('VF_API_URL').having(
            (error) => error.message,
            'redacted message',
            isNot(contains(sentinel)),
          ),
        ),
      );
    },
  );

  test(
    'uses manifest role and keeps rejected env values out of errors',
    () async {
      final manifest = managed();
      await writeProject(manifest);
      final row = manifest.environmentByName('qa-west');
      final dotenv = File.fromUri(project.uri.resolve(row.envFile));
      const sentinel = 'private-public-env-fixture';
      for (final key in ['VF_ENV_ROLE', 'API_TOKEN', 'PUBLIC_HEADERS']) {
        await dotenv.writeAsString(
          '${manifest.renderEnvFile(row)}$key=$sentinel\n',
        );
        await expectLater(
          FlutterLaunchEnvironment.load(project.path),
          throwsA(
            _formatError(key).having(
              (error) => error.message,
              'redacted message',
              isNot(contains(sentinel)),
            ),
          ),
        );
      }
    },
  );

  test('preserves historical rows without app metadata and legacy host overrides', () async {
    await writeProject(legacy);
    final yaml = File.fromUri(project.uri.resolve('vf.yaml'));
    final content = await yaml.readAsString();
    await yaml.writeAsString(
      'schema_version: 1\n${content.substring(content.indexOf('environments:'))}',
    );

    for (final (name, host) in [
      ('dev', '127.0.0.1'),
      ('staging', 'localhost'),
      ('prod', '::1'),
    ]) {
      final environment = await FlutterLaunchEnvironment.load(
        project.path,
        name,
      );
      expect(webRun(environment).webOrigin!.host, host);
      final explicit = webRun(environment, hostname: 'localhost', port: 7400);
      expect(explicit.webOrigin, Uri.parse('http://localhost:7400'));
      expect(
        explicit.arguments.where(
          (arg) => arg.startsWith('--dart-define=VF_ENV_ROLE='),
        ),
        isEmpty,
      );
    }
  });
}

TypeMatcher<FormatException> _formatError(String field) =>
    isA<FormatException>().having(
      (error) => error.message,
      'field',
      contains(field),
    );
