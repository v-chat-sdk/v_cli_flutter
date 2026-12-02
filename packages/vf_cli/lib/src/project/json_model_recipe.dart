import 'dart:convert';

import '../../generator.dart';

/// Renders an immutable, Dart-only JSON model and its round-trip fixture.
///
/// The renderer is pure: it performs no IO and no CLI parsing. The planner
/// owns the sample path, its digest witness and occurrence limits, and passes
/// already verified UTF-8 sample text. The returned operations are literal
/// `file.create` effects whose templates are never reprocessed. The emitted
/// Dart is valid, deterministic source; the host's central formatter owns
/// final layout.
///
/// Inference is conservative and deterministic:
/// * wire keys are preserved exactly and sorted by Dart code-unit comparison;
/// * `int` and `double` occurrences merge to `num`, other scalar mixes fail;
/// * fields are nullable when null or missing in any occurrence;
/// * always-null fields and empty lists require an explicit compatible rule.
///
/// [typeOverrides] keys are either a literal root field name or a `/` selector
/// with `~1` (slash) and `~0` (tilde) escapes. Values use the closed grammar
/// `String`, `int`, `double`, `num`, `bool`, optional `?` and bounded nested
/// `List<T>`. Rules must match the observed evidence; nullable widening is
/// allowed, non-nullable rules are rejected where null or missing was seen.
List<GeneratorOperation> renderJsonModelRecipe({
  required String packageName,
  required String name,
  required String sampleJson,
  required Map<String, String> typeOverrides,
}) {
  final id = _modelIdentifier(name);
  _validatePackageName(packageName);
  final root = _SampleParser(sampleJson).parseRoot();
  final shape = _mergeValue(null, root, '') as _ObjectShape;
  final overrides = _resolveOverrides(shape, typeOverrides);
  final builder = _ModelBuilder(shape, overrides);
  final rootType = builder.assign(shape, '', _pascalCase(id));
  final rootClass = (rootType as _ObjectType).model;
  final model = _renderModel(builder);
  final fixture = _renderFixture(packageName, id, rootClass);
  final modelPath = 'lib/models/$id.dart';
  final fixturePath = 'test/models/${id}_test.dart';
  validateGeneratorFilePath(modelPath);
  validateGeneratorFilePath(fixturePath);
  _requireTemplateSize(model, 'model');
  _requireTemplateSize(fixture, 'round-trip test');
  return List.unmodifiable([
    (
      kind: GeneratorOperationKind.createFile,
      fields: Map<String, String>.unmodifiable({
        'path': modelPath,
        'template': model,
      }),
    ),
    (
      kind: GeneratorOperationKind.createFile,
      fields: Map<String, String>.unmodifiable({
        'path': fixturePath,
        'template': fixture,
      }),
    ),
  ]);
}

const _maxSampleBytes = 256 * 1024;
const _maxDepth = 12;
const _maxNodes = 4096;
const _maxObjectKeys = 64;
const _maxListItems = 256;

String _modelIdentifier(String name) {
  final normalized = name.replaceAll('-', '_');
  if (!isGeneratorIdentifier(normalized)) {
    throw const FormatException(
      'Use a lowercase snake_case model name such as order_summary.',
    );
  }
  return normalized;
}

final _packagePattern = RegExp(r'^[a-z][a-z0-9_]*$');

void _validatePackageName(String packageName) {
  if (!_packagePattern.hasMatch(packageName) ||
      _reservedWords.contains(packageName)) {
    throw const FormatException(
      'Use a lowercase Dart package name for the generated model import.',
    );
  }
}

void _requireTemplateSize(String template, String label) {
  if (utf8.encode(template).length > generatorDescriptorMaxBytes) {
    throw FormatException(
      'The generated $label exceeds 256 KiB. Use a smaller JSON sample.',
    );
  }
}

// ---------------------------------------------------------------------------
// Strict bounded JSON parsing
// ---------------------------------------------------------------------------

enum _Kind { string, integer, decimal, boolean }

sealed class _Sample {}

final class _SampleObject extends _Sample {
  _SampleObject(this.fields);

  final Map<String, _Sample> fields;
}

final class _SampleList extends _Sample {
  _SampleList(this.items);

  final List<_Sample> items;
}

final class _SampleScalar extends _Sample {
  _SampleScalar(this.kind);

  /// A null kind represents a JSON null literal.
  final _Kind? kind;
}

/// Parses the sample with explicit bounds and duplicate-key detection.
///
/// `dart:convert` silently keeps the last duplicate key, so the sample is
/// parsed here instead. Scalar values are classified but not retained; only
/// object keys and structure feed the generated schema.
final class _SampleParser {
  _SampleParser(this.source) {
    if (utf8.encode(source).length > _maxSampleBytes) {
      throw const FormatException('The JSON sample exceeds 256 KiB UTF-8.');
    }
  }

  final String source;
  int _index = 0;
  int _nodes = 0;

  String get _peek => _index < source.length ? source[_index] : '';

  _SampleObject parseRoot() {
    final value = _value(1);
    _whitespace();
    if (_index != source.length) {
      throw const FormatException(
        'The JSON sample has trailing content after its root value.',
      );
    }
    if (value is! _SampleObject) {
      throw const FormatException(
        'The sample root must be a JSON object describing the model fields.',
      );
    }
    return value;
  }

