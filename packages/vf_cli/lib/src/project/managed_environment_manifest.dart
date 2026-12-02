import 'package:vf_contracts/vf_contracts.dart';
import 'package:yaml/yaml.dart';

import 'environment_manifest.dart';

export 'environment_manifest.dart';

typedef EnvironmentYamlRange = ({int start, int end});

typedef _YamlSource = ({YamlMap root, String text, Set<YamlNode> sharedNodes});

typedef EnvironmentVerification = ({
  String name,
  EnvironmentRole role,
  bool isDefault,
  String envFile,
  String storageNamespace,
  Map<VfTarget, Map<String, Object>> targets,
  List<VfTarget> unsupportedTargets,
});

/// Validated managed registry and pure changes over the original YAML source.
///
/// Source ranges describe only the parsed text. A caller plans and verifies
/// owned edits, then reparses the resulting text for new source ranges.
final class ManagedEnvironmentManifest {
  const ManagedEnvironmentManifest._(this.manifest, this._source);

  factory ManagedEnvironmentManifest.parse(String source) {
    final YamlNode yaml;
    try {
      yaml = loadYamlNode(source);
    } on YamlException catch (error) {
      final line = error.span?.start.line;
      throw FormatException(
        'Invalid YAML in vf.yaml${line == null ? '' : ' near line ${line + 1}'}. '
        'Check syntax and duplicate keys.',
      );
    }
    final root = _mapping(yaml, 'vf.yaml');
    if (root['schema_version'] != 1 || root['schema_version'] is! int) {
      _invalid('schema_version', 'Declare schema_version: 1.');
    }
    final app = _mapping(root['app'], 'app');
    final platforms = app['platforms'];
    if (platforms is! YamlList || platforms.any((item) => item is! String)) {
      _invalid('app.platforms', 'Declare a list of canonical target IDs.');
    }
    final rows = _mapping(root['environments'], 'environments');
    final environments = <EnvironmentSpec>[];
    for (final entry in rows.entries) {
      final name = entry.key;
      if (name is! String || !EnvironmentManifest.isEnvironmentId(name)) {
        _invalid('environments', 'Use safe environment IDs as mapping keys.');
      }
      final fields = _mapping(entry.value, 'environments.$name');
      environments.add(_readSpec(name, fields));
    }
    final composition = _read<String>(app, 'composition', 'app');
    if (!const {'full', 'minimal', 'custom'}.contains(composition)) {
      _invalid('app.composition', 'Declare full, minimal, or custom.');
    }
    final template = _read<String>(app, 'template', 'app');
    if (!EnvironmentManifest.isEnvironmentId(template)) {
      _invalid('app.template', 'Declare a safe template ID.');
    }
    return _validated(
      EnvironmentManifest(
        projectName: _read<String>(app, 'name', 'app'),
        organization: _read<String>(app, 'org', 'app'),
        displayName: _read<String>(app, 'display_name', 'app'),
        composition: composition,
        minimal: composition == 'minimal',
        template: template,
        platforms: List.unmodifiable(platforms.cast<String>()),
        defaultEnvironment:
            _optional<String>(root, 'default_environment') ?? 'dev',
        explicitDefaultEnvironment: root.containsKey('default_environment'),
        environments: List.unmodifiable(environments),
      ),
      (root: root, text: source, sharedNodes: _sharedNodes(root)),
    );
  }

  final EnvironmentManifest manifest;
  final _YamlSource _source;

  /// Returns the original YAML range for a registry entry or field value.
  ///
  /// A null environment selects a top-level field. A range is available only
  /// for a directly owned block entry. Aliases, referenced anchors, explicit
  /// keys, and flow mappings remain readable without a managed edit range.
  /// Block ranges end on the last owned line before any trailing comments
  /// or blank lines.
  EnvironmentYamlRange? sourceRange(String? environment, [String? field]) =>
      _range(_sourceNode(environment, field, value: true));

  /// Returns the original YAML range for an owned mapping key.
  EnvironmentYamlRange? sourceKeyRange(String? environment, [String? field]) =>
      _range(_sourceNode(environment, field, value: false));

