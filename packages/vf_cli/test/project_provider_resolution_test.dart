import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

const _packageConfig = '.dart_tool/package_config.json';
const _packageGraph = '.dart_tool/package_graph.json';
const _secret = 'supplied-private-provider-value';

void main() {
  test('removed direct provider is reported and fails config validation', () async {
    final project = _starter(ModuleSelection(include: ['http', 'state']));
    final pubspec = _file(project, 'pubspec.yaml');
    pubspec.writeAsStringSync(
      '${pubspec.readAsStringSync().replaceFirst('  vf_dio: ^0.1.0-dev.1\n', '')}'
      'dev_dependencies:\n  vf_dio: ^0.1.0-dev.1\n',
    );
    final before = _snapshot(project);
    final report = await _run(project, ['capability', 'list']);
    expect(report.exit, 0);
    expect(
      _capability(report.json, 'http'),
      containsPair('status', 'declared'),
    );
    expect(
      _capability(report.json, 'http'),
      containsPair('resolution', 'missing'),
    );
    expect(
      _capability(report.json, 'state'),
      containsPair('resolution', 'pending'),
    );
    final validation = await _run(project, ['config', 'validate']);
    expect(validation.exit, 1);
    expect(validation.json['error'], containsPair('path', 'pubspec.yaml'));
    expect(validation.json['message'], contains('vf_dio'));
    expect(_snapshot(project), before);
  });

  test('lock and package config disagree about a full provider', () async {
    final project = _starter(ModuleSelection());
    final packages = {
      'v_cli_flutter': 'direct main',
      for (final name in [
        'vf_state',
        'vf_router',
        'vf_dio',
        'vf_storage',
        'vf_cache',
        'vf_i18n',
      ])
        name: 'transitive',
    };
    _writeLock(project, packages);
    _writePackageConfig(
      project,
      packages.keys.where((name) => name != 'vf_dio'),
    );
    _write(
      project,
      _packageGraph,
      _graphSource({
        'fixture': ['v_cli_flutter'],
        'v_cli_flutter': packages.keys
            .where((name) => name != 'v_cli_flutter')
            .toList(),
        for (final name in packages.keys.where(
          (name) => name != 'v_cli_flutter',
        ))
          name: [],
      }),
    );
    final before = _snapshot(project);
    final report = await _run(project, [
      'capability',
      'list',
      '--target',
      'web',
    ]);
    expect(report.exit, 0);
    expect(
      _capability(report.json, 'http'),
      containsPair('resolution', 'dangling'),
    );
    expect(
      _capability(report.json, 'state'),
      containsPair('resolution', 'present'),
    );
    expect(_capability(report.json, 'storage.native_secure'), {
      'id': 'storage.native_secure',
      'provider': 'storage.native_secure',
      'officialProvider': 'storage.native_secure',
      'status': 'unsupported',
      'supportedTargets': <String>[],
      'unsupportedTargets': ['web'],
      'resolution': 'present',
    });
    final view = await _run(project, ['config', 'show']);
    expect(view.exit, 0);
    expect(view.json['providerResolution'], containsPair('status', 'dangling'));
    final validation = await _run(project, ['config', 'validate']);
    expect(validation.exit, 1);
    expect(validation.json['error'], containsPair('path', _packageConfig));
    expect(validation.json['message'], contains('vf_dio'));
    expect(_snapshot(project), before);
  });

  test(
    'full provider present by name only is dangling without a production path',
    () async {
      final project = _starter(ModuleSelection());
      const providers = [
        'vf_state',
        'vf_router',
        'vf_dio',
        'vf_storage',
        'vf_cache',
        'vf_i18n',
      ];
      final packages = {
        'v_cli_flutter': 'direct main',
        for (final provider in providers) provider: 'transitive',
      };
      _writeLock(project, packages);
      _writePackageConfig(project, packages.keys);
      _write(
        project,
        _packageGraph,
        _graphSource({
          'fixture': ['v_cli_flutter'],
          'v_cli_flutter': providers,
          for (final provider in providers) provider: [],
        }),
      );
      expect((await _run(project, ['config', 'validate'])).exit, 0);

      _write(
        project,
        _packageGraph,
        _graphSource(
          {
            'fixture': ['v_cli_flutter'],
            'v_cli_flutter': providers
                .where((name) => name != 'vf_dio')
                .toList(),
            for (final provider in providers) provider: [],
          },
          devDependencies: {
            'fixture': ['vf_dio'],
          },
        ),
      );
      final before = _snapshot(project);
      final validation = await _run(project, ['config', 'validate']);
      expect(validation.exit, 1);
      expect(validation.json['error'], containsPair('path', _packageGraph));
      expect(validation.json['message'], contains('vf_dio'));
      final report = await _run(project, ['capability', 'list']);
      expect(_capability(report.json, 'http')['resolution'], 'dangling');
      expect(_capability(report.json, 'state')['resolution'], 'present');
      expect(_snapshot(project), before);
    },
  );

  test(
    'modified direct hosted VF constraint cannot reuse an unchanged lock',
    () async {
      final project = _starter(ModuleSelection(include: ['http']));
      const packages = {'vf_flutter': 'direct main', 'vf_dio': 'direct main'};
      _writeLock(project, packages);
      _writePackageConfig(project, packages.keys);
      _write(
        project,
        _packageGraph,
        _graphSource({
          'fixture': packages.keys.toList(),
          for (final name in packages.keys) name: [],
        }),
      );
      expect((await _run(project, ['config', 'validate'])).exit, 0);

      final pubspec = _file(project, 'pubspec.yaml');
      pubspec.writeAsStringSync(
        pubspec.readAsStringSync().replaceFirst(
          '  vf_dio: ^0.1.0-dev.1',
          '  vf_dio: ^9.0.0',
        ),
      );
      final before = _snapshot(project);
      final validation = await _run(project, ['config', 'validate']);
      expect(validation.exit, 1);
      expect(validation.json['error'], containsPair('path', 'pubspec.yaml'));
      expect(validation.json['message'], contains('vf_dio'));
      final report = await _run(project, ['capability', 'list']);
      expect(_capability(report.json, 'http')['resolution'], 'dangling');
      expect(_snapshot(project), before);
    },
  );

  for (final (version, expectedExit) in [('0.1.1', 0), ('0.2.0', 1)]) {
    test(
      'canonical hosted constraint checks the locked version $version',
      () async {
        final project = _starter(ModuleSelection(include: ['http']));
        const packages = {'vf_flutter': 'direct main', 'vf_dio': 'direct main'};
        final versions = {'vf_dio': version};
        _writeLock(project, packages, versions: versions);
        _writePackageConfig(project, packages.keys);
        _write(
          project,
          _packageGraph,
          _graphSource({
            'fixture': packages.keys.toList(),
            for (final name in packages.keys) name: [],
          }, versions: versions),
        );

        final validation = await _run(project, ['config', 'validate']);
        expect(validation.exit, expectedExit);
        if (expectedExit != 0) {
          expect(
            validation.json['error'],
            containsPair('path', 'pubspec.lock'),
          );
          expect(validation.json['message'], contains('vf_dio'));
        }
      },
    );
  }

  test(
    'installed legacy starters retain their generated provider range',
    () async {
      final project = _starter(ModuleSelection(include: ['http']));
      final manifest = _file(project, 'pubspec.yaml');
      manifest.writeAsStringSync(
        manifest.readAsStringSync().replaceAll(
          ModuleSelection.packageConstraint,
          ModuleSelection.legacyPackageConstraint,
        ),
      );
      const packages = {'vf_flutter': 'direct main', 'vf_dio': 'direct main'};
      final versions = {for (final name in packages.keys) name: '0.0.1'};
      _writeLock(project, packages, versions: versions);
      _writePackageConfig(project, packages.keys);
      _write(
        project,
        _packageGraph,
        _graphSource({
          'fixture': packages.keys.toList(),
          for (final name in packages.keys) name: [],
        }, versions: versions),
      );
      expect((await _run(project, ['config', 'validate'])).exit, 0);
    },
  );

  test('fresh full and minimal starters remain pending and valid', () async {
    for (final selection in [
      ModuleSelection(),
      ModuleSelection(minimal: true),
    ]) {
      final project = _starter(selection);
      final validation = await _run(project, ['config', 'validate']);
      expect(validation.exit, 0);
      expect(
        validation.json['providerResolution'],
        containsPair('status', 'pending'),
      );
      final report = await _run(project, ['capability', 'list']);
      expect(
        _capability(report.json, 'state'),
        containsPair(
          'resolution',
          selection.full ? 'pending' : 'not_applicable',
        ),
      );
    }
  });

  test(
    'partial storage stays distinct when its shared package is present',
    () async {
      for (final selected in ['storage.preferences', 'storage.native_secure']) {
        final project = _starter(ModuleSelection(include: [selected]));
        final packages = {
          'vf_flutter': 'direct main',
          'vf_contracts': 'direct main',
          'vf_storage': 'direct main',
          'shared_preferences': 'transitive',
          'flutter_secure_storage': 'transitive',
        };
        final pubspec = _file(project, 'pubspec.yaml');
        pubspec.writeAsStringSync(
          pubspec.readAsStringSync().replaceFirst(
            '  vf_storage: ^0.1.0-dev.1\n',
            '  vf_storage:\n    path: ../$_secret\n',
          ),
        );
        _writeLock(project, packages, localProvider: 'vf_storage');
        _writePackageConfig(project, packages.keys);
        _write(
          project,
          _packageGraph,
          _graphSource({
            'fixture': ['vf_flutter', 'vf_contracts', 'vf_storage'],
            'vf_flutter': [],
            'vf_contracts': [],
            'vf_storage': ['shared_preferences', 'flutter_secure_storage'],
            'shared_preferences': [],
            'flutter_secure_storage': [],
          }),
        );
        final report = await _run(project, [
          'capability',
          'list',
          '--target',
          'web',
        ]);
        expect(report.exit, 0);
        for (final id in ['storage.preferences', 'storage.native_secure']) {
          final capability = _capability(report.json, id);
          expect(
            capability['resolution'],
            id == selected ? 'present' : 'not_applicable',
          );
          expect(
            capability['status'],
            id != selected
                ? 'excluded'
                : id == 'storage.native_secure'
                ? 'unsupported'
                : 'declared',
          );
        }
        final validation = await _run(project, ['config', 'validate']);
        expect(validation.exit, 0);
        expect(
          validation.json['providerResolution'],
          containsPair('status', 'present'),
        );
      }
    },
  );

  test('lock-only is pending and package-config-only is dangling', () async {
    final project = _starter(ModuleSelection(include: ['http']));
    const packages = {'vf_flutter': 'direct main', 'vf_dio': 'direct main'};
    _writeLock(project, packages);
    final pending = await _run(project, ['config', 'validate']);
    expect(pending.exit, 0);
    expect(
      pending.json['providerResolution'],
      containsPair('status', 'pending'),
    );
    _writePackageConfig(project, packages.keys);
    final graphPending = await _run(project, ['config', 'validate']);
    expect(graphPending.exit, 0);
    expect(
      graphPending.json['providerResolution'],
      containsPair('status', 'pending'),
    );
    _file(project, 'pubspec.lock').deleteSync();
    final dangling = await _run(project, ['config', 'validate']);
    expect(dangling.exit, 1);
    expect(dangling.json['error'], containsPair('path', 'pubspec.lock'));
  });

  test(
    'package graph must agree with lock versions and direct dependencies',
    () async {
      final project = _starter(ModuleSelection(include: ['http']));
      const packages = {'vf_flutter': 'direct main', 'vf_dio': 'direct main'};
      _writeLock(project, packages);
      _writePackageConfig(project, packages.keys);
      _write(
        project,
        _packageGraph,
        jsonEncode({
          'configVersion': 1,
          'roots': ['fixture'],
          'packages': [
            {
              'name': 'fixture',
              'dependencies': ['vf_flutter'],
            },
            {
              'name': 'vf_flutter',
              'version': '0.1.0-dev.1',
              'dependencies': [],
            },
            {'name': 'vf_dio', 'version': '0.0.2', 'dependencies': []},
          ],
        }),
      );
      final dangling = await _run(project, ['config', 'validate']);
      expect(dangling.exit, 1);
      expect(dangling.json['error'], containsPair('path', _packageGraph));
      expect(dangling.json['message'], contains('vf_dio'));
    },
  );

  test(
    'invalid metadata and unsafe sidecar paths never expose private input',
    () async {
      final project = _starter(ModuleSelection(include: ['http']));
      const packages = {'vf_flutter': 'direct main', 'vf_dio': 'direct main'};
      _writeLock(project, packages);
      _write(project, _packageConfig, 'Invalid JSON $_secret');
      final malformed = await _run(project, ['config', 'validate']);
      expect(malformed.exit, 1);
      expect(malformed.json['error'], containsPair('path', _packageConfig));

      _writePackageConfig(project, packages.keys);
      final outside = project.parent.createTempSync('sidecar-$_secret-');
      addTearDown(() => outside.deleteSync(recursive: true));
      final target = _file(outside, 'pub-root');
      final validGraph = _graphSource({
        'fixture': packages.keys.toList(),
        for (final name in packages.keys) name: [],
      });
      target.writeAsStringSync(validGraph);
      Link(_file(project, _packageGraph).path).createSync(target.path);
      final unsafe = await _run(project, ['config', 'validate']);
      expect(unsafe.exit, 1);
      expect(unsafe.json['error'], containsPair('path', _packageGraph));
      Link(_file(project, _packageGraph).path).deleteSync();
      _write(project, _packageGraph, validGraph);
      expect((await _run(project, ['config', 'validate'])).exit, 0);
    },
    skip: Platform.isWindows ? 'Symlink privileges vary on Windows.' : false,
  );
}

