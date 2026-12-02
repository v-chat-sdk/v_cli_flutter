import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import 'verify_consumer_graphs.dart';

const _dartVersion = '3.14.0';
const _flutterVersion = '3.50.0';

/// Generates and solves each app independently. This is host graph evidence.
Future<void> main(List<String> args) async {
  if (args.length != 2 || args.first != '--out' || args.last.isEmpty) {
    stderr.writeln(
      'Usage: dart run compatibility_tests/composition/run_graph_matrix.dart '
      '--out <new outside-workspace directory>',
    );
    exitCode = 64;
    return;
  }
  try {
    final script = File(
      File.fromUri(Platform.script).resolveSymbolicLinksSync(),
    );
    final workspace = script.parent.parent.parent;
    final policy = ConsumerGraphPolicy.load();
    final sdk = _findInstalledSdk();
    final out = _createOutput(args.last, workspace);
    final journal = File.fromUri(out.uri.resolve('commands.jsonl'));

    Future<String> run(
      String executable,
      List<String> arguments,
      Directory cwd,
    ) async {
      final data = <String, Object?>{
        'cwd': cwd.path,
        'argv': [executable, ...arguments],
      };
      try {
        final result = await Process.run(
          executable,
          arguments,
          workingDirectory: cwd.path,
          environment: {
            'PATH':
                '${sdk.flutter.parent.path}'
                '${Platform.isWindows ? ';' : ':'}${Platform.environment['PATH'] ?? ''}',
            'CI': 'true',
            'FLUTTER_SUPPRESS_ANALYTICS': 'true',
            'FLUTTER_SKIP_UPDATE_CHECK': 'true',
            'DART_SUPPRESS_ANALYTICS': 'true',
          },
        );
        data.addAll({
          'exitCode': result.exitCode,
          'stdout': result.stdout,
          'stderr': result.stderr,
        });
        if (result.exitCode != 0) {
          final message = '${result.stderr}\n${result.stdout}'.trim();
          throw StateError(
            '$executable ${arguments.join(' ')} exited ${result.exitCode}'
            '${message.isEmpty ? '' : ': $message'}',
          );
        }
        return result.stdout as String;
      } on ProcessException catch (error) {
        data['error'] = error.toString();
        rethrow;
      } finally {
        journal.writeAsStringSync(
          '${jsonEncode(data)}\n',
          mode: FileMode.append,
        );
      }
    }

    final stager = workspace.uri.resolve(
      'compatibility_tests/standalone_cli/stage_local_sources.dart',
    );
    final workspaceConfig = workspace.uri.resolve(
      '.dart_tool/package_config.json',
    );
    final stage = jsonDecode(
      await run(sdk.dart.path, [
        '--packages=${workspaceConfig.toFilePath()}',
        stager.toFilePath(),
        out.path,
        'vf_cli',
        'v_cli_flutter',
        'vf_testing',
      ], workspace),
    ) as Map<String, Object?>;
    final stagingDir = Directory(stage['directory'] as String);
    final sources = (stage['packages'] as Map<String, Object?>).map(
      (name, path) => MapEntry(name, Directory(path as String)),
    );
    final cli = sources['vf_cli']!;
    await run(sdk.dart.path, ['pub', 'get', '--offline'], cli);
    await run(sdk.dart.path, [
      'pub',
      'get',
      '--offline',
      '--enforce-lockfile',
    ], cli);

    final summaries = <String, Object?>{};
    for (final entry in policy.fixtures.entries) {
      final id = entry.key;
      if (!RegExp(r'^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$').hasMatch(id)) {
        throw FormatException('Invalid graph fixture directory name "$id".');
      }
      final fixture = entry.value;
      try {
        if (fixture.replacement == 'reference_router' &&
            !sources.containsKey('reference_router')) {
          sources['reference_router'] = _stageReferenceRouter(
            workspace,
            stagingDir,
            sources,
          );
        }
        final name = id.replaceAll('-', '_');
        final generated = jsonDecode(
          await run(sdk.dart.path, [
            '--packages=${cli.uri.resolve('.dart_tool/package_config.json').toFilePath()}',
            cli.uri.resolve('bin/vf.dart').toFilePath(),
            'create',
            name,
            '--output',
            out.path,
            '--json',
            ...fixture.flags,
          ], out),
        ) as Map<String, Object?>;
        _verifyGeneratedModules(id, fixture, generated);
        var app = Directory.fromUri(out.uri.resolve('$name/'));
        if (name != id) {
          app = app.renameSync(out.uri.resolve('$id/').toFilePath());
        }
        final pubspec = File.fromUri(app.uri.resolve('pubspec.yaml'));
        pubspec.copySync(
          app.uri.resolve('pubspec.generated.yaml').toFilePath(),
        );
        _useStagedSources(pubspec, sources, add: fixture.replacement);
        if (fixture.replacement == 'reference_router') {
          _wireReferenceRouter(app);
        }
        await run(sdk.flutter.path, [
          '--no-version-check',
          'pub',
          'get',
          '--offline',
        ], app);
        final lock = File.fromUri(app.uri.resolve('pubspec.lock'));
        final solved = lock.readAsStringSync();
        await run(sdk.flutter.path, [
          '--no-version-check',
          'pub',
          'get',
          '--offline',
          '--enforce-lockfile',
        ], app);
        if (lock.readAsStringSync() != solved) {
          throw StateError('$id: the locked replay changed the consumer lock.');
        }
        _verifyResolvedSources(app, sources);
        final summary = policy.verify(id, app.path);
        summaries[id] = {'status': 'pass', 'summary': summary};
        stdout.writeln(summary);
      } on Object catch (error) {
        summaries[id] = {'status': 'fail', 'error': error.toString()};
        stderr.writeln('$id: $error');
        exitCode = 1;
      }
    }
    File.fromUri(out.uri.resolve('matrix-results.json')).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'host': Platform.operatingSystem,
        'dart': _dartVersion,
        'flutter': _flutterVersion,
        'evidence': 'independently resolved consumer dependency graphs',
        'fixtures': summaries,
      }),
    );
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

