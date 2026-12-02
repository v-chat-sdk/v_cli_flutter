import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/generator.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  test(
    'community commands disclose their actual access and arguments',
    () async {
      final root = _fixture();
      const access = {
        'generator list': 'read_only',
        'generator validate': 'read_only',
        'generator remove': 'project_write',
        'template info': 'read_only',
        'template add': 'project_write',
        'inspector list': 'read_only',
        'inspector info': 'read_only',
        'inspector add': 'project_write',
        'inspector remove': 'project_write',
        'adapter list': 'read_only',
        'adapter select': 'project_write',
        'generate adapter': 'project_write',
        'generate generator': 'project_write',
        'generate template': 'project_write',
        'generate recipe': 'project_write',
        'generate inspector': 'project_write',
      };
      for (final entry in access.entries) {
        final path = entry.key.split(' ');
        final result = await _invoke(root, ['commands', ...path, '--json']);
        expect(result.code, 0, reason: result.output);
        final command = (result.json['commands'] as List).single as Map;
        expect(command['path'], path);
        expect(command['access'], entry.value);
      }
      expect(_snapshot(root), isEmpty);
    },
  );

  test('removed plugin commands reject without writing', () async {
    final root = _fixture();
    for (final command in [
      ['plugin', 'list'],
      ['generate', 'plugin', 'example_plugin'],
    ]) {
      final result = await _invoke(root, [...command, '--json']);
      expect(result.code, 64, reason: result.output);
      expect(_snapshot(root), isEmpty);
    }
  });

  test('HTTP kit previews and selects the typed HTTP replacement', () async {
    final root = _managedFixture();
    final generation = await _preview(root, [
      'generate',
      'adapter',
      'vf_http',
      '--for',
      'http',
    ]);
    final explicitEngine = await _preview(root, [
      'generate',
      'adapter',
      'vf_http',
      '--for',
      'http',
      '--engine',
      'http',
    ]);
    expect(explicitEngine.json['effects'], generation.json['effects']);
    if (!_reviewedHost) return;
    await _applyPreview(root, generation);

    final files = _snapshot(root);
    const bundlePath = 'vf_http/bundle.json';
    final bundle = ExtensionBundle.parse(files[bundlePath]!);
    expect(bundle.kind, ExtensionKind.adapter);
    expect(bundle.package!.descriptor.provides.single.id, 'http');
    final package = bundle.files['pubspec.yaml']!;
    expect(package, contains('http: ^1.6.0'));
    expect(package, isNot(contains('vf_dio:')));
    expect(package, isNot(contains('vf_plugin_sdk:')));
    expect(bundle.files, contains('lib/src/package_http_client.dart'));
    expect(
      package,
      contains(
        'dev_dependencies:\n  test: ^1.32.0\n  vf_testing: ^0.1.0-dev.1\n',
      ),
    );
    expect(bundle.files['lib/vf_http.dart'], contains('vfHttpCapability'));
    expect(bundle.files['lib/vf_http.dart'], contains('ownsClient: true'));
    expect(bundle.files['lib/vf_http.dart'], contains('VfHttpTracePolicy'));
    expect(
      bundle.files['lib/src/package_http_client.dart'],
      contains('_traceResponse'),
    );
    expect(
      files['vf_http/test/http_conformance_test.dart'],
      allOf(
        contains("import 'package:vf_testing/http_loopback.dart';"),
        contains('verifyVfHttpClientConformance('),
      ),
    );

    final selection = await _preview(root, [
      'adapter',
      'select',
      'http',
      bundle.id,
      '--source',
      bundlePath,
    ]);
    await _applyPreview(root, selection);
    final after = _snapshot(root);
    expect(
      after['lib/framework/generated_extensions.dart'],
      contains('vf_http.dart'),
    );
    final runtime = jsonDecode(after['vf.extensions.json']!) as Map;
    expect(runtime['providers'], containsPair('http', bundle.id));
    expect(runtime['replacements'], containsPair(bundle.id, {'http': 'http'}));
    expect(
      after['vf_extensions/${bundle.id}/lib/src/package_http_client.dart'],
      bundle.files['lib/src/package_http_client.dart'],
    );
  });

  test('new independent inspectors use runtime-owned diagnostics', () async {
    final root = _fixture();
    final preview = await _preview(root, [
      'generate',
      'inspector',
      'example_inspector',
    ]);
    if (!_reviewedHost) return;
    await _applyPreview(root, preview);
    final files = _snapshot(root);
    final bundle = ExtensionBundle.parse(
      files['example_inspector/bundle.json']!,
    );
    expect(bundle.kind, ExtensionKind.inspector);
    expect(bundle.files['pubspec.yaml'], contains('vf_core: ^0.1.0-dev.1'));
    expect(bundle.files['pubspec.yaml'], isNot(contains('vf_plugin_sdk')));
    expect(
      bundle.files['lib/example_inspector.dart'],
      contains('context.own('),
    );
  });

  test('legacy runtime plugins block access with a migration remedy', () async {
    final root = _managedFixture();
    const id = 'team.legacy_plugin';
    _write(
      root,
      'vf.extensions.json',
      jsonEncode({
        'schemaVersion': 1,
        'installed': {
          id: jsonDecode(_runtimeBundle(id, 'legacy_plugin', kind: 'plugin')),
        },
        'providers': <String, String>{},
        'replacements': {id: <String, String>{}},
      }),
    );
    final before = _snapshot(root);
    for (final args in [
      ['adapter', 'list'],
      ['inspector', 'list'],
      ['config', 'show'],
    ]) {
      final result = await _invoke(root, [...args, '--json']);
      expect(result.code, 1, reason: result.output);
      expect(result.output, contains(id));
      expect(result.output, contains('vf plugin remove $id'));
      expect(_snapshot(root), before);
    }
  });

  test('an adapter with an unproved engine produces zero effects', () async {
    final root = _fixture();
    final result = await _invoke(root, [
      'generate',
      'adapter',
      'example_cache',
      '--for',
      'cache',
      '--engine',
      'unsupported_engine',
      '--dry-run',
      '--json',
    ]);
    expect(result.code, 1, reason: result.output);
    expect(result.json['status'], 'error');
    expect(_snapshot(root), isEmpty);
  });

  test(
    'artifact validation is inert and rejects unknown fields and digests',
    () async {
      final root = _fixture();
      const source = 'bundle.json';
      _write(root, source, jsonEncode(_recipeBundle()));
      final installedBytes = _snapshot(root);
      final valid = await _invoke(root, [
        'generator',
        'validate',
        source,
        '--json',
      ]);
      expect(valid.code, 0, reason: valid.output);
      expect(_snapshot(root), installedBytes);

      final wrongDigest = List.filled(64, '0').join();
      final tampered = await _invoke(root, [
        'generator',
        'validate',
        'sha256:$wrongDigest@$source',
        '--json',
      ]);
      expect(tampered.code, 1, reason: tampered.output);
      expect(_snapshot(root), installedBytes);

      _write(
        root,
        source,
        jsonEncode({
          ..._recipeBundle(),
          'hooks': ['start.sh'],
        }),
      );
      final invalidBytes = _snapshot(root);
      final invalid = await _invoke(root, [
        'generator',
        'validate',
        source,
        '--json',
      ]);
      expect(invalid.code, 1, reason: invalid.output);
      expect(_snapshot(root), invalidBytes);
    },
  );

  test('explicit approval rejects changed bundle bytes and preserves a legacy use plan', () async {
    final root = _managedFixture();
    const source = 'source/bundle.json';
    final descriptor = jsonEncode(_recipeBundle());
    _write(root, source, descriptor);
    final initial = _snapshot(root);

    final direct = await _invoke(root, ['generator', 'add', source, '--json']);
    expect(direct.code, 0, reason: direct.output);
    expect(direct.json['schemaVersion'], 2);
    expect(_snapshot(root), initial);

    final preview = await _preview(root, ['generator', 'add', source]);
    if (!_reviewedHost) return;
    _write(root, 'saved-plan.json', preview.output);
    _write(root, source, '$descriptor\n');
    final stale = _snapshot(root);
    final refusal = await _apply(root, preview);
    expect(refusal.code, 1, reason: refusal.output);
    expect(_snapshot(root), stale);

    _write(root, source, descriptor);
    final added = await _apply(root, preview);
    expect(added.code, 0, reason: added.output);
    expect(_snapshot(root)['.vf/generators/team.welcome.yaml'], _recipe);
    final generated = await _preview(root, [
      'generate',
      'use',
      'team.welcome',
      '--input',
      'name=paired',
    ]);
    expect(generated.json['schemaVersion'], 1);
    _write(root, 'saved-plan.json', generated.output);
    expect((await _apply(root, generated)).code, 0);

    const reuse = ['generate', 'use', 'team.welcome', '--input', 'name=second'];
    final localReuse = await _preview(root, reuse);
    final removal = await _preview(root, [
      'generator',
      'remove',
      'team.welcome',
    ]);
    _write(root, 'saved-plan.json', removal.output);
    expect((await _apply(root, removal)).code, 0);
    expect(
      _snapshot(root),
      isNot(contains('.vf/generators/team.welcome.yaml')),
    );
    expect(_snapshot(root)['lib/welcome_paired.dart'], contains('paired'));

    final digest = sha256.convert(utf8.encode(descriptor)).toString();
    final pinned = await _preview(root, [
      'generator',
      'add',
      'sha256:$digest@$source',
    ]);
    _write(root, 'saved-plan.json', pinned.output);
    expect((await _apply(root, pinned)).code, 0);
    expect(_snapshot(root)['.vf/generators/team.welcome.yaml'], _recipe);
    expect(_snapshot(root)['lib/welcome_paired.dart'], contains('paired'));
    final pinnedReuse = await _preview(root, reuse);
    expect(pinnedReuse.json, localReuse.json);
  });

  test(
    'a selected layout remains active across later connected edits',
    () async {
      final bundle = ExtensionBundle.parse(
        jsonEncode({
          'schemaVersion': 1,
          'contentVersion': 1,
          'id': 'team.area_starter',
          'kind': 'template',
          'layout': {'featureRoot': 'src/areas'},
          'targets': ['web'],
          'requiredCapabilities': [],
          'files': {
            'lib/src/areas/home/home_page.dart':
                'import "package:material_ui/material_ui.dart";\n'
                'Widget vfTemplateHome() => const Text("Independent home");\n',
          },
        }),
      );
      final root = _managedFixture(template: bundle);
      final before = _snapshot(root);
      expect(before['vf.template.json'], bundle.canonicalText);
      expect(
        before['lib/src/areas/home/home_page.dart'],
        contains('Independent home'),
      );
      expect(before['lib/framework/vf.dart'], contains('vfTemplateHome()'));
      final plan = await _preview(root, [
        'generate',
        'page',
        'inventory',
        '--path',
        '/inventory/:id',
        '--param',
        'path:id:int',
      ]);
      final effects = (plan.json['effects'] as List).map(
        (effect) => (effect as Map)['path'],
      );
      expect(effects, contains('lib/src/areas/inventory/inventory_page.dart'));
      expect(
        effects,
        isNot(contains('lib/features/inventory/inventory_page.dart')),
      );
      if (_reviewedHost) {
        _write(root, 'saved-plan.json', plan.output);
        final applied = await _apply(root, plan);
        expect(applied.code, 0, reason: applied.output);
        await _preview(root, [
          'config',
          'set',
          'environments.dev.log_level',
          'warning',
        ]);
      }

      final current = _snapshot(root);
      final removal = await _invoke(root, [
        'template',
        'remove',
        'team.area_starter',
        '--dry-run',
        '--json',
      ]);
      expect(removal.code, 1, reason: removal.output);
      expect(_snapshot(root), current);
    },
  );

  test(
    'adapter changes protect selected and referenced runtime packages',
    () async {
      final root = _managedFixture();
      const source = 'source/cache/bundle.json';
      _write(
        root,
        source,
        jsonEncode({
          'schemaVersion': 1,
          'contentVersion': 1,
          'id': 'team.cache',
          'kind': 'adapter',
          'package': {
            'name': 'team_cache',
            'version': '1.0.0',
            'library': 'lib/team_cache.dart',
            'factory': 'createCache',
            'descriptor': {
              'schemaVersion': 1,
              'providerId': 'team.cache',
              'targets': ['web'],
              'provides': [
                {'id': 'cache', 'bindingId': 'team.cache.binding'},
              ],
              'requiresCapabilities': [],
              'moduleDependencies': [],
              'routeIds': [],
              'bindingIds': ['team.cache.binding'],
            },
          },
          'files': {
            'pubspec.yaml': '''
name: team_cache
version: 1.0.0
environment:
  sdk: ^3.14.0
dependencies:
  vf_core: ^0.1.0-dev.1
''',
            'lib/team_cache.dart': 'const stageOnly = true;\n',
          },
        }),
      );
      final preview = await _preview(root, [
        'adapter',
        'select',
        'cache',
        'team.cache',
        '--source',
        source,
      ]);
      if (!_reviewedHost) return;
      _write(root, 'saved-plan.json', preview.output);
      final selected = await _apply(root, preview);
      expect(selected.code, 0, reason: selected.output);
      expect(selected.json['readiness'], 'pending_dependency_resolution');
      expect(
        _snapshot(root)['pubspec.yaml'],
        contains('vf_extensions/team.cache'),
      );
      expect(
        _snapshot(root)['lib/framework/generated_extensions.dart'],
        contains('package:team_cache/team_cache.dart'),
      );

      final active = _snapshot(root);
      final activeRemove = await _invoke(root, [
        'adapter',
        'remove',
        'team.cache',
        '--dry-run',
        '--json',
      ]);
      expect(activeRemove.code, 1, reason: activeRemove.output);
      expect(_snapshot(root), active);

      final restore = await _preview(root, [
        'adapter',
        'select',
        'cache',
        'cache',
      ]);
      _write(root, 'saved-plan.json', restore.output);
      final restored = await _apply(root, restore);
      expect(restored.code, 0, reason: restored.output);
      expect(
        _snapshot(root),
        isNot(contains('lib/framework/generated_extensions.dart')),
      );

      const userSource = 'lib/custom.dart';
      _write(
        root,
        userSource,
        "import 'package:team_cache/team_cache.dart';\n",
      );
      final retained = _snapshot(root);
      final referencedRemove = await _invoke(root, [
        'adapter',
        'remove',
        'team.cache',
        '--dry-run',
        '--json',
      ]);
      expect(referencedRemove.code, 1, reason: referencedRemove.output);
      expect(_snapshot(root), retained);

      _write(root, userSource, 'const preserve = true;\n');
      final removal = await _preview(root, ['adapter', 'remove', 'team.cache']);
      _write(root, 'saved-plan.json', removal.output);
      final removed = await _apply(root, removal);
      expect(removed.code, 0, reason: removed.output);
      expect(removed.json['readiness'], 'pending_dependency_resolution');
      final after = _snapshot(root);
      expect(
        after['pubspec.yaml'],
        isNot(contains('vf_extensions/team.cache')),
      );
      expect(after[userSource], 'const preserve = true;\n');
      expect(
        after,
        isNot(contains('vf_extensions/team.cache/lib/team_cache.dart')),
      );
      expect(after[source], retained[source]);
    },
  );

  test(
    'a new external cache can replace the selected external cache',
    () async {
      final root = _managedFixture(
        selection: ModuleSelection(exclude: ['cache']),
      );
      _write(
        root,
        'first/bundle.json',
        _runtimeBundle('team.first_cache', 'first_cache', adapter: true),
      );
      _write(
        root,
        'second/bundle.json',
        _runtimeBundle('team.second_cache', 'second_cache', adapter: true),
      );
      final first = await _preview(root, [
        'adapter',
        'select',
        'cache',
        'team.first_cache',
        '--source',
        'first/bundle.json',
      ]);
      if (!_reviewedHost) return;
      await _applyPreview(root, first);

      final second = await _preview(root, [
        'adapter',
        'select',
        'cache',
        'team.second_cache',
        '--source',
        'second/bundle.json',
      ]);
      await _applyPreview(root, second);
      final both = _snapshot(root);
      expect(
        both['lib/framework/generated_extensions.dart'],
        contains('package:second_cache/second_cache.dart'),
      );
      expect(
        both['lib/framework/generated_extensions.dart'],
        isNot(contains('package:first_cache/first_cache.dart')),
      );

      await _applyPreview(
        root,
        await _preview(root, ['adapter', 'remove', 'team.first_cache']),
      );
      final restored = await _preview(root, [
        'adapter',
        'select',
        'cache',
        'team.first_cache',
        '--source',
        'first/bundle.json',
      ]);
      await _applyPreview(root, restored);
      expect(
        _snapshot(root)['lib/framework/generated_extensions.dart'],
        contains('package:first_cache/first_cache.dart'),
      );
    },
  );

  test('extension checks refuse unregistered vendor content', () async {
    final root = _managedFixture();
    _write(
      root,
      'cache/bundle.json',
      _runtimeBundle('team.staged', 'team_staged', adapter: true),
    );
    const unexpected = 'vf_extensions/team.staged/hook/build.dart';
    _write(root, unexpected, '// Unreviewed fixture file.\n');
    final before = _snapshot(root);
    final invalid = await _invoke(root, [
      'adapter',
      'select',
      'cache',
      'team.staged',
      '--source',
      'cache/bundle.json',
      '--dry-run',
      '--json',
    ]);
    expect(invalid.code, 1, reason: invalid.output);
    expect(_snapshot(root), before);
  });

  test(
    'extension checks protect host package and official module identities',
    () async {
      final root = _managedFixture();
      for (final (id, package) in [
        ('storage.preferences', 'team_provider'),
        ('team.host_collision', 'extension_fixture'),
        ('team.official_engine', 'go_router'),
        ('team.official_http', 'vf_dio'),
      ]) {
        _write(root, 'candidate/bundle.json', _runtimeBundle(id, package));
        final before = _snapshot(root);
        final response = await _invoke(root, [
          'inspector',
          'add',
          'candidate/bundle.json',
          '--dry-run',
          '--json',
        ]);
        expect(response.code, 1, reason: response.output);
        expect(_snapshot(root), before);
      }
    },
  );

  test(
    'the inspector manager reads and removes a preexisting SDK inspector',
    () async {
      final root = _managedFixture();
      const source = 'inspector/bundle.json';
      _write(
        root,
        source,
        _runtimeBundle(
          'team.inspector',
          'team_inspector',
          legacyInspector: true,
        ),
      );
      final preview = await _preview(root, ['inspector', 'add', source]);
      if (!_reviewedHost) return;
      await _applyPreview(root, preview);
      expect(
        _snapshot(root)['lib/framework/generated_extensions.dart'],
        contains('package:team_inspector/team_inspector.dart'),
      );

      for (final args in [
        ['inspector', 'list'],
        ['inspector', 'info', 'team.inspector'],
      ]) {
        final result = await _invoke(root, [...args, '--json']);
        expect(result.code, 0, reason: result.output);
        expect(result.output, contains('team.inspector'));
      }
      final removal = await _preview(root, [
        'inspector',
        'remove',
        'team.inspector',
      ]);
      final operations = (removal.json['intent'] as Map)['operations'] as List;
      expect(
        operations.whereType<Map>().any(
          (op) => op['type'] == 'extension.remove' && op['kind'] == 'inspector',
        ),
        isTrue,
      );
      await _applyPreview(root, removal);
      final after = _snapshot(root);
      expect(after, isNot(contains('lib/framework/generated_extensions.dart')));
      expect(
        after,
        isNot(contains('vf_extensions/team.inspector/lib/team_inspector.dart')),
      );
      expect(after, contains(source));
    },
  );

  test(
    'legacy generator install and use reject a stale v2 companion',
    () async {
      final root = _managedFixture();
      const yaml = '.vf/generators/team.welcome.yaml';
      const companion = '.vf/generators/team.welcome.json';
      _write(root, 'local/generator.yaml', _recipe);
      final stale = ExtensionBundle.parse(
        jsonEncode({
          ..._recipeBundle(),
          'recipe': _recipe.replaceFirst('const welcome', 'const stale'),
        }),
      ).canonicalText;
      _write(root, companion, stale);
      final orphan = _snapshot(root);
      final installation = await _invoke(root, [
        'generator',
        'add',
        'local/generator.yaml',
        '--dry-run',
        '--json',
      ]);
      expect(installation.code, 1, reason: installation.output);
      expect(_snapshot(root), orphan);

      _write(root, yaml, _recipe);
      final mismatched = _snapshot(root);
      final use = await _invoke(root, [
        'generate',
        'use',
        'team.welcome',
        '--input',
        'name=current',
        '--dry-run',
        '--json',
      ]);
      expect(use.code, 1, reason: use.output);
      expect(_snapshot(root), mismatched);

      _write(
        root,
        companion,
        ExtensionBundle.parse(jsonEncode(_recipeBundle())).canonicalText,
      );
      final matched = await _preview(root, [
        'generate',
        'use',
        'team.welcome',
        '--input',
        'name=current',
      ]);
      expect(matched.json['schemaVersion'], 1);
    },
  );

  test(
    'read-only provider inspection reports malformed local Pub metadata',
    () async {
      final root = _managedFixture();
      const bundle = 'diagnostic/bundle.json';
      _write(
        root,
        bundle,
        _runtimeBundle('team.diagnostics', 'team_diagnostics'),
      );
      final preview = await _preview(root, ['inspector', 'add', bundle]);
      if (!_reviewedHost) return;
      await _applyPreview(root, preview);

      const graph = '.dart_tool/package_graph.json';
      _write(root, graph, 'Invalid JSON');
      final before = _snapshot(root);
      for (final path in [
        ['config', 'show'],
        ['capability', 'list'],
      ]) {
        final response = await _invoke(root, [...path, '--json']);
        expect(response.code, 0, reason: response.output);
        expect(
          (response.json['providerResolution'] as Map)['status'],
          'dangling',
        );
        expect(response.output, contains(graph));
      }
      final validation = await _invoke(root, ['config', 'validate', '--json']);
      expect(validation.code, 1, reason: validation.output);
      expect((validation.json['error'] as Map)['path'], graph);
      final mutation = await _invoke(root, [
        'inspector',
        'remove',
        'team.diagnostics',
        '--dry-run',
        '--json',
      ]);
      expect(mutation.code, 1, reason: mutation.output);
      expect(_snapshot(root), before);
    },
  );

  test('an absent template pin reports its project context', () async {
    final root = _managedFixture();
    final before = _snapshot(root);
    final result = await _invoke(root, [
      'create',
      'fixture_child',
      '--template',
      'team.missing',
      '--platforms',
      'web',
      '--dry-run',
      '--json',
    ]);
    expect(result.code, 64, reason: result.output);
    expect(
      result.json['message'],
      contains('Template "team.missing" is not installed'),
    );
    expect(_snapshot(root), before);
  });

  test(
    'closed machine mode never consumes an installed recipe prompt',
    () async {
      final root = _managedFixture();
      _write(root, '.vf/generators/team.welcome.yaml', _recipe);
      final before = _snapshot(root);
      final invocation = await _invoke(root, [
        'generate',
        'use',
        'team.welcome',
        '--interactive',
        '--dry-run',
        '--json',
      ]);
      expect(invocation.code, 64, reason: invocation.output);
      expect(_snapshot(root), before);
    },
  );
}

