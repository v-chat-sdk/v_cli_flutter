import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:yaml/yaml.dart';

import '../project/managed_environment_manifest.dart';

/// The selected native mappings and validated public Dart defines.
final class FlutterLaunchEnvironment {
  FlutterLaunchEnvironment._({
    required this.name,
    required this.androidFlavor,
    required this.iosScheme,
    required this.webHostname,
    required this.webPort,
    required Map<String, String> defines,
    required Set<VfTarget>? declaredTargets,
    this.managedMapping,
  }) : defines = Map.unmodifiable(defines),
       declaredTargets = declaredTargets == null
           ? null
           : Set.unmodifiable(declaredTargets);

  final String name;
  final String androidFlavor;
  final String iosScheme;
  final String webHostname;
  final int webPort;
  final Map<String, String> defines;

  /// Targets explicitly selected in vf.yaml, when the list is present.
  final Set<VfTarget>? declaredTargets;

  /// The validated role, default status and per-target identity facts.
  final EnvironmentVerification? managedMapping;

  static Future<FlutterLaunchEnvironment> load(
    String workingDirectory, [
    String? name,
  ]) async {
    final root = await Directory(workingDirectory).resolveSymbolicLinks();
    final content = await _readConfig(root, 'vf.yaml');
    final Object? document;
    try {
      document = loadYaml(content);
    } on YamlException catch (error) {
      final line = error.span?.start.line;
      final position = line == null ? '' : ' near line ${line + 1}';
      throw FormatException(
        'Invalid YAML in vf.yaml$position. Correct the manifest before launching.',
      );
    }
    if (document is! YamlMap || document['schema_version'] != 1) {
      throw const FormatException('vf.yaml must declare schema_version: 1.');
    }
    final environments = document['environments'];
    if (environments is! YamlMap || environments.isEmpty) {
      throw const FormatException('Declare environments in vf.yaml.');
    }
    if (document.containsKey('default_environment') ||
        environments.values.whereType<YamlMap>().any(
          (row) => row.containsKey('role') || row.containsKey('web_hostname'),
        )) {
      return _loadManaged(root, content, name);
    }
    return _loadLegacy(
      root,
      environments,
      name ?? 'dev',
      _readDeclaredTargets(document),
    );
  }

  static Future<FlutterLaunchEnvironment> _loadManaged(
    String root,
    String content,
    String? requestedName,
  ) async {
    final managed = ManagedEnvironmentManifest.parse(content);
    final manifest = managed.manifest;
    final name = requestedName ?? manifest.defaultEnvironment;
    final mapping = managed.verificationFor(name);
    final spec = manifest.environmentByName(name);
    final String publicSource;
    try {
      publicSource = await _readConfig(
        root,
        spec.envFile,
        otherEnvFiles: manifest.environments
            .where((row) => row.name != name)
            .map((row) => row.envFile),
      );
    } on FormatException catch (error) {
      throw FormatException('environments.$name.env_file: ${error.message}');
    }
    final defines = _readPublicDefines(publicSource, name);
    final declared = spec.toPublicEnvMap();
    const roleKey = 'VF_ENV_ROLE';
    for (final key in defines.keys) {
      if (key != roleKey && !declared.containsKey(key)) {
        throw FormatException(
          '$key: Use only public settings declared in environments.$name in vf.yaml.',
        );
      }
    }
    for (final entry in declared.entries) {
      if (defines[entry.key] != entry.value) {
        throw FormatException(
          '${entry.key}: Match the selected public setting in environments.$name in vf.yaml.',
        );
      }
    }
    final role = spec.role?.name;
    if (defines.containsKey(roleKey) && defines[roleKey] != role) {
      throw FormatException(
        '$roleKey: Use the role declared in environments.$name in vf.yaml or remove the public env assignment.',
      );
    }
    if (role != null) defines[roleKey] = role;
    return FlutterLaunchEnvironment._(
      name: name,
      androidFlavor: spec.flavor,
      iosScheme: spec.iosScheme,
      webHostname: spec.webLoopbackHost,
      webPort: spec.webPort,
      defines: defines,
      declaredTargets: {...mapping.targets.keys, ...mapping.unsupportedTargets},
      managedMapping: mapping,
    );
  }