  /// Mapping facts for declared targets, without opening host tools or files.
  ///
  /// Icon facts appear only for explicit overrides of the scaffold defaults.
  EnvironmentVerification verificationFor(String name) {
    final env = _environment(name);
    final targets = <VfTarget, Map<String, Object>>{};
    final unsupportedTargets = <VfTarget>[];
    for (final id in manifest.platforms) {
      final target = VfTarget.tryParse(id)!;
      switch (target) {
        case VfTarget.android:
          targets[target] = Map.unmodifiable({
            'flavor': env.flavor,
            'android_application_id': env.androidApplicationId,
            'android_icon': ?env.androidIcon,
          });
        case VfTarget.ios:
          targets[target] = Map.unmodifiable({
            'ios_scheme': env.iosScheme,
            'ios_bundle_id': env.iosBundleId,
            'ios_icon': ?env.iosIcon,
          });
        case VfTarget.web:
          targets[target] = Map.unmodifiable({
            'web_origin': env.webOrigin,
            'web_hostname': env.webLoopbackHost,
            'web_port': env.webPort,
          });
        case VfTarget.macos:
        case VfTarget.windows:
        case VfTarget.linux:
          unsupportedTargets.add(target);
      }
    }
    return (
      name: env.name,
      role: env.resolvedRole,
      isDefault: manifest.defaultEnvironment == env.name,
      envFile: env.envFile,
      storageNamespace: env.storageNamespace,
      targets: Map.unmodifiable(targets),
      unsupportedTargets: List.unmodifiable(unsupportedTargets),
    );
  }

  /// Appends a fresh identity. Only known public settings come from [from].
  ///
  /// Icon overrides must be supplied explicitly in [values].
  ManagedEnvironmentManifest add(
    String name, {
    String? from,
    EnvironmentRole role = EnvironmentRole.development,
    Map<String, Object?> values = const {},
  }) {
    _requireManagedTargets();
    if (!EnvironmentManifest.isEnvironmentId(name)) {
      _invalid('environments', 'Use a safe environment ID.');
    }
    if (manifest.environments.any(
      (env) => env.name.toLowerCase() == name.toLowerCase(),
    )) {
      _invalid('environments.$name', 'Choose an unused environment ID.');
    }
    for (final key in values.keys) {
      _requireEditable(name, key);
    }
    if (values.containsKey('role')) {
      _invalid('environments.$name.role', 'Supply the role separately.');
    }

    final source = from == null ? null : _environment(from);
    final production = role == EnvironmentRole.production;
    final android = manifest.platforms.contains('android');
    final ios = manifest.platforms.contains('ios');
    final web = manifest.platforms.contains('web');
    final androidName = name.replaceAll('-', '_');
    final dnsName = name
        .replaceAll('_', '-')
        .replaceFirst(RegExp(r'-+$'), '')
        .toLowerCase();
    final project = manifest.projectName;
    final ids = deriveApplicationIds(project, manifest.organization, name);
    if (source != null &&
        Uri.parse(source.apiUrl).hasQuery &&
        !values.containsKey('api_url')) {
      _invalid(
        'environments.$name.api_url',
        'Supply an explicit public API URL when the source URL has a query.',
      );
    }
    if (web &&
        !values.containsKey('web_hostname') &&
        manifest.environments.any(
          (env) => env.webLoopbackHost == _extraLoopback,
        )) {
      _invalid(
        'environments.$name.web_hostname',
        'Supply a distinct loopback host.',
      );
    }

    final spec = _readSpec(name, {
      'role': role.name,
      if (android) 'flavor': androidName,
      if (android) 'android_application_id': ids.androidApplicationId,
      if (ios) 'ios_scheme': name,
      if (ios) 'ios_bundle_id': ids.iosBundleId,
      'display_name': '${manifest.displayName} ${name.toUpperCase()}',
      'env_file': 'config/.env.$name',
      'api_url': source?.apiUrl ?? 'https://api.$dnsName.example.com',
      'web_origin': 'https://$dnsName.example.com',
      if (web) 'web_hostname': _extraLoopback,
      if (web) 'web_port': _nextPort(),
      'storage_namespace': '${project}_$name',
      'log_level': source?.logLevel ?? (production ? 'warning' : 'debug'),
      'debug_inspection':
          !production && (source?.debugInspectionEnabled ?? true),
      'mcp_enabled': !production && (source?.mcpEnabled ?? true),
      ...values,
    });
    return _changed([...manifest.environments, spec]);
  }

  /// Updates one allowlisted, typed field without accepting unknown input.
  ManagedEnvironmentManifest set(String name, String key, Object? value) {
    _requireManagedTargets();
    final current = _environment(name);
    _requireEditable(name, key);
    final updated = _readSpec(name, {
      ...current.toManifestFields(),
      key: value,
    });
    return _changed([
      for (final env in manifest.environments)
        if (env.name == name) updated else env,
    ]);
  }

