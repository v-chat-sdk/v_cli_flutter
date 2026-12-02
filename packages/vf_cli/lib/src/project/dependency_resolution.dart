import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import '../command_context.dart';
import '../flutter/toolchain_probe.dart';
import '../process_runner.dart';
import 'generation_plan.dart';
import 'module_selection.dart';
import 'project_provider_resolution.dart';

/// Validates and executes the separate dependency step of a reviewed plan.
final class DependencyResolution {
  DependencyResolution._(
    this.plan,
    this.context,
    this.tool,
    this.effects,
    this.excluded,
    this.offline,
  );

  final GenerationPlan plan;
  final CommandContext context;
  final FlutterToolInvocation tool;
  final List<Map<String, Object?>> effects;
  final Set<String> excluded;
  final bool offline;

  /// Checks the rebuilt approval and tool source without launching a child.
  static Future<DependencyResolution> prepare(
    GenerationPlan plan,
    CommandContext context,
    String? flutter, {
    required bool offline,
  }) async {
    if (!plan.requiresDependencyResolution) {
      throw const FormatException(
        'This plan has no approved dependency resolution step.',
      );
    }
    final hostedUrl = Platform.environment['PUB_HOSTED_URL'];
    if (hostedUrl != null &&
        hostedUrl.isNotEmpty &&
        hostedUrl != 'https://pub.dev') {
      throw const FormatException(
        'Unset PUB_HOSTED_URL before resolving approved pub.dev dependencies.',
      );
    }
    if (_read(plan.root, 'pubspec_overrides.yaml') != null) {
      throw const FormatException(
        'Remove pubspec_overrides.yaml and preview again before resolving.',
      );
    }
    final writes = {
      for (final write in plan.writes) write.relativePath: write.content,
    };
    final source = writes['pubspec.yaml'] ?? _read(plan.root, 'pubspec.yaml');
    final pubspec = _yaml(source);
    final direct = pubspec['dependencies'];
    if (direct is! YamlMap || pubspec['name'] is! String) {
      throw const FormatException('Cannot verify the approved pubspec.');
    }
    if (pubspec.containsKey('dependency_overrides')) {
      throw const FormatException(
        'Remove dependency_overrides and preview again before resolving.',
      );
    }
    final effects = plan.dependencyEffects;
    for (final section in ['dependencies', 'dev_dependencies']) {
      final dependencies = pubspec[section];
      if (dependencies == null) continue;
      if (dependencies is! YamlMap) {
        throw const FormatException('Cannot verify dependency sources.');
      }
      for (final entry in dependencies.entries) {
        final declaration = entry.value;
        if (declaration is String) continue;
        if (declaration is! YamlMap) {
          throw const FormatException('Unsupported dependency source.');
        }
        if (declaration.length == 1 &&
            const {'flutter', 'dart'}.contains(declaration['sdk'])) {
          continue;
        }
        final path = declaration['path'];
        if (declaration.length != 1 ||
            path is! String ||
            !_vendorPath.hasMatch(path)) {
          throw const FormatException(
            'Only reviewed hosted, Flutter SDK, and managed path sources can be resolved.',
          );
        }
        final approved = effects.any(
          (effect) =>
              effect['package'] == entry.key &&
              effect['path'] == path &&
              effect['source'] == 'path' &&
              effect['action'] == 'add',
        );
        final witness = plan.expectedWitnessSha256['$path/pubspec.yaml'];
        if (!approved && witness == null) {
          throw const FormatException(
            'The managed path source was not included in the approval.',
          );
        }
        final vendor = _yaml(
          writes['$path/pubspec.yaml'] ??
              _read(plan.root, '$path/pubspec.yaml'),
        );
        if (vendor['name'] != entry.key ||
            vendor.containsKey('dependency_overrides')) {
          throw const FormatException('Cannot verify the managed path source.');
        }
        final dependencies = vendor['dependencies'];
        if (dependencies != null &&
            (dependencies is! YamlMap ||
                dependencies.values.any(
                  (value) =>
                      value is! String &&
                      !(value is YamlMap &&
                          value.length == 1 &&
                          const {'flutter', 'dart'}.contains(value['sdk'])),
                ))) {
          throw const FormatException(
            'The managed path source has unsupported dependency sources.',
          );
        }
      }
    }
    final seen = <String>{};
    for (final effect in effects) {
      final name = effect['package'];
      if (name is! String ||
          !_packageName.hasMatch(name) ||
          !seen.add(name) ||
          effect['resolution'] != 'requires_separate_approval' ||
          effect['buildHooks'] != 'unverified') {
        throw const FormatException('Unsupported approved dependency effect.');
      }
      if (effect['source'] == 'hosted') {
        final constraint = effect['constraint'];
        if (constraint is! String || direct[name] != constraint) {
          throw const FormatException(
            'The approved hosted dependency does not match pubspec.yaml.',
          );
        }
        try {
          VersionConstraint.parse(constraint);
        } on FormatException {
          throw const FormatException('Invalid approved hosted constraint.');
        }
      } else if (effect['source'] == 'path') {
        final path = effect['path'];
        final action = effect['action'];
        if (path is! String ||
            !_vendorPath.hasMatch(path) ||
            !const {'add', 'remove'}.contains(action)) {
          throw const FormatException('Unsupported approved path dependency.');
        }
        if (action == 'add') {
          final entry = direct[name];
          if (entry is! YamlMap || entry.length != 1 || entry['path'] != path) {
            throw const FormatException(
              'The approved path dependency does not match pubspec.yaml.',
            );
          }
          final vendor = _yaml(
            writes['$path/pubspec.yaml'] ??
                _read(plan.root, '$path/pubspec.yaml'),
          );
          if (vendor['name'] != name || vendor['version'] is! String) {
            throw const FormatException(
              'Cannot verify the approved vendored package.',
            );
          }
          try {
            Version.parse(vendor['version'] as String);
          } on FormatException {
            throw const FormatException('Invalid vendored package version.');
          }
        } else if (direct.containsKey(name)) {
          throw const FormatException(
            'The removed dependency is still declared directly.',
          );
        }
      } else {
        throw const FormatException('Unsupported approved dependency source.');
      }
    }
    final excluded = <String>{};
    final operations = plan.intent['operations'];
    if (operations is List) {
      for (final op in operations) {
        if (op is Map && op['type'] == 'capability.exclude') {
          final removed = op['removedPackages'];
          final provider = op['provider'];
          final after = op['after'];
          final packages = after is Map ? after['packages'] : null;
          final owner = provider is String
              ? ModuleSelection.officialProviderPackage(provider)
              : null;
          if (removed is! List ||
              removed.any(
                (name) => name is! String || !_packageName.hasMatch(name),
              ) ||
              owner == null ||
              packages is! List ||
              packages.any(
                (name) => name is! String || !_packageName.hasMatch(name),
              ) ||
              packages.toSet().length != packages.length) {
            throw const FormatException(
              'Cannot verify the approved exclusion.',
            );
          }
          excluded.addAll(removed.cast<String>());
          if (!packages.contains(owner)) excluded.add(owner);
        }
      }
    }
    for (final name in excluded) {
      if (direct.containsKey(name)) {
        throw const FormatException(
          'An excluded package remains a direct dependency.',
        );
      }
    }
    if (effects.isEmpty &&
        !(operations is List &&
            operations.any(
              (op) => op is Map && op['type'] == 'capability.exclude',
            ))) {
      throw const FormatException(
        'No eligible dependency effects were approved.',
      );
    }
    final tool = await ToolchainProbe(context).selectFlutter(flutter);
    if (tool.sdkRoot == null || tool.prefix.length != 2) {
      throw const FormatException(
        'Choose a recognized installed Flutter SDK for dependency resolution.',
      );
    }
    // Re-select using the normal stock-discovery path. It checks that the
    // cached Dart executable has a native host binary header even when the
    // caller originally supplied an explicit launcher.
    final sdkRoot = tool.sdkRoot!;
    final checked = await resolveFlutterTool(
      override: null,
      workingDirectory: context.workingDirectory,
      fileExists: context.fileExists,
      windows: Platform.isWindows,
      environment: {
        ...Platform.environment,
        'PATH': '$sdkRoot${Platform.pathSeparator}bin',
        'FLUTTER_ROOT': sdkRoot,
      },
    );
    if (checked.sdkRoot != sdkRoot ||
        checked.executable != tool.executable ||
        checked.prefix.length != tool.prefix.length ||
        !List.generate(
          tool.prefix.length,
          (i) => checked.prefix[i] == tool.prefix[i],
        ).every((value) => value)) {
      throw const FormatException(
        'Choose a recognized installed Flutter SDK for dependency resolution.',
      );
    }
    return DependencyResolution._(
      plan,
      context,
      tool,
      effects,
      excluded,
      offline,
    );
  }

