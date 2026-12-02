import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:yaml/yaml.dart';

import '../../generator.dart';
import 'environment_manifest.dart';
import 'module_selection.dart';

/// Maximum UTF-8 byte size for a complete `bundle.json` document or combined file bodies.
const int extensionBundleMaxBytes = 1024 * 1024;

/// Maximum UTF-8 byte size for a single embedded file body or recipe string.
const int extensionFileMaxBytes = generatorDescriptorMaxBytes;

/// Maximum UTF-8 byte size for an embedded runtime `pubspec.yaml`.
const int extensionPubspecMaxBytes = 64 * 1024;

/// Maximum number of file entries permitted in one bundle's `files` map.
const int extensionBundleMaxFiles = 32;

/// Maximum nesting depth permitted in decoded bundle JSON or embedded YAML.
const int extensionStructuredMaxDepth = 8;

/// Current schema version accepted by [ExtensionBundle.parse].
const int extensionBundleSchemaVersion = 1;

/// Current content version accepted by [ExtensionBundle.parse].
const int extensionBundleContentVersion = 1;

/// Closed set of inert extension kinds supported by VF 1.0 distribution.
enum ExtensionKind {
  generator,
  recipe,
  template,
  adapter,
  inspector;

  bool get isGeneratorLike => this == generator || this == recipe;
  bool get isTemplate => this == template;
  bool get isRuntime => this == adapter || this == inspector;
  bool get allowsReplaces => this == adapter;
}

/// Inert package metadata for a runtime `adapter` or `inspector`.
final class RuntimeExtensionPackage {
  RuntimeExtensionPackage({
    required String name,
    required String version,
    required String library,
    required String factory,
    required this.descriptor,
  }) : name = _validatePackageName(name),
       version = _validateSemVer(version, 'package.version'),
       library = _validateRuntimeLibrary(library),
       factory = _validateFactoryIdentifier(factory);

  factory RuntimeExtensionPackage.fromJson(Object? source) {
    final map = _closedMap(source, 'package', const {
      'name',
      'version',
      'library',
      'factory',
      'descriptor',
    });
    final VfProviderDescriptor descriptor;
    try {
      descriptor = VfProviderDescriptor.fromJson(map['descriptor']);
    } on VfFailure catch (error) {
      throw FormatException(error.message);
    }
    return RuntimeExtensionPackage(
      name: _requiredString(map['name'], 'package.name'),
      version: _requiredString(map['version'], 'package.version'),
      library: _requiredString(map['library'], 'package.library'),
      factory: _requiredString(map['factory'], 'package.factory'),
      descriptor: descriptor,
    );
  }

  final String name;
  final String version;
  final String library;
  final String factory;
  final VfProviderDescriptor descriptor;

  Map<String, Object?> toJson() => {
    'descriptor': descriptor.toJson(),
    'factory': factory,
    'library': library,
    'name': name,
    'version': version,
  };
}

/// Closed, inert, self-contained extension bundle validated without executing code.
final class ExtensionBundle {
  ExtensionBundle._({
    required this.schemaVersion,
    required this.contentVersion,
    required this.kind,
    required this.id,
    required this.recipeText,
    required this.recipe,
    required this.templateLayout,
    required this.targets,
    required this.requiredCapabilities,
    required this.package,
    required this.files,
  });

