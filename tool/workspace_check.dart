import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

const _hostAndToolPackages = {
  'vf_cli',
  'vf_mcp',
  'vf_devtools',
  'vf_testing',
  'dart_mcp',
  'melos',
};

const _devOnlyTestPackages = {'test', 'flutter_test', 'lints', 'flutter_lints'};

const _pureDartPackages = {
  'vf_contracts',
  'vf_core',
  'vf_config',
  'vf_diagnostics',
  'vf_logger',
  'vf_dio',
  'vf_http',
  'vf_cache',
  'vf_mcp',
  'vf_cli',
  'vf_testing',
};

const _allowedVfDependencies = <String, Set<String>>{
  'vf_contracts': {},
  'vf_core': {'vf_contracts'},
  'vf_config': {'vf_contracts'},
  'vf_diagnostics': {'vf_contracts'},
  'vf_logger': {'vf_contracts'},
  'vf_flutter': {
    'vf_core',
    'vf_contracts',
    'vf_config',
    'vf_logger',
    'vf_diagnostics',
  },
  'vf_state': {'vf_core', 'vf_contracts'},
  'vf_router': {'vf_flutter', 'vf_core', 'vf_contracts'},
  'vf_dio': {'vf_core', 'vf_contracts'},
  'vf_http': {'vf_config', 'vf_contracts', 'vf_core'},
  'vf_i18n': {'vf_flutter', 'vf_contracts'},
  'vf_storage': {'vf_flutter', 'vf_contracts'},
  'vf_cache': {'vf_core', 'vf_contracts'},
  'v_cli_flutter': {
    'vf_flutter',
    'vf_contracts',
    'vf_state',
    'vf_router',
    'vf_dio',
    'vf_i18n',
    'vf_storage',
    'vf_cache',
  },
  'vf_testing': {'vf_contracts', 'vf_core'},
  'vf_mcp': {'vf_contracts'},
  'vf_cli': {'vf_contracts', 'vf_mcp'},
  'vf_devtools': {},
};

const _foundationPackages = {
  'vf_contracts',
  'vf_core',
  'vf_config',
  'vf_diagnostics',
  'vf_logger',
  'vf_flutter',
};

const _officialEngineFamilies = {
  'signals',
  'preact_signals',
  'go_router',
  'dio',
  'shared_preferences',
  'flutter_secure_storage',
  'slang',
};

/// Result of validating a VF workspace against dependency and metadata rules.
class WorkspaceCheckResult {
  const WorkspaceCheckResult({
    required this.errors,
    required this.runtimeClosures,
  });

  final List<String> errors;
  final Map<String, Set<String>> runtimeClosures;

  bool get isValid => errors.isEmpty;

  Map<String, Object> toJson() => {
    'valid': isValid,
    'errors': errors,
    'runtimeClosures': {
      for (final entry in runtimeClosures.entries)
        entry.key: entry.value.toList()..sort(),
    },
  };
}

typedef _PackageManifest = ({
  String name,
  String relativePath,
  Directory directory,
  Set<String> dependencies,
  Set<String> devDependencies,
});

