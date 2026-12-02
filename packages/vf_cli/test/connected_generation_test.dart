import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/generated_file_transaction.dart';
import 'package:vf_cli/src/project/generation_plan.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

const _generatorId = 'acme.local_auth';
const _installedGenerator = '.vf/generators/acme.local_auth.yaml';
const _generatedRoutes = 'lib/framework/generated_routes.dart';
const _resolutionConfig = '.dart_tool/package_config.json';
const _resolutionGraph = '.dart_tool/package_graph.json';
const _packageConfigFixture = '{"configVersion":2,"packages":[]}';
const _about = 'lib/security/about.txt';
const _descriptor = r'''
schemaVersion: 1
id: acme.local_auth
inputs:
  feature: {type: identifier, default: security}
requiredCapabilities: []
targets: [web]
operations:
  - type: file.create
    path: 'lib/{{feature}}/about.txt'
    template: 'Fonction {{feature}} ✓'
  - type: dependency.propose
    package: local_auth
    constraint: '^3.0.0'
''';

final _hasReviewedHost = Abi.current() == Abi.macosArm64;

void main() {
  for (final version in [
    StarterSourceVersion.resolved,
    StarterSourceVersion.appearance,
    StarterSourceVersion.developerHelpers,
    StarterSourceVersion.observability,
    StarterSourceVersion.observabilityWithoutAppearance,
  ]) {
    test(
      '${version.name} starter stays valid through reviewed page generation',
      () async {
        final project = _createProject(sourceVersion: version);
        final theme = _file(project, 'lib/utils/app_theme.dart');
        if (version.usesAppearance) {
          theme.writeAsStringSync(
            '\n// App customization.\n',
            mode: FileMode.append,
          );
        }
        final before = _snapshot(project);
        final preview = await _previewPage(project);
        expect(preview.code, 0, reason: preview.output);
        expect(_snapshot(project), before);

        _write(project, 'plan.json', preview.output);
        final applied = await _apply(
          project,
          _json(preview)['planId']! as String,
        );
        expect(applied.code, 0, reason: applied.output);
        expect(readProjectSettings(project).sourceVersion, version);
        if (version.usesAppearance) {
          expect(theme.readAsStringSync(), endsWith('// App customization.\n'));
        }
        expect(
          _file(project, _generatedRoutes).readAsStringSync(),
          contains('ProductsRoute.definition'),
        );

        final next = await _run(project, [
          'generate',
          'page',
          'cart',
          '--dry-run',
          '--json',
        ]);
        expect(next.code, 0, reason: next.output);
      },
      skip: !_hasReviewedHost,
    );
  }

  test(
    'async list preserves its route shape through reviewed generation',
    () async {
      final project = _createProject(
        sourceVersion: StarterSourceVersion.observability,
      );
      final preview = await _run(project, [
        'generate',
        'page',
        'products',
        '--pattern',
        'async-list',
        '--dry-run',
        '--json',
      ]);
      expect(preview.code, 0, reason: preview.output);
      _write(project, 'plan.json', preview.output);
      final applied = await _apply(
        project,
        _json(preview)['planId']! as String,
      );
      expect(applied.code, 0, reason: applied.output);
      expect(
        _file(
          project,
          'lib/features/products/products_controller.dart',
        ).readAsStringSync(),
        contains('ownedAsyncState'),
      );
      expect(
        _file(project, _generatedRoutes).readAsStringSync(),
        contains('async-list'),
      );
      final impact = await _run(project, [
        'project',
        'impact',
        'page',
        'products',
        '--new-name',
        'inventory',
        '--json',
      ]);
      expect(impact.code, 0, reason: impact.output);
      final report = _json(impact);
      final details = report['impact'] as Map<String, Object?>? ?? report;
      expect(details['canApply'], isTrue, reason: impact.output);
      final next = await _run(project, [
        'generate',
        'page',
        'cart',
        '--dry-run',
        '--json',
      ]);
      expect(next.code, 0, reason: next.output);
    },
    skip: !_hasReviewedHost,
  );

  test('feedback utility is additive and optional', () async {
    final project = _createProject();
    const path = 'lib/utils/app_feedback.dart';
    final preview = await _run(project, [
      'generate',
      'feedback',
      '--dry-run',
      '--json',
    ]);
    expect(preview.code, 0, reason: preview.output);
    expect(_file(project, path).existsSync(), isFalse);
    _write(project, 'plan.json', preview.output);
    final applied = await _apply(project, _json(preview)['planId']! as String);
    expect(applied.code, 0, reason: applied.output);
    expect(
      _file(project, path).readAsStringSync(),
      contains('VfScopedPresentation'),
    );
  }, skip: !_hasReviewedHost);

  test(
    'page preview is deterministic and leaves every project byte alone',
    () async {
      final project = _createProject();
      final before = _snapshot(project);
      const args = ['generate', 'page', 'products', '--dry-run', '--json'];

      final first = await _run(project, args);
      final second = await _run(project, args);

      expect(first.code, 0, reason: first.errors);
      expect(first.errors, isEmpty);
      expect(first.output, second.output);
      expect(second.code, 0, reason: second.errors);
      final plan = _json(first);
      expect(plan['schemaVersion'], 1);
      expect(plan['planId'], matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(plan['realizedDigest'], matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(plan['planId'], isNot(plan['realizedDigest']));
      final effects = _effects(plan);
      final intent = plan['intent']! as Map<String, Object?>;
      final authorized = (intent['authorizedEffects']! as List)
          .cast<Map<String, Object?>>();
      expect(authorized, [
        for (final effect in effects)
          {
            'path': effect['path'],
            'expectedSha256': effect['beforeSha256'],
            'postimageSha256': effect['afterSha256'],
          },
      ]);
      final routes = effects.singleWhere(
        (effect) => effect['path'] == _generatedRoutes,
      );
      expect(
        routes['beforeSha256'],
        sha256
            .convert(_file(project, _generatedRoutes).readAsBytesSync())
            .toString(),
      );
      expect(
        routes['afterSha256'],
        sha256.convert(utf8.encode(routes['content']! as String)).toString(),
      );
      expect(_snapshot(project), before);
    },
  );

  test(
    'page preview refuses a generated starter with unverifiable wiring',
    () async {
      final project = _createProject();
      final main = _file(project, 'lib/main.dart');
      main.writeAsStringSync(
        '\n// A developer changed the starter.\n',
        mode: FileMode.append,
      );
      final before = _snapshot(project);

      final result = await _run(project, [
        'generate',
        'page',
        'products',
        '--dry-run',
        '--json',
      ]);

      expect(result.code, isNonZero);
      expect('${result.output}${result.errors}', contains('lib/main.dart'));
      expect(_snapshot(project), before);
    },
  );

  test(
    'a matching edited hash does not make a handwritten starter provable',
    () async {
      final project = _createProject();
      final main = _file(project, 'lib/main.dart');
      main.writeAsStringSync(
        '\n// A developer changed the startup source.\n',
        mode: FileMode.append,
      );
      final selection = _file(project, 'vf.selection.json');
      final source = selection.readAsStringSync();
      final descriptor = jsonDecode(source) as Map<String, Object?>;
      final hashes = descriptor['starterSha256']! as Map<String, Object?>;
      final originalHash = hashes['lib/main.dart']! as String;
      final alteredHash = sha256.convert(main.readAsBytesSync()).toString();
      expect(alteredHash, isNot(originalHash));
      selection.writeAsStringSync(
        source.replaceFirst(originalHash, alteredHash),
      );
      final before = _snapshot(project);

      final result = await _run(project, [
        'generate',
        'page',
        'products',
        '--dry-run',
        '--json',
      ]);

      expect(result.code, isNonZero);
      expect(_json(result)['status'], 'error');
      expect(_snapshot(project), before);
    },
  );

  test(
    'connected preview fails with a capability error on a minimal starter',
    () async {
      final project = _createProject(minimal: true);
      final before = _snapshot(project);

      final result = await _run(project, [
        'generate',
        'page',
        'products',
        '--dry-run',
        '--json',
      ]);

      expect(result.code, isNonZero);
      expect(_json(result)['status'], 'error');
      expect(result.output.toLowerCase(), contains('capabilit'));
      expect(_snapshot(project), before);
    },
  );

  test('generator install preview and scope checks are inert', () async {
    final project = _createProject();
    _write(project, 'bundle/generator.yaml', _descriptor);
    final before = _snapshot(project);
    final result = await _run(project, [
      'generator',
      'add',
      './bundle',
      '--dry-run',
      '--json',
    ]);
    expect(result.code, 0, reason: result.output + result.errors);
    expect(_json(result)['dryRun'], isTrue);
    expect(_json(result)['id'], _generatorId);
    expect(_snapshot(project), before);
  });

  test(
    'path, Git and overrides cannot replace declared managed providers',
    () async {
      for (final alteredSource in [
        'path',
        'git',
        'dependency_overrides',
        'pubspec_overrides.yaml',
        'pubspec.lock',
      ]) {
        final project = _createProject();
        final pubspec = _file(project, 'pubspec.yaml').readAsStringSync();
        switch (alteredSource) {
          case 'path':
            _write(
              project,
              'pubspec.yaml',
              pubspec.replaceFirst(
                'v_cli_flutter: ^0.1.0-dev.1',
                'v_cli_flutter: {path: ../fork}',
              ),
            );
          case 'git':
            _write(
              project,
              'pubspec.yaml',
              pubspec.replaceFirst(
                'v_cli_flutter: ^0.1.0-dev.1',
                'v_cli_flutter: {git: https://example.test/fork.git}',
              ),
            );
          case 'dependency_overrides':
            _write(
              project,
              'pubspec.yaml',
              '$pubspec\ndependency_overrides:\n  vf_state: {path: ../fork}\n',
            );
          case 'pubspec_overrides.yaml':
            _write(
              project,
              'pubspec_overrides.yaml',
              'dependency_overrides:\n  vf_state: {path: ../fork}\n',
            );
          case 'pubspec.lock':
            _write(
              project,
              'pubspec.lock',
              'packages:\n  vf_state: {source: path, description: ../fork}\n',
            );
        }
        final before = _snapshot(project);
        final result = await _run(project, [
          'generate',
          'page',
          'products',
          '--dry-run',
          '--json',
        ]);
        expect(result.code, isNonZero, reason: alteredSource);
        expect(_json(result)['status'], 'error');
        expect(_snapshot(project), before);
      }
    },
  );

  test('connected generation uses the resolved local VF workspace', () async {
    final (workspace, project) = _createWorkspaceProject();
    final before = _snapshot(workspace);
    final preview = await _previewPage(project);
    expect(preview.code, 0, reason: preview.output);
    expect(_snapshot(workspace), before);
    final plan = _json(preview);
    expect(
      _effects(plan).map((effect) => effect['path']),
      contains('lib/features/products/products_page.dart'),
    );
    if (_hasReviewedHost) {
      _write(project, 'plan.json', preview.output);
      final applied = await _apply(project, plan['planId']! as String);
      expect(applied.code, 0, reason: applied.output + applied.errors);
      expect(
        _file(project, 'lib/features/products/products_page.dart').existsSync(),
        isTrue,
      );
    }
  });

  test(
    'a workspace provider mapping and override must stay eligible',
    () async {
      final (workspace, project) = _createWorkspaceProject();
      final config = _file(workspace, _resolutionConfig).readAsStringSync();
      _write(
        workspace,
        _resolutionConfig,
        config.replaceFirst('../packages/vf_state', '../packages/vf_router'),
      );
      expect((await _previewPage(project)).code, isNonZero);
      _write(workspace, _resolutionConfig, config);
      _write(
        workspace,
        'packages/vf_router/pubspec_overrides.yaml',
        'dependency_overrides:\n  vf_state: {path: ../other}\n',
      );
      expect((await _previewPage(project)).code, isNonZero);
    },
  );

  test('saved plans bind the workspace inputs before applying', () async {
    final (workspace, project) = _createWorkspaceProject();
    final preview = await _previewPage(project);
    expect(preview.code, 0, reason: preview.output);
    _write(project, 'plan.json', preview.output);
    final manifest = _file(workspace, 'pubspec.yaml');
    manifest.writeAsStringSync('\n# Edited workspace\n', mode: FileMode.append);
    final newPreview = await _previewPage(project);
    expect(newPreview.code, 0, reason: newPreview.output);
    expect(_json(newPreview)['planId'], isNot(_json(preview)['planId']));
    final before = _snapshot(workspace);
    final outcome = await _apply(project, _json(preview)['planId']! as String);
    expect(outcome.code, isNonZero);
    expect(_snapshot(workspace), before);
  }, skip: !_hasReviewedHost);

  test(
    'workspace changes during publication roll back generated files',
    () async {
      final (workspace, project) = _createWorkspaceProject();
      final preview = await _previewPage(project);
      expect(preview.code, 0, reason: preview.output);
      _write(project, 'plan.json', preview.output);
      final plan = GenerationPlan.reviewed(
        project,
        'plan.json',
        _json(preview)['planId']! as String,
      );
      final routes = _file(project, _generatedRoutes).readAsStringSync();
      var changed = false;
      final transaction = GeneratedFileTransaction(
        rootDirectory: project.path,
        reviewedCheckpoint: (phase, _) async {
          if (phase == ReviewedTransactionPhase.afterPublish && !changed) {
            changed = true;
            _file(workspace, 'pubspec.yaml').writeAsStringSync(
              '\n# Independent workspace edit\n',
              mode: FileMode.append,
            );
          }
        },
      );
      await expectLater(
        transaction.applyReviewed(
          plan.writes,
          transactionId: plan.id,
          expectedSha256: plan.expectedSha256,
          expectedWitnessSha256: plan.expectedWitnessSha256,
          recheckWorkspaceResolution: plan.recheckWorkspaceResolution,
        ),
        throwsA(
          isA<TransactionException>().having(
            (error) => error.rolledBack,
            'rolledBack',
            isTrue,
          ),
        ),
      );
      expect(_file(project, _generatedRoutes).readAsStringSync(), routes);
      expect(
        _file(project, 'lib/features/products/products_page.dart').existsSync(),
        isFalse,
      );
      expect(
        _file(workspace, 'pubspec.yaml').readAsStringSync(),
        contains('Independent workspace edit'),
      );
    },
    skip: !_hasReviewedHost,
  );

  test(
    'workspace generation can publish a reviewed app dependency proposal',
    () async {
      final (_, project) = _createWorkspaceProject();
      await _installGenerator(project);
      final planId = await _saveLocalPlan(project);
      final applied = await _apply(project, planId);
      expect(applied.code, 0, reason: applied.output + applied.errors);
      expect(
        _file(project, 'pubspec.yaml').readAsStringSync(),
        contains('local_auth: "^3.0.0"'),
      );
    },
    skip: !_hasReviewedHost,
  );

  test(
    'resolved provider lock must contain every selected hosted package',
    () async {
      final project = _createProject();
      _write(project, _resolutionConfig, _packageConfigFixture);
      _write(project, 'pubspec.lock', _hostedProviderLock(omit: {'vf_state'}));
      final before = _snapshot(project);
      final preview = await _previewPage(project);

      expect(preview.code, isNonZero);
      expect(_json(preview)['message'], contains('vf_state'));
      expect(_snapshot(project), before);
    },
  );

  test(
    'resolution markers require a complete lock even when missing or empty',
    () async {
      for (final marker in [_resolutionConfig, _resolutionGraph]) {
        for (final lock in [null, '{"packages":{}}']) {
          final project = _createProject();
          _write(project, marker, _packageConfigFixture);
          if (lock != null) _write(project, 'pubspec.lock', lock);
          final before = _snapshot(project);
          final preview = await _previewPage(project);

          expect(preview.code, isNonZero, reason: '$marker with lock: $lock');
          expect(_json(preview)['message'], contains('pubspec.lock'));
          expect(_snapshot(project), before);
        }
      }
    },
  );

  test(
    'a complete hosted lock is accepted and resolution sidecars are bound',
    () async {
      final project = _createProject();
      const graph = '{"roots":["connected_page_app"],"packages":[]}';
      _write(project, 'pubspec.lock', _hostedProviderLock());
      _write(project, _resolutionConfig, _packageConfigFixture);
      _write(project, _resolutionGraph, graph);
      final before = _snapshot(project);
      final resolved = await _previewPage(project);
      expect(resolved.code, 0, reason: resolved.output + resolved.errors);
      final plan = _json(resolved);
      final intent = plan['intent']! as Map<String, Object?>;
      final witnesses = intent['witnessSha256']! as Map<String, Object?>;
      expect(
        witnesses[_resolutionConfig],
        sha256.convert(utf8.encode(_packageConfigFixture)).toString(),
      );
      expect(
        witnesses[_resolutionGraph],
        sha256.convert(utf8.encode(graph)).toString(),
      );
      expect(_snapshot(project), before);

      _file(project, _resolutionConfig).deleteSync();
      final withoutConfig = _snapshot(project);
      final inspected = await _previewPage(project);
      expect(inspected.code, 0, reason: inspected.output + inspected.errors);
      final changedPlan = _json(inspected);
      expect(changedPlan['planId'], isNot(plan['planId']));
      final changedIntent = changedPlan['intent']! as Map<String, Object?>;
      final changedWitnesses =
          changedIntent['witnessSha256']! as Map<String, Object?>;
      expect(changedWitnesses, containsPair(_resolutionConfig, null));
      expect(_snapshot(project), withoutConfig);
    },
  );

  test('apply refuses an approval after a resolution marker changes', () async {
    final project = _createProject();
    _write(project, 'pubspec.lock', _hostedProviderLock());
    _write(project, _resolutionConfig, _packageConfigFixture);
    final preview = await _previewPage(project);
    expect(preview.code, 0, reason: preview.output + preview.errors);
    _write(project, 'plan.json', preview.output);
    _write(project, _resolutionConfig, '$_packageConfigFixture ');
    final before = _snapshot(project);

    final applied = await _apply(project, _json(preview)['planId']! as String);

    expect(applied.code, isNonZero);
    expect(_json(applied)['message'], contains('stale'));
    expect(_snapshot(project), before);
  }, skip: !_hasReviewedHost);

  test('required capabilities must cover every selected target', () async {
    final project = _createProject();
    final source = _descriptor.replaceFirst(
      'requiredCapabilities: []',
      'requiredCapabilities: [storage.native_secure]',
    );
    _write(
      project,
      _installedGenerator,
      source.replaceFirst('targets: [web]', 'targets: [android, web]'),
    );
    final unsupportedBefore = _snapshot(project);
    final unsupported = await _previewLocal(project);
    expect(unsupported.code, isNonZero);
    expect(_json(unsupported)['message'], contains('unavailable on web'));
    expect(_snapshot(project), unsupportedBefore);

    _write(
      project,
      _installedGenerator,
      source.replaceFirst('targets: [web]', 'targets: [android, ios]'),
    );
    final supportedBefore = _snapshot(project);
    final supported = await _previewLocal(project);
    expect(supported.code, 0, reason: supported.output + supported.errors);
    final intent = _json(supported)['intent']! as Map<String, Object?>;
    expect(intent['targets'], ['android', 'ios']);
    expect(intent['unmatchedProjectTargets'], ['web']);
    expect(_snapshot(project), supportedBefore);
  });

  test(
    'local descriptor add and info lead to an inert input-normalized preview',
    () async {
      final project = _createProject();
      await _installGenerator(project);
      final info = await _run(project, [
        'generator',
        'info',
        'local_auth',
        '--json',
      ]);
      expect(info.code, 0, reason: info.errors);
      expect(info.output, contains(_generatorId));
      final before = _snapshot(project);

      final defaultInput = await _previewLocal(project);
      final explicitInput = await _previewLocal(
        project,
        inputs: ['feature=security'],
      );

      expect(
        defaultInput.code,
        0,
        reason: '${defaultInput.output}${defaultInput.errors}',
      );
      expect(defaultInput.errors, isEmpty);
      expect(explicitInput.code, 0, reason: explicitInput.errors);
      expect(explicitInput.output, defaultInput.output);
      final plan = _json(defaultInput);
      expect(plan['dependencyProposals'], isNotEmpty);
      final about = _effects(plan)
          .singleWhere((effect) => effect['path'] == _about);
      expect(about['beforeSha256'], isNull);
      expect(about['content'], 'Fonction security ✓');
      expect(
        about['afterSha256'],
        sha256.convert(utf8.encode('Fonction security ✓')).toString(),
      );
      expect(_snapshot(project), before);
    },
    skip: !_hasReviewedHost,
  );

  test(
    'unrecognized operations and executable hooks prevent registration',
    () async {
      final project = _createProject();
      for (final descriptor in [
        _descriptor.replaceFirst('file.create', 'process.run'),
        '${_descriptor}hooks: {after: [flutter]}\n',
      ]) {
        _write(project, 'generator.yaml', descriptor);
        final before = _snapshot(project);

        final result = await _run(project, [
          'generator',
          'add',
          './generator.yaml',
          '--dry-run',
          '--json',
        ]);

        expect(result.code, isNonZero);
        expect(_json(result)['status'], 'error');
        expect(_snapshot(project), before);
      }
    },
  );

  test(
    'typed input cannot escape the project or select a different file',
    () async {
      final project = _createProject();
      _write(project, _installedGenerator, _descriptor);
      final before = _snapshot(project);

      for (final value in ['../escape', 'foo/bar', r'foo\bar']) {
        final result = await _previewLocal(project, inputs: ['feature=$value']);
        expect(result.code, isNonZero, reason: value);
        expect(_json(result)['status'], 'error');
      }

      expect(_snapshot(project), before);
    },
  );

  test(
    'reviewed replay rejects altered bytes and the wrong approval ID',
    () async {
      final project = _createProject();
      _write(project, _installedGenerator, _descriptor);
      final preview = await _previewLocal(project);
      expect(preview.code, 0, reason: '${preview.output}${preview.errors}');
      final plan = _json(preview);
      final id = plan['planId']! as String;
      final effects = _effects(plan);
      final about = effects.singleWhere((effect) => effect['path'] == _about);
      about['content'] = 'These bytes were never approved.';
      about['afterSha256'] = sha256
          .convert(utf8.encode(about['content']! as String))
          .toString();
      _write(project, 'plan.json', jsonEncode(plan));
      var before = _snapshot(project);

      final tampered = await _apply(project, id);

      expect(tampered.code, isNonZero);
      expect(_json(tampered)['status'], 'error');
      expect(_snapshot(project), before);

      _write(project, 'plan.json', preview.output);
      before = _snapshot(project);
      final wrongApproval = await _apply(project, '0' * 64);
      expect(wrongApproval.code, isNonZero);
      expect(_json(wrongApproval)['status'], 'error');
      expect(_snapshot(project), before);
    },
    skip: !_hasReviewedHost,
  );

  test('reviewed replay rejects changed registered descriptor bytes', () async {
    final project = _createProject();
    _write(project, _installedGenerator, _descriptor);
    final id = await _saveLocalPlan(project);
    _file(project, _installedGenerator).writeAsStringSync(
      '\n# A different descriptor artifact, even with identical operations.\n',
      mode: FileMode.append,
    );
    final before = _snapshot(project);

    final result = await _apply(project, id);

    expect(result.code, isNonZero);
    expect(_json(result)['status'], 'error');
    expect(_snapshot(project), before);
  }, skip: !_hasReviewedHost);

  test(
    'apply reports a pending record before rebuilding a stale preview',
    () async {
      final project = _createProject();
      _write(project, _installedGenerator, _descriptor);
      final id = await _saveLocalPlan(project);
      final transactionId = 'a' * 64;
      Directory.fromUri(project.uri.resolve('.vf-transaction-$transactionId'))
          .createSync();
      _write(
        project,
        _about,
        'A partial publication invalidated the preimage.',
      );
      final before = _snapshot(project);

      final result = await _apply(project, id);

      expect(result.code, isNonZero);
      final report = _json(result);
      expect(report['fileOutcome'], 'recovery_pending');
      expect(report['pendingTransactionIds'], [transactionId]);
      expect(report['message'], contains(transactionId));
      expect(_snapshot(project), before);
    },
    skip: !_hasReviewedHost,
  );

  test(
    'reviewed replay preserves an unreviewed destination and other paths',
    () async {
      final project = _createProject();
      _write(project, _installedGenerator, _descriptor);
      final id = await _saveLocalPlan(project);
      _write(project, _about, 'A developer wrote this after preview.\n');
      final before = _snapshot(project);

      final result = await _apply(project, id);

      expect(result.code, isNonZero);
      expect(_json(result)['status'], 'error');
      expect(_snapshot(project), before);
    },
    skip: !_hasReviewedHost,
  );

  test(
    'an approval cannot be reused against a different project root',
    () async {
      final first = _createProject();
      final second = _createProject();
      _write(first, _installedGenerator, _descriptor);
      _write(second, _installedGenerator, _descriptor);
      final id = await _saveLocalPlan(first);
      _write(second, 'plan.json', _file(first, 'plan.json').readAsStringSync());
      final before = _snapshot(second);

      final result = await _apply(second, id);

      expect(result.code, isNonZero);
      expect(_json(result)['status'], 'error');
      expect(_snapshot(second), before);
    },
    skip: !_hasReviewedHost,
  );

  test('an intent cannot follow a symlink introduced after preview', () async {
    final project = _createProject();
    final outside = Directory.systemTemp.createTempSync('vf_outside_project_');
    addTearDown(() => outside.deleteSync(recursive: true));
    final external = _file(outside, 'about.txt')
      ..writeAsStringSync('Outside the project.');
    _write(project, _installedGenerator, _descriptor);
    final id = await _saveLocalPlan(project);
    Link.fromUri(project.uri.resolve('lib/security')).createSync(outside.path);
    final before = _snapshot(project);

    final result = await _apply(project, id);

    expect(result.code, isNonZero);
    expect(_json(result)['status'], 'error');
    expect(_snapshot(project), before);
    expect(external.readAsStringSync(), 'Outside the project.');
  }, skip: !_hasReviewedHost);

  test('reviewed replay writes the exact UTF-8 effects and leaves resolution pending', () async {
    final project = _createProject();
    await _installGenerator(project);
    final id = await _saveLocalPlan(project);
    final plan = jsonDecode(
      _file(project, 'plan.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final untouched = _file(project, 'lib/main.dart').readAsBytesSync();

    final result = await _apply(project, id);

    expect(result.code, 0, reason: '${result.output}${result.errors}');
    final report = _json(result);
    expect(report['planId'], id);
    expect(report['fileOutcome'], 'committed');
    expect(report['readiness'], 'pending_dependency_resolution');
    final effects = _effects(plan);
    expect(
      report['generatedFiles'],
      unorderedEquals(effects.map((effect) => effect['path'])),
    );
    for (final effect in effects) {
      final file = _file(project, effect['path']! as String);
      expect(file.readAsBytesSync(), utf8.encode(effect['content']! as String));
    }
    expect(
      _file(project, 'pubspec.yaml').readAsStringSync(),
      contains('local_auth:'),
    );
    expect(_file(project, 'pubspec.lock').existsSync(), isFalse);
    expect(_file(project, 'lib/main.dart').readAsBytesSync(), untouched);
  }, skip: !_hasReviewedHost);

  test('connected apply registers once and a duplicate route shape fails before writes', () async {
    final project = _createProject();
    _write(project, 'lib/features/catalog/README.md', 'Existing feature.\n');
    final preview = await _run(project, [
      'generate',
      'page',
      'product-details',
      '--feature',
      'catalog',
      '--path',
      '/products/:id',
      '--dry-run',
      '--json',
    ]);
    expect(preview.code, 0, reason: '${preview.output}${preview.errors}');
    final plan = _json(preview);
    _write(project, 'plan.json', preview.output);

    final applied = await _apply(project, plan['planId']! as String);

    expect(applied.code, 0, reason: '${applied.output}${applied.errors}');
    expect(_json(applied)['fileOutcome'], 'committed');
    final routes = _file(project, _generatedRoutes).readAsStringSync();
    expect(routes, contains('product_details'));
    expect(
      _effects(plan).map((effect) => effect['content']).whereType<String>(),
      contains(
        allOf(contains('VfRouteDefinition.typed'), contains('/products/:id')),
      ),
    );
    expect(
      _file(project, 'lib/features/catalog/README.md').readAsStringSync(),
      'Existing feature.\n',
    );
    final before = _snapshot(project);

    for (final path in ['/products/:sku', '/products/new']) {
      final duplicate = await _run(project, [
        'generate',
        'page',
        'different',
        '--path',
        path,
        '--dry-run',
        '--json',
      ]);
      expect(duplicate.code, isNonZero, reason: path);
      expect(_json(duplicate)['status'], 'error');
    }
    expect(_snapshot(project), before);
  }, skip: !_hasReviewedHost);
}

Future<void> _installGenerator(Directory project) async {
  _write(project, 'bundle/generator.yaml', _descriptor);
  final result = await _run(project, [
    'generator',
    'add',
    './bundle',
    '--json',
  ]);
  expect(result.code, 0, reason: '${result.output}${result.errors}');
  expect(result.errors, isEmpty);
  expect(_file(project, _installedGenerator).readAsStringSync(), _descriptor);
}

String _hostedProviderLock({Set<String> omit = const {}}) => jsonEncode({
  'packages': {
    for (final name in ModuleSelection().planningPackages)
      if (!omit.contains(name))
        name: {
          'description': {
            'name': name,
            'sha256': 'a' * 64,
            'url': 'https://pub.dev',
          },
          'source': 'hosted',
          'version': '0.1.0-dev.1',
        },
  },
});

Future<_CliResult> _previewPage(Directory project) =>
    _run(project, ['generate', 'page', 'products', '--dry-run', '--json']);

Future<_CliResult> _previewLocal(
  Directory project, {
  List<String> inputs = const [],
}) => _run(project, [
  'generate',
  'use',
  _generatorId,
  for (final input in inputs) ...['--input', input],
  '--dry-run',
  '--json',
]);

Future<String> _saveLocalPlan(Directory project) async {
  final preview = await _previewLocal(project);
  expect(preview.code, 0, reason: '${preview.output}${preview.errors}');
  _write(project, 'plan.json', preview.output);
  return _json(preview)['planId']! as String;
}

Future<_CliResult> _apply(Directory project, String id) =>
    _run(project, ['plan', 'apply', 'plan.json', '--approve', id, '--json']);

Map<String, Object?> _json(_CliResult result) =>
    jsonDecode(result.output) as Map<String, Object?>;

List<Map<String, Object?>> _effects(Map<String, Object?> plan) =>
    (plan['effects']! as List<Object?>).cast<Map<String, Object?>>();

Directory _createProject({
  bool minimal = false,
  Directory? directory,
  StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
}) {
  final project = directory ?? _temporaryProjectDirectory();
  final manifest = EnvironmentManifest.defaults(
    projectName: 'connected_page_app',
    minimal: minimal,
  );
  final overlay = ProjectGenerator(_context(project)).buildOverlayWrites(
    manifest,
    selection: ModuleSelection(minimal: minimal),
    sourceVersion: sourceVersion,
    existingPubspec: '''
name: connected_page_app
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^0.0.1
dev_dependencies:
  flutter_test:
    sdk: flutter
''',
    existingAndroidGradle: 'android {\n    buildTypes {\n    }\n}\n',
    existingAndroidManifest:
        '<manifest><application android:label="App" /></manifest>',
    existingIosInfoPlist: '<key>CFBundleDisplayName</key><string>App</string>',
    existingPbxproj: _xcodeAnchors(),
    hasExistingProfileXcconfig: true,
  );
  for (final write in overlay) {
    _write(project, write.relativePath, write.content);
  }
  return project;
}

Directory _temporaryProjectDirectory() {
  final temporary = Directory.systemTemp.createTempSync('vf_connected_page_');
  addTearDown(() => temporary.deleteSync(recursive: true));
  return Directory(temporary.resolveSymbolicLinksSync());
}

(Directory, Directory) _createWorkspaceProject() {
  final workspace = _temporaryProjectDirectory();
  final project = _createProject(
    directory: Directory.fromUri(workspace.uri.resolve('examples/app/'))
      ..createSync(recursive: true),
  );
  final appPubspec = _file(project, 'pubspec.yaml');
  appPubspec.writeAsStringSync(
    'resolution: workspace\n${appPubspec.readAsStringSync()}',
  );
  final providers = ModuleSelection().planningPackages
      .where((name) => name == 'v_cli_flutter' || name.startsWith('vf_'))
      .toSet();
  final members = {
    'connected_page_app': 'examples/app',
    for (final name in providers) name: 'packages/$name',
  };
  _write(
    workspace,
    'pubspec.yaml',
    [
      'name: workspace_fixture',
      'workspace:',
      for (final path in members.values) '  - $path',
    ].join('\n'),
  );
  for (final name in providers) {
    _write(
      workspace,
      'packages/$name/pubspec.yaml',
      'name: $name\nversion: 0.1.0-dev.1\nresolution: workspace\n',
    );
  }
  _write(workspace, 'pubspec.lock', _hostedProviderLock(omit: providers));
  _write(
    workspace,
    _resolutionConfig,
    jsonEncode({
      'configVersion': 2,
      'packages': [
        for (final entry in members.entries)
          {
            'name': entry.key,
            'rootUri': '../${entry.value}',
            'packageUri': 'lib/',
          },
      ],
    }),
  );
  _write(
    workspace,
    _resolutionGraph,
    jsonEncode({
      'configVersion': 1,
      'roots': members.keys.toList(),
      'packages': [
        for (final name in members.keys)
          {'name': name, 'version': '0.1.0-dev.1'},
      ],
    }),
  );
  return (workspace, project);
}

typedef _CliResult = ({int code, String output, String errors});

Future<_CliResult> _run(Directory project, List<String> arguments) async {
  final output = StringBuffer();
  final errors = StringBuffer();
  final code = await runVf(
    arguments,
    context: _context(
      project,
      writeOut: output.writeln,
      writeError: errors.writeln,
    ),
  );
  return (code: code, output: output.toString(), errors: errors.toString());
}

CommandContext _context(
  Directory project, {
  void Function(String)? writeOut,
  void Function(String)? writeError,
}) => CommandContext(
  workingDirectory: project.path,
  writeOut: writeOut ?? (_) {},
  writeError: writeError ?? (_) {},
  directoryExists: (path) async => Directory(path).existsSync(),
  runProcess: (
    executable,
    arguments, {
    required workingDirectory,
    required timeout,
  }) => throw StateError('Unexpected child process: $executable $arguments'),
);

File _file(Directory project, String path) =>
    File.fromUri(project.uri.resolve(path));

void _write(Directory project, String path, String content) {
  final file = _file(project, path)..createSync(recursive: true);
  file.writeAsStringSync(content);
}

Map<String, Object> _snapshot(Directory project) => {
  for (final entity in project.listSync(recursive: true, followLinks: false))
    entity.path.substring(project.path.length + 1): switch (entity) {
      File() => [entity.lastModifiedSync(), entity.readAsBytesSync()],
      Link() => entity.targetSync(),
      _ => 'directory',
    },
};

// Use the overlay's existing generated-workflow test anchors. No Flutter
// scaffold command is required to exercise the CLI planning boundary.
String _xcodeAnchors() => [
  '/* End PBXFileReference section */',
  '9740EEB11CF90186004384FC /* Flutter */ = {\nchildren = (\n\t\t\t\t);',
  for (final id in [
    '97C147031CF9000F007C117D',
    '249021D3217E4FDB00AE95B9',
    '97C147041CF9000F007C117D',
    '97C147061CF9000F007C117D',
    '249021D4217E4FDB00AE95B9',
    '97C147071CF9000F007C117D',
    '331C8088294A63A400263BE5',
    '331C808A294A63A400263BE5',
    '331C8089294A63A400263BE5',
  ])
    '\t\t$id /* Default */ = {\n\t\t\tname = Default;\n\t\t};',
  '/* End XCBuildConfiguration section */',
  for (final id in [
    '97C146E91CF9000F007C117D',
    '97C147051CF9000F007C117D',
    '331C8087294A63A400263BE5',
  ])
    '$id /* Default configurations */ = {\nbuildConfigurations = (\n\t\t\t);',
].join('\n');