  void _whitespace() {
    while (_peek == ' ' || _peek == '\t' || _peek == '\n' || _peek == '\r') {
      _index++;
    }
  }

  Never _invalid(String message) =>
      throw FormatException('$message (offset $_index).');

  _Sample _value(int depth) {
    _nodes++;
    if (_nodes > _maxNodes) {
      throw const FormatException('The JSON sample exceeds 4096 values.');
    }
    _whitespace();
    switch (_peek) {
      case '{':
        return _object(depth);
      case '[':
        return _list(depth);
      case '"':
        _string();
        return _SampleScalar(_Kind.string);
      case 't':
        _literal('true');
        return _SampleScalar(_Kind.boolean);
      case 'f':
        _literal('false');
        return _SampleScalar(_Kind.boolean);
      case 'n':
        _literal('null');
        return _SampleScalar(null);
      case '':
        _invalid('Unexpected end of the JSON sample');
      default:
        final char = _peek;
        if (char == '-' || _isDigit(char)) return _number();
        _invalid('Invalid JSON value');
    }
  }

  _SampleObject _object(int depth) {
    if (depth > _maxDepth) {
      throw const FormatException('The JSON sample exceeds 12 nesting levels.');
    }
    _index++;
    final fields = <String, _Sample>{};
    _whitespace();
    if (_peek == '}') {
      _index++;
      return _SampleObject(fields);
    }
    while (true) {
      _whitespace();
      if (_peek != '"') _invalid('Expected a quoted JSON object key');
      final key = _string();
      if (fields.containsKey(key)) {
        throw FormatException('Duplicate JSON key "$key" in the sample.');
      }
      if (fields.length >= _maxObjectKeys) {
        throw const FormatException(
          'A JSON object in the sample exceeds 64 keys.',
        );
      }
      _whitespace();
      if (_peek != ':') _invalid('Expected ":" after the JSON key');
      _index++;
      fields[key] = _value(depth + 1);
      _whitespace();
      if (_peek == ',') {
        _index++;
        continue;
      }
      if (_peek == '}') {
        _index++;
        return _SampleObject(fields);
      }
      _invalid('Expected "," or "}" in the JSON object');
    }
  }

  _SampleList _list(int depth) {
    if (depth > _maxDepth) {
      throw const FormatException('The JSON sample exceeds 12 nesting levels.');
    }
    _index++;
    final items = <_Sample>[];
    _whitespace();
    if (_peek == ']') {
      _index++;
      return _SampleList(items);
    }
    while (true) {
      if (items.length >= _maxListItems) {
        throw const FormatException(
          'A JSON list in the sample exceeds 256 elements.',
        );
      }
      items.add(_value(depth + 1));
      _whitespace();
      if (_peek == ',') {
        _index++;
        _whitespace();
        continue;
      }
      if (_peek == ']') {
        _index++;
        return _SampleList(items);
      }
      _invalid('Expected "," or "]" in the JSON list');
    }
  }

  void _literal(String word) {
    if (!source.startsWith(word, _index)) _invalid('Invalid JSON literal');
    _index += word.length;
  }