/// Validates workspace manifests, lockfile, Pub JSON, closures, and metadata.
WorkspaceCheckResult validateWorkspace(Directory root) {
  final errors = <String>[];
  final runtimeClosures = <String, Set<String>>{};
  if (!root.existsSync()) {
    return WorkspaceCheckResult(
      errors: ['Workspace root does not exist: ${root.path}'],
      runtimeClosures: runtimeClosures,
    );
  }
  final canonicalRoot = Directory(root.resolveSymbolicLinksSync());
  final rootPubspecFile = File.fromUri(
    canonicalRoot.uri.resolve('pubspec.yaml'),
  );
  final rootManifest = _readYamlMap(rootPubspecFile, errors);
  if (rootManifest == null) {
    return WorkspaceCheckResult(
      errors: errors,
      runtimeClosures: runtimeClosures,
    );
  }
  final rootName = rootManifest['name'];
  if (rootName is! String || rootName.isEmpty) {
    errors.add('Root pubspec.yaml must declare a non-empty string name.');
    return WorkspaceCheckResult(
      errors: errors,
      runtimeClosures: runtimeClosures,
    );
  }
  if (rootManifest.containsKey('dependency_overrides')) {
    errors.add('Root pubspec.yaml must not declare dependency_overrides.');
  }
  if (File.fromUri(canonicalRoot.uri.resolve('pubspec_overrides.yaml'))
      .existsSync()) {
    errors.add('Root pubspec_overrides.yaml is forbidden.');
  }
  final rootDeps = _readDependencySection(
    rootManifest,
    'dependencies',
    'pubspec.yaml',
    errors,
  );
  if (rootDeps.isNotEmpty) {
    errors.add(
      'Root workspace pubspec.yaml must not declare runtime dependencies: '
      '${(rootDeps.toList()..sort()).join(', ')}.',
    );
  }
  final rootDevDeps = _readDependencySection(
    rootManifest,
    'dev_dependencies',
    'pubspec.yaml',
    errors,
  );
  final members = _loadWorkspaceMembers(canonicalRoot, rootManifest, errors);
  _checkUndeclaredPackages(canonicalRoot, members, errors);
  _checkNestedMetadata(canonicalRoot, members, errors);
  final lockedPackages = _readLockfile(canonicalRoot, errors);
  const retiredSdk = 'vf_plugin_sdk';
  if (members.containsKey(retiredSdk) ||
      (lockedPackages?.contains(retiredSdk) ?? false)) {
    errors.add(
      'Retired package "$retiredSdk" is present in workspace resolution.',
    );
  }
  _checkPackageConfig(canonicalRoot, rootName, members, lockedPackages, errors);
  final graph = _readPackageGraph(
    canonicalRoot,
    rootName,
    rootDeps,
    rootDevDeps,
    members,
    lockedPackages,
    errors,
  );
  final runtimeGraph = _buildRuntimeGraph(members, graph);
  _checkCycles(runtimeGraph, errors);
  _computeAndValidateClosures(
    members,
    runtimeGraph,
    graph,
    runtimeClosures,
    errors,
  );
  return WorkspaceCheckResult(errors: errors, runtimeClosures: runtimeClosures);
}

void main(List<String> arguments) {
  String? rootPath;
  var asJson = false;
  for (var i = 0; i < arguments.length; i++) {
    final arg = arguments[i];
    if (arg == '--json') {
      asJson = true;
    } else if (arg == '--root' && i + 1 < arguments.length) {
      rootPath = arguments[++i];
    } else if (arg.startsWith('--root=')) {
      rootPath = arg.substring('--root='.length);
    } else {
      stderr.writeln(
        'Usage: dart run tool/workspace_check.dart [--root <path>] [--json]',
      );
      exitCode = 64;
      return;
    }
  }
  final root = rootPath == null ? Directory.current : Directory(rootPath);
  final result = validateWorkspace(root);
  if (asJson) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(result.toJson()));
  } else if (result.isValid) {
    stdout.writeln(
      'Workspace check passed for ${result.runtimeClosures.length} package(s).',
    );
  } else {
    for (final error in result.errors) {
      stderr.writeln('ERROR: $error');
    }
  }
  if (!result.isValid) {
    exitCode = 1;
  }
}

YamlMap? _readYamlMap(File file, List<String> errors) {
  if (!file.existsSync()) {
    errors.add('Missing required file: ${file.path}');
    return null;
  }
  try {
    final parsed = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
    if (parsed is! YamlMap) {
      errors.add('Expected a YAML mapping in ${file.path}.');
      return null;
    }
    return parsed;
  } on YamlException catch (error) {
    errors.add('Invalid YAML in ${file.path}: ${error.message}');
    return null;
  }
}