  /// Returns a bounded public outcome, never a child's raw output.
  Future<({String outcome, String fileOutcome, String message})> run() async {
    final before = _fileOutcome();
    if (before != 'committed' || !_witnessesCurrent(includeSolverFiles: true)) {
      return (
        outcome: 'failed',
        fileOutcome: before,
        message: 'Checked project files changed or could not be verified before dependency resolution. Inspect them before retrying.',
      );
    }
    var failure =
        'Dependency resolution failed. Inspect the project and retry after reviewing the failure locally.';
    var successful = false;
    try {
      final result = await runSetupProcess(
        context.runProcess,
        tool.executable,
        [
          ...tool.prefix,
          '--no-version-check',
          'pub',
          'get',
          if (offline) '--offline',
        ],
        workingDirectory: plan.root.path,
        timeout: const Duration(minutes: 5),
      );
      successful = result.exitCode == 0;
      if (!successful) failure = 'Dependency resolution exited unsuccessfully. Inspect the project before retrying.';
    } on TimeoutException {
      failure = 'Dependency resolution timed out. Inspect the project before retrying.';
    } on ProcessException {
      failure = 'Dependency resolution could not start. Check the selected Flutter SDK.';
    } catch (_) {
      failure = 'Dependency resolution could not complete. Inspect the project before retrying.';
    }
    final outcome = _fileOutcome();
    if (outcome != 'committed' || !_witnessesCurrent()) {
      return (
        outcome: 'failed',
        fileOutcome: outcome,
        message: 'Checked project files changed or could not be verified during dependency resolution. Inspect them before retrying.',
      );
    }
    if (!successful) {
      return (outcome: 'failed', fileOutcome: outcome, message: failure);
    }
    try {
      _verify();
      if (_fileOutcome() != 'committed' || !_witnessesCurrent()) {
        throw const FormatException();
      }
      return (
        outcome: 'resolved',
        fileOutcome: 'committed',
        message: 'Dependencies resolved and local metadata verified.',
      );
    } catch (_) {
      return (
        outcome: 'failed',
        fileOutcome: _fileOutcome(),
        message: 'Dependency resolution completed, but the approved project or local dependency metadata could not be verified. Inspect it before retrying.',
      );
    }
  }