Directory _starter(ModuleSelection selection) {
  final scratch = Directory('.dart_tool').absolute..createSync(recursive: true);
  final root = scratch.createTempSync('vf provider evidence ');
  addTearDown(() => root.deleteSync(recursive: true));
  final manifest = buildStarterManifest(
    projectName: 'fixture',
    organization: 'com.example',
    minimal: selection.composition == 'minimal',
  );
  for (final write in ProjectGenerator(_context(root)).buildOverlayWrites(
    manifest,
    selection: selection,
    platforms: const ['web'],
    existingPubspec: '''
name: fixture
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^0.0.1
''',
  )) {
    _write(root, write.relativePath, write.content);
  }
  return root;
}

void _writeLock(
  Directory root,
  Map<String, String> packages, {
  String? localProvider,
  Map<String, String> versions = const {},
}) {
  final lines = ['packages:'];
  for (final MapEntry(key: name, value: dependency) in packages.entries) {
    final local = name == localProvider;
    lines.addAll([
      '  $name:',
      '    dependency: "$dependency"',
      '    description:',
      if (local) '      path: "../$_secret"',
      if (local) '      relative: true',
      if (!local) '      name: $name',
      if (!local) '      url: "https://pub.dev"',
      '    source: ${local ? 'path' : 'hosted'}',
      '    version: "${versions[name] ?? '0.1.0-dev.1'}"',
    ]);
  }
  _write(root, 'pubspec.lock', lines.join('\n'));
}

