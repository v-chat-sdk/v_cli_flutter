import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:args/command_runner.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/commands/create_command.dart';
import 'package:vf_cli/src/flutter/toolchain_probe.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('vf creation modes ');
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('TTY EOF cancels Quick Start without creating a destination', () async {
    var reads = 0;
    final result = await _run(
      root,
      ['create'],
      read: () async {
        reads++;
        return (line: null, interrupted: false);
      },
    );
    expect(result.code, 130);
    expect(result.error, contains('end of input (EOF)'));
    expect(reads, 1);
    expect(root.listSync(), isEmpty);
  });

  test(
    'closed-input machine config produces a plan with no reads or writes',
    () async {
      File.fromUri(root.uri.resolve('setup.yaml')).writeAsStringSync(
        'name: inventory\norg: com.config\ncomposition: minimal\nplatforms: [web]\n',
      );
      final result = await _run(
        root,
        ['create', '--config', 'setup.yaml', '--org', 'com.flags', '--dry-run'],
        machine: true,
        read: () async => fail('Machine mode must not read a terminal.'),
      );
      expect(result.code, 0, reason: result.error);
      final plan = _document(result);
      expect(plan['projectName'], 'inventory');
      expect(plan['organization'], 'com.flags');
      expect(plan['platforms'], ['web']);
      expect(plan['composition'], 'minimal');
      expect(root.listSync(), hasLength(1));
    },
  );

  test(
    'appearance options honor config, typed overrides, flags and replay',
    () async {
      File.fromUri(root.uri.resolve('setup.yaml'))
          .writeAsStringSync('name: inventory\nappearance: false\n');
      const options = [
        'create',
        '--config',
        'setup.yaml',
        '--dry-run',
        '--json',
      ];
      final disabled = _document(await _run(root, options));
      expect(disabled['appearance'], isFalse);
      expect(disabled['replayArguments'], contains('--no-appearance'));
      expect(
        disabled['generatedFiles'],
        isNot(contains('lib/utils/app_theme.dart')),
      );

      final enabled = _document(
        await _run(root, [...options, '--set', 'appearance=true']),
      );
      expect(enabled['appearance'], isTrue);
      expect(enabled['generatedFiles'], contains('lib/utils/app_theme.dart'));
      expect(
        _document(await _run(root, [...options, '--appearance'])),
        enabled,
      );
      expect(
        _document(
          await _run(root, [
            ...options,
            '--set',
            'appearance=true',
            '--no-appearance',
          ]),
        ),
        disabled,
      );
    },
  );

  test(
    'an existing empty destination stays untouched before Flutter starts',
    () async {
      final existing = Directory.fromUri(root.uri.resolve('inventory/'))
        ..createSync();
      final result = await _run(root, ['create', 'inventory']);
      expect(result.code, 1);
      expect(result.error, contains('already exists'));
      expect(existing.listSync(), isEmpty);
    },
  );

  test(
    'Quick Start, Custom Setup, config and scripted flags share one intent',
    () async {
      final config = File.fromUri(root.uri.resolve('setup.yaml'))
        ..writeAsStringSync('name: inventory\n');
      Future<Map<String, dynamic>> wizard({required bool custom}) async {
        final lines = [
          'bad-name',
          'inventory',
          '', // Organization default.
          if (custom) ...['', '', '', ''],
          '', // Keep Git disabled by default.
        ].iterator;
        final result = await _run(
          root,
          [
            'create',
            if (custom) ...['--setup', 'custom'],
            '--dry-run',
          ],
          read: () async {
            expect(
              lines.moveNext(),
              isTrue,
              reason: 'Dry run must not confirm.',
            );
            return (line: lines.current, interrupted: false);
          },
        );
        expect(result.code, 0, reason: result.error);
        expect(result.error, contains('valid Dart package name'));
        final replay = result.out
            .split('\n')
            .firstWhere((line) => line.startsWith('Replay arguments '));
        final args = (jsonDecode(
          replay.substring('Replay arguments '.length),
        ) as List).cast<String>();
        return _document(await _run(root, [...args, '--json', '--dry-run']));
      }

      final quick = await wizard(custom: false);
      expect(await wizard(custom: true), quick);
      expect(
        _document(
          await _run(root, [
            'create',
            '--config',
            config.path,
            '--non-interactive',
            '--dry-run',
            '--json',
          ]),
        ),
        quick,
      );
      expect(
        _document(
          await _run(root, ['create', 'inventory', '--dry-run', '--json']),
        ),
        quick,
      );
      expect(root.listSync(), [isA<File>()]);
      final plan = quick['plan'] as Map<String, dynamic>;
      expect(plan['destinationPreimage'], 'absent');
      expect(plan['knownOverlaySha256'], contains('lib/main.dart'));
      expect(plan['scaffoldDerivedOverlayPaths'], contains('pubspec.yaml'));
      expect(plan['requiredScaffoldAnchors'], contains('web/index.html'));
      expect(quick['realizedSha256'], isNull);
    },
  );

  test(
    'Quick Start edits organization and opts into Git before confirmation',
    () async {
      final prompts = ['inventory', 'com.corrected', 'yes', 'no'].iterator;
      final result = await _run(
        root,
        ['create'],
        read: () async {
          expect(prompts.moveNext(), isTrue);
          return (line: prompts.current, interrupted: false);
        },
      );
      expect(result.code, 130);
      expect(result.error, contains('cancelled'));
      expect(result.out, contains('Organization com.corrected'));
      expect(result.out, contains('Local Git initialization is planned.'));
      expect(result.out, contains('Create project?'));
      expect(root.listSync(), isEmpty);
    },
  );

  test(
    'preset Custom composition asks for the undecided module operation',
    () async {
      final answers = ['exclude', 'http', 'no'].iterator;
      final result = await _run(
        root,
        [
          'create',
          'inventory',
          '--interactive',
          '--setup',
          'custom',
          '--composition',
          'custom',
          '--display-name',
          'Inventory',
          '--org',
          'com.example',
          '--output',
          root.path,
          '--platforms',
          'web',
          '--no-git',
        ],
        read: () async {
          expect(answers.moveNext(), isTrue);
          return (line: answers.current, interrupted: false);
        },
      );
      expect(result.code, 130);
      expect(result.error, contains('cancelled'));
      expect(result.out, contains('Composition custom'));
      expect(result.out, contains('--include=state,router,storage,cache,i18n'));
      expect(root.listSync(), isEmpty);
    },
  );

  test('literal symlink parent path is rejected before selecting a different executable', () async {
    final elsewhere = Directory.fromUri(root.uri.resolve('elsewhere/nested/'))
      ..createSync(recursive: true);
    final alias = Link.fromUri(root.uri.resolve('sdk-link'))
      ..createSync(elsewhere.path);
    final result = await _run(root, [
      'create',
      'inventory',
      '--dry-run',
      '--json',
      '--flutter',
      '${alias.path}/../bin/flutter',
    ]);
    expect(result.code, 64);
    expect(_document(result)['message'], contains('path'));
  }, skip: Platform.isWindows);

  test(
    'cold conventional Flutter launcher is not executed by doctor or create',
    () async {
      final launcher = await _writeLauncher(
        root,
        'SDK cold/bin/flutter',
        'printf ran > launcher-ran\n'
            'printf \'%s\\n\' \'{"frameworkVersion":"3.50.0"}\'',
      );
      File.fromUri(root.uri.resolve('SDK cold/bin/internal/shared.sh'))
        ..parent.createSync(recursive: true)
        ..createSync();
      final witness = File.fromUri(root.uri.resolve('launcher-ran'));
      final doctor = await _run(root, [
        'doctor',
        '--flutter',
        launcher.path,
        '--json',
      ], runProcess: runProcess);
      expect(doctor.code, 1, reason: doctor.out);
      expect(doctor.out, contains('cached'));
      expect(witness.existsSync(), isFalse);
      final create = await _run(root, [
        'create',
        'inventory',
        '--flutter',
        launcher.path,
        '--json',
      ], runProcess: runProcess);
      expect(create.code, 1);
      expect(create.out, contains('cached'));
      expect(witness.existsSync(), isFalse);
      expect(
        Directory.fromUri(root.uri.resolve('inventory/')).existsSync(),
        isFalse,
      );
    },
    skip: !Platform.isMacOS,
  );

  for (final command in ['doctor', 'create']) {
    test(
      '$command rejects automatic PATH shims before running a cold SDK',
      () async {
        await _writeLauncher(
          root,
          'cold SDK/bin/flutter',
          'printf ran > cold-flutter-ran\n'
              'printf \'%s\\n\' \'{"frameworkVersion":"3.50.0"}\'',
        );
        File.fromUri(root.uri.resolve('cold SDK/bin/internal/shared.sh'))
          ..parent.createSync(recursive: true)
          ..createSync();
        await _writeLauncher(
          root,
          'shims/flutter',
          'printf ran > flutter-shim-ran\n'
              r'exec "./cold SDK/bin/flutter" "$@"',
        );
        await _writeLauncher(
          root,
          'dart-shims/dart',
          'printf ran > dart-shim-ran\n'
              'printf \'%s\\n\' \'Dart SDK version: 3.14.0\' >&2',
        );
        final shims = Directory.fromUri(root.uri.resolve('shims/')).path;
        final dartShims = Directory.fromUri(root.uri.resolve('dart-shims/'))
            .path;
        final cold = Directory.fromUri(root.uri.resolve('cold SDK/bin/')).path;
        final result = await _runVfWithPath(
          root,
          [
            command,
            if (command == 'create') ...['inventory', '--platforms', 'web'],
            '--json',
          ],
          [shims, dartShims, cold],
        );

        expect(
          [
            'flutter-shim-ran',
            'cold-flutter-ran',
            'dart-shim-ran',
          ].where((name) => File.fromUri(root.uri.resolve(name)).existsSync()),
          isEmpty,
          reason: 'PATH discovery must have no subprocess side effects.',
        );
        expect(
          result.exitCode,
          1,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stdout, contains('$shims/flutter'));
        expect(result.stdout, contains('--flutter'));
        expect(
          Directory.fromUri(root.uri.resolve('cold SDK/bin/cache/'))
              .existsSync(),
          isFalse,
        );
        if (command == 'doctor') {
          expect(result.stdout, contains('$dartShims/dart'));
          final report = jsonDecode(result.stdout as String) as Map;
          final checks = report['checks'] as List;
          expect(checks.map((check) => check['status']), ['fail', 'fail']);
        }
        expect(
          root.listSync().map(
            (entry) =>
                entry.uri.pathSegments.where((part) => part.isNotEmpty).last,
          ),
          unorderedEquals(['shims', 'dart-shims', 'cold SDK']),
        );
      },
      skip: command == 'create' ? !Platform.isMacOS : Platform.isWindows,
    );
  }

  test('a custom bin/flutter runs only when explicitly selected', () async {
    final launcher = await _writeLauncher(
      root,
      'custom/bin/flutter',
      'printf ran > explicit-flutter-ran\n'
          'printf \'%s\\n\' \'{"frameworkVersion":"3.50.0"}\'',
    );
    final nativeDartBin = File(Platform.resolvedExecutable).parent.path;
    final witness = File.fromUri(root.uri.resolve('explicit-flutter-ran'));
    final automatic = await _runVfWithPath(
      root,
      ['doctor', '--json'],
      [launcher.parent.path, nativeDartBin],
    );
    expect(automatic.exitCode, 1, reason: automatic.stdout.toString());
    expect(
      automatic.stdout,
      contains('Unrecognized Flutter executable on PATH'),
    );
    expect(witness.existsSync(), isFalse);
    final result = await _runVfWithPath(
      root,
      ['doctor', '--flutter', launcher.path, '--json'],
      [nativeDartBin],
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(witness.existsSync(), isTrue);
  }, skip: Platform.isWindows);

  test('automatic selection skips non-executable entries and follows stock SDK symlinks', () async {
    for (final name in ['flutter', 'dart']) {
      final launcher = await _writeLauncher(
        root,
        'warm SDK/bin/$name',
        'printf ran > stock-$name-ran\nexit 97',
      );
      Link.fromUri(root.uri.resolve('aliases/$name'))
        ..parent.createSync(recursive: true)
        ..createSync(launcher.path);
    }
    final sdk = root.uri.resolve('warm SDK/');
    for (final entry in {
      'bin/internal/shared.sh': '',
      'bin/internal/engine.version': 'engine',
      'bin/cache/engine.stamp': 'engine',
      'bin/cache/engine_stamp.stamp': 'engine',
      'bin/cache/engine_stamp.json': '{}',
      'bin/cache/engine-dart-sdk.stamp': 'engine',
      'bin/cache/flutter_tools.stamp': 'framework:',
      'bin/cache/flutter_tools.snapshot': '',
      'packages/flutter_tools/.dart_tool/package_config.json': '{}',
      'bin/cache/flutter.version.json': jsonEncode({
        'channel': 'stable',
        'frameworkVersion': '3.50.0',
        'frameworkRevision': 'framework',
        'engineRevision': 'engine',
      }),
    }.entries) {
      File.fromUri(sdk.resolve(entry.key))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(entry.value);
    }
    const cachedDart = 'warm SDK/bin/cache/dart-sdk/bin/dart';
    final native = Link.fromUri(root.uri.resolve(cachedDart))
      ..parent.createSync(recursive: true)
      ..createSync(Platform.resolvedExecutable);
    for (final name in ['flutter', 'dart']) {
      await _writeLauncher(
        root,
        'non-executable/$name',
        'printf ran > non-executable-$name-ran',
        mode: '0644',
      );
    }
    final path = [
      Directory.fromUri(root.uri.resolve('non-executable/')).path,
      Directory.fromUri(root.uri.resolve('aliases/')).path,
    ];
    final result = await _runVfWithPath(root, ['doctor', '--json'], path);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('Flutter 3.50.0'));

    native.deleteSync();
    await _writeLauncher(root, cachedDart, 'printf ran > cached-dart-ran');
    final blocked = await _runVfWithPath(root, ['doctor', '--json'], path);
    expect(blocked.exitCode, 1, reason: '${blocked.stdout}\n${blocked.stderr}');
    final checks =
        (jsonDecode(blocked.stdout as String) as Map)['checks'] as List;
    expect(checks.map((check) => check['status']), ['fail', 'fail']);
    for (final name in [
      'non-executable-flutter',
      'non-executable-dart',
      'stock-flutter',
      'stock-dart',
      'cached-dart',
    ]) {
      expect(File.fromUri(root.uri.resolve('$name-ran')).existsSync(), isFalse);
    }
  }, skip: Platform.isWindows);

  for (final (label, line, interrupted, message) in [
    ('Ctrl-C', null, true, 'Project creation cancelled by Ctrl-C.'),
    ('EOF', null, false, 'Project creation cancelled at end of input (EOF).'),
    ('decline', 'no', false, 'Project creation cancelled.'),
  ]) {
    test('$label at final confirmation cancels before writing', () async {
      final turns = <String>[];
      final result = await _run(
        root,
        [
          'create',
          'inventory',
          '--interactive',
          '--org',
          'com.example',
          '--no-git',
        ],
        onWriteOut: (output) {
          if (output.startsWith('Create project?')) turns.add('prompt');
        },
        read: () async {
          turns.add('read armed');
          return (line: line, interrupted: interrupted);
        },
      );
      expect(result.code, 130);
      expect(result.error.trim(), message);
      expect(turns, ['read armed', 'prompt']);
      expect(root.listSync(), isEmpty);
    });
  }

  test(
    'explicit fields skip Custom Setup prompts and Enter confirms',
    () async {
      final destination = Directory.fromUri(root.uri.resolve('inventory/'));
      var reads = 0;
      final result = await _run(
        root,
        [
          'create',
          'inventory',
          '--interactive',
          '--setup',
          'custom',
          '--display-name',
          'Inventory',
          '--org',
          'com.example',
          '--output',
          root.path,
          '--platforms',
          'web',
          '--composition',
          'minimal',
          '--no-git',
        ],
        read: () async {
          reads++;
          expect(root.listSync(), isEmpty);
          return (line: '', interrupted: false);
        },
        runProcess:
            (_, args, {required workingDirectory, required timeout}) async {
              expect(reads, 1);
              expect(destination.existsSync(), isFalse);
              if (args.contains('--version')) return _version;
              _writeWebScaffold(args.last);
              return _success;
            },
      );
      expect(result.code, 0, reason: result.error);
      expect(reads, 1);
      expect(result.out, contains('Create project?'));
      expect(destination.existsSync(), isTrue);
    },
    skip: !Platform.isMacOS,
  );

  for (final (label, global, local, machine) in [
    ('local JSON', <String>[], ['--json'], false),
    ('global JSON', ['--json'], <String>[], false),
    ('machine context', <String>[], <String>[], true),
  ]) {
    test('wizard rejects explicit interactive setup in $label', () async {
      final arguments = [...global, 'create', 'inventory', ...local];
      final result = await _run(
        root,
        [...arguments, '--interactive', '--flutter', 'custom/flutter'],
        machine: machine,
        read: () async => fail('Unexpected terminal read.'),
      );
      expect(result.code, 64, reason: result.out);
      expect(result.error, isEmpty);
      final document = _document(result);
      expect(document['status'], 'error');
      expect(
        document['message'],
        contains('omit --interactive in machine mode'),
      );
      expect(root.listSync(), isEmpty);

      final preview = await _run(
        root,
        [...arguments, '--dry-run'],
        machine: machine,
        read: () async => fail('Unexpected terminal read.'),
      );
      expect(preview.code, 0, reason: preview.out);
      expect(_document(preview)['status'], 'ok');
      expect(root.listSync(), isEmpty);
    });
  }

  test('machine setup still requires a name without prompting', () async {
    final missing = await _run(
      root,
      ['create'],
      machine: true,
      read: () async => fail('Unexpected terminal read.'),
    );
    expect(missing.code, 64);
    expect(_document(missing)['status'], 'error');
    expect(missing.error, isEmpty);
  });

  for (final format in ['json', 'jsonl']) {
    test(
      'direct create rejects explicit interactive setup in $format',
      () async {
        final runner = CommandRunner<CommandResult>('vf', 'Create fixture');
        for (final flag in ['json', 'jsonl']) {
          runner.argParser.addFlag(flag, negatable: false);
        }
        runner.addCommand(
          CreateCommand(
            CommandContext(
              workingDirectory: root.path,
              writeOut: (_) => fail('The command must return its output.'),
              writeError: (_) => fail('The command must return its output.'),
              directoryExists: (path) => Directory(path).exists(),
              runProcess: (
                _,
                _, {
                required workingDirectory,
                required timeout,
              }) => fail('Unexpected subprocess.'),
              readTerminalLine: () async => fail('Unexpected terminal read.'),
            ),
          ),
        );
        final args = ['--$format', 'create', 'inventory'];
        final result = (await runner.run([
          ...args,
          '--interactive',
          '--config',
          'unread.yaml',
        ]))!;
        expect(result.exitCode, 64);
        expect(result.stderr, isNull);
        final document = jsonDecode(result.stdout!) as Map;
        expect(
          document['message'],
          contains('omit --interactive in machine mode'),
        );
        expect(root.listSync(), isEmpty);

        final preview = (await runner.run([...args, '--dry-run']))!;
        expect(preview.exitCode, 0, reason: preview.stdout ?? preview.stderr);
        expect((jsonDecode(preview.stdout!) as Map)['status'], 'ok');
        expect(root.listSync(), isEmpty);
      },
    );
  }

  test(
    'explicit fields override config and --set and canonicalize all targets',
    () async {
      File.fromUri(root.uri.resolve('setup.yaml')).writeAsStringSync(
        'name: file_name\norg: com.config\ncomposition: minimal\nplatforms: [web]\ngit: true\n',
      );
      final result = await _run(root, [
        'create',
        'inventory',
        '--config',
        'setup.yaml',
        '--dry-run',
        '--json',
        '--set',
        'org="com.settings"',
        '--set',
        'display-name="Inventory Text"',
        '--org',
        'com.flags',
        '--composition',
        'custom',
        '--include',
        'http,router',
        '--platforms',
        'windows,web,macos,linux,ios,android',
        '--no-git',
      ]);
      expect(result.code, 0, reason: result.out);
      final plan = _document(result);
      expect(plan['projectName'], 'inventory');
      expect(plan['displayName'], 'Inventory Text');
      expect(plan['organization'], 'com.flags');
      expect(plan['modules'], ['router', 'http']);
      expect(plan['platforms'], [
        'android',
        'ios',
        'web',
        'macos',
        'windows',
        'linux',
      ]);
      expect(plan['git'], false);
      expect((plan['plan'] as Map)['toolSteps'], hasLength(1));
    },
  );

  test(
    'custom composition keeps complementary config or --set modules',
    () async {
      final config = File.fromUri(root.uri.resolve('setup.yaml'))
        ..writeAsStringSync('name: inventory\ninclude: [state]\n');
      final fromConfig = await _run(root, [
        'create',
        '--config',
        config.path,
        '--composition',
        'custom',
        '--dry-run',
        '--json',
      ]);
      final fromSet = await _run(root, [
        'create',
        'inventory',
        '--set',
        'include=["state"]',
        '--composition',
        'custom',
        '--dry-run',
        '--json',
      ]);
      expect(fromConfig.code, 0, reason: fromConfig.out);
      expect(_document(fromConfig), _document(fromSet));
      expect(_document(fromConfig)['modules'], ['state']);
    },
  );

  test(
    'configuration cannot opt into a local tool executable indirectly',
    () async {
      final config = File.fromUri(root.uri.resolve('setup.yaml'))
        ..writeAsStringSync('name: inventory\nflutter: ./unknown-wrapper\n');
      final fromConfig = await _run(root, [
        'create',
        '--config',
        config.path,
        '--json',
      ]);
      final fromSet = await _run(root, [
        'create',
        'inventory',
        '--set',
        'flutter="./unknown-wrapper"',
        '--json',
      ]);
      for (final result in [fromConfig, fromSet]) {
        expect(result.code, 64);
        expect(
          _document(result)['message'],
          contains('directly with --flutter'),
        );
      }
    },
  );

  test(
    'invalid or incompatible options return structured usage errors',
    () async {
      for (final flags in [
        ['--composition', 'full', '--include', 'http'],
        ['--platforms', 'web,web'],
        ['--set', 'unexpected=true'],
        ['--display-name', 'line\nbreak'],
        ['--interactive', '--non-interactive'],
      ]) {
        final result = await _run(root, [
          'create',
          'inventory',
          '--json',
          '--dry-run',
          ...flags,
        ]);
        expect(result.code, 64, reason: flags.join(' '));
        expect(_document(result)['status'], 'error');
      }
      expect(root.listSync(), isEmpty);
    },
  );

  test(
    'doctor and create share one literal Flutter executable with Unicode paths',
    () async {
      final output = Directory.fromUri(root.uri.resolve('مشروع apps/'))
        ..createSync();
      final executable = File.fromUri(root.uri.resolve('SDK نسخة/flutter'))
          .path;
      final calls = <(String, List<String>)>[];
      Future<ProcessOutput> runner(
        String tool,
        List<String> args, {
        required String workingDirectory,
        required Duration timeout,
      }) async {
        calls.add((tool, args));
        if (tool == 'dart' || File(tool).uri.pathSegments.last == 'dart') {
          return (exitCode: 0, stdout: '', stderr: 'Dart SDK version: 3.14.0');
        }
        if (args.contains('--version')) return _version;
        expect(
          Directory.fromUri(output.uri.resolve('inventory/')).existsSync(),
          isFalse,
        );
        expect(args.last, contains('مشروع apps'));
        expect(args.last, contains('.vf-create-'));
        expect(args, contains('--platforms=web'));
        _writeWebScaffold(args.last);
        return _success;
      }

      final doctor = await _run(root, [
        'doctor',
        '--flutter',
        executable,
        '--json',
      ], runProcess: runner);
      expect(doctor.code, 0, reason: doctor.out);
      final command = [
        'create',
        'inventory',
        '--display-name',
        "Mona's لوحة",
        '--platforms',
        'web',
        '--flutter',
        executable,
        '--output',
        output.path,
        '--json',
      ];
      final planned = await _run(root, [
        ...command,
        '--dry-run',
      ], runProcess: runner);
      expect(planned.code, 0, reason: planned.out);
      expect(calls, hasLength(2));
      final create = await _run(root, command, runProcess: runner);
      expect(create.code, 0, reason: '${create.error}\n${create.out}');
      final flutterCalls = calls
          .where((call) => call.$1 == executable)
          .toList();
      expect(flutterCalls, hasLength(3));
      expect(flutterCalls[0].$2, flutterCalls[1].$2);
      final report = _document(create);
      expect(report['selectedFlutter'], executable);
      expect(report['fileOutcome'], 'committed');
      expect(report['dependencyOutcome'], 'not_requested');
      expect(report['realizedSha256'], matches(r'^[0-9a-f]{64}$'));
      expect(report['planId'], _document(planned)['planId']);
      final project = Directory.fromUri(output.uri.resolve('inventory/'));
      expect(project.existsSync(), isTrue);
      expect(output.listSync(), hasLength(1));
      expect(
        Directory.fromUri(project.uri.resolve('android/')).existsSync(),
        isFalse,
      );
      expect(
        File.fromUri(project.uri.resolve('vf.yaml')).readAsStringSync(),
        contains('    - web'),
      );
      final proof = jsonDecode(
        File.fromUri(project.uri.resolve('vf.selection.json'))
            .readAsStringSync(),
      ) as Map;
      expect(proof['displayName'], "Mona's لوحة");
      expect(proof['targets'], ['web']);
      expect(
        File.fromUri(project.uri.resolve('lib/framework/starter_config.dart'))
            .readAsStringSync(),
        contains(r"Mona\'s لوحة"),
      );
    },
    skip: !Platform.isMacOS,
  );

  test(
    'exclusive publication preserves competing directory, file and link',
    () async {
      for (final occupied in ['empty-directory', 'file', 'link']) {
        final into = Directory.fromUri(root.uri.resolve('$occupied/'))
          ..createSync();
        final destination = File.fromUri(into.uri.resolve('inventory')).path;
        final outside = File.fromUri(into.uri.resolve('external.txt'))
          ..writeAsStringSync('keep');
        final result = await _run(
          into,
          ['create', 'inventory', '--platforms', 'web', '--json'],
          runProcess:
              (_, args, {required workingDirectory, required timeout}) async {
                if (args.contains('--version')) return _version;
                _writeWebScaffold(args.last);
                switch (occupied) {
                  case 'empty-directory':
                    Directory(destination).createSync();
                  case 'file':
                    File(destination).writeAsStringSync('independent writer');
                  case 'link':
                    Link(destination).createSync(outside.path);
                }
                return _success;
              },
        );
        expect(result.code, 1, reason: result.out);
        expect(_document(result)['status'], 'error');
        switch (occupied) {
          case 'empty-directory':
            expect(Directory(destination).listSync(), isEmpty);
          case 'file':
            expect(File(destination).readAsStringSync(), 'independent writer');
          case 'link':
            expect(Link(destination).targetSync(), outside.path);
        }
        expect(outside.readAsStringSync(), 'keep');
        expect(
          into.listSync(),
          hasLength(2),
          reason: 'No private staging residue.',
        );
      }
    },
    skip: !Platform.isMacOS,
  );

  test(
    'missing anchors and symbolic scaffold entries block publication',
    () async {
      final outside = File.fromUri(root.uri.resolve('untouched.txt'))
        ..writeAsStringSync('keep');
      for (final link in [false, true]) {
        final result = await _run(
          root,
          ['create', 'inventory', '--platforms', 'web', '--json'],
          runProcess:
              (_, args, {required workingDirectory, required timeout}) async {
                if (args.contains('--version')) return _version;
                _writeWebScaffold(args.last, web: link);
                if (link) {
                  Link('${args.last}/untrusted.txt').createSync(outside.path);
                }
                return _success;
              },
        );
        expect(result.code, 1, reason: result.out);
        expect(
          _document(result)['message'],
          contains(link ? 'symbolic link' : 'web/index.html'),
        );
        expect(root.listSync(), hasLength(1));
      }
      expect(outside.readAsStringSync(), 'keep');
    },
    skip: !Platform.isMacOS,
  );

  test(
    'Windows conventional Flutter wrapper resolves to cached Dart on UNC',
    () async {
      const sdk = r'\\buildhost\share\SDK نسخة Flutter';
      const wrapper = sdk + r'\bin\flutter.bat';
      const dart = sdk + r'\bin\cache\dart-sdk\bin\dart.exe';
      const snapshot = sdk + r'\bin\cache\flutter_tools.snapshot';
      const packages =
          sdk + r'\packages\flutter_tools\.dart_tool\package_config.json';
      const shared = sdk + r'\bin\internal\shared.bat';
      const shim = r'C:\Tools\flutter.cmd';
      final known = {shim, wrapper, dart, snapshot, packages, shared};
      Future<FlutterToolInvocation> select(
        String? name, {
        Map<String, String> env = const {},
      }) => resolveFlutterTool(
        override: name,
        workingDirectory: r'C:\work space',
        fileExists: (path) async => known.contains(path),
        windows: true,
        environment: env,
        isNativeExecutable: (path) async => path == dart,
      );
      final explicit = await select(wrapper);
      final automatic = await select(null, env: {'Path': sdk + r'\bin'});
      expect(explicit.executable, dart);
      expect(explicit.prefix, ['--packages=$packages', snapshot]);
      expect(automatic.executable, explicit.executable);
      expect(automatic.prefix, explicit.prefix);
      await expectLater(
        select(null, env: {'Path': r'C:\Tools;' + sdk + r'\bin'}),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains(shim),
          ),
        ),
      );
      expect(
        resolveHostPath('inventory', workingDirectory: sdk, windows: true),
        sdk + r'\inventory',
      );
      await expectLater(
        select(wrapper, env: {'FLUTTER_ROOT': r'C:\another SDK'}),
        throwsFormatException,
      );
      known.remove(snapshot);
      await expectLater(select(wrapper), throwsFormatException);
    },
  );

  test(
    'Windows resolver rejects batch aliases and mixed path syntax',
    () async {
      for (final path in [
        r'C:\Tools\custom.cmd',
        r'C:\SDK\bin\flutter.bat ',
        r'C:drive-relative\flutter.bat',
        r'C:\bad?dir\flutter.exe',
        r'\\?\UNC\host\share\SDK\bin\flutter.bat',
      ]) {
        await expectLater(
          resolveFlutterTool(
            override: path,
            workingDirectory: r'C:\Work Space',
            fileExists: (_) async => true,
            windows: true,
            environment: const {},
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('unqualified host fails before staging or process execution', () async {
    final result = await _run(root, [
      'create',
      'inventory',
      '--platforms',
      'web',
      '--json',
    ]);
    expect(result.code, 1);
    expect(_document(result)['message'], contains('unqualified'));
    expect(root.listSync(), isEmpty);
  }, skip: Platform.isMacOS);
}

Future<ProcessResult> _runVfWithPath(
  Directory root,
  List<String> args,
  List<String> path,
) async {
  final config = (await Isolate.packageConfig)!;
  return Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${config.toFilePath()}',
      File('bin/vf.dart').absolute.path,
      ...args,
    ],
    workingDirectory: root.path,
    environment: {'PATH': path.join(':'), 'CI': 'true'},
    includeParentEnvironment: false,
  );
}

Future<File> _writeLauncher(
  Directory root,
  String relative,
  String script, {
  String mode = '0755',
}) async {
  final launcher = File.fromUri(root.uri.resolve(relative))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('#!/bin/sh\n$script\n');
  final chmod = await Process.run('/bin/chmod', [mode, launcher.path]);
  expect(chmod.exitCode, 0, reason: chmod.stderr.toString());
  return launcher;
}

Future<({int code, String out, String error})> _run(
  Directory root,
  List<String> words, {
  bool machine = false,
  void Function(String)? onWriteOut,
  Future<({String? line, bool interrupted})> Function()? read,
  ProcessExecutor? runProcess,
}) async {
  final output = StringBuffer();
  final error = StringBuffer();
  final code = await runVf(
    words,
    context: CommandContext(
      workingDirectory: root.path,
      writeOut: (message) {
        output.writeln(message);
        onWriteOut?.call(message);
      },
      writeError: error.writeln,
      directoryExists: (path) => Directory(path).exists(),
      runProcess:
          runProcess ??
          (_, _, {required workingDirectory, required timeout}) =>
              fail('Unexpected subprocess.'),
      readTerminalLine: read,
      machineOutput: machine,
    ),
  );
  return (code: code, out: output.toString(), error: error.toString());
}

Map<String, dynamic> _document(({int code, String out, String error}) result) =>
    jsonDecode(result.out) as Map<String, dynamic>;

const _version = (
  exitCode: 0,
  stdout: '{"frameworkVersion":"3.50.0"}',
  stderr: '',
);
const _success = (exitCode: 0, stdout: '', stderr: '');

void _writeWebScaffold(String path, {bool web = true}) {
  final directory = Directory(path);
  final name = directory.uri.pathSegments
      .where((segment) => segment.isNotEmpty)
      .last;
  void write(String relative, String content) {
    final file = File.fromUri(directory.uri.resolve(relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  write(
    'pubspec.yaml',
    "name: $name\ndependencies:\n  flutter:\n    sdk: flutter\n",
  );
  write('lib/main.dart', 'void main() {}\n');
  if (web) {
    write('web/index.html', '<html></html>');
  }
  write('.gitignore', '.dart_tool/\n');
}