  String _string() {
    _index++;
    final buffer = StringBuffer();
    while (true) {
      if (_index >= source.length) _invalid('Unterminated JSON string');
      final char = source[_index++];
      if (char == '"') return buffer.toString();
      if (char == r'\') {
        if (_index >= source.length) _invalid('Unterminated JSON escape');
        final escape = source[_index++];
        switch (escape) {
          case '"':
            buffer.write('"');
          case r'\':
            buffer.write(r'\');
          case '/':
            buffer.write('/');
          case 'b':
            buffer.write('\b');
          case 'f':
            buffer.write('\f');
          case 'n':
            buffer.write('\n');
          case 'r':
            buffer.write('\r');
          case 't':
            buffer.write('\t');
          case 'u':
            buffer.writeCharCode(_unicodeEscape());
          default:
            _invalid('Invalid JSON escape "\\$escape"');
        }
      } else if (char.codeUnitAt(0) < 0x20) {
        _invalid('Unescaped control character in the JSON string');
      } else {
        buffer.write(char);
      }
    }
  }

  int _unicodeEscape() {
    final code = _hex4();
    if (code >= 0xD800 && code <= 0xDBFF) {
      if (_index + 1 >= source.length ||
          source[_index] != r'\' ||
          source[_index + 1] != 'u') {
        _invalid('Unpaired high surrogate in the JSON string');
      }
      _index += 2;
      final low = _hex4();
      if (low < 0xDC00 || low > 0xDFFF) {
        _invalid('Invalid surrogate pair in the JSON string');
      }
      return 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
    }
    if (code >= 0xDC00 && code <= 0xDFFF) {
      _invalid('Unpaired low surrogate in the JSON string');
    }
    return code;
  }

  int _hex4() {
    if (_index + 4 > source.length) _invalid('Truncated JSON unicode escape');
    var code = 0;
    for (var i = 0; i < 4; i++) {
      final unit = source.codeUnitAt(_index++);
      final digit = switch (unit) {
        >= 0x30 && <= 0x39 => unit - 0x30,
        >= 0x61 && <= 0x66 => unit - 0x61 + 10,
        >= 0x41 && <= 0x46 => unit - 0x41 + 10,
        _ => _invalid('Invalid JSON unicode escape'),
      };
      code = code * 16 + digit;
    }
    return code;
  }

  _SampleScalar _number() {
    final start = _index;
    if (_peek == '-') _index++;
    if (_peek == '0') {
      _index++;
    } else if (_isDigit(_peek)) {
      while (_isDigit(_peek)) {
        _index++;
      }
    } else {
      _invalid('Invalid JSON number');
    }
    var decimal = false;
    if (_peek == '.') {
      decimal = true;
      _index++;
      if (!_isDigit(_peek)) _invalid('Invalid JSON fraction');
      while (_isDigit(_peek)) {
        _index++;
      }
    }
    if (_peek == 'e' || _peek == 'E') {
      decimal = true;
      _index++;
      if (_peek == '+' || _peek == '-') _index++;
      if (!_isDigit(_peek)) _invalid('Invalid JSON exponent');
      while (_isDigit(_peek)) {
        _index++;
      }
    }
    final token = source.substring(start, _index);
    // Integer literals beyond the 64-bit range decode as doubles in Dart.
    if (!decimal && int.tryParse(token) == null) decimal = true;
    return _SampleScalar(decimal ? _Kind.decimal : _Kind.integer);
  }

  bool _isDigit(String char) =>
      char.isNotEmpty &&
      char.codeUnitAt(0) >= 0x30 &&
      char.codeUnitAt(0) <= 0x39;
}

// ---------------------------------------------------------------------------
// Shape merging
// ---------------------------------------------------------------------------

sealed class _Shape {
  bool sawNull = false;
}

final class _ObjectShape extends _Shape {
  final Map<String, _Shape> fields = {};
  final Map<String, int> presentCounts = {};
  int occurrences = 0;
}

final class _ListShape extends _Shape {
  _Shape? element;
  int maxLength = 0;
}

final class _ScalarShape extends _Shape {
  final Set<_Kind> kinds = {};
}

/// Merges every occurrence at one sample path into a single evidence shape.
_Shape _mergeValue(_Shape? existing, _Sample sample, String path) {
  if (sample is _SampleScalar && sample.kind == null) {
    final shape = existing ?? _ScalarShape();
    shape.sawNull = true;
    return shape;
  }
  if (sample is _SampleScalar) {
    final shape = switch (existing) {
      null => _ScalarShape(),
      _ScalarShape() => existing,
      _ => throw FormatException(
        'Incompatible sample types at "$path": scalars cannot merge with objects or lists.',
      ),
    };
    shape.kinds.add(sample.kind!);
    return shape;
  }
  if (sample is _SampleObject) {
    final shape = switch (existing) {
      null => _ObjectShape(),
      _ObjectShape() => existing,
      _ScalarShape() when existing.kinds.isEmpty =>
        _ObjectShape()..sawNull = existing.sawNull,
      _ => throw FormatException(
        'Incompatible sample types at "$path": objects cannot merge with other types.',
      ),
    };
    shape.occurrences++;
    for (final MapEntry(:key, :value) in sample.fields.entries) {
      shape.presentCounts[key] = (shape.presentCounts[key] ?? 0) + 1;
      shape.fields[key] = _mergeValue(shape.fields[key], value, '$path/$key');
    }
    return shape;
  }
  final list = sample as _SampleList;
  final shape = switch (existing) {
    null => _ListShape(),
    _ListShape() => existing,
    _ScalarShape() when existing.kinds.isEmpty =>
      _ListShape()..sawNull = existing.sawNull,
    _ => throw FormatException(
      'Incompatible sample types at "$path": lists cannot merge with other types.',
    ),
  };
  if (list.items.length > shape.maxLength) shape.maxLength = list.items.length;
  for (final item in list.items) {
    shape.element = _mergeValue(shape.element, item, '$path[]');
  }
  return shape;
}

// ---------------------------------------------------------------------------
// Type rules
// ---------------------------------------------------------------------------

sealed class _TypeSpec {
  const _TypeSpec(this.nullable);

  final bool nullable;
}

final class _ScalarSpec extends _TypeSpec {
  const _ScalarSpec(this.name, super.nullable);

  final String name;
}

final class _ListSpec extends _TypeSpec {
  const _ListSpec(this.element, super.nullable);

