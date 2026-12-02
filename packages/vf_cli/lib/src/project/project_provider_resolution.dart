import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import 'generation_plan.dart';
import 'module_selection.dart';

const _pubspec = 'pubspec.yaml';
const _lock = 'pubspec.lock';
const _packageConfig = '.dart_tool/package_config.json';
const _packageGraph = '.dart_tool/package_graph.json';
const _maxMetadataBytes = 1024 * 1024;

// Flutter 3.50.0 create --no-pub can leave a scaffold-only lock. This is
// the same pristine lock recognized by the connected generation planner.
const _flutterStarterLockSha256 =
    '1daf9c499f5737a438d3c3bb4ff51984a64bbbcb5a9c6c9958ec28e6069a9b48';

const _providerPackages = {
  'state': 'vf_state',
  'router': 'vf_router',
  'http': 'vf_dio',
  'storage.preferences': 'vf_storage',
  'storage.native_secure': 'vf_storage',
  'cache': 'vf_cache',
  'i18n': 'vf_i18n',
};

typedef ProviderResolutionIssue = ({
  String code,
  String path,
  String? package,
  String message,
});

/// Compares a generated selection with fixed, project-local Pub files.
/// Package metadata records presence. Runtime registrations are target-specific.
final class ProjectProviderResolution {
  ProjectProviderResolution._(this._settings, this.issues, this._hasResolution);