  /// Parses a bounded UTF-8 `bundle.json` document with closed keys per [ExtensionKind].
  factory ExtensionBundle.parse(String source) {
    _validateUtf8Text(source, 'bundle.json', extensionBundleMaxBytes);
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException('Fix the invalid extension bundle JSON.');
    }
    _checkDepth(decoded, 0, 'bundle');
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'Expected a JSON object for extension bundle.',
      );
    }
    final schemaVersion = decoded['schemaVersion'];
    if (schemaVersion is! int ||
        schemaVersion != extensionBundleSchemaVersion) {
      throw const FormatException('Use extension bundle schemaVersion: 1.');
    }
    final contentVersion = decoded['contentVersion'];
    if (contentVersion is! int ||
        contentVersion != extensionBundleContentVersion) {
      throw const FormatException('Use extension bundle contentVersion: 1.');
    }
    final id = _validateExtensionId(_requiredString(decoded['id'], 'id'));
    final kindName = _requiredString(decoded['kind'], 'kind');
    if (kindName == 'plugin') {
      throw FormatException(
        'Runtime plugin "$id" uses the retired plugin bundle format. Use an adapter for a replaceable capability or an inspector for diagnostics.',
      );
    }
    final kind = ExtensionKind.values.asNameMap()[kindName];
    if (kind == null) {
      throw FormatException('Unknown extension bundle kind "$kindName".');
    }
    return switch (kind) {
      ExtensionKind.generator || ExtensionKind.recipe => _parseGeneratorBundle(
        decoded,
        kind: kind,
        id: id,
        contentVersion: contentVersion,
      ),
      ExtensionKind.template => _parseTemplateBundle(
        decoded,
        id: id,
        contentVersion: contentVersion,
      ),
      ExtensionKind.adapter || ExtensionKind.inspector => _parseRuntimeBundle(
        decoded,
        kind: kind,
        id: id,
        contentVersion: contentVersion,
      ),
    };
  }

  /// Wraps a bare v1 `generator.yaml` recipe while preserving exact raw bytes.
  factory ExtensionBundle.fromLegacyGenerator(
    GeneratorRecipe recipe,
    String rawSource,
  ) {
    _validateExtensionId(recipe.id);
    _validateUtf8Text(rawSource, 'generator.yaml', extensionFileMaxBytes);
    final reparsed = GeneratorRecipe.parse(rawSource);
    if (reparsed.id != recipe.id ||
        reparsed.sourceSha256 != recipe.sourceSha256) {
      throw const FormatException(
        'Legacy generator source bytes do not match the parsed recipe.',
      );
    }
    return ExtensionBundle._(
      schemaVersion: extensionBundleSchemaVersion,
      contentVersion: 1,
      kind: ExtensionKind.generator,
      id: recipe.id,
      recipeText: rawSource,
      recipe: reparsed,
      templateLayout: null,
      targets: reparsed.targets,
      requiredCapabilities: reparsed.requiredCapabilities,
      package: null,
      files: const <String, String>{},
    );
  }

  /// Constructs and validates a `generator` or `recipe` bundle.
  factory ExtensionBundle.generator({
    required String id,
    required String recipeText,
    ExtensionKind kind = ExtensionKind.generator,
    int contentVersion = 1,
  }) {
    if (!kind.isGeneratorLike) {
      throw const FormatException('Expected generator or recipe kind.');
    }
    return ExtensionBundle.parse(
      jsonEncode({
        'schemaVersion': extensionBundleSchemaVersion,
        'contentVersion': contentVersion,
        'id': id,
        'kind': kind.name,
        'recipe': recipeText,
      }),
    );
  }

  /// Constructs and validates a `template` bundle.
  factory ExtensionBundle.template({
    required String id,
    TemplateLayout layout = TemplateLayout.standard,
    required List<String> targets,
    List<String> requiredCapabilities = const [],
    Map<String, String> files = const {},
    int contentVersion = 1,
  }) => ExtensionBundle.parse(
    jsonEncode({
      'schemaVersion': extensionBundleSchemaVersion,
      'contentVersion': contentVersion,
      'id': id,
      'kind': ExtensionKind.template.name,
      'layout': layout.toJson(),
      'targets': targets,
      'requiredCapabilities': requiredCapabilities,
      if (files.isNotEmpty) 'files': files,
    }),
  );

  /// Constructs and validates a runtime `adapter` or `inspector` bundle.
  factory ExtensionBundle.runtime({
    required ExtensionKind kind,
    required String id,
    required RuntimeExtensionPackage package,
    required Map<String, String> files,
    int contentVersion = 1,
  }) {
    if (!kind.isRuntime) {
      throw const FormatException('Expected adapter or inspector kind.');
    }
    return ExtensionBundle.parse(
      jsonEncode({
        'schemaVersion': extensionBundleSchemaVersion,
        'contentVersion': contentVersion,
        'id': id,
        'kind': kind.name,
        'package': package.toJson(),
        'files': files,
      }),
    );
  }

  final int schemaVersion;
  final int contentVersion;
  final ExtensionKind kind;
  final String id;

  /// Non-null iff [kind] is `generator` or `recipe`.
  final String? recipeText;

  /// Non-null iff [kind] is `generator` or `recipe`.
  final GeneratorRecipe? recipe;

  /// Non-null iff [kind] is `template`.
  final TemplateLayout? templateLayout;

  /// Sorted canonical application targets for this bundle.
  final List<String> targets;

  /// Sorted canonical required capability IDs for this bundle.
  final List<String> requiredCapabilities;

  /// Non-null iff [kind] is `adapter` or `inspector`.
  final RuntimeExtensionPackage? package;

  /// Sorted unmodifiable map of validated relative paths to UTF-8 text.
  /// Empty for `generator`/`recipe`, optional for `template`, required for runtime kinds.
  final Map<String, String> files;

  /// Canonical JSON map suitable for serialization and round-trip parsing.
  Map<String, Object?> toJson() => switch (kind) {
    ExtensionKind.generator || ExtensionKind.recipe => {
      'contentVersion': contentVersion,
      'id': id,
      'kind': kind.name,
      'recipe': recipeText!,
      'schemaVersion': schemaVersion,
    },
    ExtensionKind.template => {
      'contentVersion': contentVersion,
      if (files.isNotEmpty) 'files': files,
      'id': id,
      'kind': kind.name,
      'layout': templateLayout!.toJson(),
      'requiredCapabilities': requiredCapabilities,
      'schemaVersion': schemaVersion,
      'targets': targets,
    },
    ExtensionKind.adapter || ExtensionKind.inspector => {
      'contentVersion': contentVersion,
      'files': files,
      'id': id,
      'kind': kind.name,
      'package': package!.toJson(),
      'schemaVersion': schemaVersion,
    },
  };

  /// Deterministic canonical JSON string with sorted keys at every level.
  String get canonicalText => jsonEncode(_sortedJson(toJson()));

  /// SHA-256 digest of [canonicalText] UTF-8 bytes.
  String get canonicalSha256 =>
      sha256.convert(utf8.encode(canonicalText)).toString();
}