({File dart, File flutter}) _findInstalledSdk() {
  final dart = File(
    File(Platform.resolvedExecutable).resolveSymbolicLinksSync(),
  );
  final flutterBin = dart.parent.parent.parent.parent;
  final flutter = File.fromUri(flutterBin.uri.resolve('flutter'));
  final versions = File.fromUri(
    flutterBin.uri.resolve('cache/flutter.version.json'),
  );
  if (!Platform.version.startsWith('$_dartVersion ') ||
      !flutter.existsSync() ||
      !versions.existsSync()) {
    throw StateError(
      'Run with the installed Flutter $_flutterVersion Dart $_dartVersion SDK.',
    );
  }
  final cached = jsonDecode(versions.readAsStringSync()) as Map;
  if (cached['frameworkVersion'] != _flutterVersion ||
      cached['dartSdkVersion'] != _dartVersion) {
    throw StateError(
      'Expected pinned SDKs Flutter $_flutterVersion and Dart $_dartVersion.',
    );
  }
  return (dart: dart, flutter: flutter);
}

Directory _createOutput(String path, Directory workspace) {
  final requested = Directory(path).absolute;
  final parent = Directory(requested.parent.resolveSymbolicLinksSync());
  final name = requested.uri.pathSegments.where((part) => part.isNotEmpty).last;
  final output = Directory.fromUri(
    parent.uri.resolveUri(Uri(pathSegments: [name])),
  );
  for (var ancestor = parent; ; ancestor = ancestor.parent) {
    if (ancestor.path == workspace.path) {
      throw const FormatException(
        'Place graph evidence outside the workspace.',
      );
    }
    final manifest = File.fromUri(ancestor.uri.resolve('pubspec.yaml'));
    if (manifest.existsSync() && _readYaml(manifest).containsKey('workspace')) {
      throw FormatException('Output is under the workspace ${ancestor.path}.');
    }
    if (ancestor.parent.path == ancestor.path) break;
  }
  if (FileSystemEntity.typeSync(output.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FormatException('Choose a new output directory: ${output.path}.');
  }
  output.createSync();
  return output;
}

void _verifyGeneratedModules(
  String id,
  GraphFixture fixture,
  Map<String, Object?> generated,
) {
  final raw = (generated['modules'] as List<Object?>).cast<String>();
  final actual = {
    for (final module in raw)
      if (module == 'storage') ...{
        'storage.preferences',
        'storage.native_secure',
      } else
        module,
  };
  final expected = fixture.modules.toSet();
  final composition = switch (id) {
    'full' => 'full',
    'minimal' => 'minimal',
    _ => 'custom',
  };
  if (generated['composition'] != composition ||
      actual.length != expected.length ||
      !actual.containsAll(expected)) {
    throw StateError(
      '$id: selected $raw, expected ${fixture.modules} ($composition).',
    );
  }
}

YamlMap _readYaml(File file) {
  final document = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
  if (document is! YamlMap) {
    throw FormatException('Expected a YAML mapping at ${file.path}.');
  }
  return document;
}

typedef _ManifestEdit = ({int start, int end, String text});

void _useStagedSources(
  File manifest,
  Map<String, Directory> sources, {
  String? add,
  bool includeDev = false,
}) {
  final original = manifest.readAsStringSync();
  final spec = _readYaml(manifest);
  if (spec.containsKey('workspace') ||
      spec.containsKey('resolution') ||
      spec.containsKey('dependency_overrides') ||
      File.fromUri(manifest.uri.resolve('pubspec_overrides.yaml'))
          .existsSync()) {
    throw FormatException(
      'Unexpected workspace or override metadata in ${manifest.path}.',
    );
  }
  final newline = original.contains('\r\n') ? '\r\n' : '\n';
  final edits = <_ManifestEdit>[];
  for (final section in ['dependencies', if (includeDev) 'dev_dependencies']) {
    final dependencies = spec[section];
    if (dependencies is! YamlMap) {
      throw FormatException('Expected $section in ${manifest.path}.');
    }
    for (final key in dependencies.nodes.keys.whereType<YamlScalar>()) {
      final package = key.value as String;
      if (package != 'v_cli_flutter' && !package.startsWith('vf_')) continue;
      final constraint = dependencies.nodes[key]!;
      final location = key.span.start;
      final staged = sources[package];
      if (staged == null ||
          constraint.value is! String ||
          constraint.span.start.line != location.line ||
          constraint.span.end.line != location.line ||
          original
              .substring(location.offset - location.column, location.offset)
              .trim()
              .isNotEmpty) {
        throw FormatException(
          'Expected a staged inline constraint for $package.',
        );
      }
      final version = _readYaml(
        File.fromUri(staged.uri.resolve('pubspec.yaml')),
      )['version'];
      if (!VersionConstraint.parse(constraint.value as String)
          .allows(Version.parse(version as String))) {
        throw FormatException(
          '$package $version does not satisfy ${constraint.value}.',
        );
      }
      final indent = ' ' * (location.column + 2);
      final colon = original.indexOf(':', key.span.end.offset);
      edits.add((
        start: colon + 1,
        end: constraint.span.end.offset,
        text: '$newline${indent}path: ${jsonEncode(staged.path)}',
      ));
    }
  }
  if (add != null) {
    final dependencies = spec['dependencies'] as YamlMap;
    if (dependencies.containsKey(add)) {
      throw FormatException('Generated manifest already declares $add.');
    }
    final first = dependencies.nodes.keys
        .whereType<YamlScalar>()
        .first
        .span
        .start;
    final offset = first.offset - first.column;
    final indent = ' ' * first.column;
    edits.add((
      start: offset,
      end: offset,
      text:
          '$indent$add:$newline$indent  path: ${jsonEncode(sources[add]!.path)}$newline',
    ));
  }
  var content = original;
  for (final edit in edits..sort((a, b) => b.start.compareTo(a.start))) {
    content = content.replaceRange(edit.start, edit.end, edit.text);
  }
  loadYaml(content, sourceUrl: manifest.uri);
  manifest.writeAsStringSync(content);
}

Directory _stageReferenceRouter(
  Directory workspace,
  Directory stagingDir,
  Map<String, Directory> sources,
) {
  final original = Directory.fromUri(
    workspace.uri.resolve('compatibility_tests/reference_router/'),
  );
  final destination = Directory.fromUri(
    stagingDir.uri.resolve('reference_router/'),
  )..createSync();
  File copyFile(File file, Uri relative) {
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FormatException(
        'Expected a regular replacement source file: ${file.path}.',
      );
    }
    final target = File.fromUri(destination.uri.resolveUri(relative));
    target.parent.createSync(recursive: true);
    return file.copySync(target.path);
  }

  final stagedManifest = copyFile(
    File.fromUri(original.uri.resolve('pubspec.yaml')),
    Uri(path: 'pubspec.yaml'),
  );
  final sourceLib = Directory.fromUri(original.uri.resolve('lib/'));
  if (FileSystemEntity.typeSync(sourceLib.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw FormatException(
      'Expected a regular replacement source directory: ${sourceLib.path}.',
    );
  }
  for (final entity in sourceLib.listSync(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is Directory) continue;
    if (entity is! File) {
      throw FormatException(
        'Unexpected replacement source entry: ${entity.path}.',
      );
    }
    copyFile(
      entity,
      Uri.parse(
        entity.uri.toString().substring(original.uri.toString().length),
      ),
    );
  }
  _useStagedSources(stagedManifest, sources, includeDev: true);
  return destination;
}

void _wireReferenceRouter(Directory app) {
  final file = File.fromUri(app.uri.resolve('lib/main.dart'));
  final source = file.readAsStringSync();
  const call = 'void main() => runApp(createApp());';
  if (call.allMatches(source).length != 1) {
    throw const FormatException(
      'Expected the generated createApp entry point.',
    );
  }
  final composition = source.replaceFirst(call, '''
void main() {
  final settings = VfStarterConfig.fromEnvironment();
  runApp(
    createApp(
      settings: settings,
      additionalModules: [
        ReferenceRouterAdapter.declare(
          routes: [
            VfRouteDefinition(
              path: '/',
              builder: (_, _) => VfStarterApp(config: settings),
            ),
          ],
        ),
      ],
    ),
  );
}''');
  file.writeAsStringSync(
    "import 'package:reference_router/reference_router.dart';\n"
    "import 'package:vf_flutter/navigation_adapter.dart';\n"
    '$composition',
  );
}

void _verifyResolvedSources(Directory app, Map<String, Directory> sources) {
  final file = File.fromUri(app.uri.resolve('.dart_tool/package_config.json'));
  final config = jsonDecode(file.readAsStringSync()) as Map;
  for (final item in (config['packages'] as List).cast<Map>()) {
    final name = item['name'] as String;
    if (name != 'reference_router' &&
        name != 'v_cli_flutter' &&
        !name.startsWith('vf_')) {
      continue;
    }
    final directory = Directory.fromUri(
      file.uri.resolve(item['rootUri'] as String),
    );
    if (directory.resolveSymbolicLinksSync() !=
        sources[name]?.resolveSymbolicLinksSync()) {
      throw FormatException(
        '$name resolved outside the local source staging directory.',
      );
    }
  }
}