  factory ProjectProviderResolution.read(ProjectSettings settings) {
    final issues = <ProviderResolutionIssue>[];
    final root = settings.root;
    final selection = settings.selection;

    void issue(String code, String path, String message, {String? package}) =>
        issues.add((
          code: code,
          path: path,
          package: package,
          message: message,
        ));

    T? inspect<T>(String path, T Function(String) parse) {
      try {
        final source = _readMetadata(root, path);
        return source == null ? null : parse(source);
      } on FormatException {
        issue('invalid_metadata', path, 'Check the local Pub file $path.');
        return null;
      } on FileSystemException {
        issue(
          'unreadable_metadata',
          path,
          'Use a readable local file at $path.',
        );
        return null;
      }
    }

    final pubspec = inspect(_pubspec, _yamlMap);
    final direct = pubspec?['dependencies'];
    if (pubspec == null && issues.isEmpty) {
      issue('missing_pubspec', _pubspec, 'Restore the generated pubspec.yaml.');
    } else if (pubspec != null &&
        (pubspec['name'] != settings.manifest.projectName ||
            (pubspec.containsKey('dependencies') && direct is! YamlMap))) {
      issue(
        'invalid_pubspec',
        _pubspec,
        'Check the project name and dependencies in pubspec.yaml.',
      );
    }
    final external = settings.runtimeExtensions;
    final externalPackages = {
      for (final entry in external.installed.entries)
        entry.value.package!.name: (
          id: entry.key,
          version: entry.value.package!.version,
          path: 'vf_extensions/${entry.key}',
        ),
    };
    final directPackages = {...selection.packages, ...externalPackages.keys};
    final expectedPackages = {
      ...directPackages,
      for (final provider in selection.installedProviders.values)
        _providerPackages[provider]!,
    };
    final declaredSources = <String, String>{};
    final canonicalHostedPackages = <String, VersionConstraint>{};
    if (pubspec != null) {
      final overrides = pubspec['dependency_overrides'];
      if (overrides is YamlMap) {
        for (final name in expectedPackages.where(overrides.containsKey)) {
          issue(
            'overridden_dependency',
            _pubspec,
            'Check the dependency override for $name in pubspec.yaml.',
            package: name,
          );
        }
      }
      for (final name in directPackages) {
        if (direct is! YamlMap || !direct.containsKey(name)) {
          issue(
            'missing_direct_dependency',
            _pubspec,
            'Declare $name under dependencies in pubspec.yaml.',
            package: name,
          );
          continue;
        }
        final source = _dependencySource(direct[name]);
        if (source == null) {
          issue(
            'invalid_dependency',
            _pubspec,
            'Check the direct dependency $name in pubspec.yaml.',
            package: name,
          );
        } else {
          declaredSources[name] = source;
          final externalPackage = externalPackages[name];
          if (externalPackage != null &&
              (source != 'path' ||
                  direct[name] is! YamlMap ||
                  (direct[name] as YamlMap).length != 1 ||
                  (direct[name] as YamlMap)['path'] != externalPackage.path)) {
            issue(
              'invalid_dependency',
              _pubspec,
              'Restore the reviewed managed path for $name in pubspec.yaml.',
              package: name,
            );
          }
          if (source == 'hosted') {
            final constraint = direct[name];
            if (constraint is String &&
                ModuleSelection.isManagedPackageConstraint(constraint)) {
              canonicalHostedPackages[name] = VersionConstraint.parse(
                constraint,
              );
            } else {
              issue(
                'unverified_hosted_constraint',
                _pubspec,
                'Use the generated hosted constraint for $name in pubspec.yaml '
                    'to verify its resolution.',
                package: name,
              );
            }
          }
        }
      }
    }

    final config = inspect(_packageConfig, (source) {
      final document = _jsonMap(source, version: 2);
      final packages = _packageEntries(document);
      final project = packages[settings.manifest.projectName];
      final rootUri = project?['rootUri'];
      if (rootUri is! String ||
          root.uri.resolve(_packageConfig).resolve(rootUri) != root.uri) {
        throw const FormatException();
      }
      return packages;
    });
    final graph = inspect(_packageGraph, (source) {
      final document = _jsonMap(source, version: 1);
      final packages = _packageEntries(document);
      final roots = document['roots'];
      final name = settings.manifest.projectName;
      final project = packages[name];
      if (roots is! List || !roots.contains(name) || project == null) {
        throw const FormatException();
      }
      final directDependencies = _productionDependencies(project);
      return (
        packages: packages,
        directDependencies: directDependencies.toSet(),
        reachable: _reachablePackages(packages, name, directDependencies),
      );
    });
    final lock = inspect(_lock, (source) {
      if (config == null &&
          graph == null &&
          sha256.convert(utf8.encode(source)).toString() ==
              _flutterStarterLockSha256) {
        return null;
      }
      final packages = _yamlMap(source)['packages'];
      if (packages is! YamlMap) throw const FormatException();
      return packages;
    });
    if (lock == null &&
        (config != null || graph != null) &&
        !issues.any((entry) => entry.path == _lock)) {
      issue(
        'missing_lockfile',
        _lock,
        'Restore pubspec.lock to match the local Pub metadata.',
      );
    }

    for (final name in expectedPackages) {
      final lockEntry = lock?[name];
      final externalPackage = externalPackages[name];
      if (externalPackage != null &&
          (lock != null || config != null || graph != null) &&
          lockEntry == null &&
          config?[name] == null &&
          !(graph?.packages.containsKey(name) ?? false)) {
        issue(
          'pending_dependency_resolution',
          _pubspec,
          'Resolve the reviewed managed dependency for $name.',
          package: name,
        );
        continue;
      }
      if (lock != null &&
          !_matchesLockEntry(lockEntry, declaredSources[name])) {
        issue(
          'inconsistent_lock_entry',
          _lock,
          'Check the resolved entry for $name in pubspec.lock.',
          package: name,
        );
      }
      final managedConstraint = canonicalHostedPackages[name];
      if (lockEntry is YamlMap &&
          managedConstraint != null &&
          !_allowsManagedHostedVersion(
            managedConstraint,
            lockEntry['version'],
          )) {
        issue(
          'unverified_hosted_version',
          _lock,
          'Check the locked version of $name against its generated hosted constraint.',
          package: name,
        );
      }
      if (externalPackage != null && lockEntry is YamlMap) {
        final description = lockEntry['description'];
        if (lockEntry['source'] != 'path' ||
            lockEntry['version'] != externalPackage.version ||
            description is! YamlMap ||
            description['path'] != externalPackage.path ||
            description['relative'] != true) {
          issue(
            'inconsistent_lock_entry',
            _lock,
            'Resolve the reviewed managed path and version for $name.',
            package: name,
          );
        }
      }
      final packageRoot = config?[name]?['rootUri'];
      if (config != null &&
          (packageRoot is! String ||
              packageRoot.isEmpty ||
              Uri.tryParse(packageRoot) == null)) {
        issue(
          'inconsistent_config_entry',
          _packageConfig,
          'Check the resolved entry for $name in the local Pub package config.',
          package: name,
        );
      }
      final resolvedRoot = packageRoot is String
          ? Uri.tryParse(packageRoot)
          : null;
      final resolvedPackageRoot = resolvedRoot == null
          ? null
          : root.uri.resolve(_packageConfig).resolveUri(resolvedRoot);
      if (externalPackage != null &&
          config != null &&
          packageRoot is String &&
          (resolvedPackageRoot == null ||
              resolvedPackageRoot.scheme != 'file' ||
              resolvedPackageRoot.authority.isNotEmpty ||
              resolvedPackageRoot.hasQuery ||
              resolvedPackageRoot.hasFragment ||
              _directoryPath(resolvedPackageRoot) !=
                  _directoryPath(
                    root.uri.resolve('${externalPackage.path}/'),
                  ) ||
              config[name]?['packageUri'] != 'lib/')) {
        issue(
          'inconsistent_config_entry',
          _packageConfig,
          'Resolve the reviewed managed path for $name.',
          package: name,
        );
      }
      if (graph != null) {
        if (!graph.reachable.contains(name) ||
            (directPackages.contains(name) &&
                !graph.directDependencies.contains(name))) {
          issue(
            'unreachable_production_dependency',
            _packageGraph,
            'The local Pub package graph is missing a production edge to $name.',
            package: name,
          );
        } else if (lockEntry is YamlMap &&
            graph.packages[name]?['version'] != lockEntry['version']) {
          issue(
            'inconsistent_graph_entry',
            _packageGraph,
            'Check the resolved entry for $name in the local Pub package graph.',
            package: name,
          );
        }
      }
    }
    return ProjectProviderResolution._(
      settings,
      List.unmodifiable(issues),
      lock != null && config != null && graph != null,
    );
  }