String _graphSource(
  Map<String, List<String>> dependencies, {
  Map<String, List<String>> devDependencies = const {},
  Map<String, String> versions = const {},
}) => jsonEncode({
  'configVersion': 1,
  'roots': ['fixture'],
  'packages': [
    for (final entry in dependencies.entries)
      {
        'name': entry.key,
        'version': versions[entry.key] ?? '0.1.0-dev.1',
        'dependencies': entry.value,
        if (devDependencies.containsKey(entry.key))
          'devDependencies': devDependencies[entry.key],
      },
  ],
});

void _writePackageConfig(Directory root, Iterable<String> names) {
  _write(
    root,
    _packageConfig,
    jsonEncode({
      'configVersion': 2,
      'packages': [
        {'name': 'fixture', 'rootUri': '../', 'packageUri': 'lib/'},
        for (final name in names)
          {'name': name, 'rootUri': '../$_secret/$name', 'packageUri': 'lib/'},
      ],
    }),
  );
}

File _file(Directory root, String path) => File.fromUri(root.uri.resolve(path));

void _write(Directory root, String path, String source) {
  final file = _file(root, path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(source);
}

Map<String, String> _snapshot(Directory root) => {
  for (final file in root.listSync(recursive: true).whereType<File>())
    file.path: base64Encode(file.readAsBytesSync()),
};

CommandContext _context(
  Directory root, {
  StringBuffer? out,
  StringBuffer? err,
}) => CommandContext(
  workingDirectory: root.path,
  writeOut: out?.writeln ?? (_) {},
  writeError: err?.writeln ?? (_) {},
  directoryExists: (path) => Directory(path).exists(),
  runProcess: (_, _, {required workingDirectory, required timeout}) async =>
      throw StateError('Read-only commands must never spawn a process.'),
);

Future<({int exit, Map<String, Object?> json})> _run(
  Directory root,
  List<String> args,
) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final exit = await runVf([
    ...args,
    '--json',
  ], context: _context(root, out: out, err: err));
  expect(out.toString(), isNot(contains(_secret)));
  expect(err.toString(), isEmpty);
  return (exit: exit, json: jsonDecode(out.toString()) as Map<String, Object?>);
}

Map<String, Object?> _capability(Map<String, Object?> report, String id) =>
    (report['capabilities'] as List).cast<Map<String, Object?>>().singleWhere(
      (entry) => entry['id'] == id,
    );
