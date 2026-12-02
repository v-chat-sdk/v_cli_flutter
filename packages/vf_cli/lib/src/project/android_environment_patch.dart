import 'environment_manifest.dart';
import 'project_generator.dart' show patchAndroidGradleKts;

const _stockIcon = 'android:icon="@mipmap/ic_launcher"';
const _managedIcon = r'android:icon="${appIcon}"';
const _managedLabel = r'android:label="${appName}"';
const _androidNamespace = 'http://schemas.android.com/apk/res/android';

final _iconResource = RegExp(r'^@(?:mipmap|drawable)/[a-z][a-z0-9_]{0,62}$');

/// Proposes an edit to the exact Android slices emitted by the VF wizard.
/// Throws [FormatException] if ownership or a native mapping is ambiguous.
///
/// Icon keys are environment IDs. The caller supplies the reviewed current and
/// proposed icon intent and verifies resource paths, native overlays and other
/// project files. The returned sources contain all effects of this function.
({String gradleSource, String manifestSource}) patchManagedAndroidEnvironments({
  required String gradleSource,
  required String manifestSource,
  required EnvironmentManifest before,
  required EnvironmentManifest after,
  Map<String, String> beforeIcons = const {},
  Map<String, String> afterIcons = const {},
}) {
  _validateAndroid(before, beforeIcons, 'current');
  _validateAndroid(after, afterIcons, 'proposed');
  final gradle = _patchGradle(
    gradleSource,
    before,
    after,
    beforeIcons,
    afterIcons,
  );
  final manifest = _patchManifest(
    manifestSource,
    hadIcons: beforeIcons.isNotEmpty,
    hasIcons: afterIcons.isNotEmpty,
  );
  return (gradleSource: gradle, manifestSource: manifest);
}

void _validateAndroid(
  EnvironmentManifest manifest,
  Map<String, String> icons,
  String state,
) {
  if (!manifest.platforms.contains('android') ||
      manifest.validate().isNotEmpty) {
    throw FormatException('Invalid $state Android environment registry.');
  }
  final labels = <String>{};
  final names = <String>{};
  for (final environment in manifest.environments) {
    names.add(environment.name);
    final label = environment.displayName;
    if (label.startsWith('@') ||
        label.startsWith('?') ||
        !labels.add(label.toLowerCase())) {
      throw FormatException(
        'Choose distinct, literal Android display labels in the $state registry.',
      );
    }
  }
  if (icons.entries.any(
    (icon) => !names.contains(icon.key) || !_iconResource.hasMatch(icon.value),
  )) {
    throw FormatException(
      'Use known environment IDs and @mipmap/name or @drawable/name icons '
      'in the $state Android registry.',
    );
  }
}

String _patchGradle(
  String source,
  EnvironmentManifest before,
  EnvironmentManifest after,
  Map<String, String> beforeIcons,
  Map<String, String> afterIcons,
) {
  final tokens = _readGradleTokens(source);
  final android = _gradleBlock(tokens, 'android', parent: null);
  final buildTypes = _gradleBlock(tokens, 'buildTypes', parent: android.end);
  for (final anchor in [android, buildTypes]) {
    final header = RegExp(
      '^${anchor.text}'
      r'\s*\{$',
    );
    if (!header.hasMatch(source.substring(anchor.start, anchor.end)) ||
        !_indent.hasMatch(
          source.substring(_lineStart(source, anchor), anchor.start),
        )) {
      _gradleError('Expected a standalone ${anchor.text} block.');
    }
  }
  final end = _lineStart(source, buildTypes);
  final indent = source.substring(end, buildTypes.start);
  final preimage = _gradleSlice(indent, before, beforeIcons);
  final start = end - preimage.length;
  final dimension = _gradleBlockToken(tokens, 'flavorDimensions', android.end);
  final flavors = _gradleBlock(tokens, 'productFlavors', parent: android.end);
  if (start <= android.end ||
      dimension.start != start + indent.length ||
      flavors.start >= end ||
      !source.startsWith(preimage, start)) {
    _gradleError('Restore the exact generated flavor block before buildTypes.');
  }

  _requireUnconditionalGradleStatement(tokens, android.start);
  _requireUnconditionalGradleStatement(tokens, dimension.start);

  final previousFlavors = before.environments.map((env) => env.flavor).toSet();
  final nextFlavors = after.environments.map((env) => env.flavor).toSet();
  final changedFlavors = {
    ...previousFlavors.difference(nextFlavors),
    ...nextFlavors.difference(previousFlavors),
  };
  final references = changedFlavors.map(_flavorReference).toList();
  final retained = tokens
      .where((token) => token.start < start || token.start >= end)
      .toList();
  if (changedFlavors.isNotEmpty) _requireLiteralGradleLookups(source, retained);

  final defaultConfig = _findGradleBlock(tokens, 'defaultConfig', android.end);
  for (var index = 0; index < retained.length; index++) {
    final token = retained[index];
    final name = token.name;
    if (_conflictingGradleNames.contains(name) ||
        (name == 'applicationId' &&
            (defaultConfig == null || token.parent != defaultConfig.end))) {
      _gradleError(
        'Resolve a competing Android flavor, identity or placeholder declaration.',
      );
    }
    if (references.any((reference) => reference.hasMatch(name)) &&
        !_isGradleVariableName(source, retained, index)) {
      _gradleError('Resolve a retained Gradle reference to a changed flavor.');
    }
  }
  return source.replaceRange(
    start,
    end,
    _gradleSlice(indent, after, afterIcons),
  );
}