  final ProjectSettings _settings;
  final List<ProviderResolutionIssue> issues;
  final bool _hasResolution;

  String get status => _status(issues);

  String forProvider(String provider) {
    final selection = _settings.selection;
    final external = _providerPackages.containsKey(provider)
        ? null
        : _settings.runtimeExtensions.installed[provider];
    final packages = {
      if (external != null)
        external.package!.name
      else
        _providerPackages[provider],
      if (selection.full) 'v_cli_flutter' else 'vf_flutter',
      if (provider == 'cache' || provider.startsWith('storage.'))
        'vf_contracts',
    };
    return _status(
      issues.where(
        (issue) => issue.package == null || packages.contains(issue.package),
      ),
    );
  }

  String _status(Iterable<ProviderResolutionIssue> scopedIssues) {
    if (scopedIssues.any(
      (issue) =>
          issue.code == 'missing_direct_dependency' ||
          issue.code == 'missing_pubspec',
    )) {
      return 'missing';
    }
    if (scopedIssues.any(
      (issue) => issue.code != 'pending_dependency_resolution',
    )) {
      return 'dangling';
    }
    if (scopedIssues.isNotEmpty) return 'pending';
    return _hasResolution ? 'present' : 'pending';
  }

  Map<String, Object?> toJson() => {
    'status': status,
    'evidence': 'local_pub_metadata',
    'issues': [
      for (final issue in issues)
        {
          'code': issue.code,
          'path': issue.path,
          'package': ?issue.package,
          'message': issue.message,
        },
    ],
  };