  final _TypeSpec element;
}

const _scalarNames = {'String', 'int', 'double', 'num', 'bool'};

Map<_Shape, _TypeSpec> _resolveOverrides(
  _ObjectShape root,
  Map<String, String> typeOverrides,
) {
  final resolved = <_Shape, _TypeSpec>{};
  final seenPaths = <String>{};
  for (final MapEntry(:key, :value) in typeOverrides.entries) {
    final path = _overridePath(key);
    if (!seenPaths.add(jsonEncode(path))) {
      throw FormatException(
        'Duplicate type rule for "${_displayPath(path)}". Supply each rule once.',
      );
    }
    final spec = _parseSpec(value, key);
    final node = _resolvePath(root, path, key);
    final prior = resolved[node];
    if (prior != null && !_specEquals(prior, spec)) {
      throw FormatException(
        'Conflicting type rules for "${_displayPath(path)}".',
      );
    }
    resolved[node] = spec;
    _checkSpec(node, spec, _displayPath(path));
  }
  for (final MapEntry(:key, :value) in resolved.entries) {
    if (key is _ListShape && value is _ListSpec) {
      final element = key.element;
      final elementSpec = element == null ? null : resolved[element];
      if (elementSpec != null && !_specEquals(value.element, elementSpec)) {
        throw const FormatException(
          'The list type rule and its element rule disagree. Use one compatible rule.',
        );
      }
    }
  }
  return resolved;
}

List<String> _overridePath(String key) {
  if (key.isEmpty) {
    throw const FormatException('Type rule keys must not be empty.');
  }
  if (!key.startsWith('/')) return [key];
  final segments = key.substring(1).split('/');
  if (segments.any((segment) => segment.isEmpty)) {
    throw FormatException('Invalid type selector "$key".');
  }
  return [for (final segment in segments) _unescapeSegment(segment, key)];
}

String _unescapeSegment(String segment, String key) {
  final buffer = StringBuffer();
  for (var i = 0; i < segment.length; i++) {
    final char = segment[i];
    if (char != '~') {
      buffer.write(char);
      continue;
    }
    if (i + 1 >= segment.length) {
      throw FormatException('Invalid escape in type selector "$key".');
    }
    final next = segment[i + 1];
    if (next == '0') {
      buffer.write('~');
    } else if (next == '1') {
      buffer.write('/');
    } else {
      throw FormatException('Invalid escape in type selector "$key".');
    }
    i++;
  }
  return buffer.toString();
}

String _displayPath(List<String> path) => '/${path.join('/')}';

_Shape _resolvePath(_ObjectShape root, List<String> path, String key) {
  _Shape node = root;
  for (final segment in path) {
    if (node is _ObjectShape) {
      final field = node.fields[segment];
      if (field == null) {
        throw FormatException('Type rule "$key" targets an unknown field.');
      }
      node = field;
    } else if (node is _ListShape) {
      final index = _canonicalIndex(segment);
      if (index == null || node.element == null || index >= node.maxLength) {
        throw FormatException(
          'Type rule "$key" targets an unknown list element.',
        );
      }
      node = node.element!;
    } else {
      throw FormatException('Type rule "$key" targets an unknown field.');
    }
  }
  return node;
}

int? _canonicalIndex(String segment) {
  if (segment == '0') return 0;
  if (segment.isEmpty || segment.startsWith('0') || segment.startsWith('-')) {
    return null;
  }
  if (segment.codeUnits.any((unit) => unit < 0x30 || unit > 0x39)) return null;
  return int.tryParse(segment);
}

_TypeSpec _parseSpec(String rule, String key) {
  final parser = _SpecParser(rule, key);
  final spec = parser.parse(1);
  if (!parser.atEnd) {
    throw FormatException('Invalid type rule "$rule" for "$key".');
  }
  return spec;
}

final class _SpecParser {
  _SpecParser(this.rule, this.key);

  final String rule;
  final String key;
  int _index = 0;

  bool get atEnd => _index == rule.length;

  String get _peek => _index < rule.length ? rule[_index] : '';

  Never _invalid() =>
      throw FormatException('Invalid type rule "$rule" for "$key".');

  _TypeSpec parse(int depth) {
    if (depth > _maxDepth) _invalid();
    final start = _index;
    while (_peek.isNotEmpty &&
        ((_peek.codeUnitAt(0) >= 0x41 && _peek.codeUnitAt(0) <= 0x5A) ||
            (_peek.codeUnitAt(0) >= 0x61 && _peek.codeUnitAt(0) <= 0x7A))) {
      _index++;
    }
    final name = rule.substring(start, _index);
    final _TypeSpec base;
    if (name == 'List') {
      if (_peek != '<') _invalid();
      _index++;
      final element = parse(depth + 1);
      if (_peek != '>') _invalid();
      _index++;
      base = _ListSpec(element, false);
    } else if (_scalarNames.contains(name)) {
      base = _ScalarSpec(name, false);
    } else {
      _invalid();
    }
    if (_peek == '?') {
      _index++;
      return switch (base) {
        _ScalarSpec(:final name) => _ScalarSpec(name, true),
        _ListSpec(:final element) => _ListSpec(element, true),
      };
    }
    return base;
  }
}

bool _specEquals(_TypeSpec a, _TypeSpec b) {
  if (a.nullable != b.nullable) return false;
  return switch ((a, b)) {
    (_ScalarSpec(:final name), _ScalarSpec(name: final other)) => name == other,
    (_ListSpec(:final element), _ListSpec(element: final other)) => _specEquals(
      element,
      other,
    ),
    _ => false,
  };
}

void _checkSpec(_Shape shape, _TypeSpec spec, String path) {
  if (shape is _ObjectShape) {
    throw FormatException(
      'Type rule at "$path" cannot replace an object shape. Override its fields instead.',
    );
  }
  if (shape is _ScalarShape) {
    _checkKinds(shape.kinds, path);
    if (spec is! _ScalarSpec) {
      throw FormatException('Type rule at "$path" must be a scalar type.');
    }
    if (!_scalarAccepts(shape.kinds, spec.name)) {
      throw FormatException(
        'Type rule "${spec.name}" is incompatible with the sample at "$path".',
      );
    }
    if (shape.sawNull && !spec.nullable) {
      throw FormatException(
        'Null was observed at "$path"; use "${spec.name}?" instead.',
      );
    }
    return;
  }
  final list = shape as _ListShape;
  if (spec is! _ListSpec) {
    throw FormatException('Type rule at "$path" must be a List type.');
  }
  if (list.sawNull && !spec.nullable) {
    throw FormatException(
      'Null was observed at "$path"; use a nullable List rule instead.',
    );
  }
  final element = list.element;
  if (element != null) _checkSpec(element, spec.element, '$path[]');
}

bool _scalarAccepts(Set<_Kind> kinds, String name) {
  if (kinds.isEmpty) return true;
  if (kinds.length == 1) {
    return switch (kinds.single) {
      _Kind.integer => name == 'int' || name == 'num',
      _Kind.decimal => name == 'double' || name == 'num',
      _Kind.string => name == 'String',
      _Kind.boolean => name == 'bool',
    };
  }
  if (kinds.length == 2 &&
      kinds.contains(_Kind.integer) &&
      kinds.contains(_Kind.decimal)) {
    return name == 'num';
  }
  return false;
}

String _inferredScalarName(Set<_Kind> kinds, String path) {
  if (kinds.length == 1) {
    return switch (kinds.single) {
      _Kind.integer => 'int',
      _Kind.decimal => 'double',
      _Kind.string => 'String',
      _Kind.boolean => 'bool',
    };
  }
  if (kinds.length == 2 &&
      kinds.contains(_Kind.integer) &&
      kinds.contains(_Kind.decimal)) {
    return 'num';
  }
  throw FormatException('Incompatible sample types at "$path".');
}

void _checkKinds(Set<_Kind> kinds, String path) {
  if (kinds.length > 1 &&
      !(kinds.length == 2 &&
          kinds.contains(_Kind.integer) &&
          kinds.contains(_Kind.decimal))) {
    throw FormatException(
      'Incompatible sample types at "$path": ${kinds.map((kind) => kind.name).join(', ')}. Fix the sample.',
    );
  }
}

// ---------------------------------------------------------------------------
// Type assignment and naming
// ---------------------------------------------------------------------------

sealed class _Type {
  const _Type(this.nullable);

