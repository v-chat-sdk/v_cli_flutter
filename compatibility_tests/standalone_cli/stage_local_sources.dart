import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

typedef _Source = ({Directory directory, YamlMap manifest, Version version});
typedef _Edit = ({int start, int end, String text});

void main(List<String> arguments) {
  if (arguments.isEmpty) {
    stderr.writeln(
      'Usage: dart run compatibility_tests/standalone_cli/stage_local_sources.dart '
      '<outside-workspace-parent> [package ...]',
    );
    exitCode = 64;
    return;
  }

  try {
    final script = File(
      File.fromUri(Platform.script).resolveSymbolicLinksSync(),
    );
    final workspace = script.parent.parent.parent;
    final parent = Directory(
      Directory(arguments.first).resolveSymbolicLinksSync(),
    );
    if (_isInside(parent, workspace)) {
      throw FormatException('Choose a fixture parent outside the workspace.');
    }
    final packages = arguments.length == 1 ? ['vf_cli'] : arguments.skip(1);
    final paths = _stage(workspace, parent, packages);
    stdout.writeln(jsonEncode(paths));
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

Map<String, Object> _stage(
  Directory workspace,
  Directory parent,
  Iterable<String> packages,
) {
  final workspaceManifest = _readManifest(workspace);
  final members = workspaceManifest['workspace'];
  if (members is! YamlList) {
    throw FormatException('The checkout does not declare workspace members.');
  }

  final sources = <String, _Source>{};
  final manifests = <String, String>{};
  final pending = packages.toSet();
  while (pending.isNotEmpty) {
    final name = pending.first;
    pending.remove(name);
    if (manifests.containsKey(name)) continue;
    final source = sources.putIfAbsent(
      name,
      () => _readSource(name, workspace, members),
    );
    manifests[name] = _stageManifest(source, (dependency, constraint) {
      final sibling = sources.putIfAbsent(
        dependency,
        () => _readSource(dependency, workspace, members),
      );
      if (!VersionConstraint.parse(constraint).allows(sibling.version)) {
        throw FormatException(
          '$name requires $dependency $constraint but the workspace has '
          '${sibling.version}.',
        );
      }
      pending.add(dependency);
    });
  }

  final fixture = parent.createTempSync('vf-sources-');
  final stagedPaths = <String, String>{};
  final workspaceAnalysis = File.fromUri(
    workspace.uri.resolve('analysis_options.yaml'),
  );
  try {
    if (workspaceAnalysis.existsSync()) {
      // Flutter packages include the shared policy from their parent.
      workspaceAnalysis.copySync(
        fixture.uri.resolve('analysis_options.yaml').toFilePath(),
      );
    }
    for (final name in manifests.keys.toList()..sort()) {
      final destination = Directory.fromUri(fixture.uri.resolve('$name/'))
        ..createSync();
      _copyContents(sources[name]!.directory, destination, packageRoot: true);
      final analysis = File.fromUri(
        destination.uri.resolve('analysis_options.yaml'),
      );
      if (!analysis.existsSync() && workspaceAnalysis.existsSync()) {
        workspaceAnalysis.copySync(analysis.path);
      } else if (analysis.existsSync() && workspaceAnalysis.existsSync()) {
        final options = analysis.readAsStringSync();
        final stageOptions = options.replaceFirst(
          '../../analysis_options.yaml',
          '../analysis_options.yaml',
        );
        if (stageOptions != options) analysis.writeAsStringSync(stageOptions);
      }
      File.fromUri(destination.uri.resolve('pubspec.yaml'))
          .writeAsStringSync(manifests[name]!);
      stagedPaths[name] = destination.path;
    }
  } catch (_) {
    fixture.deleteSync(recursive: true);
    rethrow;
  }
  return {'directory': fixture.path, 'packages': stagedPaths};
}

_Source _readSource(String name, Directory workspace, YamlList members) {
  final frameworkPath = 'packages/$name';
  final relativePath = members.contains(frameworkPath)
      ? frameworkPath
      : 'community/$name';
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name) ||
      !members.contains(relativePath)) {
    throw FormatException('Unknown VF workspace package "$name".');
  }
  final directory = Directory(
    Directory.fromUri(workspace.uri.resolve('$relativePath/'))
        .resolveSymbolicLinksSync(),
  );
  if (!_isInside(directory, workspace)) {
    throw FormatException('Package "$name" resolves outside the workspace.');
  }
  final manifest = _readManifest(directory);
  final version = manifest['version'];
  if (manifest['name'] != name || version is! String) {
    throw FormatException('Expected a name and version for package "$name".');
  }
  return (
    directory: directory,
    manifest: manifest,
    version: Version.parse(version),
  );
}

YamlMap _readManifest(Directory directory) {
  final file = File.fromUri(directory.uri.resolve('pubspec.yaml'));
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FormatException('Expected a regular manifest at ${file.path}.');
  }
  final document = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
  if (document is! YamlMap) {
    throw FormatException('Expected a manifest mapping at ${file.path}.');
  }
  return document;
}