ExtensionBundle _parseGeneratorBundle(
  Map<String, Object?> decoded, {
  required ExtensionKind kind,
  required String id,
  required int contentVersion,
}) {
  final map = _closedMap(decoded, '${kind.name} bundle', const {
    'schemaVersion',
    'contentVersion',
    'id',
    'kind',
    'recipe',
  });
  final recipeText = _requiredString(map['recipe'], 'recipe');
  _validateUtf8Text(recipeText, 'recipe', extensionFileMaxBytes);
  final parsed = GeneratorRecipe.parse(recipeText);
  if (parsed.id != id) {
    throw FormatException(
      'Bundle id "$id" does not match embedded recipe id "${parsed.id}".',
    );
  }
  return ExtensionBundle._(
    schemaVersion: extensionBundleSchemaVersion,
    contentVersion: contentVersion,
    kind: kind,
    id: id,
    recipeText: recipeText,
    recipe: parsed,
    templateLayout: null,
    targets: parsed.targets,
    requiredCapabilities: parsed.requiredCapabilities,
    package: null,
    files: const <String, String>{},
  );
}

ExtensionBundle _parseTemplateBundle(
  Map<String, Object?> decoded, {
  required String id,
  required int contentVersion,
}) {
  final map = _closedMap(
    decoded,
    'template bundle',
    const {
      'schemaVersion',
      'contentVersion',
      'id',
      'kind',
      'layout',
      'targets',
      'requiredCapabilities',
    },
    optionalKeys: const {'files'},
  );
  final layout = TemplateLayout.fromJson(map['layout']);
  final targets = _readTargets(map['targets'], 'targets');
  final requiredCapabilities = _readCapabilities(
    map['requiredCapabilities'],
    'requiredCapabilities',
  );
  final files = map.containsKey('files')
      ? _readTemplateFiles(map['files'], layout)
      : const <String, String>{};
  return ExtensionBundle._(
    schemaVersion: extensionBundleSchemaVersion,
    contentVersion: contentVersion,
    kind: ExtensionKind.template,
    id: id,
    recipeText: null,
    recipe: null,
    templateLayout: layout,
    targets: targets,
    requiredCapabilities: requiredCapabilities,
    package: null,
    files: files,
  );
}

