part of 'generation_plan.dart';

typedef _WorkspaceProof = ({String digest, String Function() readDigest});

const _workspaceConfigPath = '.dart_tool/package_config.json';
const _workspaceInputLimit = 4 * 1024 * 1024;
const _workspaceMemberLimit = 128;

/// Workspace plans trust the selected VF members below packages/ and require
/// the shared Pub resolution to map them there. These inputs are read-only.
String _workspaceProviderDigest(
  Directory project,
  String projectName,
  ModuleSelection selection,
  String packageConstraint,
) {
  final workspace = _findWorkspaceRoot(project);
  final separator = Platform.pathSeparator;
  final member = project.path
      .substring(workspace.path.length + 1)
      .replaceAll(separator, '/');
  final reader = _officialReader(workspace);
  final root = _readWorkspaceManifest(reader, 'pubspec.yaml');
  final rawMembers = root['workspace'];
  if (rawMembers is! YamlList ||
      rawMembers.length > _workspaceMemberLimit ||
      !rawMembers.every((path) => path is String)) {
    throw const FormatException('Use explicit package paths in workspace:.');
  }
  final members = rawMembers.cast<String>().toSet();
  if (members.length != rawMembers.length || !members.contains(member)) {
    throw const FormatException(
      'Declare this exact project in the parent pubspec.yaml workspace list.',
    );
  }
  // A nested resolution between the app and workspace can shadow the shared one.
  final segments = member.split('/');
  for (var index = 1; index < segments.length; index++) {
    final path = segments.take(index).join('/');
    for (final marker in [
      'pubspec.lock',
      _workspaceConfigPath,
      _resolvedPackageGraphPath,
    ]) {
      if (reader.readSha256('$path/$marker') != null) {
        throw const FormatException(
          'Restore the shared Pub resolution without nested resolution files.',
        );
      }
    }
  }

  final localProviders = selection.planningPackages
      .where((name) => name == 'v_cli_flutter' || name.startsWith('vf_'))
      .toSet();
  final memberPaths = <String, String>{};
  final versions = <String, String>{};
  final supported = VersionConstraint.parse(packageConstraint);
  for (final path in members) {
    _validateOfficialReadPath(path);
    final manifest = _readWorkspaceManifest(reader, '$path/pubspec.yaml');
    final name = manifest['name'];
    if (manifest['resolution'] != 'workspace' ||
        manifest.containsKey('workspace') ||
        name is! String ||
        name.isEmpty ||
        memberPaths.containsKey(name)) {
      throw const FormatException(
        'Declare one unique package name and workspace resolution per member.',
      );
    }
    memberPaths[name] = path;
    if (localProviders.contains(name)) {
      final version = manifest['version'];
      if (path != 'packages/$name' ||
          version is! String ||
          !supported.allows(Version.parse(version))) {
        throw FormatException(
          'Use the matching VF workspace package at "packages/$name".',
        );
      }
      versions[name] = version;
    }
  }
  if (memberPaths[projectName] != member ||
      !localProviders.every(versions.containsKey)) {
    throw const FormatException(
      'Register the project and its VF provider packages in the workspace.',
    );
  }

  _verifyProviderLock(
    reader.require('pubspec.lock', _workspaceInputLimit),
    selection,
    workspaceProviders: localProviders,
  );
  final config = _readWorkspaceJson(reader, _workspaceConfigPath);
  final configured = _workspacePackages(config, version: 2);
  final expectedPaths = {
    projectName: member,
    for (final name in localProviders) name: memberPaths[name]!,
  };
  final configUri = workspace.uri.resolve(_workspaceConfigPath);
  for (final MapEntry(:key, :value) in expectedPaths.entries) {
    final entry = configured[key];
    final rootUri = entry?['rootUri'];
    final resolved = rootUri is String ? configUri.resolve(rootUri) : null;
    if (entry?['packageUri'] != 'lib/' ||
        (resolved != workspace.uri.resolve(value) &&
            resolved != workspace.uri.resolve('$value/'))) {
      throw FormatException(
        'Run Flutter pub get to resolve "$key" from its local workspace path.',
      );
    }
  }
  final graph = _readWorkspaceJson(reader, _resolvedPackageGraphPath);
  final graphPackages = _workspacePackages(graph, version: 1);
  final roots = graph['roots'];
  if (roots is! List ||
      !expectedPaths.keys.every(
        (name) =>
            roots.contains(name) &&
            graphPackages.containsKey(name) &&
            (!versions.containsKey(name) ||
                graphPackages[name]!['version'] == versions[name]),
      )) {
    throw const FormatException(
      'Run Flutter pub get to refresh the workspace package graph.',
    );
  }
  return _digest(
    _canonicalJson({
      'workspaceRoot': workspace.path,
      'witnessSha256': {
        for (final entry in reader.hashes.entries)
          // The app manifest is already checked by the project transaction,
          // which can legitimately publish a reviewed update to it.
          if (entry.key != '$member/pubspec.yaml') entry.key: entry.value,
      },
    }),
  );
}

Directory _findWorkspaceRoot(Directory project) {
  var candidate = project.parent;
  for (var depth = 0; depth < 32; depth++) {
    if (candidate.path == candidate.parent.path) break;
    if (_checkedPath(candidate, 'pubspec.yaml').exists) return candidate;
    candidate = candidate.parent;
  }
  throw const FormatException('Workspace root pubspec.yaml was not found.');
}

YamlMap _readWorkspaceManifest(_OfficialReader reader, String path) {
  final document = _readYaml(reader.require(path, 64 * 1024), path);
  final overrides = document is YamlMap
      ? document['dependency_overrides']
      : null;
  final overridePath = path.replaceFirst(
    RegExp(r'pubspec\.yaml$'),
    'pubspec_overrides.yaml',
  );
  if (document is! YamlMap ||
      (overrides != null && (overrides is! YamlMap || overrides.isNotEmpty)) ||
      reader.readSha256(overridePath) != null) {
    throw FormatException(
      'Restore workspace dependency declarations without overrides in "$path".',
    );
  }
  return document;
}

Map<String, Object?> _readWorkspaceJson(_OfficialReader reader, String path) {
  final input = reader.require(path, _workspaceInputLimit);
  final Object? value;
  try {
    value = jsonDecode(input);
  } on FormatException {
    throw FormatException('Run Flutter pub get to restore "$path".');
  }
  if (value is! Map<String, Object?>) {
    throw FormatException('Run Flutter pub get to restore "$path".');
  }
  return value;
}

Map<String, Map<String, Object?>> _workspacePackages(
  Map<String, Object?> document, {
  required int version,
}) {
  final entries = document['packages'];
  if (document['configVersion'] != version || entries is! List<Object?>) {
    throw const FormatException(
      'Run Flutter pub get to refresh workspace dependencies.',
    );
  }
  final packages = <String, Map<String, Object?>>{};
  for (final entry in entries) {
    final name = entry is Map<String, Object?> ? entry['name'] : null;
    if (entry is! Map<String, Object?> ||
        name is! String ||
        packages.containsKey(name)) {
      throw const FormatException(
        'Run Flutter pub get to refresh workspace package entries.',
      );
    }
    packages[name] = entry;
  }
  return packages;
}
