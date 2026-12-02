import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

Future<void> main([List<String> arguments = const []]) async {
  if (arguments.firstOrNull == 'child-echo') {
    stdout.writeln(
      jsonEncode({
        'arguments': arguments.skip(1).toList(),
        'workingDirectory': Directory.current.path,
      }),
    );
    stderr.writeln('child stderr');
    exitCode = 23;
    return;
  }
  if (arguments.firstOrNull == 'child-wait') {
    await Future<void>.delayed(const Duration(seconds: 20));
    return;
  }

  Directory? cliFixture;
  setUpAll(() async {
    final fixture = await Directory.systemTemp.createTemp('vf_cli_runner_');
    cliFixture = fixture;
    final program = File.fromUri(fixture.uri.resolve('vf.dill')).path;
    final compiled = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      File('bin/vf.dart').absolute.path,
      '-o',
      program,
    ]);
    expect(
      compiled.exitCode,
      0,
      reason: '${compiled.stdout}\n${compiled.stderr}',
    );
    _cliProgram = program;
  });
  tearDownAll(() async {
    await cliFixture?.delete(recursive: true);
  });

  test('help exits successfully and writes usage only to stdout', () async {
    final result = await _runVf(['--help'], runSource: true);

    expect(result.exitCode, 0);
    expect(result.stdout, contains('Usage: vf [options]'));
    expect(result.stdout, contains('--version'));
    expect(result.stdout, contains('--json'));
    expect(result.stderr, isEmpty);
  });

  test('MCP reserves protocol stdout only after a registered prefix', () async {
    for (final (args, message, jsonl) in [
      (['--json', '-', 'mcp', 'serve'], 'before a command', false),
      (['--json', 'junk', 'mcp', 'serve'], 'before a command', false),
      (['mcp', 'junk', 'serve', '--json'], 'before a command', false),
      (['--bad', 'mcp', 'serve', '--json'], '--bad', false),
      (['mcp', '--bad', 'serve', '--json'], '--bad', false),
      (['--jsonl', '--bad', 'mcp', 'serve'], '--bad', true),
    ]) {
      expect(
        _machineError(await _runVf(args), jsonl: jsonl)['message'],
        contains(message),
        reason: args.join(' '),
      );
    }
    for (final (args, message) in [
      (['mcp', 'serve', '--bad'], '--bad'),
      (['mcp', 'serve', '--bad', '--json'], 'MCP serves'),
      (['mcp', 'serve', '--project', '--json'], 'MCP serves'),
      (['mcp', '--json', 'serve', '--bad'], 'MCP serves'),
    ]) {
      final failure = await _runVf(args);
      expect(failure.exitCode, 64, reason: args.join(' '));
      expect(failure.stdout, isEmpty);
      expect(failure.stderr, contains(message));
    }
    final help = await _runVf(['mcp', '--help', 'serve']);
    expect(help.exitCode, 0);
    expect(help.stdout, isEmpty);
    expect(help.stderr, contains('Usage: vf mcp'));
  });

  test(
    'review discovery publishes accepted formats and enforced build conflicts',
    () async {
      for (final (path, formats) in [
        (['build'], ['json']),
        (['run'], ['jsonl']),
        (['test'], ['json']),
        (['mcp', 'serve'], <String>[]),
        (['config', 'show'], ['json']),
      ]) {
        final commands =
            _machineObject(
                  await _runVf(['commands', ...path, '--json']),
                  0,
                )['commands']
                as List;
        expect(
          commands.single['machineFormats'],
          formats,
          reason: path.join(' '),
        );
        if (path.singleOrNull == 'build') {
          expect(commands.single['mutuallyExclusiveOptions'], [
            ['debug', 'profile', 'release'],
          ]);
        }
      }
      final error = await _runVf([
        'build',
        'web',
        '--env=dev',
        '--debug',
        '--release',
      ]);
      expect(error.exitCode, 64);
      expect(error.stderr, allOf(contains('--debug'), contains('--release')));
      final unsupported = _machineError(
        await _runVf(['run', '--device', 'web-server', '--json']),
      );
      expect(unsupported['message'], contains('does not support --json'));
    },
  );

  test('review reports declared capabilities despite a removed provider dependency', () async {
    final project = _starterFixture();
    File.fromUri(project.uri.resolve('pubspec.yaml'))
        .writeAsStringSync('name: fixture\n');
    final result = _machineObject(
      await _runVf([
        'capability',
        'list',
        '--json',
      ], workingDirectory: project.path),
      0,
    );
    final capabilities = result['capabilities'] as List;
    expect(
      capabilities.singleWhere((entry) => entry['id'] == 'state')['status'],
      'declared',
    );
  });

  test(
    'review validation rejects a manifest role that disagrees with the starter',
    () async {
      final project = _starterFixture();
      final manifest = File.fromUri(project.uri.resolve('vf.yaml'));
      final changed = manifest.readAsStringSync().replaceFirst(
        '  prod:\n',
        '  prod:\n    role: development\n',
      );
      manifest.writeAsStringSync(changed);
      final failure = _machineObject(
        await _runVf([
          'config',
          'validate',
          '--env',
          'prod',
          '--json',
        ], workingDirectory: project.path),
        1,
      );
      expect(failure['message'], contains('environments.prod.role'));
      expect(manifest.readAsStringSync(), changed);
    },
  );

  test(
    'review refuses shared and redirected files before issuing an approval ID',
    () async {
      for (final shared in [true, false]) {
        final project = _starterFixture();
        final manifest = File.fromUri(project.uri.resolve('vf.yaml'));
        final devFile = File.fromUri(project.uri.resolve('config/.env.dev'));
        final otherPath = shared
            ? 'config/.env.staging'
            : 'config/.env.redirect';
        final other = File.fromUri(project.uri.resolve(otherPath));
        if (!shared) other.writeAsStringSync(devFile.readAsStringSync());
        final after = manifest.readAsStringSync().replaceFirst(
          'env_file: config/.env.dev',
          'env_file: $otherPath',
        );
        manifest.writeAsStringSync(after);
        final initial = other.readAsStringSync();
        final failure = _machineObject(
          await _runVf([
            'env',
            'set',
            'dev',
            'log_level',
            'warning',
            '--dry-run',
            '--json',
          ], workingDirectory: project.path),
          1,
        );
        expect(failure['message'], contains(shared ? 'share' : 'managed'));
        expect(failure, isNot(contains('planId')));
        expect(manifest.readAsStringSync(), after);
        expect(other.readAsStringSync(), initial);
      }
    },
  );

  test(
    'reviewed log level changes bind the Web-only launcher witnesses',
    () async {
      final project = _starterFixture();
      final args = [
        'env',
        'set',
        'dev',
        'log_level',
        'warning',
        '--dry-run',
        '--json',
      ];
      final preview = await _runVf(args, workingDirectory: project.path);
      final plan = _machineObject(preview, 0);
      final intent = plan['intent'] as Map;
      final witnesses = intent['witnesses'] as Map;
      expect(
        witnesses.keys,
        containsAll([
          '.vscode/launch.json',
          '.vscode/tasks.json',
          '.run/Development.run.xml',
          '.run/Staging.run.xml',
          '.run/Production.run.xml',
          'Makefile',
          'lib/framework/starter_config.dart',
        ]),
      );
      final makefile = File.fromUri(project.uri.resolve('Makefile'));
      final makeSource = makefile.readAsStringSync();
      makefile.writeAsStringSync(
        makeSource.replaceFirst('\tvf run', '    vf run'),
      );
      final brokenRecipe = _machineObject(
        await _runVf(args, workingDirectory: project.path),
        1,
      );
      expect(brokenRecipe['message'], contains('Makefile'));
      expect(brokenRecipe, isNot(contains('planId')));
      makefile.writeAsStringSync(makeSource);
      final source = File.fromUri(project.uri.resolve('.vscode/launch.json'));
      final original = source.readAsStringSync();
      source.writeAsStringSync(
        original.replaceFirst('config/.env.dev', 'config/.env.redirect'),
      );
      final blocked = _machineObject(
        await _runVf(args, workingDirectory: project.path),
        1,
      );
      expect(blocked['message'], contains('.vscode/launch.json'));
      expect(blocked, isNot(contains('planId')));
      final planFile = File.fromUri(project.uri.resolve('reviewed.json'))
        ..writeAsStringSync(preview.stdout as String);
      final apply = [
        'plan',
        'apply',
        planFile.path,
        '--approve',
        plan['planId']! as String,
        '--json',
      ];
      if (Platform.isMacOS) {
        final closed = _machineObject(
          await _runVf(apply, workingDirectory: project.path),
          1,
        );
        expect(closed['message'], contains('.vscode/launch.json'));
        final env = File.fromUri(project.uri.resolve('config/.env.dev'));
        expect(env.readAsStringSync(), contains('VF_LOG_LEVEL=debug'));
        source.writeAsStringSync(original);
        final committed = _machineObject(
          await _runVf(apply, workingDirectory: project.path),
          0,
        );
        expect(committed['fileOutcome'], 'committed');
        expect(env.readAsStringSync(), contains('VF_LOG_LEVEL=warning'));
        final vf = File.fromUri(project.uri.resolve('vf.yaml'));
        expect(vf.readAsStringSync(), contains('log_level: "warning"'));
      }
    },
  );

  test('an unknown option produces only an argument error', () async {
    final result = await _runVf(['--unknown-option']);

    expect(result.exitCode, 64);
    expect(result.stdout, isEmpty);
    expect(result.stderr, contains('Could not find an option named'));
    expect(result.stderr, contains('--unknown-option'));
  });

  test('parsing fails before version and preserves selected framing', () async {
    final result = await _runVf(['--version', '--json', '--unknown-option']);

    final error = _machineError(result);
    expect(error['message'], contains('--unknown-option'));
  });

  test('the first format frames malformed root and leaf invocations', () async {
    for (final (arguments, message, jsonl) in [
      (['--json', 'doctor', '--bad'], '--bad', false),
      (['doctor', '--bad', '--json'], '--bad', false),
      (['doctor', '--project', '--json', 'literal'], '--project', false),
      (['--json', 'doctor', '--project', '--'], '--project', false),
      (['--json', 'doctor', '--jsonl'], 'format', false),
      (['doctor', '--jsonl', '--json'], 'format', true),
      (['--json', 'help', 'generator', 'missing'], 'missing', false),
      (['--json', '--version', '--help'], '--version', false),
    ]) {
      final error = _machineError(await _runVf(arguments), jsonl: jsonl);
      expect(error['message'], contains(message), reason: arguments.join(' '));
    }
  });

  test('terminator and attached values remain literal', () async {
    final text = await _runVf(['--version', '--', '--json']);
    expect(text.exitCode, 64);
    expect(text.stdout, isEmpty);
    expect(text.stderr, contains('--json'));

    final projectParent = Directory.systemTemp.createTempSync('vf-cli-args-');
    addTearDown(() => projectParent.deleteSync(recursive: true));
    final literalOutput = Directory.fromUri(
      projectParent.uri.resolve('--json/'),
    )..createSync();
    final result = await _runVf([
      'create',
      'fixture',
      '--dry-run',
      '--output=--json',
    ], workingDirectory: projectParent.resolveSymbolicLinksSync());
    expect(result.exitCode, 0);
    expect(result.stdout, contains('Planned Fixture'));
    expect(
      result.stdout,
      contains(
        '${literalOutput.resolveSymbolicLinksSync()}'
        '${Platform.pathSeparator}fixture',
      ),
    );
    expect(result.stderr, isEmpty);
    expect(literalOutput.listSync(), isEmpty);
  });

  test(
    'mixed root and leaf format switches retain nested help framing',
    () async {
      final text = await _runVf(['help', 'generator', 'info']);
      expect(text.exitCode, 0);
      expect(text.stdout, contains('Usage: vf generator info'));
      final result = await _runVf([
        '--json',
        'generator',
        'info',
        '--json',
        '--help',
      ]);
      final output = _machineObject(result, 0);
      expect(output['usage'], contains('Usage: vf generator info'));
      expect(output['usage'], contains('--json'));
    },
  );

  test(
    'MCP startup failures never write an ordinary result to stdout',
    () async {
      for (final arguments in [
        ['--json', 'mcp', 'serve'],
        ['mcp', 'serve', '--bad', '--json'],
        ['mcp', 'serve', '--help', '--jsonl'],
      ]) {
        final result = await _runVf(arguments);
        expect(result.exitCode, 64, reason: arguments.join(' '));
        expect(result.stdout, isEmpty);
        expect(result.stderr, isNotEmpty);
      }
    },
  );

  test(
    'commands discovery uses the command and option registrations',
    () async {
      final result = await _runVf(['commands', 'generate', 'page', '--json']);
      final output = _machineObject(result, 0);
      final commands = output['commands'] as List;
      final descriptor = commands.single as Map<String, Object?>;
      expect(descriptor['path'], ['generate', 'page']);
      expect(
        (descriptor['options'] as List).map((item) => item['name']),
        containsAll(['path', 'dry-run', 'json']),
      );
      expect((descriptor['arguments'] as List).single, {
        'name': 'name',
        'type': 'string',
        'required': true,
        'repeatable': false,
      });
    },
  );

  test(
    'read-only setup commands report full, minimal and custom projects',
    () async {
      for (final selection in [
        ModuleSelection(),
        ModuleSelection(minimal: true),
        ModuleSelection(include: ['state', 'storage.preferences']),
      ]) {
        final project = _starterFixture(selection: selection);
        final shown = _machineObject(
          await _runVf(['--json', 'config', 'show', '--project', project.path]),
          0,
        );
        expect(shown['composition'], selection.composition);
        expect(shown['providers'], selection.planningProviders);
        expect(shown['displayName'], 'متجر Example');
        expect(shown['targets'], ['web']);
        final listed = _machineObject(
          await _runVf(['env', 'list', '--project', project.path, '--json']),
          0,
        );
        final environments = listed['environments'] as List;
        expect(environments.map((entry) => entry['id']), [
          'dev',
          'staging',
          'prod',
        ]);
        expect(environments.first['targets'].keys, ['web']);
        final capabilities =
            _machineObject(
                  await _runVf([
                    'capability',
                    'list',
                    '--project',
                    project.path,
                    '--target',
                    'web',
                    '--json',
                  ]),
                  0,
                )['capabilities']
                as List;
        expect(
          capabilities.singleWhere(
            (entry) => entry['id'] == 'storage.native_secure',
          )['status'],
          selection.full ? 'unsupported' : 'excluded',
        );
        expect(
          capabilities.singleWhere((entry) => entry['id'] == 'state')['status'],
          selection.composition == 'minimal' ? 'excluded' : 'declared',
        );
      }
    },
  );

  test(
    'connected planning accepts web-only and matching custom display proof',
    () async {
      final project = _starterFixture();
      final generated = _machineObject(
        await _runVf([
          'generate',
          'page',
          'orders',
          '--dry-run',
          '--json',
        ], workingDirectory: project.path),
        0,
      );
      expect((generated['intent'] as Map)['targets'], ['web']);
      final manifest = File.fromUri(project.uri.resolve('vf.yaml'));
      final source = manifest.readAsStringSync();
      manifest.writeAsStringSync(
        source.replaceFirst('  platforms: [web]', '  platforms: [web, web]'),
      );
      final result = _machineObject(
        await _runVf([
          'config',
          'validate',
          '--project',
          project.path,
          '--json',
        ]),
        1,
      );
      expect(result['message'], contains('app.platforms'));
    },
  );

  test('legacy manifest without app.platforms retains canonical mobile and web targets', () async {
    final project = _starterFixture(legacy: true);
    final shown = _machineObject(
      await _runVf(['config', 'validate', '--project', project.path, '--json']),
      0,
    );
    expect(shown['targets'], ['android', 'ios', 'web']);
  });

  test('public settings plans preserve byte neighbors and replay through reviewed apply', () async {
    final project = _starterFixture();
    final manifest = File.fromUri(project.uri.resolve('vf.yaml'));
    final env = File.fromUri(project.uri.resolve('config/.env.dev'));
    final before = manifest.readAsStringSync().replaceFirst(
      '    api_url: "https://dev-api.example.com"',
      '    api_url: "https://dev-api.example.com" # retain café-comment',
    );
    final beforeEnv = env.readAsStringSync().replaceFirst(
      'VF_API_URL=https://dev-api.example.com',
      'VF_API_URL=https://dev-api.example.com # retain companion',
    );
    manifest.writeAsStringSync(before);
    env.writeAsStringSync(beforeEnv);
    const url = 'https://new.example.com/v1';
    final preview = await _runVf([
      'config',
      'set',
      'environments.dev.api_url',
      url,
      '--dry-run',
      '--json',
    ], workingDirectory: project.path);
    final plan = _machineObject(preview, 0);
    final matching = _machineObject(
      await _runVf([
        'env',
        'set',
        'dev',
        'api_url',
        url,
        '--json',
      ], workingDirectory: project.path),
      0,
    );
    expect(matching, plan);
    expect(plan['effects'], hasLength(2));
    expect(preview.stdout, isNot(contains('retain')));
    expect(manifest.readAsStringSync(), before);
    expect(env.readAsStringSync(), beforeEnv);
    final planFile = File.fromUri(project.uri.resolve('reviewed.json'))
      ..writeAsStringSync(preview.stdout as String);
    if (Platform.isMacOS) {
      final applied = _machineObject(
        await _runVf([
          'plan',
          'apply',
          planFile.path,
          '--approve',
          plan['planId']! as String,
          '--json',
        ], workingDirectory: project.path),
        0,
      );
      expect(applied['fileOutcome'], 'committed');
      expect(
        manifest.readAsStringSync(),
        before.replaceFirst('https://dev-api.example.com', url),
      );
      expect(
        env.readAsStringSync(),
        beforeEnv.replaceFirst('https://dev-api.example.com', url),
      );
      final validation = _machineObject(
        await _runVf([
          'config',
          'validate',
          '--env',
          'dev',
          '--json',
        ], workingDirectory: project.path),
        0,
      );
      expect(
        (validation['environments'] as List).single['publicSettings']['apiUrl'],
        url,
      );
      final stale = _machineObject(
        await _runVf([
          'plan',
          'apply',
          planFile.path,
          '--approve',
          plan['planId']! as String,
          '--json',
        ], workingDirectory: project.path),
        1,
      );
      expect(stale['message'], contains('stale'));
    }
  });

  test(
    'config validation and unavailable environment edits are safe refusals',
    () async {
      final project = _starterFixture();
      final env = File.fromUri(project.uri.resolve('config/.env.dev'));
      final manifest = File.fromUri(project.uri.resolve('vf.yaml'));
      final original = manifest.readAsStringSync();
      final privateValue = 'synthetic-value-that-must-not-leave-the-project';
      env.writeAsStringSync('API_TOKEN=$privateValue\n', mode: FileMode.append);
      final redacted = await _runVf([
        'config',
        'show',
        '--json',
        '--project',
        project.path,
      ]);
      _machineObject(redacted, 1);
      expect(redacted.stdout, isNot(contains(privateValue)));
      final blocked = _machineObject(
        await _runVf([
          'env',
          'add',
          'preview',
          '--dry-run',
          '--json',
        ], workingDirectory: project.path),
        1,
      );
      expect(
        (blocked['error'] as Map)['code'],
        'environment_change_unavailable',
      );
      final refusal = _machineObject(
        await _runVf([
          'env',
          'remove',
          'dev',
          '--dry-run',
          '--json',
        ], workingDirectory: project.path),
        1,
      );
      expect(refusal['message'], contains('--default'));
      expect(manifest.readAsStringSync(), original);
      expect(
        File.fromUri(project.uri.resolve('config/.env.preview')).existsSync(),
        isFalse,
      );
    },
  );

  test(
    'the default process boundary passes literal argv and sets cwd',
    () async {
      final workingDirectory = Directory('.dart_tool').absolute
          .createTempSync('vf cli ');
      addTearDown(() => workingDirectory.deleteSync());
      final resolvedDirectory = workingDirectory.resolveSymbolicLinksSync();
      const arguments = ['path with spaces', 'literal & | > ; % " quote'];

      final result = await runProcess(
        Platform.resolvedExecutable,
        [
          File('test/cli_runner_test.dart').absolute.path,
          'child-echo',
          ...arguments,
        ],
        workingDirectory: resolvedDirectory,
        timeout: const Duration(seconds: 10),
      );

      expect(result.exitCode, 23);
      expect(result.stderr, 'child stderr\n');
      expect(jsonDecode(result.stdout), {
        'arguments': arguments,
        'workingDirectory': resolvedDirectory,
      });
    },
  );

  test('the default process boundary reports a missing executable', () async {
    await expectLater(
      runProcess(
        File('missing-vf-cli-fixture-executable').absolute.path,
        const [],
        workingDirectory: Directory.current.path,
        timeout: const Duration(seconds: 5),
      ),
      throwsA(isA<ProcessException>()),
    );
  });

  test('the default process boundary enforces the supplied timeout', () async {
    final elapsed = Stopwatch()..start();

    await expectLater(
      runProcess(
        Platform.resolvedExecutable,
        [File('test/cli_runner_test.dart').absolute.path, 'child-wait'],
        workingDirectory: Directory.current.path,
        timeout: const Duration(milliseconds: 250),
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(elapsed.elapsed, lessThan(const Duration(seconds: 10)));
  });

  test(
    'a command receives injected IO and can report a failed child',
    () async {
      final output = <String>[];
      final errors = <String>[];
      const projectPath = 'fixture path with spaces';
      final context = CommandContext(
        workingDirectory: projectPath,
        writeOut: output.add,
        writeError: errors.add,
        directoryExists: (path) async => path == projectPath,
        runProcess:
            (
              executable,
              arguments, {
              required workingDirectory,
              required timeout,
            }) async {
              expect(executable, 'probe-tool');
              expect(arguments, ['--project', projectPath]);
              expect(workingDirectory, projectPath);
              expect(timeout, const Duration(seconds: 5));
              return (
                exitCode: 23,
                stdout: 'child output',
                stderr: 'child diagnostic',
              );
            },
      );
      final runner = CliRunner(context)..addCommand(_ProbeCommand(context));

      expect(await runner.runCli(['probe']), 1);
      expect(output, isEmpty);
      expect(errors, ['Probe failed with exit code 23.']);
    },
  );

  test(
    'a process launch exception is an execution failure on stderr',
    () async {
      final output = <String>[];
      final errors = <String>[];
      final context = CommandContext(
        workingDirectory: 'fixture',
        writeOut: output.add,
        writeError: errors.add,
        directoryExists: (_) async => true,
        runProcess: (
          executable,
          arguments, {
          required workingDirectory,
          required timeout,
        }) async => throw ProcessException(executable, arguments),
      );
      final runner = CliRunner(context)..addCommand(_ProbeCommand(context));

      expect(await runner.runCli(['probe']), 1);
      expect(output, isEmpty);
      expect(
        errors.single,
        contains('Check that it is installed and accessible'),
      );
    },
  );
}

Map<String, Object?> _machineObject(ProcessResult result, int code) {
  expect(result.exitCode, code);
  expect(result.stderr, isEmpty);
  final raw = result.stdout as String;
  expect(raw, endsWith('\n'));
  expect(raw.trimRight(), isNot(contains('\n')));
  expect(raw, isNot(contains('\x1b')));
  final output = jsonDecode(raw) as Map<String, Object?>;
  expect(output['schemaVersion'], 1);
  return output;
}

Map<String, Object?> _machineError(ProcessResult result, {bool jsonl = false}) {
  final output = _machineObject(result, 64);
  expect(output['status'], 'error');
  if (jsonl) expect(output['type'], 'result');
  final error = output['error'] as Map<String, Object?>;
  expect(error['code'], 'invalid_invocation');
  expect(error['remedy'], isA<String>());
  return error;
}

Directory _starterFixture({ModuleSelection? selection, bool legacy = false}) {
  final project = Directory('.dart_tool').absolute
      .createTempSync('vf متجر project ');
  addTearDown(() => project.deleteSync(recursive: true));
  selection ??= ModuleSelection();
  final manifest = buildStarterManifest(
    projectName: 'fixture',
    organization: 'com.example',
    minimal: selection.composition == 'minimal',
    displayName: legacy ? null : 'متجر Example',
  );
  final targets = legacy ? ProjectGenerator.requiredPlatforms : ['web'];
  void write(String path, String source) {
    final file = File.fromUri(project.uri.resolve(path));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
  }

  write(
    starterSelectionPath,
    renderStarterSelection(manifest, selection, platforms: targets),
  );
  for (final entry in renderStarterSources(manifest, selection).entries) {
    write(entry.key, entry.value);
  }
  final vf = manifest
      .renderVfYaml()
      .replaceFirst(
        RegExp(r'^  composition: (full|minimal)$', multiLine: true),
        '  composition: ${selection.composition}\n  modules: [${selection.modules.join(', ')}]',
      )
      .replaceFirst(
        '  platforms:\n    - android\n    - ios\n    - web\n',
        legacy ? '' : '  platforms: [web]\n',
      );
  write('vf.yaml', vf);
  for (final env in manifest.environments) {
    write(env.envFile, manifest.renderEnvFile(env));
  }
  if (selection.hasRouter) {
    write(managedRoutesPath, renderManagedRoutes(selection, const []));
  }
  final packages = selection.packages
      .map((name) => '  $name: ^0.1.0-dev.1')
      .join('\n');
  write(
    'pubspec.yaml',
    'name: fixture\ndependencies:\n  flutter:\n    sdk: flutter\n'
        '  material_ui: ^0.0.1\n$packages\ndev_dependencies:\n  flutter_test:\n    sdk: flutter\n',
  );
  if (!legacy) {
    const labels = {
      'dev': 'Development',
      'staging': 'Staging',
      'prod': 'Production',
    };
    const toolRoot = r'${workspaceFolder}';
    write(
      '.vscode/launch.json',
      jsonEncode({
        'version': '0.2.0',
        'configurations': [
          for (final env in manifest.environments)
            {
              'name': '${manifest.displayName} (${labels[env.name]} — Web)',
              'request': 'launch',
              'type': 'dart',
              'cwd': toolRoot,
              'program': '$toolRoot/lib/main.dart',
              'toolArgs': [
                '--dart-define-from-file=${env.envFile}',
                '--web-hostname=${defaultWebLoopbackHost(env.name)}',
                '--web-port=${env.webPort}',
                '--dart-define=VF_WEB_ORIGIN=${Uri(scheme: 'http', host: defaultWebLoopbackHost(env.name), port: env.webPort)}',
              ],
            },
        ],
      }),
    );
    write(
      '.vscode/tasks.json',
      jsonEncode({
        'version': '2.0.0',
        'tasks': [
          for (final env in manifest.environments)
            {
              'label': 'vf: run ${env.name}',
              'type': 'process',
              'command': 'vf',
              'args': ['run', env.name, r'--device=${input:vfDevice}'],
              'options': {'cwd': toolRoot},
              'problemMatcher': [],
            },
          {
            'label': 'vf: build web (prod)',
            'type': 'process',
            'command': 'vf',
            'args': ['build', 'web', '--env=prod'],
            'options': {'cwd': toolRoot},
            'problemMatcher': [],
          },
        ],
      }),
    );
    for (final env in manifest.environments) {
      write('.run/${labels[env.name]}.run.xml', '''
<component name="ProjectRunConfigurationManager">
  <configuration default="false" name="${labels[env.name]} (Web)" type="ShConfigurationType">
    <option name="SCRIPT_TEXT" value="vf run ${env.name} --device web-server" />
    <option name="SCRIPT_WORKING_DIRECTORY" value="\$PROJECT_DIR\$" />
    <option name="EXECUTE_IN_TERMINAL" value="true" />
    <option name="EXECUTE_SCRIPT_FILE" value="false" />
    <method v="2" />
  </configuration>
</component>
''');
    }
    write('Makefile', r'''
# Use make run-dev DEVICE=<id> or make run-dev DEVICE=web-server.
# Export the literal value; expanding it in a recipe would parse it as code.
override DEVICE := $(value DEVICE)
export DEVICE

.PHONY: run-dev run-staging run-prod build-web-dev build-web-staging build-web-prod

run-dev run-staging run-prod:
	@if [ -z "$$DEVICE" ]; then \
	  printf '%s\n' 'Set DEVICE to one exact ID from flutter devices --machine, or use DEVICE=web-server.' >&2; \
	  exit 64; \
	fi
	vf run $(@:run-%=%) --device="$$DEVICE"

build-web-dev:
	vf build web --env=dev

build-web-staging:
	vf build web --env=staging

build-web-prod:
	vf build web --env=prod
''');
  }
  return project;
}

late String _cliProgram;

Future<ProcessResult> _runVf(
  List<String> arguments, {
  String? workingDirectory,
  bool runSource = false,
}) {
  return Process.run(
    Platform.resolvedExecutable,
    [runSource ? File('bin/vf.dart').absolute.path : _cliProgram, ...arguments],
    workingDirectory: workingDirectory,
    runInShell: false,
  );
}

class _ProbeCommand extends Command<CommandResult> {
  _ProbeCommand(this.context);

  final CommandContext context;

  @override
  String get name => 'probe';

  @override
  String get description => 'Exercise the injected command context.';

  @override
  Future<CommandResult> run() async {
    final projectPath = context.workingDirectory;
    if (!await context.directoryExists(projectPath)) {
      return const CommandResult.failure('Project directory is missing.');
    }
    final result = await context.runProcess(
      'probe-tool',
      ['--project', projectPath],
      workingDirectory: projectPath,
      timeout: const Duration(seconds: 5),
    );
    return CommandResult.failure(
      'Probe failed with exit code ${result.exitCode}.',
    );
  }
}