Set<String> _readDependencySection(
  YamlMap manifest,
  String section,
  String label,
  List<String> errors,
) {
  final raw = manifest[section];
  if (raw == null) {
    return <String>{};
  }
  if (raw is! YamlMap) {
    errors.add('Expected $section in $label to be a mapping.');
    return <String>{};
  }
  final names = <String>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      errors.add('Expected string dependency key in $label ($section).');
      continue;
    }
    names.add(key);
    final value = entry.value;
    if (value is YamlMap && value.containsKey('path')) {
      errors.add(
        'Forbidden path dependency metadata for "$key" in $label ($section).',
      );
    }
  }
  return names;
}

Map<String, _PackageManifest> _loadWorkspaceMembers(
  Directory canonicalRoot,
  YamlMap rootManifest,
  List<String> errors,
) {
  final workspaceRaw = rootManifest['workspace'];
  if (workspaceRaw is! YamlList || workspaceRaw.isEmpty) {
    errors.add('Root pubspec.yaml must declare a non-empty workspace list.');
    return {};
  }
  final members = <String, _PackageManifest>{};
  final seenPaths = <String>{};
  for (final entry in workspaceRaw) {
    if (entry is! String || entry.isEmpty) {
      errors.add('Workspace entry must be a non-empty string.');
      continue;
    }
    if (entry.startsWith('/') || entry.contains('..')) {
      errors.add(
        'Workspace member path must stay relative inside root: $entry',
      );
      continue;
    }
    if (!seenPaths.add(entry)) {
      errors.add('Duplicate workspace member path: $entry');
      continue;
    }
    final memberDir = Directory.fromUri(canonicalRoot.uri.resolve('$entry/'));
    if (!memberDir.existsSync()) {
      errors.add('Declared workspace member directory is missing: $entry');
      continue;
    }
    final canonicalMember = Directory(memberDir.resolveSymbolicLinksSync());
    if (!_isInside(canonicalMember, canonicalRoot)) {
      errors.add('Workspace member resolves outside root: $entry');
      continue;
    }
    final pubspecFile = File.fromUri(
      canonicalMember.uri.resolve('pubspec.yaml'),
    );
    final manifest = _readYamlMap(pubspecFile, errors);
    if (manifest == null) {
      continue;
    }
    final name = manifest['name'];
    if (name is! String || name.isEmpty) {
      errors.add('Workspace member $entry/pubspec.yaml must declare a name.');
      continue;
    }
    if (members.containsKey(name)) {
      errors.add('Duplicate workspace package name: $name');
      continue;
    }
    if (manifest['resolution'] != 'workspace') {
      errors.add('$entry/pubspec.yaml must declare "resolution: workspace".');
    }
    if (manifest.containsKey('workspace')) {
      errors.add('$entry/pubspec.yaml must not declare a nested workspace.');
    }
    if (manifest.containsKey('dependency_overrides')) {
      errors.add('$entry/pubspec.yaml must not declare dependency_overrides.');
    }
    final deps = _readDependencySection(
      manifest,
      'dependencies',
      '$entry/pubspec.yaml',
      errors,
    );
    final devDeps = _readDependencySection(
      manifest,
      'dev_dependencies',
      '$entry/pubspec.yaml',
      errors,
    );
    members[name] = (
      name: name,
      relativePath: entry,
      directory: canonicalMember,
      dependencies: deps,
      devDependencies: devDeps,
    );
  }
  return members;
}

void _checkUndeclaredPackages(
  Directory canonicalRoot,
  Map<String, _PackageManifest> members,
  List<String> errors,
) {
  final packagesDir = Directory.fromUri(canonicalRoot.uri.resolve('packages/'));
  if (!packagesDir.existsSync()) {
    return;
  }
  final declaredPaths = members.values.map((m) => m.relativePath).toSet();
  for (final entity in packagesDir.listSync(followLinks: false)) {
    if (entity is! Directory) {
      continue;
    }
    final name = entity.uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .last;
    final pubspec = File.fromUri(entity.uri.resolve('pubspec.yaml'));
    if (pubspec.existsSync() && !declaredPaths.contains('packages/$name')) {
      errors.add(
        'Undeclared package under packages/: packages/$name is missing from '
        'root workspace list.',
      );
    }
  }
}

