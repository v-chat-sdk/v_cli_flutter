/// The inert VF generator authoring contract. Use [GeneratorRecipe.parse] to
/// validate the same versioned operation catalog accepted by the CLI.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

export 'src/project/extension_bundle.dart'
    show ExtensionBundle, ExtensionKind, RuntimeExtensionPackage;
export 'src/project/recipe_catalog.dart';
export 'src/project/template_layout.dart' show TemplateLayout;

/// Input kinds accepted by v1 generator descriptors.
enum GeneratorInputKind { identifier, string, boolean, integer }

/// The only effects a v1 recipe can request.
enum GeneratorOperationKind {
  createFile('file.create'),
  registerRoute('route.register'),
  registerBinding('binding.register'),
  proposeDependency('dependency.propose');

  const GeneratorOperationKind(this.id);

  final String id;
}

/// Validated input declaration. A missing default makes the input required.
typedef GeneratorInput = ({GeneratorInputKind kind, Object? defaultValue});

/// A validated operation whose data fields are named by the catalog.
typedef GeneratorOperation = ({
  GeneratorOperationKind kind,
  Map<String, String> fields,
});

/// Bounds parsing and retention of the local descriptor and its templates.
const generatorDescriptorMaxBytes = 256 * 1024;

/// One validated v1 recipe. Local bundles contain a single generator.yaml
/// descriptor with inline templates. No hook or executable field is supported.
final class GeneratorRecipe {
  GeneratorRecipe._(
    this.id,
    this.sourceSha256,
    this.inputs,
    this.requiredCapabilities,
    this.targets,
    this.operations,
  );

  /// Parse the pinned YAML bytes as text. The digest covers the original UTF-8.
  factory GeneratorRecipe.parse(String source) {
    final bytes = utf8.encode(source);
    if (bytes.length > generatorDescriptorMaxBytes) {
      throw const FormatException('Generator descriptor exceeds 256 KiB.');
    }
    final Object? document;
    try {
      document = loadYaml(source);
    } on YamlException {
      throw const FormatException('Fix the invalid generator descriptor YAML.');
    }
    final descriptor = _mapping(document, 'generator descriptor', const {
      'schemaVersion',
      'id',
      'inputs',
      'requiredCapabilities',
      'targets',
      'operations',
    });
    if (descriptor['schemaVersion'] is! int ||
        descriptor['schemaVersion'] != 1) {
      throw const FormatException('Use generator descriptor schemaVersion: 1.');
    }
    final id = _text(descriptor['id'], 'id');
    if (!isQualifiedGeneratorId(id)) {
      throw const FormatException(
        'Use a qualified lowercase generator id such as team.local_auth.',
      );
    }
    final inputDocument = descriptor['inputs'];
    if (inputDocument is! Map || inputDocument.length > 32) {
      throw const FormatException('Declare up to 32 inputs as a mapping.');
    }
    final inputs = <String, GeneratorInput>{};
    for (final MapEntry(:key, :value) in inputDocument.entries) {
      final name = _text(key, 'input name');
      if (!isGeneratorIdentifier(name)) {
        throw FormatException('Use a lowercase identifier for input "$name".');
      }
      final input = _mapping(value, 'input "$name"', const {'type', 'default'});
      final type = _text(input['type'], 'input "$name" type');
      final kind = GeneratorInputKind.values.asNameMap()[type];
      if (kind == null) {
        throw FormatException('Unknown generator input type "$type".');
      }
      final defaultValue = input.containsKey('default')
          ? _inputValue(name, kind, input['default'])
          : null;
      inputs[name] = (kind: kind, defaultValue: defaultValue);
    }
    final capabilities = _listIds(
      descriptor['requiredCapabilities'],
      'requiredCapabilities',
      RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)*$'),
    );
    final targets = _listIds(
      descriptor['targets'],
      'targets',
      RegExp(r'^(android|ios|web|macos|windows|linux)$'),
    );
    if (targets.isEmpty) {
      throw const FormatException('Declare at least one generator target.');
    }
    final declarations = descriptor['operations'];
    if (declarations is! List ||
        declarations.isEmpty ||
        declarations.length > 64) {
      throw const FormatException('Declare 1 to 64 generator operations.');
    }
    final operations = [
      for (final Object? entry in declarations) _readOperation(entry, inputs),
    ];
    return GeneratorRecipe._(
      id,
      sha256.convert(bytes).toString(),
      Map.unmodifiable(inputs),
      List.unmodifiable(capabilities..sort()),
      List.unmodifiable(targets..sort()),
      List.unmodifiable(operations),
    );
  }

  final String id;
  final String sourceSha256;
  final Map<String, GeneratorInput> inputs;
  final List<String> requiredCapabilities;
  final List<String> targets;
  final List<GeneratorOperation> operations;

  /// Parse CLI values by their declared kind and apply declared defaults.
  Map<String, Object> normalizeInputs(Map<String, String> supplied) {
    for (final name in supplied.keys) {
      if (!inputs.containsKey(name)) {
        throw FormatException('Unknown input "$name" for generator "$id".');
      }
    }
    return {
      for (final MapEntry(key: name, value: declaration) in inputs.entries)
        name: supplied.containsKey(name)
            ? _parseInput(name, declaration.kind, supplied[name]!)
            : declaration.defaultValue ??
                  (throw FormatException('Provide --input $name=<value>.')),
    };
  }

  /// Substitute validated inputs and validate all concrete operation fields.
  List<GeneratorOperation> materialize(Map<String, Object> values) {
    if (values.length != inputs.length ||
        !inputs.keys.every(values.containsKey)) {
      throw const FormatException(
        'Materialization requires normalized inputs.',
      );
    }
    for (final MapEntry(:key, :value) in inputs.entries) {
      _inputValue(key, value.kind, values[key]);
    }
    return [
      for (final operation in operations)
        (
          kind: operation.kind,
          fields: _materializeFields(operation, values, inputs),
        ),
    ];
  }
}

