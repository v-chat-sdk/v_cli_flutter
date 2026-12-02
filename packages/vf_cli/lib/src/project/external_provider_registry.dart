import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';
import 'package:dart_style/dart_style.dart';

import '../../generator.dart' show isQualifiedGeneratorId;
import 'extension_bundle.dart';
import 'module_selection.dart';

const runtimeExtensionRegistryPath = 'vf.extensions.json';
const runtimeExtensionAggregatePath = 'lib/framework/generated_extensions.dart';
const _maxRegistryBytes = 4 * 1024 * 1024;
const _maxRuntimeTreeNodes = 250000;

final _reservedProviderIds = <String>{
  ...ModuleSelection.official,
  ...ModuleSelection.officialCapabilities,
  ...ModuleSelection.mandatoryCapabilities,
  ...ModuleSelection().installedProviders.values,
};

final _reservedPackageNames = <String>{
  ...ModuleSelection().planningPackages,
  ...ModuleSelection(minimal: true).planningPackages,
  'v_cli_flutter',
  'vf_cache',
  'vf_cli',
  'vf_config',
  'vf_contracts',
  'vf_core',
  'vf_devtools',
  'vf_diagnostics',
  'vf_flutter',
  'vf_dio',
  'vf_i18n',
  'vf_logger',
  'vf_mcp',
  'vf_plugin_sdk',
  'vf_router',
  'vf_state',
  'vf_storage',
  'vf_testing',
  'flutter',
  'flutter_test',
  'flutter_web_plugins',
  'flutter_localizations',
  'sky_engine',
  'material_ui',
  'cupertino_ui',
  'cupertino_icons',
  'preact_signals',
  'dio_web_adapter',
  'http_parser',
  'shared_preferences',
  'shared_preferences_android',
  'shared_preferences_foundation',
  'shared_preferences_linux',
  'shared_preferences_platform_interface',
  'shared_preferences_web',
  'shared_preferences_windows',
  'flutter_secure_storage',
  'flutter_secure_storage_darwin',
  'flutter_secure_storage_linux',
  'flutter_secure_storage_platform_interface',
  'flutter_secure_storage_web',
  'flutter_secure_storage_windows',
  'web',
  'intl',
  'collection',
  'path',
  'async',
  'meta',
  'ffi',
  'crypto',
  'yaml',
  'args',
  'go_router',
  'signals_flutter',
  'signals_core',
  'material_color_utilities',
  'clock',
  'code_assets',
  'file',
  'hooks',
  'jni',
  'jni_flutter',
  'jni_util',
  'leak_tracker',
  'listen',
  'logging',
  'mime',
  'objective_c',
  'package_config',
  'path_provider',
  'path_provider_android',
  'path_provider_foundation',
  'path_provider_linux',
  'path_provider_platform_interface',
  'path_provider_windows',
  'platform',
  'plugin_platform_interface',
  'pub_semver',
  'record_use',
  'source_span',
  'string_scanner',
  'term_glyph',
  'typed_data',
  'vector_math',
  'win32',
  'xdg_directories',
  'characters',
  'ffi_leak_tracker',
  'flutter_lints',
  'lints',
  'stream_channel',
  'leak_tracker_flutter_testing',
  'matcher',
  'test_api',
  'stack_trace',
  'boolean_selector',
  'leak_tracker_testing',
  'vm_service',
  'fake_async',
};

bool _reservedPackage(String name) => _reservedPackageNames.contains(name);

/// The tracked, inert installation and selected runtime provider projection.
final class ProjectRuntimeExtensions {
  ProjectRuntimeExtensions({
    Map<String, ExtensionBundle> installed = const {},
    Map<String, String> providers = const {},
    Map<String, Map<String, String>> replacements = const {},
  }) : installed = Map.unmodifiable(installed),
       providers = Map.unmodifiable(providers),
       replacements = Map.unmodifiable({
         for (final entry in replacements.entries)
           entry.key: Map<String, String>.unmodifiable(entry.value),
       });

  final Map<String, ExtensionBundle> installed;
  final Map<String, String> providers;
  final Map<String, Map<String, String>> replacements;

  bool isActive(String id) => replacements.containsKey(id);

  bool supportsTarget(String capability, String target) {
    final bundle = installed[providers[capability]];
    return bundle != null &&
        bundle.package!.descriptor.targets.any((item) => item.id == target);
  }
}

String _vendorPath(String id) => 'vf_extensions/$id';

String _registryText(ProjectRuntimeExtensions state) {
  final ids = state.installed.keys.toList()..sort();
  final caps = state.providers.keys.toList()..sort();
  return '${const JsonEncoder.withIndent('  ').convert({
    'schemaVersion': 1,
    'installed': {for (final id in ids) id: state.installed[id]!.toJson()},
    'providers': {for (final id in caps) id: state.providers[id]},
    'replacements': {
      for (final id in ids)
        if (state.replacements.containsKey(id)) id: {for (final cap in (state.replacements[id]!.keys.toList()..sort())) cap: state.replacements[id]![cap]},
    },
  })}\n';
}