ExtensionBundle _parseRuntimeBundle(
  Map<String, Object?> decoded, {
  required ExtensionKind kind,
  required String id,
  required int contentVersion,
}) {
  final map = _closedMap(decoded, '${kind.name} bundle', const {
    'schemaVersion',
    'contentVersion',
    'id',
    'kind',
    'package',
    'files',
  });
  final package = RuntimeExtensionPackage.fromJson(map['package']);
  final descriptor = package.descriptor;
  if (descriptor.providerId != id) {
    throw FormatException(
      'Bundle id "$id" does not match package descriptor providerId "${descriptor.providerId}".',
    );
  }
  _validateRuntimeDescriptor(kind, descriptor);
  final files = _readRuntimeFiles(map['files'], package);
  return ExtensionBundle._(
    schemaVersion: extensionBundleSchemaVersion,
    contentVersion: contentVersion,
    kind: kind,
    id: id,
    recipeText: null,
    recipe: null,
    templateLayout: null,
    targets: List<String>.unmodifiable(
      descriptor.targets.map((target) => target.id),
    ),
    requiredCapabilities: List<String>.unmodifiable(
      descriptor.requiresCapabilities,
    ),
    package: package,
    files: files,
  );
}

void _validateRuntimeDescriptor(
  ExtensionKind kind,
  VfProviderDescriptor descriptor,
) {
  final providedIds = <String>{};
  for (final claim in descriptor.provides) {
    _validateCapabilityId(claim.id, 'package.descriptor.provides.id');
    if (_mandatoryCapabilities.contains(claim.id)) {
      throw FormatException(
        'Cannot provide mandatory foundation capability "${claim.id}".',
      );
    }
    providedIds.add(claim.id);
  }
  for (final capability in descriptor.requiresCapabilities) {
    _validateCapabilityId(
      capability,
      'package.descriptor.requiresCapabilities',
    );
  }
  if (kind == ExtensionKind.adapter) {
    if (providedIds.isEmpty) {
      throw const FormatException(
        'Adapter package descriptor must provide at least one capability.',
      );
    }
    final hasNavigation = providedIds.contains('navigation');
    final hasRouterMount = providedIds.contains('navigation.flutter_mount');
    if (hasNavigation != hasRouterMount) {
      throw const FormatException(
        'Router adapter must provide both "navigation" and "navigation.flutter_mount" together.',
      );
    }
    return;
  }
  for (final id in providedIds) {
    if (ModuleSelection.officialCapabilities.contains(id)) {
      throw FormatException(
        '${kind.name} cannot provide official replaceable capability "$id"; use an adapter bundle.',
      );
    }
  }
}