const _fields = {
  GeneratorOperationKind.createFile: {'path', 'template'},
  GeneratorOperationKind.registerRoute: {'id', 'path', 'codec', 'feature'},
  GeneratorOperationKind.registerBinding: {'key', 'ownerRoute'},
  GeneratorOperationKind.proposeDependency: {'package', 'constraint'},
};

final _token = RegExp(r'\{\{(?:(dart|json):)?([a-z][a-z0-9_]*)\}\}');
final _identifier = RegExp(r'^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$');
final _qualifiedId = RegExp(
  r'^[a-z][a-z0-9]*(?:[-_][a-z0-9]+)*(?:\.[a-z][a-z0-9]*(?:[-_][a-z0-9]+)*)+$',
);

/// Whether a value is usable as a generator identifier input or route name.
bool isGeneratorIdentifier(String value) =>
    value.length <= 40 && _identifier.stringMatch(value) == value;

/// Whether a value is a namespaced, filesystem-safe generator ID.
bool isQualifiedGeneratorId(String value) =>
    value.length <= 100 && _qualifiedId.stringMatch(value) == value;

GeneratorOperation _readOperation(
  Object? source,
  Map<String, GeneratorInput> inputs,
) {
  final type = source is Map ? source['type'] : null;
  final kind = GeneratorOperationKind.values
      .where((operation) => operation.id == type)
      .firstOrNull;
  if (kind == null) {
    throw const FormatException(
      'Use a supported generator operation type. Hooks are unavailable.',
    );
  }
  final document = _mapping(source, kind.id, {'type', ..._fields[kind]!});
  final fields = {
    for (final name in _fields[kind]!)
      if (name != 'feature' || document.containsKey(name))
        name: _text(
          document[name],
          '${kind.id}.$name',
          allowEmpty: name == 'template',
        ),
  };
  for (final MapEntry(key: field, :value) in fields.entries) {
    for (final match in _token.allMatches(value)) {
      final input = match[2]!;
      if (!inputs.containsKey(input)) {
        throw FormatException('Undeclared template input "$input".');
      }
      if (match[1] != null && field != 'template') {
        throw FormatException('Use unescaped inputs in ${kind.id}.$field.');
      }
    }
    final remainder = value.replaceAll(_token, '');
    if (remainder.contains('{{') || remainder.contains('}}')) {
      throw FormatException('Invalid placeholder in ${kind.id}.$field.');
    }
  }
  if (kind == GeneratorOperationKind.createFile) {
    validateGeneratorFilePath(fields['path']!.replaceAll(_token, 'input'));
  }
  if (fields.values.every((field) => !_token.hasMatch(field))) {
    _validateConcrete(kind, fields);
  }
  return (kind: kind, fields: Map.unmodifiable(fields));
}

Map<String, String> _materializeFields(
  GeneratorOperation operation,
  Map<String, Object> values,
  Map<String, GeneratorInput> inputs,
) {
  final fields = {
    for (final MapEntry(:key, :value) in operation.fields.entries)
      key: value.replaceAllMapped(_token, (match) {
        final name = match[2]!;
        final value = values[name]!;
        return switch (match[1]) {
          'dart' => jsonEncode(value).replaceAll(r'$', r'\$'),
          'json' => jsonEncode(value),
          _
              when key == 'template' &&
                  inputs[name]!.kind == GeneratorInputKind.string =>
            throw FormatException(
              'Escape string input "$name" with {{dart:$name}} or {{json:$name}}.',
            ),
          _ => value.toString(),
        };
      }),
  };
  _validateConcrete(operation.kind, fields);
  return Map.unmodifiable(fields);
}