  final bool nullable;
}

final class _ScalarType extends _Type {
  const _ScalarType(this.name, super.nullable);

  final String name;
}

final class _ListType extends _Type {
  const _ListType(this.element, super.nullable);

  final _Type element;
}

final class _ObjectType extends _Type {
  const _ObjectType(this.model, super.nullable);

  final _ModelClass model;
}

final class _ModelClass {
  _ModelClass(this.name, this.path);

  final String name;
  final String path;
  final List<_ModelField> fields = [];
}

final class _ModelField {
  const _ModelField(this.wireKey, this.dartName, this.type);

  final String wireKey;
  final String dartName;
  final _Type type;
}

final class _ModelBuilder {
  _ModelBuilder(this.root, this.overrides);

  final _ObjectShape root;
  final Map<_Shape, _TypeSpec> overrides;
  final List<_ModelClass> classes = [];
  final Set<String> _classNames = {};
  final Set<String> usedHelpers = {};

  _Type assign(_Shape shape, String path, String classBase) {
    final spec = overrides[shape];
    if (shape is _ObjectShape) {
      if (shape.fields.length > _maxObjectKeys) {
        throw FormatException(
          'The merged object at "$path" exceeds 64 keys. Simplify the sample.',
        );
      }
      if (!_classNames.add(classBase)) {
        throw FormatException(
          'Generated class name "$classBase" collides. Rename a sample field.',
        );
      }
      final model = _ModelClass(classBase, path);
      classes.add(model);
      final usedNames = <String, String>{};
      final keys = shape.fields.keys.toList()..sort();
      for (final key in keys) {
        final fieldShape = shape.fields[key]!;
        final dartName = _fieldName(key);
        final prior = usedNames[dartName];
        if (prior != null) {
          throw FormatException(
            'Wire keys "$prior" and "$key" both map to the Dart field "$dartName". Rename one in the sample.',
          );
        }
        usedNames[dartName] = key;
        var type = assign(
          fieldShape,
          '$path/$key',
          classBase + _pascalCase(key),
        );
        final missing = (shape.presentCounts[key] ?? 0) < shape.occurrences;
        if (missing && !type.nullable) {
          type = switch (type) {
            _ScalarType(:final name) => _ScalarType(name, true),
            _ListType(:final element) => _ListType(element, true),
            _ObjectType(:final model) => _ObjectType(model, true),
          };
        }
        model.fields.add(_ModelField(key, dartName, type));
      }
      return _ObjectType(model, shape.sawNull);
    }
    if (shape is _ScalarShape) {
      _checkKinds(shape.kinds, path);
      if (spec != null) {
        final scalar = spec as _ScalarSpec;
        return _ScalarType(scalar.name, scalar.nullable);
      }
      if (shape.kinds.isEmpty) {
        throw FormatException(
          'The sample at "$path" is always null. Supply a type rule such as String?.',
        );
      }
      return _ScalarType(_inferredScalarName(shape.kinds, path), shape.sawNull);
    }
    final list = shape as _ListShape;
    final listSpec = spec as _ListSpec?;
    final elementShape = list.element;
    final elementSpec =
        listSpec?.element ??
        (elementShape == null ? null : overrides[elementShape]);
    final _Type elementType;
    if (elementSpec != null) {
      elementType = _specToType(elementSpec);
    } else if (elementShape == null) {
      throw FormatException(
        'The list at "$path" has no elements. Supply a type rule such as List<String>.',
      );
    } else {
      elementType = assign(elementShape, '$path[]', '${classBase}Item');
    }
    return _ListType(elementType, listSpec?.nullable ?? list.sawNull);
  }

