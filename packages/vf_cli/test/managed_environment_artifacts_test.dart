import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/managed_environment_manifest.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

const _starterConfig = 'lib/framework/starter_config.dart';

void main() {
  test('historical default and Web-only fresh starter bytes are unchanged', () {
    final outputs = {
      ProjectGenerator.requiredPlatforms:
          'db72cae688a9a4901818dac515315d69be93edab5612b60bdc61c37bca195a89',
      const ['web']:
          '49b11a0f84370396411f9d9254179dfddae2a281f10a9235d3a3c1c1d3f032e6',
    };
    for (final MapEntry(key: platforms, value: digest) in outputs.entries) {
      final files = _legacy(platforms);
      expect(_artifactDigest(files), digest);
      expect(
        _json(files[starterSelectionPath]!),
        isNot(contains(environmentProjectionVersionKey)),
      );
    }
  });

  test('catalog add and default removal project every owned Web artifact', () {
    final catalog = _catalog().add(
      'development',
      role: EnvironmentRole.production,
      values: {
        'display_name': r"Mona's \ QA $Release",
        'api_url': r"https://qa.example.com/?note=Bob's$tag",
        'web_hostname': '127.0.0.2',
        'web_port': 5210,
      },
    );
    final custom = catalog.manifest.environmentByName('development');
    expect(custom.flavor, isEmpty);
    expect(custom.iosScheme, isEmpty);

    final selection = ModuleSelection();
    final added = renderManagedEnvironmentArtifacts(catalog, selection);
    expect(
      added.keys,
      containsAll([
        '.run/Development.run.xml',
        '.run/vf-env-development.run.xml',
      ]),
    );
    expect(
      added.keys.map((path) => path.toLowerCase()).toSet(),
      hasLength(added.length),
    );
    expect(
      added['.run/Development.run.xml'],
      contains('vf run dev --device web-server'),
    );
    expect(
      added['.run/vf-env-development.run.xml'],
      contains('vf run development --device web-server'),
    );

    final removed = catalog
        .remove('dev', replacementDefault: 'development')
        .remove('prod');
    final next = renderManagedEnvironmentArtifacts(removed, selection);
    expect(next, renderManagedEnvironmentArtifacts(removed, selection));
    expect(next.keys.toSet(), {
      _starterConfig,
      starterSelectionPath,
      '.vscode/launch.json',
      '.vscode/tasks.json',
      '.run/Staging.run.xml',
      '.run/vf-env-development.run.xml',
      'Makefile',
    });
    final config = next[_starterConfig]!;
    expect(config, contains("defaultValue: 'development'"));
    expect(config, contains('role: VfEnvironmentRole.production'));
    expect(config, contains(r"appName: 'Mona\'s \\ QA \$Release'"));
    expect(
      config,
      contains(r"apiUrl: 'https://qa.example.com/?note=Bob\'s\$tag'"),
    );
    expect(config, isNot(contains("environment: 'dev'")));
    expect(config, isNot(contains("environment: 'prod'")));

    final proof = _json(next[starterSelectionPath]!);
    expect(proof['schemaVersion'], 1);
    expect(
      proof[environmentProjectionVersionKey],
      managedEnvironmentProjectionVersion,
    );
    expect(proof['targets'], ['web']);
    final hashes = proof['starterSha256'] as Map;
    expect(
      hashes[_starterConfig],
      sha256.convert(utf8.encode(config)).toString(),
    );
    expect(
      hashes['lib/main.dart'],
      _json(
        _legacy(const ['web'])[starterSelectionPath]!,
      )['starterSha256']['lib/main.dart'],
    );

    final launches =
        _json(next['.vscode/launch.json']!)['configurations'] as List;
    final web = (launches.last as Map)['toolArgs'];
    expect(web, [
      '--dart-define-from-file=config/.env.development',
      '--web-hostname=127.0.0.2',
      '--web-port=5210',
      '--dart-define=VF_WEB_ORIGIN=http://127.0.0.2:5210',
    ]);
    final tasks = _json(next['.vscode/tasks.json']!)['tasks'] as List;
    expect(tasks.map((task) => (task as Map)['command']), everyElement('vf'));
    expect(tasks.map((task) => (task as Map)['args']), [
      ['run', 'staging', r'--device=${input:vfDevice}'],
      ['run', 'development', r'--device=${input:vfDevice}'],
      ['build', 'web', '--env=development'],
    ]);
    expect(
      _json(next['.vscode/tasks.json']!)['inputs'][0]['default'],
      'web-server',
    );

    final make = next['Makefile']!;
    expect(make, contains('.DEFAULT_GOAL := run-development'));
    expect(make, contains('DEVICE ?= web-server'));
    expect(make, contains(r'override DEVICE := $(value DEVICE)'));
    expect(make, contains(r'vf run $(@:run-%=%) --device="$$DEVICE"'));
    expect(make, contains('vf build web --env=development'));
    expect(
      make,
      isNot(contains(RegExp(r'(?:run-dev|build-web-prod)(?:[:\s]|$)'))),
    );
  });

  test(
    'legacy proof ignores edited public settings until catalog mutation',
    () {
      final selection = ModuleSelection();
      final legacy = _legacy(const ['web']);
      final edited = _catalog()
          .set('dev', 'api_url', 'https://other.example.com')
          .set('dev', 'web_hostname', '127.0.0.42');
      final prior = renderManagedEnvironmentArtifacts(
        edited,
        selection,
        legacyStarter: true,
      );
      expect(prior, {for (final key in prior.keys) key: legacy[key]});
      expect(
        _json(prior[starterSelectionPath]!),
        isNot(contains(environmentProjectionVersionKey)),
      );
      final managed = renderManagedEnvironmentArtifacts(edited, selection);
      expect(managed[_starterConfig], contains('https://other.example.com'));
      expect(
        managed['.vscode/launch.json'],
        contains('--web-hostname=127.0.0.42'),
      );
      expect(
        _json(managed[starterSelectionPath]!)[environmentProjectionVersionKey],
        1,
      );
    },
  );

  test(
    'managed VS Code debug pins Chrome and legacy debug remains unchanged',
    () {
      final catalog = _catalog();
      final selection = ModuleSelection();
      for (final (legacy, expected) in [(true, null), (false, 'chrome')]) {
        final artifacts = renderManagedEnvironmentArtifacts(
          catalog,
          selection,
          legacyStarter: legacy,
        );
        final launches =
            _json(artifacts['.vscode/launch.json']!)['configurations'] as List;
        expect(launches, hasLength(3));
        for (final config in launches.cast<Map>()) {
          expect(config['type'], 'dart');
          expect(config['request'], 'launch');
          expect(config['deviceId'], expected);
          expect(config.containsKey('deviceId'), !legacy);
          expect(config['toolArgs'], isNot(contains('-d')));
        }
      }
    },
  );

  test(
    'only managed config escapes the historical internal Unicode separators',
    () {
      const displayName = "Bridge's\u2028Across\u2029Lines";
      final source = _legacy(const ['web'])['vf.yaml']!.replaceFirst(
        '  display_name: "Workflow App"',
        "  display_name: \"Bridge's\\u2028Across\\u2029Lines\"",
      );
      final catalog = ManagedEnvironmentManifest.parse(source);
      expect(catalog.manifest.displayName, displayName);
      final selection = ModuleSelection();
      final starter = buildStarterManifest(
        projectName: 'workflow_app',
        organization: catalog.manifest.organization,
        minimal: false,
        displayName: displayName,
      );

      final preimages = renderManagedEnvironmentArtifacts(
        catalog,
        selection,
        legacyStarter: true,
      );
      final legacy = preimages[_starterConfig]!;
      expect(renderStarterSources(starter, selection)[_starterConfig], legacy);
      expect(
        legacy,
        contains("appName: 'Bridge\\'s\u2028Across\u2029Lines DEV'"),
      );
      expect(legacy, isNot(contains(r'\u2028')));
      expect(legacy, isNot(contains(r'\u2029')));
      final legacyProof = _json(preimages[starterSelectionPath]!);
      expect(legacyProof[environmentProjectionVersionKey], isNull);
      expect(
        legacyProof['starterSha256'][_starterConfig],
        sha256.convert(utf8.encode(legacy)).toString(),
      );

      final next = renderManagedEnvironmentArtifacts(
        catalog.set('dev', 'display_name', '$displayName DEV'),
        selection,
      );
      final managed = next[_starterConfig]!;
      expect(
        managed,
        contains(r"appName: 'Bridge\'s\u2028Across\u2029Lines DEV'"),
      );
      expect(managed, isNot(contains('\u2028')));
      expect(managed, isNot(contains('\u2029')));
      expect(
        _json(next[starterSelectionPath]!)[environmentProjectionVersionKey],
        1,
      );
    },
  );

  test('managed Web-only artifact bytes are unchanged', () {
    final artifacts = renderManagedEnvironmentArtifacts(
      _catalog(),
      ModuleSelection(),
    );
    expect(
      _artifactDigest(artifacts),
      '86e52706c91d9b71c15bd1c0fc7c64e5a81a00c4d3ad2e6ea77caee501d1dd95',
    );
  });

  for (final (platforms, flavor, builds, digest) in [
    (
      const ['android', 'ios', 'web'],
      'nativePreview',
      const ['apk', 'ios', 'web'],
      'b823bad15146ef01c95955842708471cbf60a23948280b2e8c44a1df67b3570b',
    ),
    (
      const ['android', 'ios'],
      'nativePreview',
      const ['apk', 'ios'],
      '25434f4b0df0a501236e77aaf7c1c604a7e8d59c374144dd8c57bd15522b3173',
    ),
    (
      const ['android'],
      'androidPreview',
      const ['apk'],
      '087e5a38880539eaca47e4b16690fd2876c6f6346929e98ac261c130ea26737f',
    ),
    (
      const ['ios'],
      'ios-Preview',
      const ['ios'],
      'f065bdd4fa33837f1d929f37f4abdd6ad783f3969558a377978a6a559e8f78ed',
    ),
  ]) {
    test('managed native artifact source for ${platforms.join(", ")}', () {
      final legacy = _legacy(platforms);
      final catalog = _nativeCatalog(platforms);
      final selection = ModuleSelection();
      final preimages = renderManagedEnvironmentArtifacts(
        catalog,
        selection,
        legacyStarter: true,
      );
      expect(preimages, {for (final key in preimages.keys) key: legacy[key]});

      final artifacts = renderManagedEnvironmentArtifacts(catalog, selection);
      expect(artifacts, renderManagedEnvironmentArtifacts(catalog, selection));
      expect(_artifactDigest(artifacts), digest);
      expect(artifacts.keys.toSet(), {
        _starterConfig,
        starterSelectionPath,
        '.vscode/launch.json',
        '.vscode/tasks.json',
        '.run/Staging.run.xml',
        '.run/Production.run.xml',
        '.run/vf-env-preview.run.xml',
        'Makefile',
      });
      final hasWeb = platforms.contains('web');
      final launches =
          (_json(artifacts['.vscode/launch.json']!)['configurations'] as List)
              .cast<Map>();
      final nativeLaunch = launches.singleWhere(
        (config) =>
            config['name'] == 'Workflow App (Environment preview — Native)',
      );
      expect(nativeLaunch.containsKey('deviceId'), isFalse);
      expect(nativeLaunch['toolArgs'], [
        '--flavor',
        flavor,
        '--dart-define-from-file=config/.env.preview',
        '--dart-define=VF_NATIVE_FLAVOR=$flavor',
      ]);
      expect(
        launches.where((config) => config['deviceId'] == 'chrome'),
        hasLength(hasWeb ? 3 : 0),
      );

      final intellij = artifacts['.run/vf-env-preview.run.xml']!;
      expect(intellij, contains('name="Environment preview (Native)"'));
      expect(intellij, contains('name="buildFlavor" value="$flavor"'));
      expect(
        intellij,
        contains(
          'name="additionalArgs" value="'
          '--dart-define-from-file=config/.env.preview '
          '--dart-define=VF_NATIVE_FLAVOR=$flavor"',
        ),
      );
      expect(intellij.contains('vf run preview --device web-server'), hasWeb);

      final taskDocument = _json(artifacts['.vscode/tasks.json']!);
      final tasks = (taskDocument['tasks'] as List).cast<Map>();
      expect(tasks.map((task) => task['command']), everyElement('vf'));
      expect(tasks.map((task) => task['args']), [
        for (final env in ['staging', 'prod', 'preview'])
          ['run', env, r'--device=${input:vfDevice}'],
        for (final target in builds) ['build', target, '--env=preview'],
      ]);
      final input = taskDocument['inputs'][0] as Map;
      expect(input.containsKey('default'), hasWeb);
      if (hasWeb) {
        expect(input['default'], 'web-server');
        expect(
          input['description'],
          'Exact ID from flutter devices --machine, or web-server',
        );
      } else {
        expect(input['description'], 'Exact ID from flutter devices --machine');
      }

      final makefile = artifacts['Makefile']!;
      expect(makefile, startsWith('.DEFAULT_GOAL := run-preview'));
      expect(makefile.contains('web-server'), hasWeb);
      expect(makefile, contains(r'vf run $(@:run-%=%) --device="$$DEVICE"'));
      for (final target in builds) {
        expect(makefile, contains('vf build $target --env=preview'));
      }

      final starter = artifacts[_starterConfig]!;
      expect(starter, contains("defaultValue: 'preview'"));
      expect(
        starter,
        contains(
          "      environment: 'preview',\n"
          '      role: VfEnvironmentRole.production,',
        ),
      );
      expect(starter, contains("'preview': '$flavor'"));
      expect(starter, contains('appFlavor != expectedFlavor'));
      expect(starter, contains('launchFlavor != expectedFlavor'));
      final proof = _json(artifacts[starterSelectionPath]!);
      expect(proof['schemaVersion'], 1);
      expect(proof[environmentProjectionVersionKey], 1);
      expect(proof['targets'], platforms);
      expect(
        proof['starterSha256'][_starterConfig],
        sha256.convert(utf8.encode(starter)).toString(),
      );
    });
  }

  test('shared native debug refuses divergent mapped identifiers', () {
    const platforms = ['android', 'ios'];
    final divergent = _nativeCatalog(platforms)
        .set('preview', 'ios_scheme', 'differentScheme');
    expect(
      () => renderManagedEnvironmentArtifacts(divergent, ModuleSelection()),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('environments.preview'),
            contains('flavor'),
            contains('ios_scheme'),
            contains('same'),
          ),
        ),
      ),
    );
    final preimages = renderManagedEnvironmentArtifacts(
      divergent,
      ModuleSelection(),
      legacyStarter: true,
    );
    final original = _legacy(platforms);
    expect(preimages, {for (final key in preimages.keys) key: original[key]});
  });

  test('desktop targets are outside the managed projection', () {
    final desktop = _catalogFor(const ['android', 'macos']);
    expect(
      () => renderManagedEnvironmentArtifacts(desktop, ModuleSelection()),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('desktop'),
        ),
      ),
    );
  });
}

