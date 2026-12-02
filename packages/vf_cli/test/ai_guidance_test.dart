import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/ai_guidance_generator.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/generation_plan.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

const _guidePaths = {
  'AGENTS.md',
  'docs/vf/usage.md',
  'docs/vf/architecture.md',
  '.agents/skills/vf-project/SKILL.md',
  'docs/vf/guide-manifest.json',
  'llms.txt',
};

void main() {
  test(
    'publishes guidance preview and check access in command discovery',
    () async {
      final root = _fixture();
      for (final (name, access) in [
        ('init', 'project_write'),
        ('check', 'read_only'),
      ]) {
        final result = await _invoke(root, ['commands', 'ai', name]);
        expect(result.code, 0, reason: result.text);
        final command = (result.json['commands'] as List).single as Map;
        expect(command['path'], ['ai', name]);
        expect(command['access'], access);
      }
      final before = _snapshot(root);
      final unknown = await _invoke(root, [
        'ai',
        'init',
        '--profile',
        'unknown',
      ]);
      expect(unknown.code, isNonZero);
      expect(unknown.json['planId'], isNull);
      expect(_snapshot(root), before);
    },
  );

  test(
    'uses explicit approval to install guidance and preserves edited AGENTS',
    () async {
      final root = _fixture();
      _write(
        root,
        'config/.env.local',
        'SECRET=synthetic-private-guidance-marker\n',
      );
      _write(root, 'docs/team.md', '# Team-owned documentation\n');
      final before = _snapshot(root);
      final first = await _invoke(root, ['ai', 'init', '--llms']);
      expect(first.code, 0, reason: first.text);
      expect(first.json['schemaVersion'], 2);
      expect(_snapshot(root), before);
      final second = await _invoke(root, ['ai', 'init', '--llms', '--dry-run']);
      expect(second.json, first.json, reason: second.text);

      _write(root, 'reviewed-guide.json', first.text);
      final applied = await _invoke(root, [
        'plan',
        'apply',
        'reviewed-guide.json',
        '--approve',
        first.json['planId']! as String,
      ]);
      expect(applied.code, 0, reason: applied.text);
      expect(applied.json['fileOutcome'], 'committed');
      final installed = _snapshot(root);
      expect(installed['AGENTS.md'], contains('`VPlatformFile`'));
      expect(installed['docs/vf/usage.md'], contains('v_platform: ^4.0.0'));
      expect(
        installed['docs/vf/usage.md'],
        contains('VPlatformFile.fromBytes'),
      );
      expect(installed['docs/vf/usage.md'], contains('VPlatformImageBuilder'));
      expect(
        installed['.agents/skills/vf-project/SKILL.md'],
        contains('`VPlatformImageBuilder`'),
      );
      expect(installed['pubspec.yaml'], before['pubspec.yaml']);
      for (final path in _guidePaths) {
        final bytes = File.fromUri(root.uri.resolve(path)).readAsStringSync();
        expect(bytes, isNotEmpty, reason: path);
        expect(bytes, isNot(contains('synthetic-private-guidance-marker')));
        expect(bytes, isNot(contains('https://dev-api.example.com')));
      }
      expect(_snapshot(root)['docs/team.md'], before['docs/team.md']);
      final check = await _invoke(root, ['ai', 'check']);
      expect(check.code, 0, reason: check.text);
      expect(check.json['current'], isTrue);
      expect(check.json['llms'], isTrue);
      expect(_snapshot(root), installed);

      _write(
        root,
        'AGENTS.md',
        '${installed['AGENTS.md']}\nDeveloper-owned edit.\n',
      );
      final edited = _snapshot(root);
      final drift = await _invoke(root, ['ai', 'check']);
      expect(drift.text, contains('AGENTS.md'));
      expect(drift.json['current'], isFalse);
      expect(
        drift.json['outputs'],
        contains(equals({'path': 'AGENTS.md', 'status': 'edited'})),
      );
      expect(drift.text, isNot(contains('Developer-owned edit.')));
      final update = await _invoke(root, ['ai', 'init']);
      expect(update.code, isNonZero);
      expect(update.text, contains('AGENTS.md'));
      expect(_snapshot(root), edited);

      final manifest = jsonDecode(
        edited['docs/vf/guide-manifest.json']!,
      ) as Map<String, Object?>;
      (manifest['outputs'] as Map<String, Object?>)['AGENTS.md'] = sha256
          .convert(utf8.encode(edited['AGENTS.md']!))
          .toString();
      _write(
        root,
        'docs/vf/guide-manifest.json',
        '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
      );
      final claimed = _snapshot(root);
      final forged = await _invoke(root, ['ai', 'check']);
      expect(
        forged.json['outputs'],
        contains(equals({'path': 'AGENTS.md', 'status': 'edited'})),
      );
      final refused = await _invoke(root, ['ai', 'init']);
      expect(refused.code, isNonZero);
      expect(_snapshot(root), claimed);
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test(
    'adopts legacy stock guidance and refreshes schema 1 guidance',
    () async {
      final root = _fixture();
      _write(
        root,
        'AGENTS.md',
        renderStockStarterAgents(
          EnvironmentManifest.defaults(projectName: 'guidance_fixture'),
          const ['web'],
          includeAppMedia: false,
        ),
      );

      Future<void> refresh() async {
        final preview = await _invoke(root, ['ai', 'init']);
        expect(preview.code, 0, reason: preview.text);
        _write(root, 'reviewed-guide.json', preview.text);
        final applied = await _invoke(root, [
          'plan',
          'apply',
          'reviewed-guide.json',
          '--approve',
          preview.json['planId']! as String,
        ]);
        expect(applied.code, 0, reason: applied.text);
      }

      await refresh();
      const proofPath = 'docs/vf/guide-manifest.json';
      final current = _snapshot(root);
      final proof = jsonDecode(current[proofPath]!) as Map<String, Object?>;
      expect(proof['schemaVersion'], 2);
      final facts = proof['facts']! as Map<String, Object?>;
      final legacy = renderAiGuidance((
        projectName: facts['projectName']! as String,
        composition: facts['composition']! as String,
        template: facts['template']! as String,
        profile: proof['profile']! as String,
        featureRoot: facts['featureRoot']! as String,
        defaultEnvironment: facts['defaultEnvironment']! as String,
        targets: (facts['targets']! as List).cast<String>(),
        environmentRoles: (facts['environmentRoles']! as Map)
            .cast<String, String>(),
        capabilityTargets: (facts['capabilityTargets']! as Map)
            .cast<String, List>()
            .map((name, values) => MapEntry(name, values.cast<String>())),
        commandSchema: (proof['commandSchema']! as List)
            .cast<Map<String, Object?>>(),
        llms: proof['llms']! as bool,
      ), includeAppMedia: false);
      final outputs = proof['outputs']! as Map<String, Object?>;
      for (final MapEntry(:key, :value) in legacy.entries) {
        _write(root, key, value);
        outputs[key] = sha256.convert(utf8.encode(value)).toString();
      }
      proof['schemaVersion'] = 1;
      _write(
        root,
        proofPath,
        '${const JsonEncoder.withIndent('  ').convert(proof)}\n',
      );

      final check = await _invoke(root, ['ai', 'check']);
      expect(check.json['current'], isFalse, reason: check.text);
      expect(
        check.json['outputs'],
        contains(equals({'path': 'AGENTS.md', 'status': 'stale'})),
      );
      await refresh();
      final refreshed = _snapshot(root);
      for (final path in [...legacy.keys, proofPath]) {
        expect(refreshed[path], current[path], reason: path);
      }
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test(
    'connected guidance names a test created by its reviewed workflow',
    () async {
      final root = _fixture();
      final generatedTests = <String>[];
      final steps = [
        ['ai', 'init'],
        [
          'generate',
          'page',
          'order_detail',
          '--feature',
          'orders',
          '--path',
          '/orders/:id',
          '--param',
          'path:id:int',
          '--param',
          'query:tab:String?',
        ],
        ['generate', 'controller', 'order_counter', '--feature', 'orders'],
      ];
      for (final (index, command) in steps.indexed) {
        final preview = await _invoke(root, [...command, '--dry-run']);
        expect(preview.code, 0, reason: preview.text);
        final planPath = 'guide-step-$index.json';
        _write(root, planPath, preview.text);
        final result = await _invoke(root, [
          'plan',
          'apply',
          planPath,
          '--approve',
          preview.json['planId']! as String,
        ]);
        expect(result.code, 0, reason: result.text);
        if (index > 0) {
          final intent = preview.json['intent'] as Map<String, Object?>;
          for (final effect
              in (intent['authorizedEffects'] as List).cast<Map>()) {
            final path = effect['path'] as String;
            if (path.endsWith('_test.dart')) generatedTests.add(path);
          }
        }
      }
      final generatedTest = generatedTests.singleWhere(
        (path) => path.endsWith('/order_counter_controller_test.dart'),
      );
      expect(
        File.fromUri(root.uri.resolve(generatedTest)).existsSync(),
        isTrue,
      );
      final usage = File.fromUri(root.uri.resolve('docs/vf/usage.md'))
          .readAsStringSync();
      expect(usage, contains('vf test $generatedTest'));
    },
    skip: Abi.current() != Abi.macosArm64,
  );

  test('a stale reviewed plan preserves new user files', () async {
    final root = _fixture();
    final plan = await _invoke(root, ['ai', 'init']);
    expect(plan.code, 0, reason: plan.text);
    _write(root, 'reviewed-guide.json', plan.text);
    _write(root, 'docs/vf/usage.md', '# New developer content\n');
    final before = _snapshot(root);
    final applied = await _invoke(root, [
      'plan',
      'apply',
      'reviewed-guide.json',
      '--approve',
      plan.json['planId']! as String,
    ]);
    expect(applied.code, isNonZero, reason: applied.text);
    expect(_snapshot(root), before);
  }, skip: Abi.current() != Abi.macosArm64);

  test('approved guidance binds the actual installed command schema', () async {
    final root = _fixture();
    final registry = await _invoke(root, ['commands']);
    final schema = (registry.json['commands'] as List)
        .cast<Map<String, Object?>>();
    final preview = await _invoke(root, ['ai', 'init']);
    expect(preview.code, 0, reason: preview.text);
    _write(root, 'reviewed-guide.json', preview.text);
    final before = _snapshot(root);
    final approval = preview.json['planId']! as String;
    expect(
      GenerationPlan.reviewed(
        root,
        'reviewed-guide.json',
        approval,
        aiCommandSchema: () => schema,
      ).id,
      approval,
    );
    final revised = [
      {
        ...schema.first,
        'description': 'Synthetic changed command description.',
      },
      ...schema.skip(1),
    ];
    expect(
      () => GenerationPlan.reviewed(
        root,
        'reviewed-guide.json',
        approval,
        aiCommandSchema: () => revised,
      ),
      throwsFormatException,
    );
    expect(_snapshot(root), before);
  }, skip: Abi.current() != Abi.macosArm64);

  test('guidance preview rejects an aliased destination without exposing its bytes', () async {
    final root = _fixture();
    _write(root, 'external.txt', 'synthetic-outside-guidance-marker\n');
    Directory.fromUri(root.uri.resolve('docs/vf/')).createSync(recursive: true);
    final link = Link.fromUri(root.uri.resolve('docs/vf/usage.md'))
      ..createSync(root.uri.resolve('external.txt').toFilePath());
    final before = _snapshot(root);
    final result = await _invoke(root, ['ai', 'init']);
    expect(result.code, isNonZero, reason: result.text);
    expect(result.text, isNot(contains('synthetic-outside-guidance-marker')));
    expect(link.existsSync(), isTrue);
    expect(_snapshot(root), before);
  }, skip: Platform.isWindows);
}

Directory _fixture() {
  final temporary = Directory.systemTemp.createTempSync('vf_guidance_test_');
  addTearDown(() => temporary.deleteSync(recursive: true));
  final root = Directory(temporary.resolveSymbolicLinksSync());
  final writes = ProjectGenerator(_context(root, (_) {})).buildOverlayWrites(
    EnvironmentManifest.defaults(projectName: 'guidance_fixture'),
    selection: ModuleSelection(),
    platforms: const ['web'],
    existingPubspec: '''
name: guidance_fixture
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^0.0.1
dev_dependencies:
  flutter_test:
    sdk: flutter
''',
  );
  for (final write in writes) {
    _write(root, write.relativePath, write.content);
  }
  return root;
}

void _write(Directory root, String relative, String content) {
  final file = File.fromUri(root.uri.resolve(relative));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

Map<String, String> _snapshot(Directory root) => {
  for (final file
      in root.listSync(recursive: true, followLinks: false).whereType<File>())
    file.path.substring(root.path.length + 1): file.readAsStringSync(),
};

CommandContext _context(
  Directory root,
  void Function(String) output,
) => CommandContext(
  workingDirectory: root.path,
  writeOut: output,
  writeError: (message) => fail('Machine command wrote to stderr: $message'),
  directoryExists: (path) async => Directory(path).existsSync(),
  runProcess: (_, _, {required workingDirectory, required timeout}) async =>
      fail(
        'Guidance must use the registered schema without spawning a process.',
      ),
);

Future<({int code, String text, Map<String, Object?> json})> _invoke(
  Directory root,
  List<String> args,
) async {
  final output = StringBuffer();
  final code = await runVf([
    ...args,
    '--json',
  ], context: _context(root, output.writeln));
  final text = output.toString();
  return (
    code: code,
    text: text,
    json: jsonDecode(text) as Map<String, Object?>,
  );
}