// Build the exact historical slice with the existing wizard, then adapt only
// its label values and optional icon lines. The wizard always inserts LF here.
String _gradleSlice(
  String indent,
  EnvironmentManifest manifest,
  Map<String, String> icons,
) {
  const prefix = 'android {\n';
  final suffix = '${indent}buildTypes {\n$indent}\n}\n';
  var snippet = patchAndroidGradleKts('$prefix$suffix', manifest);
  snippet = snippet.substring(prefix.length, snippet.length - suffix.length);
  var environmentIndex = 0;
  final output = StringBuffer();
  final labelPrefix = '$indent        manifestPlaceholders["appName"] = ';
  final lines = snippet.split('\n')..removeLast();
  for (final line in lines) {
    if (!line.startsWith(labelPrefix)) {
      output.writeln(line);
      continue;
    }
    final environment = manifest.environments[environmentIndex++];
    output.writeln('$labelPrefix"${_kotlinLabel(environment.displayName)}"');
    if (icons.isNotEmpty) {
      final icon = icons[environment.name] ?? '@mipmap/ic_launcher';
      output.writeln(
        '$indent        manifestPlaceholders["appIcon"] = "$icon"',
      );
    }
  }
  return output.toString();
}

String _kotlinLabel(String label) => label
    .replaceAll(r'\', r'\\')
    .replaceAll('"', r'\"')
    .replaceAll(r'$', r'\$');

final _indent = RegExp(r'^[ \t]*$');
const _kotlinEscape = r'''\\(?:u([0-9A-Fa-f]{4})|([tbnr'"\\$]))''';
final _kotlinTokens = RegExp(
  r'''//[^\r\n]*|/\*|\*/|"""[\s\S]*?"""|"""|"(?:''' +
      _kotlinEscape +
      r'''|\$(?!\{)|[^"$\\\r\n])*"|'(?:''' +
      _kotlinEscape +
      r'''|[^'\\\r\n])'|\x60[^\x60\r\n]+\x60|[A-Za-z_][A-Za-z_0-9]*|[{}()[\]"'\x60]''',
);
final _kotlinEscapeToken = RegExp(_kotlinEscape);
const _closingTokens = {'{': '}', '(': ')', '[': ']'};
const _conflictingGradleNames = {
  'androidComponents',
  'applicationIdSuffix',
  'flavorDimensions',
  'manifestPlaceholders',
  'productFlavors',
  'setApplicationId',
  'setManifestPlaceholders',
};

typedef _GradleToken = ({String text, int start, int end, int? parent});

extension on _GradleToken {
  String get name {
    if (text.startsWith('"""')) return text.substring(3, text.length - 3);
    if (text.startsWith('"')) {
      return text
          .substring(1, text.length - 1)
          .replaceAllMapped(
            _kotlinEscapeToken,
            (match) => switch (match[2]) {
              't' => '\t',
              'b' => '\b',
              'n' => '\n',
              'r' => '\r',
              final escaped? => escaped,
              null => String.fromCharCode(int.parse(match[1]!, radix: 16)),
            },
          );
    }
    if (text.startsWith('\x60')) return text.substring(1, text.length - 1);
    return text;
  }
}

List<_GradleToken> _readGradleTokens(String source) {
  final tokens = <_GradleToken>[];
  final stack = <_GradleToken>[];
  var cursor = 0;
  while (true) {
    final match = _kotlinTokens.allMatches(source, cursor).firstOrNull;
    if (match == null) break;
    final text = match[0]!;
    cursor = match.end;
    if (text.startsWith('//')) continue;
    if (text == '/*') {
      cursor = _skipGradleComment(source, cursor);
      continue;
    }
    if (text == '"' ||
        text == "'" ||
        text == '\x60' ||
        text == '*/' ||
        (text.startsWith('"""') && (text.length < 6 || text.contains(r'${')))) {
      _gradleError(
        'Repair malformed or ambiguous Kotlin around managed flavors.',
      );
    }
    if (_closingTokens.containsValue(text) &&
        (stack.isEmpty || _closingTokens[stack.removeLast().text] != text)) {
      _gradleError('Repair unbalanced Kotlin delimiters.');
    }
    final token = (
      text: text,
      start: match.start,
      end: match.end,
      parent: stack.lastOrNull?.end,
    );
    if (_closingTokens.containsKey(text)) stack.add(token);
    tokens.add(token);
  }
  if (stack.isNotEmpty) _gradleError('Repair unbalanced Kotlin delimiters.');
  return tokens;
}

int _skipGradleComment(String source, int start) {
  var depth = 1;
  for (final marker in _commentBoundary.allMatches(source, start)) {
    depth += marker[0] == '/*' ? 1 : -1;
    if (depth == 0) return marker.end;
  }
  _gradleError('Close the Kotlin block comment.');
}

final _commentBoundary = RegExp(r'/\*|\*/');

_GradleToken? _findGradleBlock(
  List<_GradleToken> tokens,
  String name,
  int? parent,
) {
  final matches = <_GradleToken>[];
  for (var index = 0; index + 1 < tokens.length; index++) {
    final token = tokens[index];
    final opening = tokens[index + 1];
    if (token.text == name && token.parent == parent && opening.text == '{') {
      matches.add((
        text: name,
        start: token.start,
        end: opening.end,
        parent: parent,
      ));
    }
  }
  if (matches.length > 1) _gradleError('Resolve duplicate $name blocks.');
  return matches.singleOrNull;
}

_GradleToken _gradleBlock(
  List<_GradleToken> tokens,
  String name, {
  required int? parent,
}) =>
    _findGradleBlock(tokens, name, parent) ??
    _gradleError('Expected the generated $name block.');

_GradleToken _gradleBlockToken(
  List<_GradleToken> tokens,
  String name,
  int parent,
) =>
    tokens
        .where((token) => token.text == name && token.parent == parent)
        .singleOrNull ??
    _gradleError('Expected one generated $name declaration.');

void _requireUnconditionalGradleStatement(
  List<_GradleToken> tokens,
  int start,
) {
  final previous = tokens.lastIndexWhere((token) => token.end <= start);
  if (previous < 0) return;
  final token = tokens[previous];
  if (token.text == 'else' || token.text == 'do') {
    _gradleError('Restore the standalone generated Android statements.');
  }
  if (token.text != ')') return;
  final opening = tokens.lastIndexWhere(
    (candidate) => candidate.text == '(' && candidate.parent == token.parent,
    previous,
  );
  const controls = {'if', 'for', 'while'};
  if (opening > 0 && controls.contains(tokens[opening - 1].text)) {
    _gradleError('Restore the standalone generated Android statements.');
  }
}

int _lineStart(String source, _GradleToken token) =>
    token.start == 0 ? 0 : source.lastIndexOf('\n', token.start - 1) + 1;

const _gradleLookupContainers = {'sourceSets', 'tasks'};
const _gradleLookupNames = {
  'create',
  'findByName',
  'findByPath',
  'get',
  'getAt',
  'getByName',
  'getByPath',
  'maybeCreate',
  'named',
  'register',
};
final _gradleMember = RegExp(r'\?\.|::|\.');
final _gradleLookupType = RegExp(r'<\s*[A-Za-z_][A-Za-z0-9_.]*\s*>');
final _gradleTrivia = RegExp(r'\s+|//[^\r\n]*|/\*');

// The Gradle snippets here are a finite set of name selectors. Verify their
// first argument without interpreting any Kotlin expressions.
void _requireLiteralGradleLookups(String source, List<_GradleToken> tokens) {
  final containerBlocks = <int, String>{};
  final parents = <int, int?>{};
  for (var index = 0; index < tokens.length; index++) {
    final token = tokens[index];
    if (_closingTokens.containsKey(token.text)) {
      parents[token.end] = token.parent;
    }
    if (token.text.startsWith('"') || token.text.startsWith("'")) continue;
    final name = token.name;
    if (_gradleLookupContainers.contains(name)) {
      final suffix = _skipGradleTrivia(source, token.end);
      if (source.startsWith('{', suffix)) {
        containerBlocks[suffix + 1] = name;
      } else if (source.startsWith('[', suffix)) {
        _requireGradleLookupArgument(source, suffix, name, indexed: true);
      } else {
        final operator = _gradleMember.matchAsPrefix(source, suffix);
        if (operator == null || index + 1 >= tokens.length) continue;
        final member = tokens[index + 1];
        if (member.start == _skipGradleTrivia(source, operator.end) &&
            !member.text.startsWith('"') &&
            _gradleLookupNames.contains(member.name)) {
          final selector = '$name.${member.name}';
          if (operator[0] == '::') _gradleLookupError(selector);
          _requireGradleLookupArgument(source, member.end, selector);
        }
      }
    } else if (_gradleLookupNames.contains(name)) {
      if (index > 0) {
        final previousEnd = _skipGradleTrivia(source, tokens[index - 1].end);
        if (_gradleMember.matchAsPrefix(source, previousEnd) != null) continue;
      }
      final suffix = _skipGradleTrivia(source, token.end);
      if (!source.startsWith('(', suffix) && !source.startsWith('<', suffix)) {
        continue;
      }
      for (
        var parent = token.parent;
        parent != null;
        parent = parents[parent]
      ) {
        final container = containerBlocks[parent];
        if (container == null) continue;
        _requireGradleLookupArgument(source, token.end, '$container.$name');
        break;
      }
    }
  }
}

void _requireGradleLookupArgument(
  String source,
  int start,
  String selector, {
  bool indexed = false,
}) {
  var opener = _skipGradleTrivia(source, start);
  final type = indexed ? null : _gradleLookupType.matchAsPrefix(source, opener);
  if (type != null) opener = _skipGradleTrivia(source, type.end);
  if (!source.startsWith(indexed ? '[' : '(', opener)) {
    _gradleLookupError(selector);
  }
  final argumentStart = _skipGradleTrivia(source, opener + 1);
  final literal = _kotlinTokens.matchAsPrefix(source, argumentStart);
  final text = literal?[0];
  if (literal == null || text == null || !text.startsWith('"')) {
    _gradleLookupError(selector);
  }
  final raw = text.startsWith('"""');
  final body = raw ? text : text.replaceAll(_kotlinEscapeToken, '');
  final boundary = _skipGradleTrivia(source, literal.end);
  if (body.contains(r'$') ||
      !(source.startsWith(indexed ? ']' : ')', boundary) ||
          (!indexed && source.startsWith(',', boundary)))) {
    _gradleLookupError(selector);
  }
}

bool _isGradleVariableName(
  String source,
  List<_GradleToken> tokens,
  int index,
) {
  if (index == 0) return false;
  final previous = tokens[index - 1];
  final token = tokens[index];
  return (previous.text == 'val' || previous.text == 'var') &&
      !token.text.startsWith('"') &&
      _skipGradleTrivia(source, previous.end) == token.start &&
      source.startsWith('=', _skipGradleTrivia(source, token.end));
}

int _skipGradleTrivia(String source, int start) {
  var cursor = start;
  while (true) {
    final match = _gradleTrivia.matchAsPrefix(source, cursor);
    if (match == null) return cursor;
    cursor = match[0] == '/*'
        ? _skipGradleComment(source, match.end)
        : match.end;
  }
}

Never _gradleLookupError(String selector) => _gradleError(
  'Use a standalone string literal for the $selector selector before '
  'changing Android flavor membership.',
);

RegExp _flavorReference(String flavor) {
  final name = RegExp.escape(flavor);
  final variant = '${name[0].toUpperCase()}${name.substring(1)}';
  const suffix = '(?:[A-Z][A-Za-z0-9_]*)?';
  final sourceSet = '(?:$name|$variant)$suffix';
  final task = '[A-Za-z_][A-Za-z0-9_]*$variant$suffix';
  return RegExp(
    '^(?:$sourceSet|$task)'
    r'$|'
    '(?:^|/)src/$sourceSet(?=/|'
    r'$)|'
    ':$task'
    r'$',
  );
}

Never _gradleError(String correction) =>
    throw FormatException('android/app/build.gradle.kts: $correction');

final _xmlMarkup = RegExp(
  r'''<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<\?[\s\S]*?\?>|</?[A-Za-z_][\w.:-]*(?:[^<>"']|"[^"<]*"|'[^'<]*')*>''',
);
final _xmlTag = RegExp(r'^<(/?)([A-Za-z_][\w.:-]*)');
final _xmlAttribute = RegExp(
  r'''(\s+)([A-Za-z_][\w.:-]*)\s*=\s*("[^"<]*"|'[^'<]*')''',
);
final _xmlEntity = RegExp(
  r'&(?:(amp|lt|gt|apos|quot)|#(x[0-9A-Fa-f]+|[0-9]+));|&',
);
const _xmlNamedEntities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'apos': "'",
  'quot': '"',
};