Map<String, String> _readTemplateFiles(Object? source, TemplateLayout layout) {
  final raw = _stringMap(source, 'files');
  if (raw.length > extensionBundleMaxFiles) {
    throw const FormatException('Template overlay exceeds file count limit.');
  }
  final allowedHomePath = '${layout.sourceRoot}/home/home_page.dart';
  final seenLower = <String>{};
  var totalBytes = 0;
  final sortedKeys = raw.keys.toList()..sort();
  final result = <String, String>{};
  for (final path in sortedKeys) {
    _validateSafeRelativeFilePath(path, 'files');
    if (!seenLower.add(path.toLowerCase())) {
      throw FormatException('Case-colliding overlay path "$path".');
    }
    final isHome =
        path == allowedHomePath && !path.startsWith('lib/framework/');
    final isDoc = path.startsWith('docs/') && path.split('/').length >= 2;
    if (!isHome && !isDoc) {
      throw FormatException(
        'Template overlay path "$path" is not allowed. Only "$allowedHomePath" and safe files under "docs/" are permitted.',
      );
    }
    final content = raw[path]!;
    totalBytes += _validateUtf8Text(content, path, extensionFileMaxBytes);
    if (totalBytes > extensionBundleMaxBytes) {
      throw const FormatException('Template overlay files exceed size limit.');
    }
    result[path] = content;
  }
  return Map<String, String>.unmodifiable(result);
}

Map<String, String> _readRuntimeFiles(
  Object? source,
  RuntimeExtensionPackage package,
) {
  final raw = _stringMap(source, 'files');
  if (raw.isEmpty || raw.length > extensionBundleMaxFiles) {
    throw const FormatException(
      'Runtime extension bundle must declare 1 to 32 files.',
    );
  }
  final seenLower = <String>{};
  var totalBytes = 0;
  final sortedKeys = raw.keys.toList()..sort();
  final result = <String, String>{};
  for (final path in sortedKeys) {
    _validateSafeRelativeFilePath(path, 'files');
    if (!seenLower.add(path.toLowerCase())) {
      throw FormatException('Case-colliding package path "$path".');
    }
    if (!_isApprovedPackagePath(path)) {
      throw FormatException(
        'Unapproved runtime package path "$path". Hooks, binaries, tools, and native overlays are rejected.',
      );
    }
    final content = raw[path]!;
    totalBytes += _validateUtf8Text(content, path, extensionFileMaxBytes);
    if (totalBytes > extensionBundleMaxBytes) {
      throw const FormatException('Runtime extension files exceed size limit.');
    }
    result[path] = content;
  }
  final pubspec = result['pubspec.yaml'];
  if (pubspec == null) {
    throw const FormatException(
      'Runtime extension bundle must include pubspec.yaml.',
    );
  }
  if (!result.containsKey(package.library)) {
    throw FormatException(
      'Runtime extension bundle must include declared library "${package.library}".',
    );
  }
  _validateEmbeddedPubspec(pubspec, package);
  return Map<String, String>.unmodifiable(result);
}

bool _isApprovedPackagePath(String path) {
  if (const {
    'pubspec.yaml',
    'README.md',
    'CHANGELOG.md',
    'LICENSE',
  }.contains(path)) {
    return true;
  }
  final parts = path.split('/');
  if (parts.length < 2) return false;
  return const {'lib', 'test', 'example'}.contains(parts.first) &&
      path.endsWith('.dart');
}