ProjectRuntimeExtensions readRuntimeExtensions(
  String? Function(String) read, {
  String? projectName,
}) {
  final source = read(runtimeExtensionRegistryPath);
  if (source == null) {
    if (read(runtimeExtensionAggregatePath) != null) {
      throw const FormatException(
        'Runtime aggregate exists without its registry.',
      );
    }
    return ProjectRuntimeExtensions();
  }
  if (utf8.encode(source).length > _maxRegistryBytes) {
    throw const FormatException('Runtime extension registry is too large.');
  }
  final value = jsonDecode(source);
  if (value is! Map<String, Object?> ||
      value.length != 4 ||
      value['schemaVersion'] != 1 ||
      value['installed'] is! Map<String, Object?> ||
      value['providers'] is! Map<String, Object?> ||
      value['replacements'] is! Map<String, Object?>) {
    throw const FormatException('Invalid runtime extension registry.');
  }
  final installed = <String, ExtensionBundle>{};
  final packageNames = <String>{};
  if ((value['installed']! as Map).isEmpty ||
      (value['installed']! as Map).length > 64 ||
      (value['providers']! as Map).length > 256) {
    throw const FormatException(
      'Runtime extension registry exceeds its limits.',
    );
  }
  for (final entry in (value['installed']! as Map<String, Object?>).entries) {
    final rawBundle = entry.value;
    if (rawBundle is Map && rawBundle['kind'] == 'plugin') {
      // Use only validated IDs in the suggested shell command.
      final command = isQualifiedGeneratorId(entry.key)
          ? 'vf plugin remove ${entry.key}'
          : 'vf plugin list';
      throw FormatException(
        'Legacy runtime plugin in $runtimeExtensionRegistryPath. Back up the project, use the previous VF CLI version to preview "$command", and apply the reviewed removal before retrying.',
      );
    }
    final bundle = ExtensionBundle.parse(jsonEncode(rawBundle));
    if (bundle.id != entry.key || !bundle.kind.isRuntime) {
      throw const FormatException('Invalid installed runtime extension.');
    }
    _verifyRuntimePackage(bundle);
    if (_reservedProviderIds.contains(bundle.id) ||
        _reservedPackage(bundle.package!.name)) {
      throw const FormatException(
        'Runtime extension shadows a reserved provider or package.',
      );
    }
    if (!packageNames.add(bundle.package!.name)) {
      throw const FormatException(
        'Runtime extension package names must be unique.',
      );
    }
    installed[entry.key] = bundle;
    for (final file in bundle.files.entries) {
      if (read('${_vendorPath(entry.key)}/${file.key}') != file.value) {
        throw FormatException(
          'Restore the reviewed source for ${entry.key}: ${file.key}.',
        );
      }
    }
  }
  final providers = <String, String>{};
  for (final entry in (value['providers']! as Map<String, Object?>).entries) {
    final id = entry.value;
    if (id is! String ||
        !installed.containsKey(id) ||
        !installed[id]!.package!.descriptor.provides.any(
          (item) => item.id == entry.key,
        )) {
      throw const FormatException('Invalid selected runtime provider.');
    }
    providers[entry.key] = id;
  }
  final replacements = <String, Map<String, String>>{};
  for (final entry
      in (value['replacements']! as Map<String, Object?>).entries) {
    final mapping = entry.value;
    if (!installed.containsKey(entry.key) ||
        mapping is! Map<String, Object?> ||
        mapping.values.any((value) => value is! String || value.isEmpty)) {
      throw const FormatException('Invalid runtime replacement mapping.');
    }
    if (installed[entry.key]!.kind != ExtensionKind.adapter &&
        mapping.isNotEmpty) {
      throw const FormatException('Inspectors cannot declare replacements.');
    }
    replacements[entry.key] = mapping.cast<String, String>();
  }
  final appName = _optionalMetadata(() {
    final source = read('pubspec.yaml');
    return source == null ? null : _appPackageName(source);
  });
  final graph = _optionalMetadata(() {
    final source = read('.dart_tool/package_graph.json');
    return source == null
        ? null
        : _runtimePackageGraph(
            source,
            projectName,
            strictRoot: projectName != null,
          );
  });
  if (installed.values.any(
    (bundle) =>
        (projectName != null && bundle.package!.name == projectName) ||
        (appName != null && bundle.package!.name == appName) ||
        (graph != null && bundle.package!.name == graph.root),
  )) {
    throw const FormatException(
      'Runtime extension package shadows the app package.',
    );
  }
  if (graph != null) {
    for (final bundle in installed.values) {
      if (graph.names.contains(bundle.package!.name) &&
          !graph.direct.contains(bundle.package!.name)) {
        throw const FormatException(
          'Runtime package shadows an existing transitive dependency.',
        );
      }
    }
  }
  final state = ProjectRuntimeExtensions(
    installed: installed,
    providers: providers,
    replacements: replacements,
  );
  for (final id in replacements.keys) {
    final bundle = installed[id]!;
    final claims = bundle.package!.descriptor.provides
        .map((item) => item.id)
        .toSet();
    if (claims.any((cap) => providers[cap] != id) ||
        (replacements[id] ?? {}).keys.any((cap) => !claims.contains(cap))) {
      throw const FormatException(
        'Runtime providers must be selected as complete units.',
      );
    }
  }
  if (providers.values.any((id) => !replacements.containsKey(id)) ||
      _registryText(state) != source) {
    throw const FormatException(
      'Restore the canonical runtime extension registry.',
    );
  }
  final aggregate = read(runtimeExtensionAggregatePath);
  if (replacements.isEmpty
      ? aggregate != null
      : aggregate != renderRuntimeExtensions(state)) {
    throw const FormatException(
      'Restore the generated runtime extension aggregate.',
    );
  }
  return state;
}