typedef _XmlAttribute = ({String source, int start, String value});

String _patchManifest(
  String source, {
  required bool hadIcons,
  required bool hasIcons,
}) {
  if (!source.runes.every(_isXmlRune)) {
    _xmlError('Repair invalid XML characters.');
  }
  final stack = <_ManifestElement>[];
  Map<String, _XmlAttribute>? application;
  var rootFound = false;
  var previousEnd = 0;
  var labelUses = 0;
  var iconUses = 0;
  for (final markup in _xmlMarkup.allMatches(source)) {
    final gap = source.substring(previousEnd, markup.start);
    final text = markup[0]!;
    previousEnd = markup.end;
    if (gap.trim().isNotEmpty) {
      _xmlError('Repair unexpected XML text around the application.');
    }
    if (text.startsWith('<!--')) {
      if (text.substring(4, text.length - 3).contains('--')) {
        _xmlError('Repair malformed XML comments.');
      }
      continue;
    }
    if (text.startsWith('<?')) continue;
    if (text.startsWith('<![CDATA[')) {
      if (stack.isEmpty) _xmlError('Keep CDATA inside the manifest.');
      continue;
    }
    final tag = _xmlTag.firstMatch(text)!;
    final name = tag[2]!;
    final selfClosing = text.endsWith('/>');
    if (tag[1]!.isNotEmpty) {
      if (stack.isEmpty ||
          stack.last.name != name ||
          text.substring(tag.end, text.length - 1).trim().isNotEmpty) {
        _xmlError('Repair unbalanced XML application tags.');
      }
      final closed = stack.removeLast();
      final parent = stack.lastOrNull;
      if (closed.isLauncher &&
          parent != null &&
          (parent.name == 'activity' || parent.name == 'activity-alias')) {
        final controls = {...closed.attributes.keys, ...parent.attributes.keys};
        if (controls.contains('android:label') ||
            ((hadIcons || hasIcons) &&
                (controls.contains('android:icon') ||
                    controls.contains('android:roundIcon')))) {
          _xmlError('Resolve a competing Android launcher label or icon.');
        }
      }
      continue;
    }
    final attributes = _readXmlAttributes(
      text,
      tag.end,
      markup.start,
      selfClosing,
    );
    final isRoot = stack.isEmpty;
    if (isRoot) {
      if (rootFound ||
          name != 'manifest' ||
          attributes['xmlns:android']?.value != _androidNamespace ||
          (attributes['xmlns']?.value ?? '').isNotEmpty) {
        _xmlError('Expected the generated Android manifest root.');
      }
      rootFound = true;
    }
    for (final attribute in attributes.entries) {
      final attr = attribute.key;
      final val = attribute.value.value;
      if ((attr == 'xmlns:android' && !isRoot) ||
          (attr.startsWith('xmlns:') &&
              attr != 'xmlns:android' &&
              val == _androidNamespace)) {
        _xmlError('Resolve competing Android namespace declarations.');
      }
      labelUses += r'${appName}'.allMatches(val).length;
      iconUses += r'${appIcon}'.allMatches(val).length;
    }
    if (name == 'application') {
      if (application != null ||
          stack.length != 1 ||
          (attributes['xmlns']?.value ?? '').isNotEmpty) {
        _xmlError('Expected exactly one root application element.');
      }
      application = attributes;
    }
    stack.lastOrNull?.addLauncherMarker(
      name,
      attributes['android:name']?.value,
    );
    if (!selfClosing) stack.add(_ManifestElement(name, attributes));
  }
  if (stack.isNotEmpty || source.substring(previousEnd).trim().isNotEmpty) {
    _xmlError('Repair malformed or unclosed XML around the application.');
  }
  if (application == null ||
      application['android:label']?.source != _managedLabel ||
      labelUses != 1) {
    _xmlError('Restore the single generated application label hook.');
  }
  if (iconUses != (hadIcons ? 1 : 0)) {
    _xmlError('Resolve conflicting or missing application icon placeholders.');
  }
  if (!hadIcons && !hasIcons) return source;
  final icon = application['android:icon'];
  final expected = hadIcons ? _managedIcon : _stockIcon;
  if (icon == null ||
      icon.source != expected ||
      application.containsKey('android:roundIcon')) {
    _xmlError(
      'Restore the generated application icon hook before editing icons.',
    );
  }
  final replacement = hasIcons ? _managedIcon : _stockIcon;
  return source.replaceRange(
    icon.start,
    icon.start + expected.length,
    replacement,
  );
}