void _validateConcrete(
  GeneratorOperationKind kind,
  Map<String, String> fields,
) {
  switch (kind) {
    case GeneratorOperationKind.createFile:
      validateGeneratorFilePath(fields['path']!);
      if (utf8.encode(fields['template']!).length >
          generatorDescriptorMaxBytes) {
        throw const FormatException('Rendered generator file exceeds 256 KiB.');
      }
    case GeneratorOperationKind.registerRoute:
      final id = fields['id']!;
      final feature = fields['feature'] ?? id;
      final path = fields['path']!;
      final codec = fields['codec']!;
      if (!isGeneratorIdentifier(id) || !isGeneratorIdentifier(feature)) {
        throw const FormatException(
          'Route id and feature must be lowercase identifiers.',
        );
      }
      final parameters = generatorPathParameters(path);
      if (codec != (parameters.isEmpty ? 'none' : 'segments')) {
        throw FormatException(
          'Route "$id" needs codec "${parameters.isEmpty ? 'none' : 'segments'}".',
        );
      }
    case GeneratorOperationKind.registerBinding:
      final owner = fields['ownerRoute']!;
      if (!isGeneratorIdentifier(owner) ||
          fields['key'] != '$owner.controller') {
        throw const FormatException(
          'Use a route-owned binding key of the form <ownerRoute>.controller.',
        );
      }
    case GeneratorOperationKind.proposeDependency:
      if (!isGeneratorIdentifier(fields['package']!) ||
          !_validConstraint(fields['constraint']!)) {
        throw const FormatException(
          'Propose a hosted package with an exact, caret or bounded version constraint.',
        );
      }
  }
}

/// Require a canonical, local additive path within the descriptor's authority.
void validateGeneratorFilePath(String path) {
  final parts = path.split('/');
  if (path.length > 220 ||
      parts.length < 2 ||
      !const {'lib', 'test', 'docs', 'assets'}.contains(parts.first) ||
      parts.any(
        (part) =>
            _fileSegment.stringMatch(part) != part ||
            part.endsWith('.') ||
            _windowsDevice.hasMatch(part.split('.').first),
      ) ||
      path.toLowerCase() == 'lib/main.dart' ||
      (parts.first == 'lib' && parts[1].toLowerCase() == 'framework')) {
    throw FormatException('Unsafe additive generator path "$path".');
  }
}

final _fileSegment = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,89}$');
final _windowsDevice = RegExp(
  r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])$',
  caseSensitive: false,
);
final _literalSegment = RegExp(r'^[a-z][a-z0-9_-]*$');

/// Validate the supported canonical route pattern and return its path fields.
List<String> generatorPathParameters(String path) {
  if (!path.startsWith('/') || path.length > 180) {
    throw FormatException(
      'Use a canonical route path such as "/products/:id".',
    );
  }
  if (path == '/') return const [];
  final parameters = <String>{};
  for (final segment in path.substring(1).split('/')) {
    if (segment.startsWith(':')) {
      final name = segment.substring(1);
      if (!isGeneratorIdentifier(name) || !parameters.add(name)) {
        throw FormatException(
          'Invalid or duplicate path parameter "$segment".',
        );
      }
    } else if (_literalSegment.stringMatch(segment) != segment) {
      throw FormatException('Invalid route path segment "$segment".');
    }
  }
  return parameters.toList();
}

final _version =
    r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
    r'(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?'
    r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?';
final _constraint = RegExp('^(?:\\^?$_version|>=?$_version <=?$_version)\$');

bool _validConstraint(String value) =>
    value.length <= 100 && _constraint.stringMatch(value) == value;

Object _parseInput(String name, GeneratorInputKind kind, String value) =>
    _inputValue(name, kind, switch (kind) {
      GeneratorInputKind.boolean => switch (value) {
        'true' => true,
        'false' => false,
        _ => value,
      },
      GeneratorInputKind.integer =>
        RegExp(r'^-?(0|[1-9][0-9]*)$').stringMatch(value) == value
            ? int.tryParse(value) ?? value
            : value,
      _ => value,
    });

Object _inputValue(String name, GeneratorInputKind kind, Object? value) {
  final valid = switch (kind) {
    GeneratorInputKind.identifier =>
      value is String && isGeneratorIdentifier(value),
    GeneratorInputKind.string =>
      value is String &&
          value.isNotEmpty &&
          value.length <= 256 &&
          !value.contains(RegExp(r'[\x00-\x1f\x7f]')),
    GeneratorInputKind.boolean => value is bool,
    GeneratorInputKind.integer => value is int,
  };
  if (!valid) {
    throw FormatException('Expected a ${kind.name} for input "$name".');
  }
  return value!;
}

List<String> _listIds(Object? source, String field, RegExp pattern) {
  if (source is! List || source.length > 32) {
    throw FormatException('Expected a list of up to 32 $field.');
  }
  final list = <String>{};
  for (final Object? item in source) {
    final id = _text(item, field);
    if (id.length > 80 || pattern.stringMatch(id) != id || !list.add(id)) {
      throw FormatException('Invalid or duplicate $field id "$id".');
    }
  }
  return list.toList();
}

Map<String, Object?> _mapping(Object? source, String field, Set<String> keys) {
  if (source is! Map) throw FormatException('Expected a mapping for $field.');
  final result = <String, Object?>{};
  for (final MapEntry(:key, :value) in source.entries) {
    if (key is! String || !keys.contains(key)) {
      throw FormatException(
        'Unknown field in $field. Accepted: ${keys.join(', ')}.',
      );
    }
    result[key] = value;
  }
  return result;
}

String _text(Object? value, String field, {bool allowEmpty = false}) {
  if (value is! String || (!allowEmpty && value.isEmpty)) {
    throw FormatException('Expected a string for "$field".');
  }
  return value;
}