void _validateEmbeddedPubspec(String source, RuntimeExtensionPackage package) {
  _validateUtf8Text(source, 'pubspec.yaml', extensionPubspecMaxBytes);
  final Object? document;
  try {
    document = loadYaml(source);
  } on YamlException {
    throw const FormatException('Fix invalid YAML in package pubspec.yaml.');
  }
  _checkDepth(document, 0, 'pubspec.yaml');
  if (document is! YamlMap) {
    throw const FormatException('Package pubspec.yaml must be a YAML mapping.');
  }
  for (final key in document.keys) {
    if (key is! String || !_allowedPubspecKeys.contains(key)) {
      throw FormatException(
        'Disallowed or unknown key "$key" in package pubspec.yaml.',
      );
    }
  }
  if (document['name'] != package.name) {
    throw FormatException(
      'Package pubspec.yaml name does not match "${package.name}".',
    );
  }
  if (document['version'] != package.version) {
    throw FormatException(
      'Package pubspec.yaml version does not match "${package.version}".',
    );
  }
  final environment = document['environment'];
  if (environment is! YamlMap ||
      environment['sdk'] is! String ||
      !_validConstraint(environment['sdk'] as String)) {
    throw const FormatException(
      'Package pubspec.yaml must declare a valid bounded environment.sdk version constraint.',
    );
  }
  if (document.containsKey('dependencies')) {
    _validatePubspecDependencies(
      document['dependencies'],
      'dependencies',
      allowVfTesting: false,
      selfName: package.name,
    );
  }
  if (document.containsKey('dev_dependencies')) {
    _validatePubspecDependencies(
      document['dev_dependencies'],
      'dev_dependencies',
      allowVfTesting: true,
      selfName: package.name,
    );
  }
}

void _validatePubspecDependencies(
  Object? raw,
  String field, {
  required bool allowVfTesting,
  required String selfName,
}) {
  if (raw is! YamlMap || raw.length > 32) {
    throw FormatException('Declare up to 32 $field in package pubspec.yaml.');
  }
  for (final MapEntry(:key, :value) in raw.entries) {
    if (key is! String ||
        EnvironmentManifest.validateProjectName(key).isNotEmpty) {
      throw FormatException('Invalid dependency name "$key" in $field.');
    }
    if (key == selfName) {
      throw FormatException('Package cannot depend on itself: "$key".');
    }
    if (_forbiddenHostPackages.contains(key) ||
        (!allowVfTesting && key == 'vf_testing')) {
      throw FormatException(
        'Forbidden tooling dependency "$key" in package $field.',
      );
    }
    if (value is String) {
      if (!_validConstraint(value)) {
        throw FormatException(
          'Use an exact, caret, or bounded version constraint for "$key" in $field.',
        );
      }
      continue;
    }
    if (value is YamlMap &&
        value.length == 1 &&
        const {'flutter', 'dart'}.contains(value['sdk'])) {
      continue;
    }
    throw FormatException(
      'Unreviewed external dependency source for "$key" in $field. Only hosted version constraints and SDK dependencies are permitted.',
    );
  }
}

String _validateExtensionId(String value) {
  if (!isQualifiedGeneratorId(value)) {
    throw FormatException(
      'Use a qualified lowercase extension id such as team.local_auth (got "$value").',
    );
  }
  if (value == 'vf' || value.startsWith('vf.')) {
    throw const FormatException(
      'Use your own namespace. The vf namespace is reserved.',
    );
  }
  return value;
}

String _validatePackageName(String value) {
  if (value.length > 64 ||
      EnvironmentManifest.validateProjectName(value).isNotEmpty) {
    throw FormatException('Invalid runtime package name "$value".');
  }
  if (_officialPackages.contains(value)) {
    throw FormatException(
      'Official package name "$value" is reserved and cannot be used by an extension.',
    );
  }
  return value;
}

String _validateSemVer(String value, String field) {
  if (value.length > 64 || _semVerPattern.stringMatch(value) != value) {
    throw FormatException('Expected a canonical SemVer string for "$field".');
  }
  return value;
}

String _validateRuntimeLibrary(String value) {
  if (value.length > 80 || _publicLibraryPattern.stringMatch(value) != value) {
    throw FormatException(
      'Package library must be a public top-level Dart file of the form lib/<name>.dart (got "$value").',
    );
  }
  final stem = value.substring(4, value.length - 5);
  if (stem == 'src' ||
      _windowsDevice.hasMatch(stem) ||
      EnvironmentManifest.validateProjectName(stem).isNotEmpty) {
    throw FormatException('Invalid public package library name "$value".');
  }
  return value;
}