Map<String, _XmlAttribute> _readXmlAttributes(
  String text,
  int start,
  int offset,
  bool selfClosing,
) {
  final attributes = <String, _XmlAttribute>{};
  final end = text.length - (selfClosing ? 2 : 1);
  var cursor = start;
  while (true) {
    final match = _xmlAttribute.matchAsPrefix(text, cursor);
    if (match == null) break;
    final name = match[2]!;
    if (attributes.containsKey(name)) {
      _xmlError('Resolve duplicate XML attributes.');
    }
    final attributeStart = match.start + match[1]!.length;
    final quotedValue = match[3]!;
    attributes[name] = (
      source: text.substring(attributeStart, match.end),
      start: offset + attributeStart,
      value: quotedValue
          .substring(1, quotedValue.length - 1)
          .replaceAllMapped(_xmlEntity, _decodeXmlEntity),
    );
    cursor = match.end;
  }
  if (text.substring(cursor, end).trim().isNotEmpty) {
    _xmlError('Repair malformed XML attributes.');
  }
  return attributes;
}

final class _ManifestElement {
  _ManifestElement(this.name, this.attributes);

  final String name;
  final Map<String, _XmlAttribute> attributes;
  bool _launchAction = false;
  bool _launcherCategory = false;

  bool get isLauncher => _launchAction && _launcherCategory;