  /// Removes one entry. Removing the active default requires a surviving ID.
  ManagedEnvironmentManifest remove(String name, {String? replacementDefault}) {
    _requireManagedTargets();
    final current = _environment(name);
    final remaining = [
      for (final env in manifest.environments)
        if (env != current) env,
    ];
    if (remaining.isEmpty) {
      _invalid('environments', 'Keep at least one usable environment.');
    }
    if (manifest.defaultEnvironment != name) {
      if (replacementDefault != null) {
        _invalid(
          'default_environment',
          'Supply a replacement only when removing the default.',
        );
      }
      return _changed(remaining);
    }
    if (replacementDefault == null ||
        !remaining.any((env) => env.name == replacementDefault)) {
      _invalid(
        'default_environment',
        'Select a surviving ID as the replacement default.',
      );
    }
    return _changed(remaining, replacementDefault: replacementDefault);
  }

  static ManagedEnvironmentManifest _validated(
    EnvironmentManifest manifest,
    _YamlSource source,
  ) {
    final issues = manifest.validate();
    if (issues.isNotEmpty) {
      throw FormatException(
        issues
            .map((issue) => '${_issuePath(issue.field)}: ${issue.correction}')
            .join('\n'),
      );
    }
    return ManagedEnvironmentManifest._(manifest, source);
  }

  ManagedEnvironmentManifest _changed(
    List<EnvironmentSpec> environments, {
    String? replacementDefault,
  }) => _validated(
    EnvironmentManifest(
      projectName: manifest.projectName,
      organization: manifest.organization,
      displayName: manifest.displayName,
      template: manifest.template,
      composition: manifest.composition,
      minimal: manifest.minimal,
      platforms: manifest.platforms,
      defaultEnvironment: replacementDefault ?? manifest.defaultEnvironment,
      explicitDefaultEnvironment:
          replacementDefault != null || manifest.explicitDefaultEnvironment,
      environments: List.unmodifiable(environments),
    ),
    _source,
  );

  EnvironmentSpec _environment(String name) {
    for (final environment in manifest.environments) {
      if (environment.name == name) return environment;
    }
    _invalid('environments', 'Select an environment declared in vf.yaml.');
  }

  void _requireManagedTargets() {
    if (manifest.platforms.any(
      (platform) => !EnvironmentManifest.defaultPlatforms.contains(platform),
    )) {
      _invalid(
        'app.platforms',
        'This operation has no managed environment mapping for the declared desktop targets.',
      );
    }
  }

  void _requireEditable(String name, String key) {
    final path = 'environments.$name';
    if (!_editableFields.contains(key)) {
      _invalid(
        '$path.${_safeField(key)}',
        'This field has no supported managed edit.',
      );
    }
    final target = _targetFields[key];
    if (target != null && !manifest.platforms.contains(target)) {
      _invalid(
        '$path.$key',
        'Declare the $target target to configure this field.',
      );
    }
  }

  int _nextPort() {
    final reserved = manifest.environments.map((env) => env.webPort).toSet();
    for (var port = 5171; port <= 65535; port++) {
      if (!reserved.contains(port)) return port;
    }
    _invalid('web_port', 'Supply an unused unprivileged Web port.');
  }

  YamlNode? _sourceNode(
    String? environment,
    String? field, {
    required bool value,
  }) {
    if (environment == null) {
      return field == null ? null : _ownNode(_source.root, field, value: value);
    }
    final rows = _ownNode(
      _source.root,
      'environments',
      value: true,
      ancestor: true,
    );
    if (rows is! YamlMap) return null;
    if (field == null) return _ownNode(rows, environment, value: value);
    final row = _ownNode(rows, environment, value: true, ancestor: true);
    return row is YamlMap ? _ownNode(row, field, value: value) : null;
  }

  YamlNode? _ownNode(
    YamlMap map,
    String field, {
    required bool value,
    bool ancestor = false,
  }) {
    if (map.style != CollectionStyle.BLOCK) return null;
    for (final entry in map.nodes.entries) {
      final key = entry.key;
      if (key is! YamlScalar || key.value != field) continue;
      final node = entry.value;
      if (!_ownsEntry(map, key, node)) return null;
      if (!ancestor &&
          (!_ownsSubtree(node) || (!value && _range(node) == null))) {
        return null;
      }
      return value ? node : key;
    }
    return null;
  }