String _stageManifest(
  _Source source,
  void Function(String dependency, String constraint) visit,
) {
  final manifest = source.manifest;
  final file = File.fromUri(source.directory.uri.resolve('pubspec.yaml'));
  final contents = file.readAsStringSync();
  final newline = contents.contains('\r\n') ? '\r\n' : '\n';
  final edits = <_Edit>[];

  final publication = manifest.nodes['publish_to'];
  if (publication == null) {
    edits.add((start: 0, end: 0, text: 'publish_to: none$newline'));
  } else if (publication.value != 'none') {
    edits.add((
      start: publication.span.start.offset,
      end: publication.span.end.offset,
      text: 'none',
    ));
  }

  if (manifest.containsKey('workspace') ||
      manifest.containsKey('dependency_overrides')) {
    throw FormatException(
      '${file.path} contains nested workspace or override metadata.',
    );
  }
  final resolution = manifest.nodes['resolution'];
  if (resolution != null) {
    final key = _blockKey(manifest, 'resolution', contents);
    if (resolution.value != 'workspace' ||
        resolution.span.end.line != key.span.start.line) {
      throw FormatException('Expected workspace resolution in ${file.path}.');
    }
    final start = key.span.start.offset - key.span.start.column;
    final lineEnd = contents.indexOf('\n', resolution.span.end.offset);
    edits.add((
      start: start,
      end: lineEnd == -1 ? contents.length : lineEnd + 1,
      text: '',
    ));
  }

  for (final section in ['dependencies', 'dev_dependencies']) {
    final dependencies = manifest[section];
    if (dependencies == null) continue;
    if (dependencies is! YamlMap) {
      throw FormatException('Expected a $section mapping in ${file.path}.');
    }
    for (final dependency in dependencies.nodes.keys.whereType<YamlScalar>()) {
      final name = dependency.value;
      if (name is! String || !_isVfPackage(name)) continue;
      final constraint = dependencies.nodes[dependency]!;
      if (constraint.value is! String ||
          constraint.span.start.line != dependency.span.start.line ||
          constraint.span.end.line != dependency.span.start.line) {
        throw FormatException(
          'Expected an inline version constraint for $name in ${file.path}.',
        );
      }
      _blockKey(dependencies, name, contents);
      visit(name, constraint.value as String);
      final indent = ' ' * (dependency.span.start.column + 2);
      final colon = contents.indexOf(':', dependency.span.end.offset);
      edits.add((
        start: colon + 1,
        end: constraint.span.end.offset,
        text: '$newline${indent}path: ${jsonEncode('../$name')}',
      ));
    }
  }

  var staged = contents;
  for (final edit
      in edits..sort((left, right) => right.start.compareTo(left.start))) {
    staged = staged.replaceRange(edit.start, edit.end, edit.text);
  }
  // Parse the rewritten document before creating the fixture.
  loadYaml(staged, sourceUrl: file.uri);
  return staged;
}

YamlScalar _blockKey(YamlMap map, String name, String contents) {
  final key = map.nodes.keys.whereType<YamlScalar>().firstWhere(
    (node) => node.value == name,
  );
  final start = key.span.start;
  final lineStart = start.offset - start.column;
  if (contents.substring(lineStart, start.offset).trim().isNotEmpty) {
    throw FormatException(
      'Use a block mapping for "$name" in ${start.sourceUrl}.',
    );
  }
  return key;
}

bool _isVfPackage(String name) =>
    name == 'v_cli_flutter' || name.startsWith('vf_');

bool _isInside(Directory directory, Directory root) {
  final path = directory.uri.toFilePath();
  final rootPath = root.uri.toFilePath();
  if (Platform.isWindows) {
    return path.toLowerCase().startsWith(rootPath.toLowerCase());
  }
  return path.startsWith(rootPath);
}

void _copyContents(
  Directory source,
  Directory destination, {
  bool packageRoot = false,
}) {
  const localMetadata = {'.git', '.dart_tool', 'pubspec_overrides.yaml'};
  const packageMetadata = {'pubspec.yaml', 'pubspec.lock', 'build'};
  for (final entry in source.listSync(followLinks: false)) {
    final name = entry.path.split(Platform.pathSeparator).last;
    if (localMetadata.contains(name) ||
        (packageRoot && packageMetadata.contains(name))) {
      continue;
    }
    final target = File.fromUri(
      destination.uri.resolveUri(Uri(pathSegments: [name])),
    );
    if (entry is Directory) {
      final directory = Directory(target.path)..createSync();
      _copyContents(entry, directory);
    } else if (entry is File) {
      entry.copySync(target.path);
    } else {
      throw FormatException('Expected a regular source file at ${entry.path}.');
    }
  }
}