  String _fileOutcome() {
    try {
      for (final entry in plan.postimageSha256.entries) {
        final source = _read(plan.root, entry.key);
        if (source == null || _digest(source) != entry.value) {
          return 'committed_modified';
        }
      }
      for (final path in plan.expectedRemovalSha256.keys) {
        if (_read(plan.root, path) != null) return 'committed_modified';
      }
      return 'committed';
    } catch (_) {
      return 'unconfirmed';
    }
  }

  bool _witnessesCurrent({bool includeSolverFiles = false}) {
    try {
      for (final entry in plan.expectedWitnessSha256.entries) {
        if (!includeSolverFiles && _solverFiles.contains(entry.key)) continue;
        final source = _read(plan.root, entry.key);
        if ((source == null ? null : _digest(source)) != entry.value) {
          return false;
        }
      }
      return _read(plan.root, 'pubspec_overrides.yaml') == null;
    } catch (_) {
      return false;
    }
  }

  void _verify() {
    final root = plan.root;
    if (_read(root, 'pubspec_overrides.yaml') != null) {
      throw const FormatException();
    }
    final pubspec = _yaml(_read(root, 'pubspec.yaml'));
    final name = pubspec['name'];
    final direct = pubspec['dependencies'];
    final metadata = {for (final path in _solverFiles) path: _read(root, path)};
    final hostedHashes = <({Directory root, String path, String value})>[];
    final lock = _yaml(metadata['pubspec.lock'])['packages'];
    final config = _json(metadata['.dart_tool/package_config.json'], 2);
    final graph = _json(metadata['.dart_tool/package_graph.json'], 1);
    if (name is! String || direct is! YamlMap || lock is! YamlMap) {
      throw const FormatException();
    }
    final configEntries = _entries(config);
    final graphEntries = _entries(graph);
    final roots = graph['roots'];
    final project = graphEntries[name];
    final projectConfig = configEntries[name];
    final rootUri = projectConfig?['rootUri'];
    if (roots is! List ||
        !roots.contains(name) ||
        project == null ||
        rootUri is! String ||
        root.uri.resolve('.dart_tool/package_config.json').resolve(rootUri) !=
            root.uri) {
      throw const FormatException();
    }
    final directEdges = _edges(project);
    if (direct.keys.any((key) => key is! String) ||
        directEdges.toSet().length != direct.length ||
        !directEdges.toSet().containsAll(direct.keys)) {
      throw const FormatException();
    }
    final reachable = <String>{name};
    final pending = [...directEdges];
    while (pending.isNotEmpty) {
      final next = pending.removeLast();
      if (!reachable.add(next)) continue;
      final entry = graphEntries[next];
      if (entry == null) throw const FormatException();
      pending.addAll(_edges(entry));
    }
    for (final effect in effects) {
      final package = effect['package'] as String;
      if (effect['action'] == 'remove') {
        if (direct.containsKey(package) || directEdges.contains(package)) {
          throw const FormatException();
        }
        continue;
      }
      final entry = lock[package];
      final configured = configEntries[package];
      final graphEntry = graphEntries[package];
      if (entry is! YamlMap ||
          entry['dependency'] != 'direct main' ||
          entry['source'] != effect['source'] ||
          entry['version'] is! String ||
          configured == null ||
          graphEntry == null ||
          !directEdges.contains(package) ||
          !reachable.contains(package) ||
          graphEntry['version'] != entry['version']) {
        throw const FormatException();
      }
      final resolvedVersion = Version.parse(entry['version'] as String);
      final packageRoot = configured['rootUri'];
      if (packageRoot is! String || configured['packageUri'] != 'lib/') {
        throw const FormatException();
      }
      final uri = root.uri
          .resolve('.dart_tool/package_config.json')
          .resolve(packageRoot);
      if (uri.scheme != 'file' ||
          uri.authority.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment) {
        throw const FormatException();
      }
      final description = entry['description'];
      if (effect['source'] == 'hosted') {
        if (!VersionConstraint.parse(effect['constraint'] as String)
                .allows(resolvedVersion) ||
            description is! YamlMap ||
            description['name'] != package ||
            description['url'] != 'https://pub.dev' ||
            direct[package] != effect['constraint']) {
          throw const FormatException();
        }
        final cache =
            Platform.environment['PUB_CACHE'] ??
            (Platform.isWindows
                ? '${Platform.environment['LOCALAPPDATA']}/Pub/Cache'
                : '${Platform.environment['HOME']}/.pub-cache');
        if (cache.startsWith('null/')) throw const FormatException();
        final lockHash = description['sha256'];
        if (lockHash is! String || !_hostedHash.hasMatch(lockHash)) {
          throw const FormatException();
        }
        final cacheRoot = Directory(cache);
        final hashPath =
            'hosted-hashes/pub.dev/$package-${entry['version']}.sha256';
        if (_read(cacheRoot, hashPath) != lockHash) {
          throw const FormatException();
        }
        hostedHashes.add((root: cacheRoot, path: hashPath, value: lockHash));
        final expected = Directory(
          '$cache/hosted/pub.dev/$package-${entry['version']}',
        );
        final actual = Directory.fromUri(uri);
        if (actual.resolveSymbolicLinksSync() !=
            expected.resolveSymbolicLinksSync()) {
          throw const FormatException();
        }
        final packagePubspec = _yaml(
          _readAbsolute(actual.uri.resolve('pubspec.yaml')),
        );
        if (packagePubspec['name'] != package ||
            packagePubspec['version'] != entry['version']) {
          throw const FormatException();
        }
      } else {
        final path = effect['path'] as String;
        final target = Directory.fromUri(root.uri.resolve('$path/'));
        final vendor = _yaml(_read(root, '$path/pubspec.yaml'));
        if (Directory.fromUri(uri).resolveSymbolicLinksSync() !=
                target.resolveSymbolicLinksSync() ||
            description is! YamlMap ||
            description['path'] != path ||
            description['relative'] != true ||
            vendor['name'] != package ||
            vendor['version'] != entry['version']) {
          throw const FormatException();
        }
      }
    }
    for (final package in excluded) {
      if (direct.containsKey(package) ||
          directEdges.contains(package) ||
          reachable.contains(package) ||
          lock.containsKey(package) ||
          configEntries.containsKey(package) ||
          graphEntries.containsKey(package)) {
        throw const FormatException();
      }
    }
    final provider = ProjectProviderResolution.read(readProjectSettings(root));
    if (provider.status != 'present') throw const FormatException();
    for (final entry in metadata.entries) {
      if (_read(root, entry.key) != entry.value) throw const FormatException();
    }
    for (final hash in hostedHashes) {
      if (_read(hash.root, hash.path) != hash.value) {
        throw const FormatException();
      }
    }
  }
}