  bool _ownsEntry(YamlMap map, Object? key, YamlNode node) {
    if (key is! YamlScalar ||
        _source.sharedNodes.contains(key) ||
        _source.sharedNodes.contains(node)) {
      return false;
    }

    final start = key.span.start;
    final end = key.span.end;
    if (start.offset < map.span.start.offset ||
        start.line != end.line ||
        node.span.end.offset > map.span.end.offset ||
        !_linePrefixIsIndentation(start.offset, start.column)) {
      return false;
    }
    // A qualified key is a plain or quoted scalar followed by its own colon
    // on the same line. This excludes explicit keys and key node properties.
    final lexeme = key.span.text;
    final directKey = switch (key.style) {
      ScalarStyle.PLAIN => lexeme == key.value,
      ScalarStyle.SINGLE_QUOTED => lexeme.startsWith("'"),
      ScalarStyle.DOUBLE_QUOTED => lexeme.startsWith('"'),
      _ => false,
    };
    final separator = _keySeparator.matchAsPrefix(_source.text, end.offset);
    if (!directKey ||
        separator == null ||
        separator.end > node.span.start.offset) {
      return false;
    }

    if (node is YamlMap) return node.style == CollectionStyle.BLOCK;
    if (node is YamlScalar) {
      final startValue = node.span.start;
      final text = node.span.text;
      return startValue.line == end.line &&
          node.span.end.line == end.line &&
          !text.startsWith('&') &&
          !text.startsWith('!');
    }
    return true;
  }

  bool _ownsSubtree(YamlNode node) {
    if (_source.sharedNodes.contains(node)) return false;
    return switch (node) {
      YamlMap() =>
        node.style == CollectionStyle.BLOCK &&
            node.nodes.entries.every(
              (entry) =>
                  _ownsEntry(node, entry.key, entry.value) &&
                  _ownsSubtree(entry.value),
            ),
      YamlList() => node.nodes.every(_ownsSubtree),
      _ => true,
    };
  }

  bool _linePrefixIsIndentation(int offset, int column) =>
      _source.text.substring(offset - column, offset).trim().isEmpty;

  EnvironmentYamlRange? _range(YamlNode? node) {
    if (node == null) return null;
    final end = _isBlockCollection(node)
        ? _blockEnd(node)
        : node.span.end.offset;
    return end == null ? null : (start: node.span.start.offset, end: end);
  }

  int? _blockEnd(YamlNode node) {
    // The loader's block-end span can reach the next real token, past
    // standalone comments and blank lines. Use the last concrete child.
    final last = switch (node) {
      YamlMap() => node.nodes.values.lastOrNull,
      YamlList() => node.nodes.lastOrNull,
      _ => null,
    };
    if (last == null) return null;

    final end = _isBlockCollection(last)
        ? _blockEnd(last)
        : _ownedLineEnd(last);
    return end != null &&
            end > node.span.start.offset &&
            end <= node.span.end.offset
        ? end
        : null;
  }

  int? _ownedLineEnd(YamlNode leaf) {
    final start = leaf.span.start;
    final end = leaf.span.end;
    if (start.offset == end.offset ||
        (leaf is YamlScalar &&
            (start.line != end.line ||
                leaf.style == ScalarStyle.LITERAL ||
                leaf.style == ScalarStyle.FOLDED))) {
      return null;
    }
    // Keep only the leaf's inline comment and its line ending. The matcher
    // reads the full source so EOF cannot be mistaken for a block boundary.
    return _ownedLineTail.matchAsPrefix(_source.text, end.offset)?.end;
  }
}

const _extraLoopback = '::ffff:127.0.0.1';

const _targetFields = {
  'flavor': 'android',
  'android_application_id': 'android',
  'android_icon': 'android',
  'ios_scheme': 'ios',
  'ios_bundle_id': 'ios',
  'ios_icon': 'ios',
  'web_origin': 'web',
  'web_hostname': 'web',
  'web_port': 'web',
};

const _editableFields = {
  'role',
  'display_name',
  'api_url',
  'log_level',
  'log_console',
  'log_export',
  'storage_namespace',
  'debug_inspection',
  'mcp_enabled',
  ...{
    'flavor',
    'android_application_id',
    'android_icon',
    'ios_scheme',
    'ios_bundle_id',
    'ios_icon',
    'web_origin',
    'web_hostname',
    'web_port',
  },
};