  static Future<FlutterLaunchEnvironment> _loadLegacy(
    String root,
    YamlMap environments,
    String name,
    Set<VfTarget>? declaredTargets,
  ) async {
    final names = environments.keys.whereType<String>().where(_name.hasMatch);
    final environment = environments[name];
    if (!_name.hasMatch(name) || environment == null) {
      throw FormatException(
        'Unknown environment. Choose an environment from vf.yaml: ${names.join(', ')}.',
      );
    }
    if (environment is! YamlMap) {
      throw FormatException(
        'Declare a mapping for environments.$name in vf.yaml.',
      );
    }

    final androidFlavor = _mapping(
      environment,
      name,
      'flavor',
      isRequired: declaredTargets?.contains(VfTarget.android) ?? true,
    );
    final iosScheme = _mapping(
      environment,
      name,
      'ios_scheme',
      isRequired: declaredTargets?.contains(VfTarget.ios) ?? true,
    );
    final webPort = environment['web_port'];
    final needsWebPort =
        declaredTargets == null ||
        declaredTargets.contains(VfTarget.web) ||
        environment.containsKey('web_port');
    if (needsWebPort && (webPort is! int || !isLaunchWebPort(webPort))) {
      throw FormatException(
        'Set environments.$name.web_port in vf.yaml to a port from 1024 to 65535.',
      );
    }
    final envFile = environment['env_file'];
    if (envFile is! String ||
        !envFile.startsWith('config/') ||
        !envFile.split('/').every(_pathSegment.hasMatch) ||
        envFile
            .split('/')
            .any((segment) => segment == '.' || segment == '..')) {
      throw FormatException(
        'Set environments.$name.env_file in vf.yaml to a public file under config/.',
      );
    }

    _checkDistinctMappings(environments, name, environment);
    final defines = _readPublicDefines(await _readConfig(root, envFile), name);
    return FlutterLaunchEnvironment._(
      name: name,
      androidFlavor: androidFlavor,
      iosScheme: iosScheme,
      webHostname: defaultWebLoopbackHost(name),
      webPort: webPort is int ? webPort : 0,
      defines: defines,
      declaredTargets: declaredTargets,
    );
  }
}

final _name = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$');
final _pathSegment = RegExp(r'^[a-zA-Z0-9_.-]+$');
final _envAssignment = RegExp(r'^([a-zA-Z_][a-zA-Z0-9_]*)[ \t]*=[ \t]*(.*)$');
final _quotedValue = RegExp(r'''^(["'`])(.*)\1[ \t]*(?:#.*)?$''');
final _controlCharacter = RegExp(r'[\x00-\x1f\x7f]');

/// Maximum UTF-8 bytes read from the launch manifest or selected dotenv file.
const flutterLaunchConfigMaxBytes = 64 * 1024;

bool isLaunchWebPort(int port) => port >= 1024 && port <= 65535;

Set<VfTarget>? _readDeclaredTargets(YamlMap document) {
  final app = document['app'];
  if (app is! YamlMap || !app.containsKey('platforms')) return null;
  final platforms = app['platforms'];
  const invalid = FormatException(
    'Declare a nonempty list of distinct canonical target IDs in app.platforms.',
  );
  if (platforms is! YamlList || platforms.isEmpty) throw invalid;
  final targets = <VfTarget>{};
  for (final platform in platforms) {
    final target = platform is String ? VfTarget.tryParse(platform) : null;
    if (target == null || !targets.add(target)) throw invalid;
  }
  return targets;
}

String _mapping(
  YamlMap environment,
  String name,
  String key, {
  required bool isRequired,
}) {
  if (!isRequired && !environment.containsKey(key)) return '';
  final value = environment[key];
  if (value is! String || !_name.hasMatch(value)) {
    throw FormatException('Set a valid environments.$name.$key in vf.yaml.');
  }
  return value;
}

void _checkDistinctMappings(
  YamlMap environments,
  String name,
  YamlMap selected,
) {
  const identityKeys = [
    'flavor',
    'ios_scheme',
    'android_application_id',
    'ios_bundle_id',
    'env_file',
    'web_origin',
    'web_port',
    'storage_namespace',
  ];
  for (final entry in environments.entries) {
    if (entry.key == name || entry.value is! YamlMap) continue;
    final other = entry.value as YamlMap;
    for (final key in identityKeys) {
      if (selected[key] != null && selected[key] == other[key]) {
        throw FormatException(
          'Give environments.$name.$key a distinct value in vf.yaml.',
        );
      }
    }
  }
}