const _recipe = '''
schemaVersion: 1
id: team.welcome
inputs:
  name:
    type: identifier
requiredCapabilities: []
targets: [web]
operations:
  - type: file.create
    path: 'lib/welcome_{{name}}.dart'
    template: 'const welcome = "{{name}}";'
''';

Map<String, Object> _recipeBundle() => {
  'schemaVersion': 1,
  'contentVersion': 1,
  'id': 'team.welcome',
  'kind': 'generator',
  'recipe': _recipe,
};

final _reviewedHost = Abi.current() == Abi.macosArm64;

Directory _fixture() {
  final temporary = Directory.systemTemp.createTempSync('vf_extensions_test_');
  addTearDown(() => temporary.deleteSync(recursive: true));
  return Directory(temporary.resolveSymbolicLinksSync());
}

Directory _managedFixture({
  ExtensionBundle? template,
  ModuleSelection? selection,
}) {
  final root = _fixture();
  final writes = ProjectGenerator(_context(root)).buildOverlayWrites(
    EnvironmentManifest.defaults(projectName: 'extension_fixture'),
    selection: selection ?? ModuleSelection(),
    platforms: const ['web'],
    template: template,
    existingPubspec: '''
name: extension_fixture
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

void _write(Directory root, String path, String content) {
  final file = File.fromUri(root.uri.resolve(path));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

Map<String, String> _snapshot(Directory root) => {
  for (final file in root.listSync(recursive: true).whereType<File>())
    file.path.substring(root.path.length + 1): file.readAsStringSync(),
};

typedef _Invocation = ({int code, String output, Map<String, Object?> json});

Future<_Invocation> _invoke(Directory root, List<String> args) async {
  final output = StringBuffer();
  final code = await runVf(args, context: _context(root, output.writeln));
  final source = output.toString();
  return (
    code: code,
    output: source,
    json: jsonDecode(source) as Map<String, Object?>,
  );
}

CommandContext _context(Directory root, [void Function(String)? writeOut]) =>
    CommandContext(
      workingDirectory: root.path,
      writeOut: writeOut ?? (_) {},
      writeError: (_) {},
      directoryExists: (path) async => Directory(path).existsSync(),
      runProcess: (
        executable,
        arguments, {
        required workingDirectory,
        required timeout,
      }) async => throw StateError('Inert command launched $executable.'),
    );

Future<_Invocation> _preview(Directory root, List<String> args) async {
  final before = _snapshot(root);
  final result = await _invoke(root, [...args, '--dry-run', '--json']);
  expect(result.code, 0, reason: result.output);
  expect(_snapshot(root), before);
  return result;
}

Future<_Invocation> _apply(Directory root, _Invocation preview) =>
    _invoke(root, [
      'plan',
      'apply',
      'saved-plan.json',
      '--approve',
      preview.json['planId']! as String,
      '--json',
    ]);

String _runtimeBundle(
  String id,
  String package, {
  bool adapter = false,
  String? kind,
  bool legacyInspector = false,
}) => jsonEncode({
  'schemaVersion': 1,
  'contentVersion': 1,
  'id': id,
  'kind': kind ?? (adapter ? 'adapter' : 'inspector'),
  'package': {
    'name': package,
    'version': '1.0.0',
    'library': 'lib/$package.dart',
    'factory': 'createExtension',
    'descriptor': {
      'schemaVersion': 1,
      'providerId': id,
      'targets': ['web'],
      'provides': [
        if (adapter) {'id': 'cache', 'bindingId': '$id.cache'},
      ],
      'requiresCapabilities': [],
      'moduleDependencies': [],
      'routeIds': [],
      'bindingIds': [if (adapter) '$id.cache'],
    },
  },
  'files': {
    'pubspec.yaml':
        'name: $package\nversion: 1.0.0\n'
        'environment:\n  sdk: ^3.14.0\n'
        'dependencies:\n  vf_core: ^0.1.0-dev.1\n'
        '${legacyInspector ? '  vf_plugin_sdk: ^0.0.1\n' : ''}',
    'lib/$package.dart': legacyInspector
        ? "import 'package:vf_plugin_sdk/vf_plugin_sdk.dart';\n"
        : 'const stageOnly = true;\n',
  },
});

Future<void> _applyPreview(Directory root, _Invocation preview) async {
  _write(root, 'saved-plan.json', preview.output);
  final applied = await _apply(root, preview);
  expect(applied.code, 0, reason: applied.output);
}