EnvironmentSpec _readSpec(String name, Map<Object?, Object?> fields) {
  final path = 'environments.$name';
  for (final key in fields.keys) {
    if (key is! String ||
        (key != 'env_file' && !_editableFields.contains(key))) {
      _invalid(
        '$path.${_safeField(key)}',
        'Unsupported managed environment field.',
      );
    }
  }
  final roleName = _optional<String>(fields, 'role', path);
  final role = EnvironmentRole.values
      .where((role) => role.name == roleName)
      .firstOrNull;
  if (roleName != null && role == null) {
    _invalid('$path.role', 'Declare development, staging, or production.');
  }
  final port = _optional<int>(fields, 'web_port', path);
  if (port != null && (port < 1024 || port > 65535)) {
    _invalid(
      '$path.web_port',
      'Choose an unprivileged port between 1024 and 65535.',
    );
  }
  return EnvironmentSpec(
    name: name,
    role: role,
    flavor: _optional<String>(fields, 'flavor', path) ?? '',
    iosScheme: _optional<String>(fields, 'ios_scheme', path) ?? '',
    androidApplicationId:
        _optional<String>(fields, 'android_application_id', path) ?? '',
    iosBundleId: _optional<String>(fields, 'ios_bundle_id', path) ?? '',
    androidIcon: _optional<String>(fields, 'android_icon', path),
    iosIcon: _optional<String>(fields, 'ios_icon', path),
    displayName: _read<String>(fields, 'display_name', path),
    envFile: _read<String>(fields, 'env_file', path),
    apiUrl: _read<String>(fields, 'api_url', path),
    webOrigin: _read<String>(fields, 'web_origin', path),
    webHostname: _optional<String>(fields, 'web_hostname', path),
    webPort: port ?? 0,
    storageNamespace: _read<String>(fields, 'storage_namespace', path),
    logLevel: _read<String>(fields, 'log_level', path),
    logConsole: _optional<bool>(fields, 'log_console', path),
    logExport: _optional<bool>(fields, 'log_export', path),
    debugInspectionEnabled: _read<bool>(fields, 'debug_inspection', path),
    mcpEnabled: _read<bool>(fields, 'mcp_enabled', path),
  );
}

YamlMap _mapping(Object? node, String path) =>
    node is YamlMap ? node : _invalid(path, 'Declare a YAML mapping.');

T? _optional<T>(Map<Object?, Object?> data, String key, [String? parent]) =>
    data.containsKey(key) ? _read<T>(data, key, parent) : null;

T _read<T>(Map<Object?, Object?> data, String key, [String? parent]) {
  final value = data[key];
  if (value is T &&
      (value is! String || (value.isNotEmpty && value.trim() == value))) {
    return value;
  }
  _invalid(
    parent == null ? key : '$parent.$key',
    'Supply a nonempty value of type $T.',
  );
}

Never _invalid(String path, String remedy) =>
    throw FormatException('$path: $remedy');

String _issuePath(String field) {
  if (field == 'projectName') return 'app.name';
  if (field == 'organization') return 'app.org';
  final dot = field.indexOf('.');
  if (dot < 0 || field.startsWith('app.')) return field;
  final key = field
      .substring(dot + 1)
      .replaceAllMapped(
        RegExp('[A-Z]'),
        (match) => '_${match[0]!.toLowerCase()}',
      );
  return 'environments.${field.substring(0, dot)}.$key';
}

String _safeField(Object? key) =>
    key is String && RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$').hasMatch(key)
    ? key
    : '<field>';

bool _isBlockCollection(YamlNode node) => switch (node) {
  YamlMap(:final style) ||
  YamlList(:final style) => style == CollectionStyle.BLOCK,
  _ => false,
};

final _ownedLineTail = RegExp(r'[ \t]*(?:#[^\r\n]*)?(?:\r\n?|\n|$)');

final _keySeparator = RegExp(r'[ \t]*:');

Set<YamlNode> _sharedNodes(YamlNode root) {
  final seen = Set<YamlNode>.identity();
  final shared = Set<YamlNode>.identity();

  void visit(YamlNode node) {
    // The YAML loader resolves an alias to the original node object.
    // Visit the descendants of each node once, even when a subtree is shared.
    if (!seen.add(node)) {
      shared.add(node);
      return;
    }
    switch (node) {
      case YamlMap():
        for (final entry in node.nodes.entries) {
          visit(entry.key as YamlNode);
          visit(entry.value);
        }
      case YamlList():
        for (final child in node.nodes) {
          visit(child);
        }
    }
  }

  visit(root);
  return shared;
}