Future<String> _readConfig(
  String root,
  String relativePath, {
  Iterable<String>? otherEnvFiles,
}) async {
  final separator = Platform.pathSeparator;
  final rootPrefix = root.endsWith(separator) ? root : '$root$separator';
  File projectFile(String path) =>
      File('$rootPrefix${path.replaceAll('/', separator)}');
  final file = projectFile(relativePath);
  try {
    final canonicalPath = await file.resolveSymbolicLinks();
    final requiredPrefix = relativePath == 'vf.yaml'
        ? rootPrefix
        : '${rootPrefix}config$separator';
    final canonicalFile = File(canonicalPath);
    if (!canonicalPath.startsWith(requiredPrefix) ||
        await FileSystemEntity.type(canonicalPath) !=
            FileSystemEntityType.file) {
      throw FormatException(
        '$relativePath must be a regular file within the project.',
      );
    }
    if (otherEnvFiles != null) {
      if (canonicalPath != file.path) {
        throw const FormatException(
          'Use a direct public file under config/ without symbolic links.',
        );
      }
      for (final otherPath in otherEnvFiles) {
        final otherFile = projectFile(otherPath);
        if (await otherFile.exists() &&
            await FileSystemEntity.identical(
              canonicalPath,
              await otherFile.resolveSymbolicLinks(),
            )) {
          throw const FormatException(
            'Use a distinct public file for each environment.',
          );
        }
      }
    }

    final handle = await canonicalFile.open();
    try {
      final bytes = await handle.read(flutterLaunchConfigMaxBytes + 1);
      if (bytes.length > flutterLaunchConfigMaxBytes) {
        throw FormatException(
          '$relativePath exceeds the 64 KiB configuration limit.',
        );
      }
      try {
        return utf8.decode(bytes);
      } on FormatException {
        throw FormatException('Save $relativePath as UTF-8.');
      }
    } finally {
      await handle.close();
    }
  } on FileSystemException {
    throw FormatException(
      'Could not read $relativePath. Run VF from the generated project root and check the file.',
    );
  }
}

Map<String, String> _readPublicDefines(String contents, String environment) {
  final result = <String, String>{};
  for (final (index, raw) in const LineSplitter().convert(contents).indexed) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final assignment = _envAssignment.firstMatch(line);
    final key = assignment?.group(1);
    final rawValue = assignment?.group(2);
    final value = rawValue == null ? null : _publicValue(rawValue);
    if (key == null || value == null || _controlCharacter.hasMatch(value)) {
      throw FormatException(
        'Invalid public env assignment at line ${index + 1}. Use a single KEY=VALUE per line.',
      );
    }
    if (result.containsKey(key)) {
      throw FormatException(
        'Define $key only once in the selected public env file.',
      );
    }
    if (key == 'FLUTTER_APP_FLAVOR' || key == 'VF_NATIVE_FLAVOR') {
      throw FormatException(
        'Remove $key from the public env file. Set flavor and ios_scheme in vf.yaml.',
      );
    }
    result[key] = value;
  }

  final issues = EnvironmentManifest.validatePublicEnvEntries(
    result,
    expectedEnv: environment,
  );
  if (issues.isNotEmpty) {
    final corrections = issues.map(
      (issue) => '${issue.field}: ${issue.correction}',
    );
    throw FormatException(corrections.join('\n'));
  }

  for (final key in ['VF_API_URL', 'VF_WEB_ORIGIN']) {
    final uri = Uri.tryParse(result[key]!);
    final isOrigin = key == 'VF_WEB_ORIGIN';
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (isOrigin &&
            ((uri.path.isNotEmpty && uri.path != '/') ||
                uri.hasQuery ||
                uri.hasFragment))) {
      final requirement = isOrigin ? 'origin' : 'URL';
      throw FormatException(
        'Set $key to an absolute public HTTP or HTTPS $requirement.',
      );
    }
  }
  for (final key in [
    'VF_DEBUG_INSPECTION',
    'VF_MCP_ENABLED',
    'VF_LOG_CONSOLE',
    'VF_LOG_EXPORT',
  ]) {
    final value = result[key];
    if (value != null && value != 'true' && value != 'false') {
      throw FormatException('Set $key to true or false.');
    }
  }
  return result;
}

String? _publicValue(String input) {
  if (input.startsWith('"""')) return null;
  if (input.startsWith('"') || input.startsWith("'") || input.startsWith('`')) {
    return _quotedValue.firstMatch(input)?.group(2);
  }
  return input.replaceFirst(RegExp(r'\s+#.*$'), '').trimRight();
}