String _validateFactoryIdentifier(String value) {
  if (value.length > 80 ||
      _publicDartIdentifier.stringMatch(value) != value ||
      _dartKeywords.contains(value)) {
    throw FormatException(
      'Package factory must be a public top-level Dart identifier (got "$value").',
    );
  }
  return value;
}

List<String> _readTargets(Object? source, String field) {
  if (source is! List ||
      source.isEmpty ||
      source.length > VfTarget.values.length) {
    throw FormatException(
      'Declare 1 to 6 unique canonical targets in "$field".',
    );
  }
  final seen = <String>{};
  for (final Object? item in source) {
    final text = _requiredString(item, field);
    if (VfTarget.tryParse(text) == null || !seen.add(text)) {
      throw FormatException('Invalid or duplicate target "$text" in "$field".');
    }
  }
  return List<String>.unmodifiable(seen.toList()..sort());
}

List<String> _readCapabilities(Object? source, String field) {
  if (source is! List || source.length > 32) {
    throw FormatException('Declare up to 32 unique capabilities in "$field".');
  }
  final seen = <String>{};
  for (final Object? item in source) {
    final id = _validateCapabilityId(_requiredString(item, field), field);
    if (!seen.add(id)) {
      throw FormatException('Duplicate capability "$id" in "$field".');
    }
  }
  return List<String>.unmodifiable(seen.toList()..sort());
}

String _validateCapabilityId(String value, String field) {
  if (value.length > 80 || _capabilityPattern.stringMatch(value) != value) {
    throw FormatException('Invalid capability id "$value" in "$field".');
  }
  return value;
}

void _validateSafeRelativeFilePath(String path, String field) {
  if (path.isEmpty ||
      path.length > 220 ||
      path.startsWith('/') ||
      path.endsWith('/') ||
      path.contains(r'\') ||
      path.contains('\u0000') ||
      _controlChars.hasMatch(path)) {
    throw FormatException('Unsafe relative path "$path" in $field.');
  }
  final parts = path.split('/');
  for (final part in parts) {
    if (part.isEmpty ||
        part == '.' ||
        part == '..' ||
        part.startsWith(' ') ||
        part.endsWith(' ') ||
        part.endsWith('.') ||
        _safePathSegment.stringMatch(part) != part ||
        _windowsDevice.hasMatch(part.split('.').first)) {
      throw FormatException('Unsafe relative path "$path" in $field.');
    }
  }
}

int _validateUtf8Text(String value, String label, int maxBytes) {
  if (value.startsWith('\uFEFF')) {
    throw FormatException('Save "$label" as UTF-8 without a byte order mark.');
  }
  if (value.contains('\u0000')) {
    throw FormatException('NUL byte is not allowed in "$label".');
  }
  final byteLength = utf8.encode(value).length;
  if (byteLength > maxBytes) {
    throw FormatException('"$label" exceeds the $maxBytes-byte limit.');
  }
  return byteLength;
}

Map<String, Object?> _closedMap(
  Object? source,
  String label,
  Set<String> requiredKeys, {
  Set<String> optionalKeys = const {},
}) {
  if (source is! Map) {
    throw FormatException('Expected a JSON object for $label.');
  }
  final allowed = {...requiredKeys, ...optionalKeys};
  final result = <String, Object?>{};
  for (final MapEntry(:key, :value) in source.entries) {
    if (key is! String || !allowed.contains(key)) {
      throw FormatException(
        'Unknown field "$key" in $label. Accepted: ${allowed.join(', ')}.',
      );
    }
    result[key] = value;
  }
  for (final required in requiredKeys) {
    if (!result.containsKey(required)) {
      throw FormatException('Missing required field "$required" in $label.');
    }
  }
  return result;
}

Map<String, String> _stringMap(Object? source, String label) {
  if (source is! Map) {
    throw FormatException('Expected a string map for $label.');
  }
  final result = <String, String>{};
  for (final MapEntry(:key, :value) in source.entries) {
    if (key is! String || value is! String) {
      throw FormatException('Expected string keys and values in $label.');
    }
    result[key] = value;
  }
  return result;
}

String _requiredString(Object? value, String field) {
  if (value is! String ||
      value.isEmpty ||
      _controlChars.hasMatch(value) && field != 'recipe') {
    throw FormatException('Expected a nonempty string for "$field".');
  }
  return value;
}

void _checkDepth(Object? value, int depth, String label) {
  if (depth > extensionStructuredMaxDepth) {
    throw FormatException('"$label" exceeds the maximum nesting depth.');
  }
  if (value is Map) {
    for (final entry in value.entries) {
      _checkDepth(entry.value, depth + 1, label);
    }
  } else if (value is List) {
    for (final item in value) {
      _checkDepth(item, depth + 1, label);
    }
  }
}

Object? _sortedJson(Object? value) => switch (value) {
  Map() => {
    for (final key in value.keys.cast<String>().toList()..sort())
      key: _sortedJson(value[key]),
  },
  List() => [for (final Object? item in value) _sortedJson(item)],
  _ => value,
};

bool _validConstraint(String value) =>
    value.length <= 100 && _constraintPattern.stringMatch(value) == value;

final _semVerSource =
    r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
    r'(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?'
    r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?';
final _semVerPattern = RegExp('^$_semVerSource\$');
final _constraintPattern = RegExp(
  '^(?:\\^?$_semVerSource|>=?$_semVerSource <=?$_semVerSource)\$',
);
final _capabilityPattern = RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)*$');
final _publicLibraryPattern = RegExp(r'^lib/[a-z][a-z0-9_]*\.dart$');
final _publicDartIdentifier = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$');
final _safePathSegment = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,89}$');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
final _windowsDevice = RegExp(
  r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])$',
  caseSensitive: false,
);