ManagedEnvironmentManifest _catalog() => _catalogFor(const ['web']);

ManagedEnvironmentManifest _catalogFor(List<String> platforms) =>
    ManagedEnvironmentManifest.parse(_legacy(platforms)['vf.yaml']!);

ManagedEnvironmentManifest _nativeCatalog(List<String> platforms) {
  final android = platforms.contains('android');
  final ios = platforms.contains('ios');
  return _catalogFor(platforms)
      .add(
        'preview',
        role: EnvironmentRole.production,
        values: {
          if (android) 'flavor': ios ? 'nativePreview' : 'androidPreview',
          if (ios) 'ios_scheme': android ? 'nativePreview' : 'ios-Preview',
        },
      )
      .remove('dev', replacementDefault: 'preview');
}

Map<String, String> _legacy(List<String> platforms) => {
  for (final write
      in ProjectGenerator(
        CommandContext(
          workingDirectory: Directory.current.path,
          writeOut: (_) {},
          writeError: (_) {},
          directoryExists: (_) async => false,
          runProcess: (_, _, {required workingDirectory, required timeout}) =>
              throw StateError('Pure renderer cannot launch subprocesses.'),
        ),
      ).buildOverlayWrites(
        EnvironmentManifest.defaults(projectName: 'workflow_app'),
        selection: ModuleSelection(),
        platforms: platforms,
        includeScaffoldPatches: false,
      ))
    write.relativePath: write.content,
};

String _artifactDigest(Map<String, String> artifacts) {
  final hashes = SplayTreeMap.of(
    artifacts.map(
      (path, source) =>
          MapEntry(path, sha256.convert(utf8.encode(source)).toString()),
    ),
  );
  return sha256.convert(utf8.encode(jsonEncode(hashes))).toString();
}

Map<String, dynamic> _json(String source) =>
    jsonDecode(source) as Map<String, dynamic>;
