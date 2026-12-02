import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/generated_file_transaction.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

const _transactionId =
    '46b33e71cc6f7afc707bbba679640fda8900308efd4ede9f82f5283bf0c55788';
const _updatedPath = 'lib/reviewed_first.dart';
const _createdPath = 'lib/reviewed_second.dart';
const _original = 'const first = "original";\n';
const _updated = 'const first = "updated";\n';
const _created = 'const second = "created";\n';

Future<void> main([List<String> args = const []]) async {
  if (args.firstOrNull == 'hold-reviewed-transaction') {
    await _holdTransaction(Directory(args[1]), args[2]);
    return;
  }

  test(
    'discovery publishes reference, maintenance, recovery and resolve',
    () async {
      final root = _fixture();
      for (final name in ['impact', 'rename', 'remove', 'recover']) {
        final result = await _invoke(root, ['commands', 'project', name]);
        expect(result.code, 0, reason: result.output);
        final node = (result.json['commands'] as List).single as Map;
        expect(node['path'], ['project', name]);
        expect(
          node['access'],
          name == 'impact' ? 'read_only' : 'project_write',
        );
      }
      final result = await _invoke(root, ['commands', 'plan', 'apply']);
      expect(result.code, 0, reason: result.output);
      final command = (result.json['commands'] as List).single as Map;
      final options = (command['options'] as List).cast<Map>();
      expect(
        options.map((option) => option['name']),
        contains('resolve-dependencies'),
      );
    },
  );

  test(
    'impact reports typed, literal, dynamic and outside references',
    () async {
      final root = _fixture();
      await _generatePage(root);
      _write(root, 'lib/typed_consumer.dart', '''
import 'package:impact_fixture/features/orders/order_details_page.dart';
OrderDetailsPage? openPage;
''');
      _write(
        root,
        'lib/literal_consumer.dart',
        "const destination = '/orders/details';\n",
      );
      _write(
        root,
        'lib/dynamic_consumer.dart',
        "void open(dynamic router, String part) => router.push('/orders/' + part);\n",
      );
      final external = _fixture();
      _write(
        external,
        'lib/linked.dart',
        'const outsideSentinel = "not read";\n',
      );
      Link.fromUri(root.uri.resolve('lib/linked.dart'))
          .createSync(external.uri.resolve('lib/linked.dart').toFilePath());

      final before = _snapshot(root);
      final impact = await _invoke(root, [
        'project',
        'impact',
        'page',
        'order_details',
        '--new-name',
        'delivery_details',
      ]);
      expect(impact.code, 0, reason: impact.output);
      final details = _impact(impact.json);
      expect(details['canApply'], isFalse, reason: impact.output);
      final refs = (details['references'] as List).cast<Map>();
      for (final (kind, path) in [
        ('direct_typed', 'lib/typed_consumer.dart'),
        ('literal', 'lib/literal_consumer.dart'),
        ('dynamic', 'lib/dynamic_consumer.dart'),
        ('unknown_external', 'lib/linked.dart'),
      ]) {
        expect(
          refs.any((entry) => entry['kind'] == kind && entry['path'] == path),
          isTrue,
          reason: '$kind at $path: ${impact.output}',
        );
      }
      expect(impact.output, isNot(contains('outsideSentinel')));
      final blocked = await _invoke(root, [
        'project',
        'rename',
        'page',
        'order_details',
        'delivery_details',
      ]);
      expect(blocked.json['planId'], isNull, reason: blocked.output);
      expect(blocked.output, contains('lib/typed_consumer.dart'));
      expect(_snapshot(root), before);
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test(
    'reviewed page rename, feature rename and removal preserve scope',
    () async {
      final root = _fixture();
      await _generatePage(root);
      _write(
        root,
        'docs/notes.txt',
        'A developer note about the original name.\n',
      );
      final page = await _preview(root, [
        'project',
        'rename',
        'page',
        'order_details',
        'delivery_details',
      ]);
      await _apply(root, page);
      expect(
        File.fromUri(
          root.uri.resolve('lib/features/orders/order_details_page.dart'),
        ).existsSync(),
        isFalse,
      );
      expect(
        _read(root, 'lib/features/orders/delivery_details_page.dart'),
        contains('DeliveryDetailsPage'),
      );
      expect(_read(root, managedRoutesPath), contains('/orders/details'));

      final feature = await _preview(root, [
        'project',
        'rename',
        'feature',
        'orders',
        'shipments',
      ]);
      await _apply(root, feature);
      expect(
        File.fromUri(
          root.uri.resolve('lib/features/orders/delivery_details_page.dart'),
        ).existsSync(),
        isFalse,
      );
      expect(
        _read(root, 'lib/features/shipments/delivery_details_page.dart'),
        contains('DeliveryDetailsPage'),
      );
      expect(_read(root, managedRoutesPath), contains('/orders/details'));

      final removal = await _preview(root, [
        'project',
        'remove',
        'feature',
        'shipments',
      ]);
      await _apply(root, removal);
      expect(
        File.fromUri(
          root.uri.resolve('lib/features/shipments/delivery_details_page.dart'),
        ).existsSync(),
        isFalse,
      );
      expect(
        _read(root, managedRoutesPath),
        isNot(contains('delivery_details')),
      );
      expect(
        _read(root, 'docs/notes.txt'),
        'A developer note about the original name.\n',
      );
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test(
    'a developer edit between preview and approval rejects the plan',
    () async {
      final root = _fixture();
      await _generatePage(root);
      final plan = await _preview(root, [
        'project',
        'remove',
        'page',
        'order_details',
      ]);
      const owner = 'lib/features/orders/order_details_page.dart';
      _write(
        root,
        owner,
        '${_read(root, owner)}\n// Developer edit after approval intent.\n',
      );
      final before = _snapshot(root);
      final result = await _apply(root, plan, succeeds: false);
      expect(result.code, 1, reason: result.output);
      expect(_snapshot(root), {
        ...before,
        _planPath: sha256.convert(utf8.encode(jsonEncode(plan))).toString(),
      });
      expect(_read(root, owner), contains('Developer edit'));
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test(
    'approval alone commits files and leaves dependency resolution pending',
    () async {
      final root = _fixture();
      final plan = await _dependencyPlan(root);
      final applied = await _apply(root, plan);
      expect(applied.json['readiness'], 'pending_dependency_resolution');
      expect(_read(root, 'lib/has_local_auth.dart'), contains('hasLocalAuth'));
      expect(_read(root, 'pubspec.yaml'), contains('local_auth'));
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test('stale approval never launches an explicit resolver', () async {
    final root = _fixture();
    final plan = await _dependencyPlan(root);
    _write(root, _planPath, jsonEncode(plan));
    final before = _snapshot(root);
    final refused = await _invoke(root, [
      'plan',
      'apply',
      _planPath,
      '--approve',
      'e10b3b1a66f1c2a78cb74c526abc1f73a639ec0d86577eaf63c1d699b36f39d1',
      '--resolve-dependencies',
    ]);
    expect(refused.code, isNot(0), reason: refused.output);
    expect(_snapshot(root), before);
  }, skip: Abi.current() != Abi.macosArm64);

  for (final childExit in [42, 0]) {
    test('a committed file plan survives unresolved Pub outcome $childExit', () async {
      final root = _fixture();
      final flutter = await _fakeStockFlutter();
      final plan = await _dependencyPlan(root);
      _write(root, _planPath, jsonEncode(plan));
      var calls = 0;
      final result = await _invoke(
        root,
        [
          'plan',
          'apply',
          _planPath,
          '--approve',
          plan['planId']! as String,
          '--resolve-dependencies',
          '--flutter',
          flutter,
        ],
        run:
            (
              executable,
              arguments, {
              required workingDirectory,
              required timeout,
            }) async {
              calls++;
              expect(executable, endsWith('dart-sdk/bin/dart'));
              expect(arguments, containsAllInOrder(['pub', 'get']));
              expect(workingDirectory, root.path);
              expect(
                _read(root, 'lib/has_local_auth.dart'),
                contains('hasLocalAuth'),
              );
              expect(_read(root, 'pubspec.yaml'), contains('local_auth'));
              return (
                exitCode: childExit,
                stdout:
                    'Synthetic inner details must stay out of machine output.',
                stderr: '',
              );
            },
      );
      expect(calls, 1, reason: result.output);
      expect(result.code, isNot(0), reason: result.output);
      expect(result.json['fileOutcome'], 'committed');
      expect(result.json['readiness'], isNot('files_ready'));
      expect(result.json.containsKey('dependencyOutcome'), isTrue);
      expect(result.output, isNot(contains('Synthetic inner details')));
      expect(_read(root, 'lib/has_local_auth.dart'), contains('hasLocalAuth'));
    }, skip: Abi.current() != Abi.macosArm64);
  }

  test(
    'an empty interrupted stage is cleaned without claiming a rollback',
    () async {
      final root = _fixture();
      final stage = Directory.fromUri(
        root.uri.resolve('.vf-transaction-$_transactionId'),
      )..createSync();
      final mode = await Process.run('/bin/chmod', ['700', stage.path]);
      expect(mode.exitCode, 0, reason: mode.stderr.toString());
      final resumed = await _invoke(root, ['project', 'recover', '--resume']);
      expect(resumed.code, 0, reason: resumed.output);
      expect(resumed.json['recoveryAction'], 'discarded_empty_stage');
      expect(resumed.json['fileOutcome'], 'clean');
      expect(resumed.json['pendingTransactionIds'], isEmpty);
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test(
    'a checked-in Web hosting redirect blocks automated page removal',
    () async {
      final root = _fixture();
      await _generatePage(root);
      _write(root, 'web/_redirects', '/legacy-receipt /orders/details 301\n');
      final before = _snapshot(root);
      final inspection = await _invoke(root, [
        'project',
        'impact',
        'page',
        'order_details',
      ]);
      expect(inspection.code, 0, reason: inspection.output);
      final impact = _impact(inspection.json);
      expect(impact['canApply'], isFalse, reason: inspection.output);
      expect(impact['editorPaths'], contains('web/_redirects'));
      final removal = await _invoke(root, [
        'project',
        'remove',
        'page',
        'order_details',
      ]);
      expect(removal.json['planId'], isNull);
      expect(_snapshot(root), before);
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test('a witness edited during publication prevents settlement', () async {
    final root = _fixture();
    const witness = 'lib/editor_notes.dart';
    const untouched = 'const existingLink = false;\n';
    const edit = "const editorLink = '/orders/details';\n";
    _write(root, _updatedPath, _original);
    _write(root, witness, untouched);
    final transaction = GeneratedFileTransaction(
      rootDirectory: root.path,
      reviewedCheckpoint: (phase, path) async {
        if (phase == ReviewedTransactionPhase.afterPublish &&
            path == _updatedPath) {
          _write(root, witness, edit);
        }
      },
    );
    await expectLater(
      transaction.applyReviewed(
        const [
          PlannedFileWrite(
            relativePath: _updatedPath,
            content: _updated,
            allowOverwrite: true,
          ),
        ],
        transactionId: _transactionId,
        expectedSha256: {
          _updatedPath: sha256.convert(utf8.encode(_original)).toString(),
        },
        expectedWitnessSha256: {
          witness: sha256.convert(utf8.encode(untouched)).toString(),
        },
      ),
      throwsA(
        isA<TransactionException>()
            .having((error) => error.rolledBack, 'rolledBack', isTrue)
            .having(
              (error) =>
                  error.conflicts.map((conflict) => conflict.relativePath),
              'conflict paths',
              contains(witness),
            ),
      ),
    );
    expect(_read(root, _updatedPath), _original);
    expect(_read(root, witness), edit);
    expect(await transaction.pendingReviewedTransactions(), isEmpty);
  }, skip: Abi.current() != Abi.macosArm64);

  test(
    'full exclusion refuses a retained direct provider before publication',
    () async {
      final root = _fixture();
      final flutter = await _fakeStockFlutter();
      final pubspec = _read(root, 'pubspec.yaml');
      _write(
        root,
        'pubspec.yaml',
        pubspec.replaceFirst(
          '  v_cli_flutter: ^0.1.0-dev.1\n',
          '  v_cli_flutter: ^0.1.0-dev.1\n  vf_dio: ^0.1.0-dev.1\n',
        ),
      );
      final plan = await _preview(root, [
        'capability',
        'disable',
        'http',
        '--exclude',
        '--dry-run',
      ]);
      _write(root, _planPath, jsonEncode(plan));
      final before = _snapshot(root);
      final refused = await _invoke(root, [
        'plan',
        'apply',
        _planPath,
        '--approve',
        plan['planId']! as String,
        '--resolve-dependencies',
        '--offline',
        '--flutter',
        flutter,
      ]);
      expect(refused.code, 1, reason: refused.output);
      expect(refused.output, contains('excluded package'));
      expect(_snapshot(root), before);
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test('a shared provider package remains installed and allows explicit resolution', () async {
    final root = _fixture(
      selection: ModuleSelection(include: ['state', 'storage']),
    );
    final flutter = await _fakeStockFlutter();
    final pubspec = _read(root, 'pubspec.yaml');
    final plan = await _preview(root, [
      'capability',
      'disable',
      'storage.native_secure',
      '--exclude',
      '--dry-run',
    ]);
    _write(root, _planPath, jsonEncode(plan));
    var calls = 0;
    final result = await _invoke(
      root,
      [
        'plan',
        'apply',
        _planPath,
        '--approve',
        plan['planId']! as String,
        '--resolve-dependencies',
        '--offline',
        '--flutter',
        flutter,
      ],
      run: (_, arguments, {required workingDirectory, required timeout}) async {
        calls++;
        expect(arguments, containsAllInOrder(['pub', 'get', '--offline']));
        return (exitCode: 42, stdout: '', stderr: '');
      },
    );
    expect(calls, 1, reason: result.output);
    expect(result.json['fileOutcome'], 'committed');
    expect(result.json['readiness'], 'pending_dependency_resolution');
    expect(_read(root, 'pubspec.yaml'), pubspec);
    expect(_read(root, 'vf.yaml'), contains('storage.preferences'));
    expect(_read(root, 'vf.yaml'), isNot(contains('storage.native_secure')));
  }, skip: Abi.current() != Abi.macosArm64);

  group('reviewed project recovery with a stopped independent child', () {
    for (final phase in [
      ReviewedTransactionPhase.afterPreparation,
      ReviewedTransactionPhase.afterPublish,
      ReviewedTransactionPhase.afterCommit,
      ReviewedTransactionPhase.afterJournalCleanup,
    ]) {
      test('reports and settles ${phase.name}', () async {
        final root = _fixture();
        _write(root, _updatedPath, _original);
        await _interruptAt(root, phase);
        final committed =
            phase == ReviewedTransactionPhase.afterCommit ||
            phase == ReviewedTransactionPhase.afterJournalCleanup;
        if (committed) {
          _write(root, _updatedPath, 'const first = "later user edit";\n');
        }

        final interrupted = _snapshot(root);
        final status = await _invoke(root, ['project', 'recover']);
        expect(status.code, 0, reason: status.output);
        expect(status.json['pendingTransactionIds'], [_transactionId]);
        expect(_snapshot(root), interrupted);

        final blocked = await _invoke(root, [
          'plan',
          'apply',
          'absent.json',
          '--approve',
          _transactionId,
        ]);
        expect(blocked.code, 1, reason: blocked.output);
        expect(blocked.output, contains('recovery_pending'));
        expect(_snapshot(root), interrupted);

        final settled = await _invoke(root, [
          'project',
          'recover',
          '--resume',
          '--transaction',
          _transactionId,
        ]);
        expect(settled.code, 0, reason: settled.output);
        expect(
          _read(root, _updatedPath),
          committed ? 'const first = "later user edit";\n' : _original,
        );
        expect(
          File.fromUri(root.uri.resolve(_createdPath)).existsSync(),
          committed,
        );
        final finalStatus = await _invoke(root, ['project', 'recover']);
        expect(finalStatus.code, 0, reason: finalStatus.output);
        expect(finalStatus.json['pendingTransactionIds'], isEmpty);
      });
    }
  }, skip: Abi.current() != Abi.macosArm64);

  test(
    'recovery lists an edited postimage and leaves the record untouched',
    () async {
      final root = _fixture();
      _write(root, _updatedPath, _original);
      await _interruptAt(root, ReviewedTransactionPhase.afterPublish);
      _write(root, _updatedPath, 'const first = "conflicting user edit";\n');
      final before = _snapshot(root);
      final refused = await _invoke(root, ['project', 'recover', '--resume']);
      expect(refused.code, 1, reason: refused.output);
      expect(refused.output, contains(_updatedPath));
      expect(_snapshot(root), before);
      final status = await _invoke(root, ['project', 'recover']);
      expect(status.json['pendingTransactionIds'], [_transactionId]);
    },
    skip: Abi.current() != Abi.macosArm64,
  );
}

Future<void> _holdTransaction(Directory root, String phaseName) =>
    GeneratedFileTransaction(
      rootDirectory: root.path,
      reviewedCheckpoint: (phase, _) async {
        if (phase.name != phaseName) return;
        stdout.writeln('paused');
        await stdout.flush();
        await stdin.drain<void>();
      },
    ).applyReviewed(
      const [
        PlannedFileWrite(
          relativePath: _updatedPath,
          content: _updated,
          allowOverwrite: true,
        ),
        PlannedFileWrite(relativePath: _createdPath, content: _created),
      ],
      transactionId: _transactionId,
      expectedSha256: {
        _updatedPath: sha256.convert(utf8.encode(_original)).toString(),
        _createdPath: null,
      },
    );

Future<void> _interruptAt(
  Directory root,
  ReviewedTransactionPhase phase,
) async {
  final packageConfig = (await Isolate.packageConfig)!;
  final child = await Process.start(Platform.executable, [
    '--packages=${packageConfig.toFilePath()}',
    File('test/project_impact_test.dart').absolute.path,
    'hold-reviewed-transaction',
    root.path,
    phase.name,
  ]);
  final errors = child.stderr.transform(utf8.decoder).join();
  try {
    final line = await child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 15));
    expect(line, 'paused');
    expect(child.kill(ProcessSignal.sigkill), isTrue);
    expect(await child.exitCode, -9, reason: await errors);
  } finally {
    child.kill(ProcessSignal.sigkill);
  }
}

Directory _fixture({ModuleSelection? selection}) {
  final created = Directory.systemTemp.createTempSync('vf_project_impact_');
  addTearDown(() => created.deleteSync(recursive: true));
  final root = Directory(created.resolveSymbolicLinksSync());
  final writes = ProjectGenerator(_context(root)).buildOverlayWrites(
    EnvironmentManifest.defaults(projectName: 'impact_fixture'),
    selection: selection ?? ModuleSelection(),
    platforms: const ['web'],
    existingPubspec: '''
name: impact_fixture
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^0.0.1
dev_dependencies:
  flutter_test:
    sdk: flutter
''',
  );
  for (final plan in writes) {
    _write(root, plan.relativePath, plan.content);
  }
  return root;
}

void _write(Directory root, String relative, String text) =>
    File.fromUri(root.uri.resolve(relative))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);

String _read(Directory root, String relative) =>
    File.fromUri(root.uri.resolve(relative)).readAsStringSync();

Map<String, String> _snapshot(Directory root) => {
  for (final entity in root.listSync(recursive: true, followLinks: false))
    entity.path.substring(root.path.length + 1): switch (entity) {
      File() => sha256.convert(entity.readAsBytesSync()).toString(),
      Link() => entity.targetSync(),
      _ => 'directory',
    },
};

CommandContext _context(
  Directory root, {
  void Function(String)? out,
  ProcessExecutor? run,
}) => CommandContext(
  workingDirectory: root.path,
  writeOut: out ?? (_) {},
  writeError: (_) {},
  directoryExists: (path) async => Directory(path).existsSync(),
  runProcess:
      run ??
      (
        executable,
        arguments, {
        required workingDirectory,
        required timeout,
      }) async =>
          throw StateError('Unexpected process: $executable $arguments'),
);

Future<({int code, String output, Map<String, Object?> json})> _invoke(
  Directory root,
  List<String> args, {
  ProcessExecutor? run,
}) async {
  final output = StringBuffer();
  final code = await runVf([
    ...args,
    '--json',
  ], context: _context(root, out: output.writeln, run: run));
  final text = output.toString();
  return (
    code: code,
    output: text,
    json: jsonDecode(text) as Map<String, Object?>,
  );
}

const _planPath = 'reviewed-plan.json';

Map<String, Object?> _impact(Map<String, Object?> json) =>
    json['impact'] as Map<String, Object?>? ?? json;

Future<Map<String, Object?>> _preview(Directory root, List<String> args) async {
  final before = _snapshot(root);
  final result = await _invoke(root, args);
  expect(result.code, 0, reason: result.output);
  expect(result.json['planId'], isA<String>(), reason: result.output);
  expect(_snapshot(root), before);
  return result.json;
}

Future<({int code, String output, Map<String, Object?> json})> _apply(
  Directory root,
  Map<String, Object?> plan, {
  bool succeeds = true,
}) async {
  _write(root, _planPath, jsonEncode(plan));
  final result = await _invoke(root, [
    'plan',
    'apply',
    _planPath,
    '--approve',
    plan['planId']! as String,
  ]);
  if (succeeds) {
    expect(result.code, 0, reason: result.output);
    expect(result.json['fileOutcome'], 'committed');
  }
  return result;
}

Future<void> _generatePage(Directory root) async {
  final page = await _preview(root, [
    'generate',
    'page',
    'order_details',
    '--feature',
    'orders',
    '--path',
    '/orders/details',
    '--dry-run',
  ]);
  await _apply(root, page);
}

Future<Map<String, Object?>> _dependencyPlan(Directory root) async {
  _write(root, '.vf/generators/fixture.local-auth.yaml', '''
schemaVersion: 1
id: fixture.local-auth
inputs: {}
requiredCapabilities: []
targets: [web]
operations:
  - type: file.create
    path: lib/has_local_auth.dart
    template: 'const hasLocalAuth = true;'
  - type: dependency.propose
    package: local_auth
    constraint: '^3.0.0'
''');
  return _preview(root, ['generate', 'use', 'fixture.local-auth', '--dry-run']);
}

Future<String> _fakeStockFlutter() async {
  final directory = Directory.systemTemp.createTempSync('vf_resolver_sdk_');
  addTearDown(() => directory.deleteSync(recursive: true));
  final sdk = Directory(directory.resolveSymbolicLinksSync());
  for (final MapEntry(:key, :value) in {
    'bin/flutter': '',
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
    _write(sdk, key, value);
  }
  Link.fromUri(sdk.uri.resolve('bin/cache/dart-sdk/bin/dart'))
    ..parent.createSync(recursive: true)
    ..createSync(Platform.resolvedExecutable);
  final launcher = sdk.uri.resolve('bin/flutter').toFilePath();
  final permission = await Process.run('/bin/chmod', ['755', launcher]);
  expect(permission.exitCode, 0, reason: permission.stderr.toString());
  return launcher;
}