final _packageName = RegExp(r'^[a-z][a-z0-9_]*$');
final _hostedHash = RegExp(r'^[a-f0-9]{64}$');
final _vendorPath = RegExp(r'^vf_extensions/[a-z][a-z0-9_.-]*$');
const _solverFiles = {
  'pubspec.lock',
  '.dart_tool/package_config.json',
  '.dart_tool/package_graph.json',
};

String _digest(String source) => sha256.convert(utf8.encode(source)).toString();

String? _read(Directory root, String path) {
  var uri = root.uri;
  final parts = path.split('/');
  if (parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
    throw const FormatException();
  }
  for (final (i, part) in parts.indexed) {
    uri = uri.resolve(part);
    final type = FileSystemEntity.typeSync(
      uri.toFilePath(),
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) return null;
    if (type !=
        (i == parts.length - 1
            ? FileSystemEntityType.file
            : FileSystemEntityType.directory)) {
      throw const FormatException();
    }
    if (i < parts.length - 1) uri = uri.resolve('$part/');
  }
  return _readAbsolute(uri);
}

String _readAbsolute(Uri uri) {
  final file = File.fromUri(uri);
  if (file.lengthSync() > 4 * 1024 * 1024) throw const FormatException();
  return file.readAsStringSync();
}

YamlMap _yaml(String? source) {
  if (source == null) throw const FormatException();
  final result = loadYaml(source);
  if (result is! YamlMap) throw const FormatException();
  return result;
}

Map<String, Object?> _json(String? source, int version) {
  if (source == null) throw const FormatException();
  final result = jsonDecode(source);
  if (result is! Map<String, Object?> || result['configVersion'] != version) {
    throw const FormatException();
  }
  return result;
}

Map<String, Map<String, Object?>> _entries(Map<String, Object?> document) {
  final list = document['packages'];
  if (list is! List) throw const FormatException();
  final result = <String, Map<String, Object?>>{};
  for (final item in list) {
    if (item is! Map<String, Object?> ||
        item['name'] is! String ||
        result.containsKey(item['name'])) {
      throw const FormatException();
    }
    result[item['name'] as String] = item;
  }
  return result;
}

List<String> _edges(Map<String, Object?> entry) {
  final edges = entry['dependencies'];
  if (edges is! List || edges.any((edge) => edge is! String)) {
    throw const FormatException();
  }
  return edges.cast<String>();
}