  _Type _specToType(_TypeSpec spec) => switch (spec) {
    _ScalarSpec(:final name, :final nullable) => _ScalarType(name, nullable),
    _ListSpec(:final element, :final nullable) => _ListType(
      _specToType(element),
      nullable,
    ),
  };
}

/// Reserved Dart words, Object members and generated members that cannot be
/// used as generated field names.
const _reservedWords = {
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
  'typedef',
  'var',
  'void',
  'when',
  'while',
  'with',
  'yield',
  'hashCode',
  'runtimeType',
  'noSuchMethod',
  'toString',
  'toJson',
  'fromJson',
  'encode',
  'decode',
};

final _lowerCamel = RegExp(r'^[a-z][a-zA-Z0-9]*$');
final _nonAlphanumeric = RegExp(r'[^a-zA-Z0-9]+');
final _leadingDigit = RegExp(r'^[0-9]');

/// Derives a safe lowerCamelCase Dart field name from a wire key.
String _fieldName(String wireKey) {
  if (_lowerCamel.hasMatch(wireKey) && !_reservedWords.contains(wireKey)) {
    return wireKey;
  }
  final segments = wireKey
      .split(_nonAlphanumeric)
      .where((segment) => segment.isNotEmpty)
      .toList();
  var name = '';
  for (final (index, segment) in segments.indexed) {
    final lower = segment.toLowerCase();
    name += index == 0 ? lower : lower[0].toUpperCase() + lower.substring(1);
  }
  if (name.isEmpty) name = 'field';
  if (_leadingDigit.hasMatch(name)) name = 'field$name';
  if (_reservedWords.contains(name)) name = '$name\$';
  return name;
}

/// Derives a PascalCase class-name fragment from a wire key or model name.
String _pascalCase(String key) {
  final segments = key
      .split(_nonAlphanumeric)
      .where((segment) => segment.isNotEmpty);
  var name = segments
      .map(
        (segment) =>
            segment[0].toUpperCase() + segment.substring(1).toLowerCase(),
      )
      .join();
  if (name.isEmpty) name = 'Field';
  if (_leadingDigit.hasMatch(name)) name = 'Field$name';
  return name;
}

// ---------------------------------------------------------------------------
// Source emission (direct syntax; the central formatter owns layout)
// ---------------------------------------------------------------------------

/// Renders a single-quoted Dart string literal, escaping interpolation and
/// control characters while keeping unicode and double quotes readable.
String _dartString(String value) {
  final buffer = StringBuffer("'");
  for (final unit in value.codeUnits) {
    switch (unit) {
      case 0x27:
        buffer.write(r"\'");
      case 0x5C:
        buffer.write(r'\\');
      case 0x24:
        buffer.write(r'\$');
      case 0x0A:
        buffer.write(r'\n');
      case 0x0D:
        buffer.write(r'\r');
      case 0x09:
        buffer.write(r'\t');
      case 0x08:
        buffer.write(r'\b');
      case 0x0C:
        buffer.write(r'\f');
      default:
        if (unit < 0x20) {
          buffer.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else {
          buffer.writeCharCode(unit);
        }
    }
  }
  buffer.write("'");
  return buffer.toString();
}

String _typeInline(_Type type) {
  final base = switch (type) {
    _ScalarType(:final name) => name,
    _ObjectType(:final model) => model.name,
    _ListType(:final element) => 'List<${_typeInline(element)}>',
  };
  return type.nullable ? '$base?' : base;
}

String _renderModel(_ModelBuilder builder) {
  final root = builder.classes.first;
  final nested = builder.classes.skip(1).toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  // Render classes first: decoding expressions register the helpers they use.
  final classes = [
    for (final model in [root, ...nested]) _renderClass(model, builder),
  ];
  // The root decode always uses _value; expand helper dependencies so every
  // emitted private helper resolves.
  final used = <String>{'_value', ...builder.usedHelpers};
  for (final helper in used.toList()) {
    used.addAll(_helperDependencies[helper] ?? const {});
  }
  final buffer = StringBuffer()
    ..writeln('// Generated by vf generate model from a bounded JSON sample.')
    ..writeln('// Wire keys are preserved and fields are immutable.')
    ..writeln("import 'dart:convert';");
  for (final helper in _helperSources.entries) {
    if (used.contains(helper.key)) {
      buffer
        ..writeln()
        ..write(helper.value);
    }
  }
  for (final source in classes) {
    buffer
      ..writeln()
      ..write(source);
  }
  return buffer.toString();
}

const _helperDependencies = <String, List<String>>{
  '_valueOrNull': ['_value'],
  '_object': ['_value'],
  '_objectOrNull': ['_object', '_value'],
  '_list': ['_value'],
  '_listOrNull': ['_list', '_value'],
};

String _renderClass(_ModelClass model, _ModelBuilder builder) {
  final name = model.name;
  final label = model.path.isEmpty
      ? 'the sample root'
      : '"${_docSafe(model.path)}"';
  final buffer = StringBuffer()
    ..writeln('/// Immutable JSON shape for $label.')
    ..writeln('final class $name {');
  if (model.fields.isEmpty) {
    buffer.writeln('  const $name();');
  } else {
    buffer.writeln('  const $name({');
    for (final field in model.fields) {
      final required = field.type.nullable ? '' : 'required ';
      buffer.writeln('    ${required}this.${field.dartName},');
    }
    buffer.writeln('  });');
  }
  buffer.writeln();
  buffer.writeln('  factory $name.fromJson(Map<String, Object?> json) {');
  if (model.fields.isEmpty) {
    buffer.writeln('    return $name();');
  } else {
    buffer.writeln('    return $name(');
    for (final field in model.fields) {
      final decode = _decodeExpr(
        field.type,
        'json[${_dartString(field.wireKey)}]',
        _dartString('"${field.wireKey}"'),
        0,
        builder,
      );
      buffer.writeln('      ${field.dartName}: $decode,');
    }
    buffer.writeln('    );');
  }
  buffer.writeln('  }');
  buffer.writeln();
  for (final field in model.fields) {
    buffer.writeln('  final ${_typeInline(field.type)} ${field.dartName};');
  }
  if (model.fields.isNotEmpty) buffer.writeln();
  if (model.fields.isEmpty) {
    buffer.writeln('  Map<String, Object?> toJson() => {};');
  } else {
    buffer.writeln('  Map<String, Object?> toJson() => {');
    for (final field in model.fields) {
      final encode = _encodeExpr(field.type, field.dartName, 0);
      buffer.writeln('    ${_dartString(field.wireKey)}: $encode,');
    }
    buffer.writeln('  };');
  }
  buffer.writeln();
  buffer.writeln('  String encode() => jsonEncode(toJson());');
  buffer.writeln();
  buffer.writeln('  static $name decode(String source) {');
  buffer.writeln('    final Object? json = jsonDecode(source);');
  buffer.writeln(
    "    return $name.fromJson(_value<Map<String, Object?>>(json, 'root'));",
  );
  buffer.writeln('  }');
  buffer.writeln('}');
  return buffer.toString();
}

/// Escapes control characters so wire keys stay on one doc-comment line.
String _docSafe(String value) {
  final buffer = StringBuffer();
  for (final unit in value.codeUnits) {
    switch (unit) {
      case 0x0A:
        buffer.write(r'\n');
      case 0x0D:
        buffer.write(r'\r');
      case 0x09:
        buffer.write(r'\t');
      default:
        if (unit < 0x20) {
          buffer.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else {
          buffer.writeCharCode(unit);
        }
    }
  }
  return buffer.toString();
}

String _decodeExpr(
  _Type type,
  String accessor,
  String pathExpr,
  int depth,
  _ModelBuilder builder,
) {
  switch (type) {
    case _ScalarType(:final name, :final nullable):
      final helper = nullable ? '_valueOrNull' : '_value';
      builder.usedHelpers.add(helper);
      return '$helper<$name>($accessor, $pathExpr)';
    case _ObjectType(:final model, :final nullable):
      final helper = nullable ? '_objectOrNull' : '_object';
      builder.usedHelpers.add(helper);
      return '$helper<${model.name}>($accessor, $pathExpr, ${model.name}.fromJson)';
    case _ListType(:final element, :final nullable):
      final helper = nullable ? '_listOrNull' : '_list';
      builder.usedHelpers.add(helper);
      final item = 'item$depth';
      final itemPath = 'path$depth';
      final decode = _decodeExpr(element, item, itemPath, depth + 1, builder);
      return '$helper<${_typeInline(element)}>($accessor, $pathExpr, ($item, $itemPath) => $decode)';
  }
}

String _encodeExpr(_Type type, String accessor, int depth) {
  switch (type) {
    case _ScalarType():
      return accessor;
    case _ObjectType(:final nullable):
      return '$accessor${nullable ? '?' : ''}.toJson()';
    case _ListType(:final element):
      if (element is _ScalarType) return accessor;
      final item = 'item$depth';
      return '[for (final $item in $accessor) ${_encodeExpr(element, item, depth + 1)}]';
  }
}

const _helperSources = <String, String>{
  '_value': '''
T _value<T>(Object? value, String path) {
  if (value is T) return value;
  throw FormatException('Expected \$T at \$path.');
}
''',
  '_valueOrNull': '''
T? _valueOrNull<T>(Object? value, String path) {
  if (value == null) return null;
  return _value<T>(value, path);
}
''',
  '_object': '''
T _object<T>(
  Object? value,
  String path,
  T Function(Map<String, Object?>) fromJson,
) {
  return fromJson(_value<Map<String, Object?>>(value, path));
}
''',
  '_objectOrNull': '''
T? _objectOrNull<T>(
  Object? value,
  String path,
  T Function(Map<String, Object?>) fromJson,
) {
  if (value == null) return null;
  return _object<T>(value, path, fromJson);
}
''',
  '_list': '''
List<T> _list<T>(
  Object? value,
  String path,
  T Function(Object?, String) decode,
) {
  final items = _value<List<Object?>>(value, path);
  return List.unmodifiable([
    for (final (index, item) in items.indexed) decode(item, '\$path[\$index]'),
  ]);
}
''',
  '_listOrNull': '''
List<T>? _listOrNull<T>(
  Object? value,
  String path,
  T Function(Object?, String) decode,
) {
  if (value == null) return null;
  return _list<T>(value, path, decode);
}
''',
};

// ---------------------------------------------------------------------------
// Round-trip fixture (self-contained, synthetic values only)
// ---------------------------------------------------------------------------

String _renderFixture(String packageName, String id, _ModelClass root) {
  final name = root.name;
  final rootType = _ObjectType(root, false);
  final buffer = StringBuffer()
    ..writeln("import 'dart:convert';")
    ..writeln()
    ..writeln("import 'package:$packageName/models/$id.dart';")
    ..writeln()
    ..writeln('void main() {')
    ..writeln('  final full = ${_fixtureValue(rootType, sparse: false)};')
    ..writeln('  final sparse = ${_fixtureValue(rootType, sparse: true)};')
    ..writeln("  _roundTrip(full, 'full');")
    ..writeln("  _roundTrip(sparse, 'sparse');")
    ..writeln('  final decoded = $name.decode(full.encode());')
    ..writeln("  _expect(decoded.encode(), full.encode(), 'decoded encode');")
    ..writeln(
      '  final keys = (jsonDecode(full.encode()) as Map<String, Object?>)'
      '.keys.toSet();',
    );
  if (root.fields.isEmpty) {
    buffer.writeln('  const expectedKeys = <String>{};');
  } else {
    final keys = [for (final field in root.fields) _dartString(field.wireKey)];
    buffer.writeln('  const expectedKeys = {${keys.join(', ')}};');
  }
  buffer
    ..writeln(
      "  _expect(keys.length, ${root.fields.length}, 'wire key count');",
    )
    ..writeln("  _expect(keys.containsAll(expectedKeys), true, 'wire keys');");
  for (final field in root.fields) {
    if (field.type is _ScalarType) {
      final value = _syntheticValue(field.type as _ScalarType);
      final label = _dartString('field ${field.wireKey}');
      buffer.writeln('  _expect(decoded.${field.dartName}, $value, $label);');
    }
  }
  if (root.fields.isNotEmpty) {
    final first = root.fields.first;
    final wrong =
        first.type is _ScalarType &&
            (first.type as _ScalarType).name == 'String'
        ? '1'
        : "'invalid'";
    buffer
      ..writeln(
        '  final wrong = jsonDecode(full.encode()) as Map<String, Object?>;',
      )
      ..writeln('  wrong[${_dartString(first.wireKey)}] = $wrong;')
      ..writeln(
        "  _expectThrows(() => $name.decode(jsonEncode(wrong)), 'rejects wrong types');",
      );
  }
  final firstList = root.fields
      .where((field) => field.type is _ListType)
      .firstOrNull;
  if (firstList != null) {
    final label = _dartString('decoded ${firstList.wireKey}');
    buffer.writeln(
      '  _expectImmutable(decoded.${firstList.dartName}, $label);',
    );
  }
  buffer
    ..writeln(
      "  _expectThrows(() => $name.decode('[]'), 'rejects non-object roots');",
    )
    ..writeln(
      "  _expectThrows(() => $name.decode('{'), 'rejects invalid JSON');",
    )
    ..writeln("  print('$name model checks passed.');")
    ..writeln('}')
    ..writeln()
    ..writeln('void _roundTrip($name model, String label) {')
    ..writeln('  final encoded = model.encode();')
    ..writeln('  final decoded = $name.decode(encoded);')
    ..writeln("  _expect(decoded.encode(), encoded, '\$label round-trip');")
    ..writeln('}')
    ..writeln()
    ..write(_expectHelper)
    ..writeln()
    ..write(_expectThrowsHelper);
  if (firstList != null) {
    buffer
      ..writeln()
      ..write(_expectImmutableHelper);
  }
  return buffer.toString();
}

String _fixtureValue(_Type type, {required bool sparse}) {
  switch (type) {
    case _ScalarType(:final nullable):
      if (nullable && sparse) return 'null';
      return _syntheticValue(type);
    case _ObjectType(:final model, :final nullable):
      if (nullable && sparse) return 'null';
      final args = [
        for (final field in model.fields)
          '${field.dartName}: ${_fixtureValue(field.type, sparse: sparse)}',
      ];
      return '${model.name}(${args.join(', ')})';
    case _ListType(:final element):
      if (sparse) return 'const []';
      final value = _fixtureValue(element, sparse: false);
      final items = element.nullable ? 'null, $value' : '$value, $value';
      return '[$items]';
  }
}

String _syntheticValue(_ScalarType type) => switch (type.name) {
  'String' => "'example'",
  'int' => '1',
  'double' => '1.5',
  'num' => '2.5',
  'bool' => 'true',
  _ => throw StateError('Unknown scalar type ${type.name}.'),
};

const _expectHelper = '''
void _expect(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError('\$label: expected \$expected but got \$actual.');
  }
}
''';

const _expectThrowsHelper = '''
void _expectThrows(void Function() action, String label) {
  try {
    action();
  } on FormatException {
    return;
  }
  throw StateError('\$label: expected a FormatException.');
}
''';

const _expectImmutableHelper = '''
void _expectImmutable(List<Object?> list, String label) {
  try {
    list.clear();
  } on UnsupportedError {
    return;
  }
  throw StateError('\$label: expected an unmodifiable list.');
}
''';