void _checkNestedMetadata(
  Directory canonicalRoot,
  Map<String, _PackageManifest> members,
  List<String> errors,
) {
  const forbiddenFiles = [
    'pubspec.lock',
    'pubspec_overrides.yaml',
    '.dart_tool/package_config.json',
    '.dart_tool/package_graph.json',
  ];
  for (final member in members.values) {
    for (final relative in forbiddenFiles) {
      final file = File.fromUri(member.directory.uri.resolve(relative));
      if (file.existsSync()) {
        errors.add(
          'Forbidden nested package metadata found: '
          '${member.relativePath}/$relative',
        );
      }
    }
  }
}

Set<String>? _readLockfile(Directory canonicalRoot, List<String> errors) {
  final lockFile = File.fromUri(canonicalRoot.uri.resolve('pubspec.lock'));
  final lock = _readYamlMap(lockFile, errors);
  if (lock == null) {
    return null;
  }
  final packages = lock['packages'];
  if (packages is! YamlMap) {
    errors.add('Root pubspec.lock must contain a packages mapping.');
    return null;
  }
  final locked = <String>{};
  for (final entry in packages.entries) {
    final name = entry.key;
    final details = entry.value;
    if (name is! String || details is! YamlMap) {
      continue;
    }
    locked.add(name);
    if (details['source'] == 'path') {
      errors.add(
        'Root pubspec.lock contains forbidden source: path entry for "$name".',
      );
    }
    final dependency = details['dependency'];
    if (dependency is String && dependency.contains('overridden')) {
      errors.add(
        'Root pubspec.lock contains forbidden overridden dependency "$name".',
      );
    }
  }
  return locked;
}

void _checkPackageConfig(
  Directory canonicalRoot,
  String rootName,
  Map<String, _PackageManifest> members,
  Set<String>? lockedPackages,
  List<String> errors,
) {
  final configFile = File.fromUri(
    canonicalRoot.uri.resolve('.dart_tool/package_config.json'),
  );
  if (!configFile.existsSync()) {
    errors.add('Missing root .dart_tool/package_config.json.');
    return;
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(configFile.readAsStringSync());
  } on FormatException catch (error) {
    errors.add('Invalid JSON in .dart_tool/package_config.json: $error');
    return;
  }
  if (decoded is! Map<String, Object?> || decoded['packages'] is! List) {
    errors.add('Malformed .dart_tool/package_config.json structure.');
    return;
  }
  final configEntries = <String, String>{};
  for (final item in decoded['packages'] as List<Object?>) {
    if (item is! Map<String, Object?>) {
      continue;
    }
    final name = item['name'];
    final rootUri = item['rootUri'];
    if (name is String && rootUri is String) {
      configEntries[name] = rootUri;
    }
  }
  final workspacePackages = <String, Directory>{
    rootName: canonicalRoot,
    for (final member in members.values) member.name: member.directory,
  };
  for (final entry in workspacePackages.entries) {
    final rawUri = configEntries[entry.key];
    if (rawUri == null) {
      errors.add(
        'Workspace package "${entry.key}" is missing from '
        '.dart_tool/package_config.json.',
      );
      continue;
    }
    final resolvedUri = configFile.uri.resolve(rawUri);
    final resolvedDir = Directory.fromUri(resolvedUri);
    if (!resolvedDir.existsSync() ||
        resolvedDir.resolveSymbolicLinksSync() != entry.value.path) {
      errors.add(
        'Workspace package "${entry.key}" rootUri "$rawUri" does not match '
        '${entry.value.path}.',
      );
    }
  }
  if (lockedPackages == null) {
    return;
  }
  final externalInConfig = configEntries.keys
      .where((name) => !workspacePackages.containsKey(name))
      .toSet();
  final missingInConfig = lockedPackages.difference(externalInConfig);
  if (missingInConfig.isNotEmpty) {
    errors.add(
      'Packages in pubspec.lock missing from .dart_tool/package_config.json: '
      '${(missingInConfig.toList()..sort()).join(', ')}.',
    );
  }
  final extraInConfig = externalInConfig.difference(lockedPackages);
  if (extraInConfig.isNotEmpty) {
    errors.add(
      'Packages in .dart_tool/package_config.json missing from pubspec.lock: '
      '${(extraInConfig.toList()..sort()).join(', ')}.',
    );
  }
}