  String describe() => [
    'Provider resolution: $status (local Pub metadata)',
    for (final issue in issues) issue.message,
  ].join('\n');
}

String? _readMetadata(Directory root, String path) {
  var uri = root.uri;
  final parts = path.split('/');
  for (final (index, part) in parts.indexed) {
    uri = uri.resolve(part);
    final last = index == parts.length - 1;
    final file = File.fromUri(uri);
    final kind = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) return null;
    if (kind !=
        (last ? FileSystemEntityType.file : FileSystemEntityType.directory)) {
      throw const FormatException();
    }
    if (!last) uri = uri.resolve('$part/');
  }
  final input = File.fromUri(uri).openSync();
  try {
    final content = input.readSync(_maxMetadataBytes + 1);
    if (content.length > _maxMetadataBytes) throw const FormatException();
    return utf8.decode(content);
  } finally {
    input.closeSync();
  }
}

YamlMap _yamlMap(String source) {
  final result = loadYaml(source);
  if (result is! YamlMap) throw const FormatException();
  return result;
}

Map<String, Object?> _jsonMap(String source, {required int version}) {
  final result = jsonDecode(source);
  if (result is! Map<String, Object?> || result['configVersion'] != version) {
    throw const FormatException();
  }
  return result;
}

Map<String, Map<String, Object?>> _packageEntries(
  Map<String, Object?> metadata,
) {
  final list = metadata['packages'];
  if (list is! List) throw const FormatException();
  final packages = <String, Map<String, Object?>>{};
  for (final item in list) {
    final name = item is Map<String, Object?> ? item['name'] : null;
    if (item is! Map<String, Object?> ||
        name is! String ||
        name.isEmpty ||
        packages.containsKey(name)) {
      throw const FormatException();
    }
    packages[name] = item;
  }
  return packages;
}

List<String> _productionDependencies(Map<String, Object?> entry) {
  final dependencies = entry['dependencies'];
  if (dependencies is! List || dependencies.any((name) => name is! String)) {
    throw const FormatException();
  }
  return dependencies.cast<String>();
}

Set<String> _reachablePackages(
  Map<String, Map<String, Object?>> packages,
  String projectName,
  List<String> directDependencies,
) {
  final visited = {projectName};
  final pending = [...directDependencies];
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (!visited.add(name)) continue;
    final entry = packages[name];
    if (entry == null) throw const FormatException();
    pending.addAll(_productionDependencies(entry));
  }
  return visited;
}

String? _dependencySource(Object? declaration) {
  if (declaration is String && declaration.trim().isNotEmpty) return 'hosted';
  if (declaration is! YamlMap) return null;
  final sources = const {
    'path',
    'hosted',
    'git',
  }.where(declaration.containsKey);
  return sources.length == 1 ? sources.single : null;
}

bool _allowsManagedHostedVersion(VersionConstraint constraint, Object? value) {
  if (value is! String) return false;
  try {
    return constraint.allows(Version.parse(value));
  } on FormatException {
    return false;
  }
}

bool _matchesLockEntry(Object? entry, String? declaredSource) {
  if (entry is! YamlMap ||
      entry['version'] is! String ||
      (entry['version'] as String).isEmpty ||
      !const {'path', 'hosted', 'git'}.contains(entry['source'])) {
    return false;
  }
  if (declaredSource != null) {
    return entry['dependency'] == 'direct main' &&
        entry['source'] == declaredSource;
  }
  return const {'direct main', 'transitive'}.contains(entry['dependency']);
}

String? _directoryPath(Uri uri) {
  try {
    final path = Directory.fromUri(uri).absolute.path;
    return path.endsWith(Platform.pathSeparator) && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
  } on UnsupportedError {
    return null;
  } on ArgumentError {
    return null;
  }
}