  void addLauncherMarker(String child, String? androidName) {
    if (name != 'intent-filter') return;
    if (child == 'action' && androidName == 'android.intent.action.MAIN') {
      _launchAction = true;
    }
    if (child == 'category' &&
        (androidName == 'android.intent.category.LAUNCHER' ||
            androidName == 'android.intent.category.LEANBACK_LAUNCHER')) {
      _launcherCategory = true;
    }
  }
}

String _decodeXmlEntity(Match entity) {
  final named = _xmlNamedEntities[entity[1]];
  if (named != null) return named;
  final code = entity[2];
  final rune = code == null
      ? null
      : code.startsWith('x')
      ? int.tryParse(code.substring(1), radix: 16)
      : int.tryParse(code);
  if (rune == null || !_isXmlRune(rune)) {
    _xmlError('Repair malformed XML character references.');
  }
  return String.fromCharCode(rune);
}

bool _isXmlRune(int rune) =>
    rune == 0x9 ||
    rune == 0xa ||
    rune == 0xd ||
    (rune >= 0x20 && rune <= 0xd7ff) ||
    (rune >= 0xe000 && rune <= 0xfffd) ||
    (rune >= 0x10000 && rune <= 0x10ffff);

Never _xmlError(String correction) => throw FormatException(
  'android/app/src/main/AndroidManifest.xml: $correction',
);