typedef _GraphData = ({
  Map<String, Set<String>> dependencies,
  Map<String, Set<String>> devDependencies,
});

_GraphData? _readPackageGraph(
  Directory canonicalRoot,
  String rootName,
  Set<String> rootDeps,
  Set<String> rootDevDeps,
  Map<String, _PackageManifest> members,
  Set<String>? lockedPackages,
  List<String> errors,
) {
  final graphFile = File.fromUri(
    canonicalRoot.uri.resolve('.dart_tool/package_graph.json'),
  );
  if (!graphFile.existsSync()) {
    errors.add('Missing root .dart_tool/package_graph.json.');
    return null;
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(graphFile.readAsStringSync());
  } on FormatException catch (error) {
    errors.add('Invalid JSON in .dart_tool/package_graph.json: $error');
    return null;
  }
  if (decoded is! Map<String, Object?> ||
      decoded['roots'] is! List ||
      decoded['packages'] is! List) {
    errors.add('Malformed .dart_tool/package_graph.json structure.');
    return null;
  }
  final expectedRoots = {rootName, ...members.keys};
  final actualRoots = (decoded['roots'] as List<Object?>)
      .whereType<String>()
      .toSet();
  if (!_setsEqual(expectedRoots, actualRoots)) {
    errors.add(
      'Workspace roots mismatch in .dart_tool/package_graph.json: '
      'expected ${(expectedRoots.toList()..sort()).join(', ')}, '
      'got ${(actualRoots.toList()..sort()).join(', ')}.',
    );
  }
  final depsByPkg = <String, Set<String>>{};
  final devDepsByPkg = <String, Set<String>>{};
  for (final item in decoded['packages'] as List<Object?>) {
    if (item is! Map<String, Object?>) {
      continue;
    }
    final name = item['name'];
    if (name is! String) {
      continue;
    }
    if (depsByPkg.containsKey(name)) {
      errors.add('Duplicate package in package_graph.json: "$name".');
      continue;
    }
    final deps = (item['dependencies'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toSet();
    final devDeps = (item['devDependencies'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toSet();
    depsByPkg[name] = deps;
    devDepsByPkg[name] = devDeps;
  }
  if (lockedPackages != null) {
    for (final name in lockedPackages.difference(depsByPkg.keys.toSet())) {
      errors.add('Locked package missing from package_graph.json: "$name".');
    }
  }
  for (final entry in depsByPkg.entries) {
    for (final dependency in {...entry.value, ...devDepsByPkg[entry.key]!}) {
      if (!depsByPkg.containsKey(dependency)) {
        errors.add('Unresolved graph edge: "${entry.key}" -> "$dependency".');
      }
    }
  }
  _compareDirectEdges(
    rootName,
    rootDeps,
    rootDevDeps,
    depsByPkg,
    devDepsByPkg,
    errors,
  );
  for (final member in members.values) {
    _compareDirectEdges(
      member.name,
      member.dependencies,
      member.devDependencies,
      depsByPkg,
      devDepsByPkg,
      errors,
    );
    for (final testPkg in const ['test', 'flutter_test']) {
      if (member.devDependencies.contains(testPkg)) {
        if (!depsByPkg.containsKey(testPkg)) {
          errors.add(
            'Installed test contract violation: "${member.name}" declares '
            '"$testPkg" in dev_dependencies but it is missing from '
            'package_graph.json.',
          );
        }
        if (lockedPackages != null && !lockedPackages.contains(testPkg)) {
          errors.add(
            'Installed test contract violation: "${member.name}" declares '
            '"$testPkg" in dev_dependencies but it is missing from '
            'pubspec.lock.',
          );
        }
      }
    }
  }
  return (dependencies: depsByPkg, devDependencies: devDepsByPkg);
}

void _compareDirectEdges(
  String packageName,
  Set<String> expectedDeps,
  Set<String> expectedDevDeps,
  Map<String, Set<String>> graphDeps,
  Map<String, Set<String>> graphDevDeps,
  List<String> errors,
) {
  final actualDeps = graphDeps[packageName];
  final actualDevDeps = graphDevDeps[packageName];
  if (actualDeps == null || actualDevDeps == null) {
    errors.add(
      'Package "$packageName" is missing from .dart_tool/package_graph.json.',
    );
    return;
  }
  if (!_setsEqual(expectedDeps, actualDeps)) {
    errors.add(
      'Direct runtime dependency mismatch for "$packageName": '
      'pubspec=${(expectedDeps.toList()..sort()).join(', ')} '
      'vs graph=${(actualDeps.toList()..sort()).join(', ')}.',
    );
  }
  if (!_setsEqual(expectedDevDeps, actualDevDeps)) {
    errors.add(
      'Direct dev dependency mismatch for "$packageName": '
      'pubspec=${(expectedDevDeps.toList()..sort()).join(', ')} '
      'vs graph=${(actualDevDeps.toList()..sort()).join(', ')}.',
    );
  }
}

Map<String, Set<String>> _buildRuntimeGraph(
  Map<String, _PackageManifest> members,
  _GraphData? graph,
) {
  final combined = <String, Set<String>>{};
  if (graph != null) {
    for (final entry in graph.dependencies.entries) {
      combined[entry.key] = {...entry.value};
    }
  }
  for (final member in members.values) {
    combined
        .putIfAbsent(member.name, () => <String>{})
        .addAll(member.dependencies);
  }
  return combined;
}

void _checkCycles(Map<String, Set<String>> graph, List<String> errors) {
  final reported = <String>{};

  void check({(String, String)? ignoredEdge}) {
    final state = <String, int>{};
    final stack = <String>[];
    void visit(String node) {
      state[node] = 1;
      stack.add(node);
      final neighbors = (graph[node] ?? const <String>{}).toList()..sort();
      for (final next in neighbors) {
        if ((node, next) == ignoredEdge) continue;
        final nextState = state[next] ?? 0;
        if (nextState == 1) {
          final cycle = [
            ...stack.sublist(stack.indexOf(next)),
            next,
          ].join(' -> ');
          if (reported.add(cycle)) {
            errors.add('Runtime dependency cycle detected: $cycle');
          }
        } else if (nextState == 0) {
          visit(next);
        }
      }
      stack.removeLast();
      state[node] = 2;
    }

    for (final node in graph.keys.toList()..sort()) {
      if ((state[node] ?? 0) == 0) visit(node);
    }
  }

  const dio = 'dio';
  const adapter = 'dio_web_adapter';
  if (graph[dio]?.contains(adapter) == true &&
      graph[adapter]?.contains(dio) == true) {
    // Only Dio's upstream two-package federation is exempt. Every other
    // simple cycle omits at least one of these edges, so check both directions
    // independently. The original edges remain in all runtime closures.
    check(ignoredEdge: (adapter, dio));
    check(ignoredEdge: (dio, adapter));
  } else {
    check();
  }
}

void _computeAndValidateClosures(
  Map<String, _PackageManifest> members,
  Map<String, Set<String>> runtimeGraph,
  _GraphData? graph,
  Map<String, Set<String>> runtimeClosures,
  List<String> errors,
) {
  for (final member in members.values) {
    final closure = _transitiveClosure(member.name, runtimeGraph);
    runtimeClosures[member.name] = closure;
    final allowedVf = _allowedVfDependencies[member.name];
    if (allowedVf != null) {
      for (final dep in member.dependencies) {
        if (_isVfPackage(dep) && !allowedVf.contains(dep)) {
          errors.add(
            'Disallowed VF dependency direction: "${member.name}" -> "$dep".',
          );
        }
      }
    }
    if (allowedVf != null) {
      final allowedClosure = _transitiveClosure(
        member.name,
        _allowedVfDependencies,
      );
      for (final dependency in closure) {
        if (_isVfPackage(dependency) &&
            dependency != member.name &&
            !member.dependencies.contains(dependency) &&
            !allowedClosure.contains(dependency)) {
          errors.add(
            'Disallowed VF runtime closure: "${member.name}" reaches "$dependency".',
          );
        }
      }
    }
    if (_foundationPackages.contains(member.name)) {
      for (final dependency in closure) {
        if (_officialEngineFamilies.any(
          (family) =>
              dependency == family || dependency.startsWith('${family}_'),
        )) {
          errors.add(
            'Forbidden optional engine in foundation: "${member.name}" reaches "$dependency".',
          );
        }
      }
    }
    if (!_hostAndToolPackages.contains(member.name)) {
      for (final target in closure) {
        if (_hostAndToolPackages.contains(target)) {
          errors.add(
            'Forbidden app-to-host/tool runtime edge: "${member.name}" '
            'reaches "$target".',
          );
        }
        if (_devOnlyTestPackages.contains(target)) {
          errors.add(
            'Installed test contract violation: app package "${member.name}" '
            'has runtime dependency on "$target".',
          );
        }
        if (target == 'get') {
          errors.add(
            'Forbidden runtime dependency: "${member.name}" reaches "get".',
          );
        }
      }
    }
    if (_pureDartPackages.contains(member.name)) {
      for (final sdkPkg in const ['flutter', 'flutter_test']) {
        if (closure.contains(sdkPkg)) {
          errors.add(
            'Pure-Dart package "${member.name}" has forbidden runtime edge to '
            '"$sdkPkg".',
          );
        }
      }
    }
    if (member.name == 'vf_cli' || member.name == 'vf_testing') {
      final devReachable = <String>{...member.devDependencies};
      for (final devDep in member.devDependencies) {
        devReachable.addAll(_transitiveClosure(devDep, runtimeGraph));
        if (graph != null && graph.dependencies.containsKey(devDep)) {
          devReachable.addAll(graph.dependencies[devDep]!);
        }
      }
      for (final sdkPkg in const ['flutter', 'flutter_test']) {
        if (devReachable.contains(sdkPkg)) {
          errors.add(
            'Pure-Dart package "${member.name}" must not pull "$sdkPkg" into its dev '
            'closure.',
          );
        }
      }
    }
  }
}

Set<String> _transitiveClosure(String start, Map<String, Set<String>> graph) {
  final visited = <String>{};
  final queue = <String>[...(graph[start] ?? const <String>{})];
  while (queue.isNotEmpty) {
    final current = queue.removeLast();
    if (!visited.add(current)) {
      continue;
    }
    queue.addAll(graph[current] ?? const <String>{});
  }
  return visited;
}

bool _isVfPackage(String name) =>
    name == 'v_cli_flutter' || name.startsWith('vf_');

bool _setsEqual(Set<String> left, Set<String> right) =>
    left.length == right.length && left.containsAll(right);

bool _isInside(Directory child, Directory parent) {
  final childPath = child.uri.toFilePath();
  final parentPath = parent.uri.toFilePath();
  if (Platform.isWindows) {
    return childPath.toLowerCase().startsWith(parentPath.toLowerCase());
  }
  return childPath.startsWith(parentPath);
}