T? _optionalMetadata<T>(T? Function() parse) {
  try {
    return parse();
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

String _appPackageName(String source) {
  try {
    if (utf8.encode(source).length > 1024 * 1024) throw const FormatException();
    final manifest = loadYaml(source);
    if (manifest is! YamlMap ||
        manifest['name'] is! String ||
        (manifest['name'] as String).isEmpty) {
      throw const FormatException();
    }
    return manifest['name'] as String;
  } on FormatException {
    throw const FormatException('Check the application pubspec.yaml.');
  }
}

({Set<String> names, Set<String> direct, String root}) _runtimePackageGraph(
  String source,
  String? appName, {
  bool strictRoot = true,
}) {
  try {
    if (utf8.encode(source).length > 1024 * 1024) throw const FormatException();
    final graph = jsonDecode(source);
    if (graph is! Map<String, Object?> ||
        graph['configVersion'] != 1 ||
        graph['packages'] is! List ||
        graph['roots'] is! List) {
      throw const FormatException();
    }
    final roots = graph['roots'] as List;
    final String rootName;
    if (appName != null && roots.contains(appName)) {
      rootName = appName;
    } else if (!strictRoot && roots.length == 1 && roots.single is String) {
      rootName = roots.single as String;
    } else {
      throw const FormatException();
    }
    final entries = <String, Map>{};
    for (final entry in graph['packages'] as List) {
      if (entry is! Map ||
          entry['name'] is! String ||
          (entry['name'] as String).isEmpty ||
          entries.containsKey(entry['name'])) {
        throw const FormatException();
      }
      entries[entry['name'] as String] = entry;
    }
    Set<String> dependencies(String name) {
      final item = entries[name];
      final raw = item?['dependencies'];
      if (raw is! List || raw.any((dependency) => dependency is! String)) {
        throw const FormatException();
      }
      return raw.cast<String>().toSet();
    }

    final direct = dependencies(rootName);
    final seen = <String>{rootName};
    final pending = direct.toList();
    while (pending.isNotEmpty) {
      final next = pending.removeLast();
      if (seen.add(next)) pending.addAll(dependencies(next));
    }
    return (names: entries.keys.toSet(), direct: direct, root: rootName);
  } on FormatException {
    throw const FormatException('Check the resolved package graph.');
  }
}

/// Verifies the entire vendored tree without following filesystem links.
/// Empty ordinary directories may remain after a reviewed removal.
void validateRuntimeExtensionTrees(
  Directory root,
  ProjectRuntimeExtensions state,
) {
  _countRuntimeExtensionTree(root, state);
}

int _countRuntimeExtensionTree(Directory root, ProjectRuntimeExtensions state) {
  if (FileSystemEntity.typeSync(root.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FormatException('Choose a real project directory.');
  }
  final expectedFiles = <String, String>{};
  final expectedNames = <String, String>{};
  for (final entry in state.installed.entries) {
    if (entry.key != entry.value.id) {
      throw const FormatException('Invalid runtime package identity.');
    }
    for (final file in entry.value.files.entries) {
      final path = '${entry.key}/${file.key}';
      final parts = path.split('/');
      for (var i = 1; i <= parts.length; i++) {
        final prefix = parts.take(i).join('/');
        final old = expectedNames[prefix.toLowerCase()];
        if (old != null && old != prefix) {
          throw const FormatException(
            'Runtime package paths contain case aliases.',
          );
        }
        expectedNames[prefix.toLowerCase()] = prefix;
      }
      if (expectedFiles.containsKey(path)) {
        throw const FormatException('Runtime package files must be unique.');
      }
      expectedFiles[path] = file.value;
    }
  }
  final roots = root.listSync(followLinks: false).where((item) {
    final name = item.path.split(Platform.pathSeparator).last;
    return name.toLowerCase() == 'vf_extensions';
  }).toList();
  if (roots.isEmpty) {
    if (expectedFiles.isNotEmpty) {
      throw const FormatException('Restore the runtime package directory.');
    }
    return 0;
  }
  if (roots.length != 1 ||
      roots.single.path.split(Platform.pathSeparator).last != 'vf_extensions' ||
      FileSystemEntity.typeSync(roots.single.path, followLinks: false) !=
          FileSystemEntityType.directory) {
    throw const FormatException(
      'Use the exact, unlinked vf_extensions directory.',
    );
  }
  final seenFiles = <String>{};
  var visited = 0;
  final safeName = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]*$');
  final reserved = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
    caseSensitive: false,
  );
  void walk(Directory directory, String relative, int depth) {
    if (depth > 128) {
      throw const FormatException('Runtime package tree is too deep.');
    }
    final names = <String>{};
    for (final entity in directory.listSync(followLinks: false)) {
      if (++visited > _maxRuntimeTreeNodes) {
        throw const FormatException('Runtime package tree is too large.');
      }
      final name = entity.path.split(Platform.pathSeparator).last;
      if (name.length > 220 ||
          !safeName.hasMatch(name) ||
          name.endsWith('.') ||
          reserved.hasMatch(name) ||
          !names.add(name.toLowerCase())) {
        throw const FormatException(
          'Runtime package tree contains unsafe or aliased names.',
        );
      }
      final path = relative.isEmpty ? name : '$relative/$name';
      if (path.length > 512) {
        throw const FormatException('Runtime package path is too long.');
      }
      final expectedName = expectedNames[path.toLowerCase()];
      if (expectedName != null && expectedName != path) {
        throw const FormatException('Runtime package path has a case alias.');
      }
      final kind = FileSystemEntity.typeSync(entity.path, followLinks: false);
      if (kind == FileSystemEntityType.directory) {
        if (expectedFiles.containsKey(path)) {
          throw const FormatException('Expected a runtime source file.');
        }
        walk(Directory(entity.path), path, depth + 1);
      } else if (kind == FileSystemEntityType.file) {
        final expected = expectedFiles[path];
        if (expected == null) {
          throw FormatException('Unowned runtime package file: $path.');
        }
        final input = File(entity.path).openSync();
        try {
          final bytes = input.readSync(extensionFileMaxBytes + 1);
          final desired = utf8.encode(expected);
          if (bytes.length != desired.length ||
              bytes.length > extensionFileMaxBytes) {
            throw FormatException('Runtime package source changed: $path.');
          }
          for (var index = 0; index < bytes.length; index++) {
            if (bytes[index] != desired[index]) {
              throw FormatException('Runtime package source changed: $path.');
            }
          }
        } finally {
          input.closeSync();
        }
        seenFiles.add(path);
      } else {
        throw FormatException(
          'Runtime package tree contains a link or unsafe object: $path.',
        );
      }
    }
  }

  walk(Directory(roots.single.path), '', 0);
  if (seenFiles.length != expectedFiles.length) {
    throw const FormatException('Restore the complete runtime package tree.');
  }
  return visited;
}

int _verifyProspectiveDirectory(Directory root, ExtensionBundle bundle) {
  final vendor = Directory.fromUri(root.uri.resolve('vf_extensions/'));
  final directories = <String, String>{};
  final files = <String, String>{};
  for (final file in bundle.files.keys) {
    final parts = [bundle.id, ...file.split('/')];
    for (var i = 1; i <= parts.length; i++) {
      final path = parts.take(i).join('/');
      final key = path.toLowerCase();
      final isFile = i == parts.length;
      final sameKind = isFile ? files : directories;
      final otherKind = isFile ? directories : files;
      if (otherKind.containsKey(key) ||
          (sameKind[key] != null && sameKind[key] != path)) {
        throw const FormatException(
          'Runtime package paths conflict or contain a case alias.',
        );
      }
      sameKind[key] = path;
    }
  }
  var existing = 0;
  void inspect(Directory dir, String relative) {
    for (final item in dir.listSync(followLinks: false)) {
      final name = item.path.split(Platform.pathSeparator).last;
      final path = relative.isEmpty ? name : '$relative/$name';
      final key = path.toLowerCase();
      if (files.containsKey(key)) {
        throw const FormatException(
          'A runtime package file destination already exists.',
        );
      }
      final intended = directories[key];
      if (intended != null && intended != path) {
        throw const FormatException(
          'Runtime package destination contains a case alias.',
        );
      }
      if (intended != null) {
        if (FileSystemEntity.typeSync(item.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw const FormatException(
            'A runtime package directory destination is not a directory.',
          );
        }
        existing++;
        inspect(Directory(item.path), path);
      }
    }
  }

  if (FileSystemEntity.typeSync(vendor.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    inspect(vendor, '');
  }
  return directories.length - existing + files.length;
}

String _literal(Object? value) => jsonEncode(value).replaceAll(r'$', r'\$');

/// Renders the static imports and verifies authored module facts at startup.
String renderRuntimeExtensions(ProjectRuntimeExtensions state) {
  final ids = state.replacements.keys.toList()..sort();
  final imports = <String>[];
  final body = <String>[];
  for (final (index, id) in ids.indexed) {
    final package = state.installed[id]!.package!;
    final path = package.library.startsWith('lib/')
        ? package.library.substring(4)
        : package.library;
    imports.add("import 'package:${package.name}/$path' as extension$index;");
    final replaces = state.replacements[id] ?? const <String, String>{};
    final entries = replaces.keys.toList()..sort();
    final map =
        '{${entries.map((key) => '${_literal(key)}: ${_literal(replaces[key])}').join(', ')}}';
    final descriptor = jsonEncode(package.descriptor.toJson());
    body.add(
      '''  final module$index = extension$index.${package.factory}(const $map);
  if (module$index.capabilities.isNotEmpty ||
      jsonEncode(module$index.projectDescriptor().toJson()) != ${_literal(descriptor)} ||
      !_sameReplacements(module$index.replaces, const $map)) {
    throw StateError('Runtime extension descriptor or replacements differ: $id');
  }''',
    );
  }
  return DartFormatter(languageVersion: DartFormatter.latestLanguageVersion)
      .format('''import 'dart:convert';

import 'vf.dart' show VfModule;
${imports.join('\n')}

List<VfModule> vfGeneratedExtensions() {
${body.join('\n')}
  return [${[for (var i = 0; i < ids.length; i++) 'module$i'].join(', ')}];
}

bool _sameReplacements(Map<String, String> actual, Map<String, String> expected) =>
    actual.length == expected.length &&
    expected.entries.every((entry) => actual[entry.key] == entry.value);
''');
}

/// Validates selected provider units and their target-specific graph.
void validateRuntimeExtensionGraph(
  ProjectRuntimeExtensions state, {
  required ModuleSelection official,
  required List<String> targets,
  required Set<String> requiredCapabilities,
}) {
  final installed = state.installed;
  final providers = state.providers;
  final replacements = state.replacements;
  final activeIds = replacements.keys.toSet();
  for (final entry in installed.entries) {
    if (entry.key != entry.value.id ||
        _reservedProviderIds.contains(entry.key) ||
        entry.value.package == null ||
        _reservedPackage(entry.value.package!.name)) {
      throw const FormatException('Invalid or reserved runtime provider.');
    }
  }
  for (final entry in providers.entries) {
    final selected = installed[entry.value];
    if (selected == null ||
        !activeIds.contains(entry.value) ||
        !selected.package!.descriptor.provides.any(
          (claim) => claim.id == entry.key,
        )) {
      throw const FormatException('Invalid selected runtime provider.');
    }
  }
  final displacedModules = replacements.values
      .expand((value) => value.values)
      .toSet();
  const officialBindings = <String, Set<String>>{
    'state': {'state.factory', 'state.controller'},
    'router': {'router.navigation', 'router.flutter_mount'},
    'http': {'http'},
    'storage.preferences': {'storage.preferences'},
    'storage.native_secure': {'storage.native_secure'},
    'cache': {'cache.memory'},
    'i18n': {'i18n.catalog', 'localization'},
  };
  const allTargets = ['android', 'ios', 'web', 'macos', 'windows', 'linux'];
  bool extensionSupports(String id, String target) => installed[id]!
      .package!
      .descriptor
      .targets
      .any((item) => item.id == target);
  bool officialSupports(String id, String target) {
    final claims = official.planningProviders.entries.where(
      (entry) => entry.value == id,
    );
    return claims.isNotEmpty &&
        claims.every(
          (entry) => official.supportsPlanningTarget(entry.key, target),
        );
  }

  bool capabilityAvailable(String capability, String target) {
    final external = providers[capability];
    if (external != null) return extensionSupports(external, target);
    if (ModuleSelection.mandatoryCapabilities.contains(capability)) return true;
    return official.planningProviders.containsKey(capability) &&
        official.supportsPlanningTarget(capability, target);
  }

  for (final required in requiredCapabilities) {
    if (targets.any((target) => !capabilityAvailable(required, target))) {
      throw FormatException(
        'Required capability $required is unavailable on a project target.',
      );
    }
  }
  for (final active in activeIds) {
    final bundle = installed[active];
    if (bundle == null) {
      throw const FormatException('Unknown active runtime provider.');
    }
    final descriptor = bundle.package!.descriptor;
    final claims = descriptor.provides.map((item) => item.id).toSet();
    final expected = <String, String>{
      for (final claim in claims) claim: ?official.planningProviders[claim],
    };
    final declared = replacements[active]!;
    if (claims.any(
          (claim) =>
              providers[claim] != active ||
              ModuleSelection.mandatoryCapabilities.contains(claim),
        ) ||
        (bundle.kind != ExtensionKind.adapter && declared.isNotEmpty) ||
        expected.length != declared.length ||
        expected.entries.any((entry) => declared[entry.key] != entry.value)) {
      throw FormatException(
        'Runtime provider $active does not match its complete official replacement units.',
      );
    }
    if (claims.isEmpty &&
        targets.any((target) => !extensionSupports(active, target))) {
      throw FormatException(
        'Runtime provider $active does not support all project targets.',
      );
    }
    for (final claim in claims) {
      final original = expected[claim];
      if (original == 'router') {
        throw const FormatException(
          'The generated router and its hooks are retained.',
        );
      }
      if (original != null &&
          !allTargets.any(
            (target) =>
                official.supportsPlanningTarget(claim, target) &&
                extensionSupports(active, target),
          )) {
        throw const FormatException(
          'Replacement does not support an official target.',
        );
      }
      if (targets.any(
        (target) =>
            (original == null ||
                official.supportsPlanningTarget(claim, target)) &&
            !extensionSupports(active, target),
      )) {
        throw FormatException(
          'Runtime provider $active does not preserve target support for $claim.',
        );
      }
    }
    for (final original in expected.values.toSet()) {
      final unit = official.planningProviders.entries
          .where((entry) => entry.value == original)
          .map((entry) => entry.key);
      if (!claims.containsAll(unit)) {
        throw const FormatException(
          'Replace every capability in the official activation unit.',
        );
      }
    }
  }
  for (final target in targets) {
    final activeOnTarget = activeIds
        .where((id) => extensionSupports(id, target))
        .toSet();
    final bindings = <String>{
      for (final id in official.activeModules)
        if (!displacedModules.contains(id) && officialSupports(id, target))
          ...?officialBindings[id],
    };
    final routes = <String>{
      if (official.hasActiveRouter && !displacedModules.contains('router'))
        'home',
    };
    final edges = <String, Set<String>>{};
    for (final active in activeOnTarget) {
      final descriptor = installed[active]!.package!.descriptor;
      if (descriptor.requiresCapabilities.any(
        (capability) => !capabilityAvailable(capability, target),
      )) {
        throw FormatException(
          'Runtime provider $active has an unavailable capability on $target.',
        );
      }
      for (final dependency in descriptor.moduleDependencies) {
        if (displacedModules.contains(dependency) ||
            !(activeOnTarget.contains(dependency) ||
                (official.isModuleActive(dependency) &&
                    officialSupports(dependency, target)))) {
          throw FormatException(
            'Runtime provider $active has an unavailable module $dependency on $target.',
          );
        }
      }
      if (descriptor.bindingIds.any((id) => !bindings.add(id)) ||
          descriptor.routeIds.any((id) => !routes.add(id))) {
        throw const FormatException(
          'Active runtime providers have conflicting bindings or routes.',
        );
      }
      edges[active] = {
        ...descriptor.moduleDependencies.where(activeOnTarget.contains),
        for (final requirement in descriptor.requiresCapabilities)
          if (providers[requirement] case final provider?
              when provider != active)
            provider,
      };
    }
    final visiting = <String>{};
    final visited = <String>{};
    void visit(String id) {
      if (visited.contains(id)) return;
      if (!visiting.add(id)) {
        throw const FormatException(
          'Runtime extension dependencies form a cycle.',
        );
      }
      for (final next in edges[id] ?? const <String>{}) {
        visit(next);
      }
      visiting.remove(id);
      visited.add(id);
    }

    for (final id in activeOnTarget) {
      visit(id);
    }
  }
}

/// Plans only reviewed local files. It never resolves Pub or executes a bundle.
({
  ProjectRuntimeExtensions after,
  Map<String, String> writes,
  List<String> removals,
  List<({String package, String path, String action})> packageProposals,
  Map<String, Object?> op,
})
planRuntimeExtensionChange({
  required Directory root,
  required ProjectRuntimeExtensions before,
  required ModuleSelection official,
  required List<String> targets,
  required Set<String> requiredCapabilities,
  required String pubspec,
  required String? Function(String) read,
  required ExtensionKind kind,
  required String action,
  String? id,
  ExtensionBundle? bundle,
  String? capability,
}) {
  final existingNodeCount = _countRuntimeExtensionTree(root, before);
  final String appName;
  final ({Set<String> names, Set<String> direct, String root})? resolvedGraph;
  try {
    final actualPubspec = read('pubspec.yaml');
    if (actualPubspec == null || actualPubspec != pubspec) {
      throw const FormatException();
    }
    appName = _appPackageName(pubspec);
    final manifest = loadYaml(pubspec) as YamlMap;
    if (manifest['dependencies'] != null &&
        manifest['dependencies'] is! YamlMap) {
      throw const FormatException();
    }
    final graph = read('.dart_tool/package_graph.json');
    resolvedGraph = graph == null ? null : _runtimePackageGraph(graph, appName);
  } on FormatException {
    throw const FormatException(
      'Check the application pubspec and local package graph.',
    );
  } on FileSystemException {
    throw const FormatException(
      'Check the application pubspec and local package graph.',
    );
  }
  final installed = Map<String, ExtensionBundle>.of(before.installed);
  final providers = Map<String, String>.of(before.providers);
  final replacements = <String, Map<String, String>>{
    for (final entry in before.replacements.entries)
      entry.key: Map.of(entry.value),
  };
  final writes = <String, String>{};
  final removals = <String>[];
  final proposals = <({String package, String path, String action})>[];
  if (!kind.isRuntime || !{'add', 'select', 'remove'}.contains(action)) {
    throw const FormatException('Unsupported runtime extension action.');
  }
  if ((action == 'remove' &&
          (bundle != null || capability != null || id == null)) ||
      (action == 'select' &&
          (kind != ExtensionKind.adapter ||
              capability == null ||
              (id == null && bundle == null))) ||
      (action == 'add' && (bundle == null || capability != null))) {
    throw const FormatException('Invalid runtime extension action arguments.');
  }
  final selectedId = id ?? bundle?.id;
  if (bundle != null) {
    if (bundle.kind != kind ||
        (id != null && id != bundle.id) ||
        bundle.package == null) {
      throw const FormatException(
        'Runtime bundle identity does not match the request.',
      );
    }
    _verifyRuntimePackage(bundle);
    if (_reservedProviderIds.contains(bundle.id) ||
        _reservedPackage(bundle.package!.name)) {
      throw const FormatException(
        'Runtime extension shadows a reserved provider or package.',
      );
    }
    if (appName == bundle.package!.name) {
      throw const FormatException(
        'Runtime package must differ from the app package.',
      );
    }
    final previous = installed[bundle.id];
    if (previous != null && previous.canonicalText != bundle.canonicalText) {
      throw FormatException(
        'Runtime extension ${bundle.id} is already installed with different source.',
      );
    }
    if (previous == null) {
      final additionalNodes = _verifyProspectiveDirectory(root, bundle);
      if (existingNodeCount + additionalNodes > _maxRuntimeTreeNodes) {
        throw const FormatException(
          'Runtime package tree would exceed its size limit.',
        );
      }
      if (resolvedGraph != null &&
          resolvedGraph.names.contains(bundle.package!.name)) {
        throw const FormatException(
          'Runtime package shadows an existing resolved package.',
        );
      }
      if (installed.values.any(
        (other) => other.package!.name == bundle.package!.name,
      )) {
        throw const FormatException(
          'Another runtime extension owns this package name.',
        );
      }
      final path = _vendorPath(bundle.id);
      for (final entry in bundle.files.entries) {
        final relative = '$path/${entry.key}';
        if (read(relative) != null) {
          throw FormatException('Unowned source already exists at $relative.');
        }
        writes[relative] = entry.value;
      }
      installed[bundle.id] = bundle;
      proposals.add((package: bundle.package!.name, path: path, action: 'add'));
    }
  }
  if (selectedId == null || selectedId.isEmpty) {
    throw const FormatException('Supply a runtime extension ID.');
  }
  if (action == 'remove') {
    final existing = installed[selectedId];
    if (existing == null || existing.kind != kind) {
      throw const FormatException('Unknown installed runtime extension.');
    }
    if (replacements.containsKey(selectedId)) {
      if (kind == ExtensionKind.adapter) {
        throw const FormatException(
          'Select a replacement before removing an active adapter.',
        );
      }
      providers.removeWhere((_, owner) => owner == selectedId);
      replacements.remove(selectedId);
    }
    for (final other in installed.values.where(
      (item) => item.id != selectedId,
    )) {
      final manifest = loadYaml(other.files['pubspec.yaml']!);
      for (final section in ['dependencies', 'dev_dependencies']) {
        final dependencies = manifest is YamlMap ? manifest[section] : null;
        if (dependencies is YamlMap &&
            dependencies.containsKey(existing.package!.name)) {
          throw FormatException(
            'Runtime package ${other.package!.name} still depends on ${existing.package!.name}.',
          );
        }
      }
    }
    for (final entry in existing.files.entries) {
      final relative = '${_vendorPath(selectedId)}/${entry.key}';
      if (read(relative) != entry.value) {
        throw FormatException(
          'Restore reviewed source at $relative before removal.',
        );
      }
      removals.add(relative);
    }
    installed.remove(selectedId);
    proposals.add((
      package: existing.package!.name,
      path: _vendorPath(selectedId),
      action: 'remove',
    ));
  } else if (action == 'select' ||
      (action == 'add' && kind != ExtensionKind.adapter)) {
    if (action == 'select' && capability == null) {
      throw const FormatException('Supply a capability to select.');
    }
    final selected = installed[selectedId];
    if (selected == null) {
      if (action != 'select' ||
          official.planningProviders[capability] != selectedId) {
        throw const FormatException('Unknown installed runtime provider.');
      }
      final previous = providers[capability];
      if (previous != null) {
        final prior = installed[previous]!.package!.descriptor;
        for (final claim in prior.provides) {
          if (!official.planningProviders.containsKey(claim.id) ||
              targets.any(
                (target) =>
                    prior.targets.any((item) => item.id == target) &&
                    !official.supportsPlanningTarget(claim.id, target),
              )) {
            throw const FormatException(
              'Official providers do not restore the entire external unit and target support.',
            );
          }
        }
        providers.removeWhere((_, owner) => owner == previous);
        replacements.remove(previous);
      }
    } else {
      if (selected.kind != kind) {
        throw const FormatException('Runtime extension kind does not match.');
      }
      final descriptor = selected.package!.descriptor;
      final claims = descriptor.provides.map((item) => item.id).toSet();
      if (kind == ExtensionKind.adapter &&
          (capability == null || !claims.contains(capability))) {
        throw const FormatException(
          'The adapter does not provide the selected capability.',
        );
      }
      final priorOwners = claims
          .map((claim) => providers[claim])
          .whereType<String>()
          .where((owner) => owner != selectedId)
          .toSet();
      if (priorOwners.length > 1) {
        throw const FormatException(
          'Choose a replacement for one complete external activation unit.',
        );
      }
      if (priorOwners.isNotEmpty) {
        final priorId = priorOwners.single;
        final prior = installed[priorId]!;
        final priorClaims = prior.package!.descriptor.provides
            .map((item) => item.id)
            .toSet();
        if (kind != ExtensionKind.adapter ||
            prior.kind != ExtensionKind.adapter ||
            priorClaims.length != claims.length ||
            !claims.containsAll(priorClaims) ||
            targets.any(
              (target) =>
                  prior.package!.descriptor.targets.any(
                    (item) => item.id == target,
                  ) &&
                  !descriptor.targets.any((item) => item.id == target),
            )) {
          throw const FormatException(
            'Replacement must preserve the complete external unit and its target support.',
          );
        }
        providers.removeWhere((_, owner) => owner == priorId);
        replacements.remove(priorId);
      }
      final displaced = <String, String>{};
      for (final claim in claims) {
        if (ModuleSelection.mandatoryCapabilities.contains(claim)) {
          throw const FormatException('The VF foundation cannot be replaced.');
        }
        final original = official.planningProviders[claim];
        if (original != null) {
          if (kind != ExtensionKind.adapter) {
            throw const FormatException(
              'Only an adapter can replace an official provider.',
            );
          }
          displaced[claim] = original;
        }
      }
      for (final original in displaced.values.toSet()) {
        if (original == 'router') {
          throw const FormatException(
            'The router is retained by generated app navigation hooks.',
          );
        }
        final unit = official.planningProviders.entries
            .where((entry) => entry.value == original)
            .map((entry) => entry.key)
            .toSet();
        if (!claims.containsAll(unit)) {
          throw const FormatException(
            'Replace every capability in the official activation unit.',
          );
        }
      }
      providers.addAll({for (final claim in claims) claim: selectedId});
      replacements[selectedId] = displaced;
    }
  } else if (action == 'add' &&
      kind == ExtensionKind.adapter &&
      capability != null) {
    throw const FormatException('Use select to activate an adapter.');
  }
  final after = ProjectRuntimeExtensions(
    installed: installed,
    providers: providers,
    replacements: replacements,
  );
  validateRuntimeExtensionGraph(
    after,
    official: official,
    targets: targets,
    requiredCapabilities: requiredCapabilities,
  );
  for (final entry in before.installed.entries) {
    for (final file in entry.value.files.entries) {
      final path = '${_vendorPath(entry.key)}/${file.key}';
      if (read(path) != file.value) {
        throw FormatException('Restore reviewed source at $path.');
      }
    }
  }
  final oldRegistry = read(runtimeExtensionRegistryPath);
  if ((before.installed.isEmpty && oldRegistry != null) ||
      (before.installed.isNotEmpty && oldRegistry != _registryText(before))) {
    throw const FormatException(
      'Runtime registry changed or is not owned by VF.',
    );
  }
  final oldAggregate = read(runtimeExtensionAggregatePath);
  if ((before.replacements.isEmpty && oldAggregate != null) ||
      (before.replacements.isNotEmpty &&
          oldAggregate != renderRuntimeExtensions(before))) {
    throw const FormatException(
      'Runtime aggregate changed or is not owned by VF.',
    );
  }
  final existingManifest = loadYaml(pubspec);
  if (existingManifest is! YamlMap ||
      existingManifest['name'] is! String ||
      installed.values.any(
        (bundle) => bundle.package!.name == existingManifest['name'],
      )) {
    throw const FormatException(
      'Runtime extension package shadows the app package.',
    );
  }
  final existingDependencies = existingManifest['dependencies'];
  for (final entry in before.installed.entries) {
    final dependency = existingDependencies is YamlMap
        ? existingDependencies[entry.value.package!.name]
        : null;
    if (dependency is! YamlMap ||
        dependency.length != 1 ||
        dependency['path'] != _vendorPath(entry.key)) {
      throw FormatException('Restore the managed dependency for ${entry.key}.');
    }
  }
  final newPubspec = _patchRuntimeDependencies(pubspec, proposals);
  if (newPubspec != pubspec) writes['pubspec.yaml'] = newPubspec;
  if (installed.length > 64 ||
      providers.length > 256 ||
      utf8.encode(_registryText(after)).length > _maxRegistryBytes) {
    throw const FormatException(
      'Runtime extension registry exceeds its limits.',
    );
  }
  if (installed.isEmpty) {
    if (read(runtimeExtensionRegistryPath) != null) {
      removals.add(runtimeExtensionRegistryPath);
    }
  } else {
    final content = _registryText(after);
    if (content != oldRegistry) writes[runtimeExtensionRegistryPath] = content;
  }
  if (replacements.isEmpty) {
    if (read(runtimeExtensionAggregatePath) != null) {
      removals.add(runtimeExtensionAggregatePath);
    }
  } else {
    final content = renderRuntimeExtensions(after);
    if (content != oldAggregate) {
      writes[runtimeExtensionAggregatePath] = content;
    }
  }
  return (
    after: after,
    writes: Map.unmodifiable(writes),
    removals: List.unmodifiable(removals),
    packageProposals: List.unmodifiable(proposals),
    op: Map.unmodifiable({
      'kind': kind.name,
      'action': action,
      'id': selectedId,
      'capability': ?capability,
    }),
  );
}

void _verifyRuntimePackage(ExtensionBundle bundle) {
  final prefixes = <String, String>{};
  for (final path in bundle.files.keys) {
    final parts = path.split('/');
    for (var count = 1; count <= parts.length; count++) {
      final prefix = parts.take(count).join('/');
      final existing = prefixes[prefix.toLowerCase()];
      if (existing != null && existing != prefix) {
        throw const FormatException(
          'Runtime package paths contain case aliases.',
        );
      }
      prefixes[prefix.toLowerCase()] = prefix;
    }
  }
  final package = bundle.package!;
  if (package.descriptor.providerId != bundle.id) {
    throw const FormatException(
      'Provider ID must match its runtime bundle ID.',
    );
  }
  final source = bundle.files['pubspec.yaml'];
  if (source == null || !bundle.files.containsKey(package.library)) {
    throw const FormatException(
      'Include the exact runtime pubspec and public library.',
    );
  }
  final manifest = loadYaml(source);
  if (manifest is! YamlMap ||
      manifest['name'] != package.name ||
      manifest['version'] != package.version ||
      manifest.containsKey('dependency_overrides') ||
      manifest.containsKey('executables') ||
      manifest.containsKey('hooks') ||
      manifest.containsKey('workspace') ||
      manifest.containsKey('resolution')) {
    throw const FormatException(
      'Runtime package pubspec does not match the reviewed descriptor.',
    );
  }
  for (final section in ['dependencies', 'dev_dependencies']) {
    final deps = manifest[section];
    if (deps != null && deps is! YamlMap) {
      throw const FormatException('Invalid runtime package dependencies.');
    }
    if (deps is YamlMap &&
        deps.values.any(
          (entry) =>
              entry is YamlMap &&
              (entry.containsKey('path') || entry.containsKey('git')),
        )) {
      throw const FormatException(
        'Runtime packages cannot declare external local or Git paths.',
      );
    }
  }
}

String _patchRuntimeDependencies(
  String source,
  List<({String package, String path, String action})> proposals,
) {
  var result = source;
  for (final proposal in proposals) {
    final document = loadYaml(result);
    if (document is! YamlMap || document['dependencies'] is! YamlMap) {
      throw const FormatException('Use a standard pubspec dependencies block.');
    }
    final deps = document['dependencies'] as YamlMap;
    final dev = document['dev_dependencies'];
    final overrides = document['dependency_overrides'];
    if ((dev is YamlMap && dev.containsKey(proposal.package)) ||
        (overrides is YamlMap && overrides.containsKey(proposal.package))) {
      throw const FormatException(
        'Runtime package collides with another dependency declaration.',
      );
    }
    final newline = result.contains('\r\n') ? '\r\n' : '\n';
    final stanza =
        '  ${proposal.package}:$newline    path: ${proposal.path}$newline';
    if (proposal.action == 'add') {
      if (deps.containsKey(proposal.package)) {
        throw const FormatException(
          'Runtime package dependency is already owned by the project.',
        );
      }
      final heading = RegExp(
        r'^dependencies:[ \t]*(?:#[^\r\n]*)?\r?$',
        multiLine: true,
      ).allMatches(result).singleOrNull;
      if (heading == null ||
          heading.end >= result.length ||
          result[heading.end] != '\n' ||
          deps.nodes.keys.any((key) => key.span.start.column != 2)) {
        throw const FormatException(
          'Use a standard two-space dependencies block.',
        );
      }
      result = result.replaceRange(heading.end + 1, heading.end + 1, stanza);
    } else {
      final declaration = deps[proposal.package];
      final keys = deps.nodes.keys
          .where((key) => key.value == proposal.package)
          .toList();
      if (declaration is! YamlMap ||
          declaration.length != 1 ||
          declaration['path'] != proposal.path ||
          keys.length != 1 ||
          keys.single.span.start.column != 2) {
        throw const FormatException(
          'Restore the exact managed runtime dependency before removal.',
        );
      }
      final start = keys.single.span.start.offset - 2;
      if (start < 0 || !result.startsWith(stanza, start)) {
        throw const FormatException(
          'Restore the exact managed runtime dependency before removal.',
        );
      }
      result = result.replaceRange(start, start + stanza.length, '');
    }
    final checked = loadYaml(result);
    final checkedDeps = checked is YamlMap ? checked['dependencies'] : null;
    final checkedEntry = checkedDeps is YamlMap
        ? checkedDeps[proposal.package]
        : null;
    if (proposal.action == 'add'
        ? checkedEntry is! YamlMap ||
              checkedEntry.length != 1 ||
              checkedEntry['path'] != proposal.path
        : checkedDeps is! YamlMap ||
              checkedDeps.containsKey(proposal.package)) {
      throw const FormatException(
        'Unable to verify the staged runtime dependency.',
      );
    }
  }
  return result;
}