const _mandatoryCapabilities = {
  'foundation',
  'core',
  'di',
  'lifecycle',
  'contracts',
  'config',
  'logger',
  'diagnostics',
  'flutter',
};

const _officialPackages = {
  'v_cli_flutter',
  'vf_cli',
  'vf_core',
  'vf_contracts',
  'vf_config',
  'vf_diagnostics',
  'vf_logger',
  'vf_flutter',
  'vf_state',
  'vf_router',
  'vf_dio',
  'vf_storage',
  'vf_cache',
  'vf_i18n',
  'vf_plugin_sdk',
  'vf_testing',
  'vf_mcp',
  'vf_devtools',
};

const _forbiddenHostPackages = {'vf_cli', 'vf_mcp', 'vf_devtools'};

const _allowedPubspecKeys = {
  'name',
  'description',
  'version',
  'publish_to',
  'homepage',
  'repository',
  'issue_tracker',
  'documentation',
  'topics',
  'environment',
  'dependencies',
  'dev_dependencies',
};

const _dartKeywords = {
  'abstract',
  'as',
  'assert',
  'async',
  'await',
  'base',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'covariant',
  'default',
  'deferred',
  'do',
  'dynamic',
  'else',
  'enum',
  'export',
  'extends',
  'extension',
  'external',
  'factory',
  'false',
  'final',
  'finally',
  'for',
  'function',
  'get',
  'hide',
  'if',
  'implements',
  'import',
  'in',
  'interface',
  'is',
  'late',
  'library',
  'mixin',
  'new',
  'null',
  'of',
  'on',
  'operator',
  'part',
  'required',
  'rethrow',
  'return',
  'sealed',
  'set',
  'show',
  'static',
  'super',
  'switch',
  'sync',
  'this',
  'throw',
  'true',
  'try',
  'type',
  'typedef',
  'var',
  'void',
  'when',
  'while',
  'with',
  'yield',
};
