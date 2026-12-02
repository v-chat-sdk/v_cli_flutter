import 'dart:convert';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

import 'generated_file_transaction.dart';
import 'managed_environment_manifest.dart';

typedef ManagedEnvironmentEdit = ({
  List<PlannedFileWrite> writes,
  Map<String, String?> expectedSha256,
  Map<String, String> expectedRemovalSha256,
  Map<String, String?> expectedWitnessSha256,
  ManagedEnvironmentManifest manifest,
});

const _manifestPath = 'vf.yaml';
const _androidArtifacts = {
  'android/app/build.gradle.kts',
  'android/app/src/main/AndroidManifest.xml',
};
const _iosProjectArtifacts = {
  'ios/Runner/Info.plist',
  'ios/Runner.xcodeproj/project.pbxproj',
};
const _iosSchemeDirectory = 'ios/Runner.xcodeproj/xcshareddata/xcschemes';
const _iosProfileXcconfig = 'ios/Flutter/Profile.xcconfig';
const _iosModes = ['Debug', 'Profile', 'Release'];
const _maxNativeWitnesses = 256;
const _maxNativeResourceBytes = 8 * 1024 * 1024;

/// Plans one normalized environment operation over an inspected project.
///
/// Presence of [name] in the two registries identifies add or remove. Set also
/// requires the normalized [field]. For add, [copyFrom] identifies the source
/// if the caller used one to resolve reusable public values.
///
/// Artifact maps contain the official renderer's launcher/compiler images and
/// the exact text images proved by the patcher for each [qualifiedNativeTargets]
/// entry. Each declared native target requires a patcher on both sides.
/// [inspectedFiles] carries exact bytes or explicit null for an inspected
/// absence. [nativeWitnessPaths] contains only retained icon resource inputs.
/// For removal or a native selector change, [launcherPaths] must include every
/// additional potential reference surface, including shared and user Xcode
/// schemes.
/// The caller binds these effects to the existing reviewed plan.
ManagedEnvironmentEdit planManagedEnvironmentEdit({
  required String originalYaml,
  required ManagedEnvironmentManifest before,
  required ManagedEnvironmentManifest after,
  required String name,
  String? field,
  String? copyFrom,
  required Map<String, String> beforeArtifacts,
  required Map<String, String> afterArtifacts,
  required Map<String, List<int>?> inspectedFiles,
  Set<String> launcherPaths = const {},
  Set<String> qualifiedNativeTargets = const {},
  Set<String> nativeWitnessPaths = const {},
}) {
  final original = ManagedEnvironmentManifest.parse(originalYaml);
  if (original.manifest.renderVfYaml() != before.manifest.renderVfYaml()) {
    _refuse(
      _manifestPath,
      'The normalized input must match the inspected YAML.',
    );
  }
  _requireQualifiedTargets(before.manifest.platforms, qualifiedNativeTargets);
  final oldSpec = _find(before.manifest, name);
  final newSpec = _find(after.manifest, name);
  _verifyOperation(before, after, name, oldSpec, newSpec, field, copyFrom);
  final retiredNativeTargets = {
    if (qualifiedNativeTargets.contains('android') &&
        oldSpec != null &&
        oldSpec.flavor != newSpec?.flavor)
      'android',
    if (qualifiedNativeTargets.contains('ios') &&
        oldSpec != null &&
        oldSpec.iosScheme != newSpec?.iosScheme)
      'ios',
  };

  final writes = <PlannedFileWrite>[];
  final expected = <String, String?>{};
  final removals = <String, String>{};
  final witnesses = <String, String?>{};
  final artifactPaths = {...beforeArtifacts.keys, ...afterArtifacts.keys};
  final nativeArtifacts = _validateNativeArtifacts(
    before.manifest,
    after.manifest,
    oldSpec,
    newSpec,
    beforeArtifacts,
    afterArtifacts,
    qualifiedNativeTargets,
  );
  final dotenvPaths = {
    for (final env in before.manifest.environments) env.envFile,
    for (final env in after.manifest.environments) env.envFile,
  };
  _validatePaths({
    _manifestPath,
    ...dotenvPaths,
    ...artifactPaths,
    ...launcherPaths,
    ...nativeWitnessPaths,
  });
  for (final path in artifactPaths) {
    if (dotenvPaths.contains(path) ||
        !_ownedArtifact(path) && !nativeArtifacts.contains(path)) {
      _refuse(
        path,
        qualifiedNativeTargets.isEmpty
            ? 'This path has no qualified Web environment artifact renderer.'
            : 'This path has no qualified environment artifact renderer.',
      );
    }
  }

  List<int>? inspect(String path) {
    if (!inspectedFiles.containsKey(path)) {
      _refuse(path, 'Inspect the file or its absence before planning.');
    }
    return inspectedFiles[path];
  }

  String? digest(String path) {
    final bytes = inspect(path);
    return bytes == null ? null : sha256.convert(bytes).toString();
  }

  if (nativeWitnessPaths.length > _maxNativeWitnesses) {
    _refuse('app.platforms', 'Reduce the number of retained icon resources.');
  }
  for (final path in nativeWitnessPaths.toList()..sort()) {
    if (!_isNativeResource(path, qualifiedNativeTargets)) {
      _refuse(
        path,
        'Use a transaction-safe icon resource name and update its platform '
        'references before inspecting again.',
      );
    }
    final bytes =
        inspect(path) ??
        _refuse(path, 'Restore the required icon resource and inspect again.');
    if (bytes.length > _maxNativeResourceBytes) {
      _refuse(path, 'Reduce the icon resource to 8 MiB or less.');
    }
    witnesses[path] = sha256.convert(bytes).toString();
  }

  void effect(
    String path,
    String? oldText,
    String? newText, {
    bool verifyUnchanged = false,
  }) {
    final changed = oldText != newText;
    if ((changed || verifyUnchanged) &&
        _readText(path, inspect(path)) != oldText) {
      _refuse(
        path,
        'The file differs from the required preimage. Preserve its edits and inspect again.',
      );
    }
    final hash = digest(path);
    if (!changed) {
      witnesses[path] = hash;
    } else if (newText == null) {
      removals[path] = hash!;
    } else {
      expected[path] = hash;
      writes.add(
        PlannedFileWrite(
          relativePath: path,
          content: newText,
          allowOverwrite: hash != null,
        ),
      );
    }
  }

  final realizedYaml = _editYaml(originalYaml, before, after, name, field);
  final realized = ManagedEnvironmentManifest.parse(realizedYaml);
  if (realized.manifest.renderVfYaml() != after.manifest.renderVfYaml()) {
    _refuse(
      _manifestPath,
      'The proposed source edit changes unexpected registry facts.',
    );
  }
  if (_readText(_manifestPath, inspect(_manifestPath)) != originalYaml) {
    _refuse(
      _manifestPath,
      'The inspected file differs from the original YAML.',
    );
  }
  effect(_manifestPath, originalYaml, realizedYaml);

  if (oldSpec == null) {
    if (copyFrom != null) {
      final source = before.manifest.environmentByName(copyFrom);
      _inspectDotenv(source.envFile, inspect(source.envFile), source.name);
      witnesses[source.envFile] = digest(source.envFile);
    }
    effect(newSpec!.envFile, null, after.manifest.renderEnvFile(newSpec));
  } else if (newSpec == null) {
    effect(oldSpec.envFile, before.manifest.renderEnvFile(oldSpec), null);
  } else {
    final path = oldSpec.envFile;
    final actual = _inspectDotenv(path, inspect(path), name);
    final updated = _patchDotenv(
      path,
      actual,
      before.manifest.renderEnvFile(oldSpec),
      after.manifest.renderEnvFile(newSpec),
      oldSpec.toPublicEnvMap(),
      newSpec.toPublicEnvMap(),
    );
    effect(path, actual, updated);
  }

  for (final path in artifactPaths.toList()..sort()) {
    final previous = beforeArtifacts[path];
    final next = afterArtifacts[path];
    if (previous == next && inspect(path) == null) {
      _refuse(path, 'The expected generated artifact is missing.');
    }
    effect(
      path,
      previous,
      next,
      verifyUnchanged: nativeArtifacts.contains(path),
    );
  }
  final referencePaths = {
    ...artifactPaths.where(_isLauncher),
    ...launcherPaths,
  };
  for (final path in referencePaths.toList()..sort()) {
    if (qualifiedNativeTargets.contains('ios') && _isXcodeScheme(path)) {
      if (!nativeArtifacts.contains(path)) {
        if (!_isReviewedNativePath(path)) {
          _refuse(path, 'Use a transaction-safe Xcode scheme path.');
        }
        final actual = _readText(path, inspect(path));
        if (retiredNativeTargets.contains('ios') && actual != null) {
          _verifyRetainedScheme(path, actual, oldSpec!, after.manifest);
        }
        witnesses[path] = digest(path);
      }
      continue;
    }
    if (!_isLauncher(path)) {
      _refuse(path, 'This launcher format has no verified reference reader.');
    }
    final actual = _readText(path, inspect(path));
    final remaining =
        artifactPaths.contains(path) &&
            beforeArtifacts[path] != afterArtifacts[path]
        ? afterArtifacts[path]
        : actual;
    if (remaining != null &&
        (newSpec == null || retiredNativeTargets.isNotEmpty)) {
      _verifyLauncher(
        path,
        remaining,
        oldSpec!,
        after.manifest,
        generated: remaining == afterArtifacts[path],
        removeEnvironment: newSpec == null,
        nativeTargets: retiredNativeTargets,
      );
    }
    if (!expected.containsKey(path) && !removals.containsKey(path)) {
      witnesses[path] = digest(path);
    }
  }

  if (qualifiedNativeTargets.isNotEmpty &&
      witnesses.length > _maxNativeWitnesses) {
    _refuse(
      'app.platforms',
      'Reduce the number of retained artifact witnesses.',
    );
  }

  return (
    writes: List.unmodifiable(writes),
    expectedSha256: Map.unmodifiable(expected),
    expectedRemovalSha256: Map.unmodifiable(removals),
    expectedWitnessSha256: Map.unmodifiable(witnesses),
    manifest: realized,
  );
}

void _requireQualifiedTargets(List<String> targets, Set<String> qualified) {
  const supported = {'android', 'ios'};
  final anchors = [
    for (final target in targets)
      if (target != 'web' &&
          (!supported.contains(target) || !qualified.contains(target)))
        switch (target) {
          'android' =>
            'Android Gradle flavors, application IDs and manifest anchors',
          'ios' => 'iOS Xcode configurations, schemes and xcconfig anchors',
          _ => '$target environment launch and identity anchors',
        },
  ];
  if (anchors.isNotEmpty) {
    _refuse(
      'app.platforms',
      'Managed mutation requires qualified artifacts for every native target. '
          'Still unqualified: ${anchors.join(', ')}.',
    );
  }
  if (qualified.any(
    (target) => !supported.contains(target) || !targets.contains(target),
  )) {
    _refuse('app.platforms', 'Qualify only declared Android or iOS targets.');
  }
}

Set<String> _validateNativeArtifacts(
  EnvironmentManifest before,
  EnvironmentManifest after,
  EnvironmentSpec? oldSpec,
  EnvironmentSpec? newSpec,
  Map<String, String> previous,
  Map<String, String> next,
  Set<String> qualified,
) {
  final ios = qualified.contains('ios');
  Set<String> requiredPaths(EnvironmentManifest manifest) => {
    if (qualified.contains('android')) ..._androidArtifacts,
    if (ios) ...{
      ..._iosProjectArtifacts,
      for (final env in manifest.environments) ..._iosEnvironmentPaths(env),
    },
  };
  final previousPaths = requiredPaths(before);
  final nextPaths = requiredPaths(after);
  if (ios &&
      (previous.containsKey(_iosProfileXcconfig) ||
          next.containsKey(_iosProfileXcconfig))) {
    if (previous[_iosProfileXcconfig] == null ||
        previous[_iosProfileXcconfig] != next[_iosProfileXcconfig]) {
      _refuse(_iosProfileXcconfig, 'Retain the shared Profile configuration.');
    }
    previousPaths.add(_iosProfileXcconfig);
    nextPaths.add(_iosProfileXcconfig);
  }

  for (final path in previousPaths) {
    if (!previous.containsKey(path)) {
      _refuse(path, 'Supply the required native artifact preimage.');
    }
    if (!nextPaths.contains(path) && next.containsKey(path)) {
      _refuse(path, 'Omit the retired native artifact from the postimage.');
    }
  }
  for (final path in nextPaths) {
    if (!next.containsKey(path)) {
      _refuse(path, 'Supply the required native artifact postimage.');
    }
    if (!previousPaths.contains(path) && previous.containsKey(path)) {
      _refuse(path, 'Inspect absence before adding the native artifact.');
    }
  }
  if (ios) {
    final ownedPaths = {
      ..._iosProjectArtifacts,
      if (oldSpec != null) ..._iosEnvironmentPaths(oldSpec),
      if (newSpec != null) ..._iosEnvironmentPaths(newSpec),
    };
    for (final path in previousPaths.intersection(nextPaths)) {
      if (!ownedPaths.contains(path) &&
          !_androidArtifacts.contains(path) &&
          previous[path] != next[path]) {
        _refuse(path, 'Preserve native artifacts for the other environments.');
      }
    }
  }
  return {...previousPaths, ...nextPaths};
}

Set<String> _iosEnvironmentPaths(EnvironmentSpec environment) => {
  '$_iosSchemeDirectory/${environment.iosScheme}.xcscheme',
  for (final mode in _iosModes)
    'ios/Flutter/$mode-${environment.iosScheme}.xcconfig',
};

bool _isNativeResource(String path, Set<String> qualified) =>
    _withinNativePathBounds(path) &&
    (qualified.contains('android') && _androidIconResource.hasMatch(path) ||
        qualified.contains('ios') && _iosIconResource.hasMatch(path));

bool _isReviewedNativePath(String path) =>
    _withinNativePathBounds(path) &&
    path.split('/').every(_reviewedNativeSegment.hasMatch);

bool _withinNativePathBounds(String path) =>
    path.length <= 900 &&
    path.split('/').every((segment) => segment.length <= 255);

final _reviewedNativeSegment = RegExp(
  r'^[A-Za-z0-9_.-](?:[A-Za-z0-9_. -]*[A-Za-z0-9_-])?$',
);
final _androidIconResource = RegExp(
  r'^android/app/src/main/res/(?:mipmap|drawable)'
  r'(?:-(?:[A-Za-z0-9]+|b(?:\+[A-Za-z0-9]+)+))*/'
  r'[a-z][a-z0-9_]*\.(?:png|webp|jpe?g|gif|xml)$',
);
final _iosIconResource = RegExp(
  r'^ios/Runner/Assets\.xcassets/[A-Za-z0-9_-]+\.appiconset/'
  r'(?:Contents\.json|[A-Za-z0-9][A-Za-z0-9_. @-]*\.(?:png|jpe?g|heic|pdf))$',
);

EnvironmentSpec? _find(EnvironmentManifest manifest, String name) =>
    manifest.environments.where((env) => env.name == name).firstOrNull;

void _verifyOperation(
  ManagedEnvironmentManifest before,
  ManagedEnvironmentManifest after,
  String name,
  EnvironmentSpec? oldSpec,
  EnvironmentSpec? newSpec,
  String? field,
  String? copyFrom,
) {
  final current = before.manifest;
  final intended = after.manifest;
  final String expected;
  if (oldSpec == null && newSpec != null && field == null) {
    final values = newSpec.toManifestFields()
      ..remove('env_file')
      ..remove('role');
    // The public origin is derived even for projects without a Web target.
    // Replay derives it again and the full manifest comparison checks it.
    if (!current.platforms.contains('web')) values.remove('web_origin');
    expected = before
        .add(name, from: copyFrom, role: newSpec.resolvedRole, values: values)
        .manifest
        .renderVfYaml();
  } else if (oldSpec != null &&
      newSpec == null &&
      field == null &&
      copyFrom == null) {
    expected = before
        .remove(
          name,
          replacementDefault: current.defaultEnvironment == name
              ? intended.defaultEnvironment
              : null,
        )
        .manifest
        .renderVfYaml();
  } else if (oldSpec != null &&
      newSpec != null &&
      field != null &&
      copyFrom == null) {
    expected = before
        .set(name, field, newSpec.toManifestFields()[field])
        .manifest
        .renderVfYaml();
  } else {
    _refuse(_manifestPath, 'Supply a single normalized add, set or remove.');
  }
  if (intended.renderVfYaml() != expected) {
    _refuse(
      _manifestPath,
      'The normalized operation changes unexpected registry facts.',
    );
  }
}

String _editYaml(
  String source,
  ManagedEnvironmentManifest before,
  ManagedEnvironmentManifest after,
  String name,
  String? field,
) {
  if (before.manifest.renderVfYaml() == after.manifest.renderVfYaml()) {
    return source;
  }
  final root = loadYamlNode(source) as YamlMap;
  final (registry, heading) = _block(source, root, 'environments');
  final edits = <({int start, int end, String text})>[];
  final oldSpec = _find(before.manifest, name);
  final newSpec = _find(after.manifest, name);
  if (oldSpec == null) {
    final last = before.manifest.environments.last.name;
    final (row, header) = _block(source, registry, last);
    final lines = _rowLines(source, row, header);
    final rowIndent = header.text.indexOf(RegExp(r'\S'));
    final childIndent = lines[1].text.indexOf(RegExp(r'\S'));
    final ending = _ending(source, lines.last);
    final rendered = after.manifest.renderEnvironmentYaml(name).trimRight();
    final added = rendered
        .split('\n')
        .indexed
        .map(
          ((int, String) line) => line.$1 == 0
              ? '${' ' * rowIndent}${line.$2.substring(2)}'
              : '${' ' * childIndent}${line.$2.substring(4)}',
        )
        .join(ending);
    edits.add(_insertAfter(lines.last, added, ending));
  } else {
    final (row, header) = _block(source, registry, name);
    if (newSpec == null) {
      for (final line in _rowLines(source, row, header)) {
        edits.add((start: line.start, end: line.next, text: ''));
      }
      if (before.manifest.defaultEnvironment !=
          after.manifest.defaultEnvironment) {
        final rendered = after.manifest
            .renderDefaultEnvironmentYaml()
            .trimRight();
        if (root.containsKey('default_environment')) {
          final token = _scalar(source, root, 'default_environment').$1;
          edits.add((
            start: token.start,
            end: token.end,
            text: rendered.split(': ').last,
          ));
        } else {
          edits.add((
            start: heading.start,
            end: heading.start,
            text:
                '${' ' * heading.text.indexOf(RegExp(r'\S'))}$rendered'
                '${_ending(source, heading)}',
          ));
        }
      }
    } else {
      final value = after.manifest.renderEnvironmentFieldValueYaml(
        name,
        field!,
      );
      if (value == null || value.contains('\n')) {
        _refuse(_manifestPath, 'Use a supported single-line YAML scalar.');
      }
      if (row.containsKey(field)) {
        final (token, _) = _scalar(source, row, field);
        edits.add((start: token.start, end: token.end, text: value));
      } else {
        final lines = _rowLines(source, row, header);
        final indent = lines[1].text.indexOf(RegExp(r'\S'));
        edits.add(
          _insertAfter(
            lines.last,
            '${' ' * indent}$field: $value',
            _ending(source, lines.last),
          ),
        );
      }
    }
  }

  var result = source;
  edits.sort((left, right) => right.start.compareTo(left.start));
  for (final edit in edits) {
    result = result.replaceRange(edit.start, edit.end, edit.text);
  }
  return result;
}

typedef _Line = ({int start, int end, int next, String text});

_Line _lineAt(String source, int offset) {
  final start = offset == 0 ? 0 : source.lastIndexOf('\n', offset - 1) + 1;
  final newline = source.indexOf('\n', offset);
  final next = newline < 0 ? source.length : newline + 1;
  var end = newline < 0 ? source.length : newline;
  if (end > start && source[end - 1] == '\r') end--;
  return (
    start: start,
    end: end,
    next: next,
    text: source.substring(start, end),
  );
}

String _ending(String source, _Line line) => line.end != line.next
    ? source.substring(line.end, line.next)
    : (source.contains('\r\n') ? '\r\n' : '\n');

({int start, int end, String text}) _insertAfter(
  _Line line,
  String text,
  String ending,
) => (
  start: line.next,
  end: line.next,
  text: line.end == line.next ? '$ending$text' : '$text$ending',
);

(YamlNode, int, _Line) _declaration(String source, YamlMap map, String name) {
  for (final entry in map.nodes.entries) {
    final key = entry.key;
    if (key is! YamlScalar || key.value != name) continue;
    final start = key.span.start.offset;
    final end = key.span.end.offset;
    final line = _lineAt(source, start);
    if (start < map.span.start.offset ||
        end > line.end ||
        source.substring(line.start, start).trim().isNotEmpty ||
        RegExp(r'^[&*!?]').hasMatch(key.span.text) ||
        !source.substring(end, line.end).startsWith(':')) {
      break;
    }
    return (entry.value, end + 1, line);
  }
  _refuse(
    _manifestPath,
    'Use direct block keys for the managed YAML declaration.',
  );
}

(YamlMap, _Line) _block(String source, YamlMap map, String name) {
  final (node, colon, line) = _declaration(source, map, name);
  if (node is! YamlMap ||
      node.style != CollectionStyle.BLOCK ||
      node.span.start.offset < line.next ||
      const {'&', '!'}.contains(source[node.span.start.offset]) ||
      !_trailingYaml.hasMatch(source.substring(colon, line.end))) {
    _refuse(_manifestPath, 'Use a direct, unanchored block mapping for $name.');
  }
  return (node, line);
}

final _trailingYaml = RegExp(r'^[ \t]*(?:#.*)?$');

(EnvironmentYamlRange, _Line) _scalar(String source, YamlMap map, String name) {
  final (node, colon, line) = _declaration(source, map, name);
  final start = node.span.start.offset;
  final end = node.span.end.offset;
  if (node is! YamlScalar ||
      start < colon ||
      start >= end ||
      end > line.end ||
      RegExp(r'^[&*!|>]').hasMatch(node.span.text) ||
      !RegExp(r'^[ \t]+$').hasMatch(source.substring(colon, start)) ||
      !_trailingYaml.hasMatch(source.substring(end, line.end))) {
    _refuse(_manifestPath, 'Use a direct, unaliased one-line value for $name.');
  }
  return ((start: start, end: end), line);
}

List<_Line> _rowLines(String source, YamlMap row, _Line header) {
  final fields = [
    for (final field in row.keys) _scalar(source, row, field as String).$2,
  ];
  final lines = [header, ...fields]..sort((a, b) => a.start.compareTo(b.start));
  final starts = lines.map((line) => line.start).toSet();
  if (starts.length != lines.length || fields.isEmpty) {
    _refuse(
      _manifestPath,
      'Use a separate source line for each managed YAML field.',
    );
  }
  for (var offset = header.next; offset < lines.last.start;) {
    final line = _lineAt(source, offset);
    if (!starts.contains(offset) && !_trailingYaml.hasMatch(line.text)) {
      _refuse(
        _manifestPath,
        'The managed YAML row contains ambiguous source lines.',
      );
    }
    offset = line.next;
  }
  return lines;
}

String _inspectDotenv(String path, List<int>? bytes, String name) {
  final text = _readText(path, bytes);
  if (text == null) {
    _refuse(path, 'Restore the required public environment file.');
  }

  if (RegExp(r'\r(?!\n)').hasMatch(text)) {
    _refuse(path, 'Use LF or CRLF line endings for public assignments.');
  }
  final values = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final assignment = _assignment.firstMatch(trimmed);
    final key = assignment?.group(1);
    final raw = assignment?.group(2);
    final value = raw == null ? null : _publicValue(raw);
    if (key == null ||
        value == null ||
        values.containsKey(key) ||
        key == 'VF_NATIVE_FLAVOR' ||
        key == 'FLUTTER_APP_FLAVOR') {
      _refuse(
        path,
        'Use unique, unambiguous single-line public KEY=VALUE assignments.',
      );
    }
    values[key] = value;
  }
  if (EnvironmentManifest.validatePublicEnvEntries(
    values,
    expectedEnv: name,
  ).isNotEmpty) {
    _refuse(
      path,
      'Correct the public values before planning an environment edit.',
    );
  }
  return text;
}

final _assignment = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*(.*)$');
final _quotedAssignment = RegExp(r"""^(['"`])(.*)\1[ \t]*(?:#.*)?$""");
final _sharedInlineComment = RegExp(r'^([^\s#]+)[ \t]+#.*$');

String? _publicValue(String raw) {
  if (raw.startsWith('"""') || RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
    return null;
  }
  if (raw.startsWith(RegExp(r"""['"`]"""))) {
    return _quotedAssignment.firstMatch(raw)?.group(2);
  }
  // Flutter and VF agree on plain values and on this inline comment form.
  return raw.contains('#')
      ? _sharedInlineComment.firstMatch(raw)?.group(1)
      : raw;
}

String _patchDotenv(
  String path,
  String actual,
  String previous,
  String next,
  Map<String, String> oldValues,
  Map<String, String> newValues,
) {
  String assignment(String text, String key) => const LineSplitter()
      .convert(text)
      .singleWhere((line) => line.startsWith('$key='));
  var result = actual;
  for (final MapEntry(:key, :value) in newValues.entries) {
    if (oldValues[key] == value) continue;
    final updatedLine = assignment(next, key);
    if (!oldValues.containsKey(key)) {
      final alreadyDefined = const LineSplitter()
          .convert(result)
          .any((line) => _assignment.firstMatch(line.trim())?.group(1) == key);
      if (alreadyDefined) {
        _refuse(
          path,
          'Remove the undeclared $key assignment before adding it.',
        );
      }
      final newline = result.contains('\r\n') ? '\r\n' : '\n';
      final separator = result.endsWith('\n') ? '' : newline;
      result = '$result$separator$updatedLine$newline';
      continue;
    }
    final oldLine = assignment(previous, key);
    final line = RegExp(
      '^${RegExp.escape(oldLine)}(?=\\r?\$)',
      multiLine: true,
    );
    final match = line.firstMatch(result);
    if (match == null) {
      _refuse(
        path,
        'Restore the generated $key assignment before changing it.',
      );
    }
    result = result.replaceRange(match.start, match.end, updatedLine);
  }
  return result;
}

bool _ownedArtifact(String path) =>
    const {
      'lib/framework/starter_config.dart',
      'vf.selection.json',
      'config/.env.example',
      'Makefile',
      '.vscode/launch.json',
      '.vscode/tasks.json',
    }.contains(path) ||
    RegExp(r'^\.run/[^/]+\.run\.xml$').hasMatch(path);

bool _isLauncher(String path) =>
    path == 'Makefile' ||
    path.endsWith('.code-workspace') ||
    path.startsWith('.vscode/') && path.endsWith('.json') ||
    RegExp(r'^(?:\.run/|\.idea/runConfigurations/)[^/]+\.xml$').hasMatch(path);

bool _isXcodeScheme(String path) => _xcodeSchemePath.hasMatch(path);

final _xcodeSchemePath = RegExp(
  r'^ios/(?:[^/]+/)*[^/]+\.(?:xcodeproj|xcworkspace)/'
  r'(?:xcshareddata|xcuserdata/[^/]+\.xcuserdatad)/'
  r'xcschemes/[^/]+\.xcscheme$',
);

final _schemeRoot = RegExp(r'^(?:<\?xml\s+[^?]*\?>\s*)?<Scheme(?=[\s>])');
final _xcodeConfiguration = RegExp(
  r'''\bbuildConfiguration\s*=\s*(?:"([^"]*)"|'([^']*)')''',
);
final _xcodeScript = RegExp(r'''\bscriptText\s*=\s*(?:"([^"]*)"|'([^']*)')''');
final _xcodeExecution = RegExp(r'<ExecutionAction\b');
final _customXcodeArguments = RegExp(
  r'<(?:CommandLineArgument|EnvironmentVariable|AdditionalOption)\b',
);
const _prepareFlutterFramework =
    r'/bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh" prepare';

void _verifyRetainedScheme(
  String path,
  String content,
  EnvironmentSpec removed,
  EnvironmentManifest after,
) {
  Never refuse() => _refuse(
    path,
    'Reassign the retained Xcode scheme to known surviving build configurations '
    'and clear custom arguments or actions, or move it outside the project '
    'before retrying.',
  );

  final input = content.trim();
  final configs = _xcodeConfiguration.allMatches(input);
  if (!_schemeRoot.hasMatch(input) ||
      !input.endsWith('</Scheme>') ||
      input.contains('<!') ||
      _customXcodeArguments.hasMatch(input) ||
      configs.isEmpty ||
      path.split('/').last.toLowerCase() ==
          '${removed.iosScheme.toLowerCase()}.xcscheme') {
    refuse();
  }
  final survivingConfigurations = {
    ..._iosModes,
    for (final env in after.environments)
      for (final mode in _iosModes) '$mode-${env.iosScheme}',
  };
  for (final match in configs) {
    final configuration = _decodeXmlReferences(path, match[1] ?? match[2]!);
    if (!survivingConfigurations.contains(configuration)) refuse();
  }
  final scripts = _xcodeScript.allMatches(input);
  if (scripts.length != _xcodeExecution.allMatches(input).length) refuse();
  for (final match in scripts) {
    final script = _decodeXmlReferences(path, match[1] ?? match[2]!).trim();
    if (script != _prepareFlutterFramework) refuse();
  }
  _verifyNativeLauncher(
    path,
    _decodeXmlReferences(path, input),
    _nativeSelectors(removed, const {'ios'}),
    generated: false,
  );
}

void _verifyLauncher(
  String path,
  String content,
  EnvironmentSpec removed,
  EnvironmentManifest after, {
  required bool generated,
  required bool removeEnvironment,
  required Set<String> nativeTargets,
}) {
  final survivors = after.environments;
  final survivingNames = survivors.map((env) => env.name).toSet();
  final retiredSelectors = _nativeSelectors(removed, nativeTargets);
  if (generated && retiredSelectors.isNotEmpty) {
    // The reviewed renderer knows the target of each native launcher.
    // A selector that survives on another target is valid in its output.
    final declared = after.platforms.toSet();
    for (final env in survivors) {
      retiredSelectors.removeAll(_nativeSelectors(env, declared));
    }
  }
  final String text;
  if (path == 'Makefile') {
    if (!generated) {
      _refuse(
        path,
        'Verify the edited Makefile references before removing an environment.',
      );
    }
    text = const LineSplitter()
        .convert(content)
        .where((line) => !line.trimLeft().startsWith('#'))
        .join('\n');
  } else if (path.endsWith('.json') || path.endsWith('.code-workspace')) {
    text = _jsonReferenceText(path, content, survivingNames);
  } else {
    text = _xmlReferenceText(path, content);
    if (nativeTargets.isNotEmpty) {
      _verifyIntellijNativeOptions(path, content, retiredSelectors);
    }
  }
  final literal = text
      .replaceAll(r'${workspaceFolder}', '')
      .replaceAll(r'$PROJECT_DIR$', '')
      .replaceAll('\\', '/');
  if (nativeTargets.isNotEmpty) {
    _verifyNativeLauncher(
      path,
      literal,
      retiredSelectors,
      generated: generated,
    );
  }
  if (removeEnvironment) {
    _verifyRemovedEnvironmentReferences(
      path,
      literal,
      removed,
      survivors,
      survivingNames,
    );
  }
  if (!generated &&
      (_unownedShell.hasMatch(literal) ||
          (_possibleSelector.hasMatch(literal) ||
                  nativeTargets.isNotEmpty &&
                      _nativeLauncherMetadata.hasMatch(literal)) &&
              _computedReference.hasMatch(literal))) {
    _refuse(
      path,
      removeEnvironment
          ? 'Verify the launcher and use explicit arguments before environment removal.'
          : 'Verify the launcher and use explicit arguments before changing the native selector.',
    );
  }
}

void _verifyRemovedEnvironmentReferences(
  String path,
  String literal,
  EnvironmentSpec removed,
  List<EnvironmentSpec> survivors,
  Set<String> survivingNames,
) {
  final id = RegExp.escape(removed.name);
  final target = RegExp(
    '(^|[^A-Za-z0-9_-])(?:run-|build-[A-Za-z]+-)$id(?=\$|[^A-Za-z0-9_-])',
    caseSensitive: false,
    multiLine: true,
  );
  final file = RegExp(
    '${RegExp.escape(removed.envFile)}(?=\$|[^A-Za-z0-9_./-])',
    caseSensitive: false,
  );
  final endpoint = Uri(
    scheme: 'http',
    host: removed.webLoopbackHost,
    port: removed.webPort,
  );
  final port = RegExp(
    '--web-port[= \t]+${removed.webPort}(?![0-9])',
    caseSensitive: false,
  );
  if (target.hasMatch(literal) ||
      file.hasMatch(literal) ||
      literal.contains(removed.webOrigin) ||
      literal.contains(endpoint.toString()) ||
      port.hasMatch(literal)) {
    _refuse(path, 'Remove or reassign the retained launcher reference first.');
  }

  final survivingFiles = survivors.map((env) => env.envFile).toSet();
  for (final match in _selectionMarker.allMatches(literal)) {
    final expectFile = match[1] != null;
    final value = _selectionValue.matchAsPrefix(literal, match.end)?.group(1);
    if (path == 'Makefile' && literal.startsWith(r'$(@:run-%=%)', match.end)) {
      continue; // The generated target list above supplies the environment.
    }
    if (value == null ||
        (expectFile
            ? !survivingFiles.contains(
                value.replaceFirst(RegExp(r'^(?:\./|/)'), ''),
              )
            : !survivingNames.contains(value))) {
      _refuse(
        path,
        'Use a literal surviving environment or public file in the launcher.',
      );
    }
  }
}

final _nativeSelection = RegExp(
  r'''(?:^|[\s"'=])(?:--flavor|VF_NATIVE_FLAVOR|-{1,2}scheme)(?:[=\s]+)''',
  caseSensitive: false,
);
final _unownedNativeCommand = RegExp(
  r'\b(?:gradle|gradlew|xcodebuild|AndroidRunConfigurationType|'
  r'GradleRunConfiguration)\b',
  caseSensitive: false,
);
final _nativeLauncherMetadata = RegExp(
  r'\b(?:FlutterRunConfigurationType|additionalArgs)\b',
  caseSensitive: false,
);

void _verifyNativeLauncher(
  String path,
  String literal,
  Set<String> retiredSelectors, {
  required bool generated,
}) {
  for (final match in _nativeSelection.allMatches(literal)) {
    final value = _selectionValue.matchAsPrefix(literal, match.end)?.group(1);
    if (retiredSelectors.contains(value?.toLowerCase())) {
      _refuse(
        path,
        'Remove or reassign the retained native launcher reference.',
      );
    }
    if (value == null && !generated) {
      _refuse(
        path,
        'Use a literal selector before changing the native mapping.',
      );
    }
  }
  if (!generated && _unownedNativeCommand.hasMatch(literal)) {
    _refuse(
      path,
      'Verify the custom native launch command and move it outside the '
      'project before retrying the native mapping change.',
    );
  }
}

Set<String> _nativeSelectors(EnvironmentSpec spec, Set<String> targets) => {
  if (targets.contains('android')) spec.flavor.toLowerCase(),
  if (targets.contains('ios')) spec.iosScheme.toLowerCase(),
};

final _intellijOption = RegExp(r'''<option\b(?:[^<>"']|"[^"]*"|'[^']*')*>''');
final _xmlAttribute = RegExp(
  r'''\s([A-Za-z_][A-Za-z0-9_.:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
);

void _verifyIntellijNativeOptions(
  String path,
  String content,
  Set<String> retiredSelectors,
) {
  for (final option in _intellijOption.allMatches(content)) {
    final attributes = _xmlAttribute.allMatches(option.group(0)!);
    final keys = [
      for (final attribute in attributes)
        if (attribute[1] == 'name')
          _decodeXmlReferences(path, attribute[2] ?? attribute[3]!),
    ];
    if (!keys.contains('buildFlavor')) continue;
    final values = [
      for (final attribute in attributes)
        if (attribute[1] == 'value')
          _decodeXmlReferences(path, attribute[2] ?? attribute[3]!),
    ];
    final value = values.singleOrNull;
    if (keys.length != 1 ||
        value == null ||
        value.isNotEmpty && !_nativeSelectorValue.hasMatch(value) ||
        retiredSelectors.contains(value.toLowerCase())) {
      _refuse(path, 'Use a literal surviving flavor in the IntelliJ launcher.');
    }
  }
}

final _nativeSelectorValue = RegExp(r'^[A-Za-z0-9_-]+$');

String _jsonReferenceText(
  String path,
  String content,
  Set<String> survivingNames,
) {
  final Map<String, dynamic> document;
  try {
    final decoded = jsonDecode(content);
    if (decoded is! Map<String, dynamic>) throw const FormatException();
    // The YAML loader (a JSON superset) also rejects duplicate mapping keys.
    loadYamlNode(content);
    document = decoded;
  } on FormatException {
    _refuse(path, 'Use a supported JSON launcher with unique keys.');
  } on StackOverflowError {
    _refuse(path, 'Simplify the nested launcher configuration before removal.');
  }
  if (document['tasks'] is! List) {
    _verifyVsCodeTask(path, const {}, document, survivingNames);
  }
  final pending = <Object?>[document];
  final tasks = Set<Map<String, dynamic>>.identity();
  final fragments = <String>[];
  while (pending.isNotEmpty) {
    final value = pending.removeLast();
    if (value is String) {
      fragments.add(value);
    } else if (value is List) {
      pending.addAll(value.reversed);
    } else if (value is Map<String, dynamic>) {
      if (value['tasks'] case final List<Object?> declarations) {
        for (final task in declarations.whereType<Map<String, dynamic>>()) {
          _verifyVsCodeTask(path, value, task, survivingNames);
          tasks.add(task);
        }
      }
      for (final entry in value.entries.toList().reversed) {
        if (tasks.contains(value) &&
            const {'label', 'detail'}.contains(entry.key)) {
          continue; // Display text is separate from an executable task argument.
        }
        pending
          ..add(entry.value)
          ..add(entry.key);
      }
    }
  }
  return fragments.join(' ');
}

const _taskPlatforms = ['windows', 'osx', 'linux'];
const _taskInvocationKeys = ['command', 'args', 'type', 'isShellCommand'];

void _verifyVsCodeTask(
  String path,
  Map<String, Object?> defaults,
  Map<String, Object?> task,
  Set<String> survivingNames,
) {
  final scopes = [task, defaults];
  final commands = [
    for (final scope in scopes) ...[
      scope['command'],
      for (final platform in _taskPlatforms)
        if (scope[platform] case final Map<String, Object?> override)
          override['command'],
    ],
  ];
  if (!commands.any(_isVfTaskCommand)) return;

  for (final platform in [null, ..._taskPlatforms]) {
    final taskOverride = _taskPlatform(path, task, platform);
    final defaultOverride = _taskPlatform(path, defaults, platform);
    for (final field in _taskInvocationKeys) {
      // A document override and a task-level value can each affect the same
      // inherited field. Refuse competing declarations that need precedence.
      if (!taskOverride.containsKey(field) &&
          defaultOverride.containsKey(field) &&
          task.containsKey(field) &&
          jsonEncode(defaultOverride[field]) != jsonEncode(task[field])) {
        _refuse(
          path,
          'Make the VS Code platform invocation explicit on the task.',
        );
      }
    }

    final effectiveScopes = [taskOverride, task, defaultOverride, defaults];

    Object? effective(String field) {
      for (final scope in effectiveScopes) {
        if (scope.containsKey(field)) return scope[field];
      }
      return null;
    }

    final command = effective('command');
    if (!effectiveScopes.any((scope) => scope.containsKey('command'))) {
      continue;
    }
    if (command is! String ||
        command.trim().isEmpty ||
        _computedReference.hasMatch(command)) {
      _refuse(path, 'Use a literal command for each VF process task.');
    }
    if (!_isVfTaskCommand(command)) continue;
    final args = effective('args');
    final type = effective('type');
    if ((type != null && type != 'process') ||
        effective('isShellCommand') == true ||
        args is! List ||
        args.any((argument) => argument is! String)) {
      _refuse(path, 'Use a VF process task with literal, ordered arguments.');
    }
    _verifyTaskSelector(path, args.cast<String>(), survivingNames);
  }
}

Map<String, Object?> _taskPlatform(
  String path,
  Map<String, Object?> scope,
  String? platform,
) {
  if (platform == null || !scope.containsKey(platform)) return const {};
  final value = scope[platform];
  if (value is Map<String, Object?>) return value;
  _refuse(path, 'Use an explicit VS Code platform task object.');
}

bool _isVfTaskCommand(Object? command) {
  final literal = command is Map ? command['value'] : command;
  return literal is String && _vfExecutable.hasMatch(literal);
}

final _vfExecutable = RegExp(
  r'(?:^|[/\\])vf(?:\.exe|\.cmd|\.bat)?$',
  caseSensitive: false,
);

final _runTaskArgs = ArgParser()
  ..addOption('device', abbr: 'd')
  ..addOption('target', abbr: 't')
  ..addOption('web-hostname')
  ..addOption('web-port')
  ..addFlag('debug', negatable: false);

final _buildTaskArgs = ArgParser()
  ..addOption('env')
  ..addOption('target', abbr: 't')
  ..addFlag('debug', negatable: false)
  ..addFlag('release', negatable: false)
  ..addFlag('simulator', negatable: false)
  ..addFlag('no-codesign', negatable: false);

void _verifyTaskSelector(
  String path,
  List<String> args,
  Set<String> survivingNames,
) {
  const globalFlags = {'--json', '--jsonl', '--non-interactive'};
  final invocation = args.skipWhile(globalFlags.contains);
  final command = invocation.firstOrNull;
  if (command == null ||
      const {'--help', '-h', '--version'}.contains(command) &&
          invocation.length == 1) {
    return;
  }
  if (command.startsWith('-') || _computedReference.hasMatch(command)) {
    _refuse(path, 'Use a literal VF subcommand in the process task.');
  }
  if (command != 'run' && command != 'build') return;
  final operands = invocation.skip(1);
  final String? environment;
  try {
    if (command == 'run') {
      environment = _runTaskArgs.parse(operands).rest.singleOrNull;
    } else {
      final parsed = _buildTaskArgs.parse(operands);
      final target = parsed.rest.singleOrNull;
      final selectors = operands
          .takeWhile((arg) => arg != '--')
          .where((arg) => arg == '--env' || arg.startsWith('--env='));
      environment =
          const {'web', 'apk', 'ios'}.contains(target) && selectors.length == 1
          ? parsed.option('env')
          : null;
    }
  } on FormatException {
    _refuse(
      path,
      'Use explicit VF run or build arguments in the process task.',
    );
  }
  if (!survivingNames.contains(environment)) {
    _refuse(
      path,
      'Use a literal surviving environment in the VF process task.',
    );
  }
}

final _selectionMarker = RegExp(
  r'(--dart-define-from-file)(?:[= \t]+)|'
  r'(?:--env|VF_ENV)(?:[= \t]+)|\bvf[ \t]+run[ \t]+',
);
final _selectionValue = RegExp(r"""["']?([A-Za-z0-9_./-]+)(?=["'\s]|$)""");
final _possibleSelector = RegExp(
  r'\b(?:vf|flutter|dart|toolArgs|args|command|preLaunchTask|SCRIPT_TEXT)\b|--env\b|--dart-define|VF_ENV',
  caseSensitive: false,
);
final _computedReference = RegExp(
  r'\$\{|\$\(|\$\w+|%[A-Za-z_][A-Za-z0-9_]*%|\x60',
);
final _unownedShell = RegExp(
  r'\btype[ \t]+shell\b|ShConfigurationType|'
  r'\bcommand[ \t]+(?:[\w./-]+/)?(?:sh|bash|zsh|fish|cmd|pwsh|powershell)\b',
  caseSensitive: false,
);

String _xmlReferenceText(String path, String content) {
  final input = content.trim();
  if (!input.startsWith('<component') ||
      !(input.endsWith('</component>') || input.endsWith('/>')) ||
      input.contains('<!DOCTYPE') ||
      input.contains('<![CDATA[')) {
    _refuse(
      path,
      'Use a supported IntelliJ launcher so references can be checked.',
    );
  }
  return _decodeXmlReferences(path, input);
}

String _decodeXmlReferences(String path, String text) {
  const named = {'amp': '&', 'lt': '<', 'gt': '>', 'apos': "'", 'quot': '"'};
  return text.replaceAllMapped(
    RegExp(r'&([A-Za-z]{1,8}|#[0-9]{1,7}|#x[0-9A-Fa-f]{1,6});|&'),
    (match) {
      final entity = match[1] ?? '';
      final literal = named[entity];
      if (literal != null) return literal;
      final value = entity.startsWith('#x')
          ? int.tryParse(entity.substring(2), radix: 16)
          : entity.startsWith('#')
          ? int.tryParse(entity.substring(1))
          : null;
      if (value == null || value < 0 || value > 0x10ffff) {
        _refuse(
          path,
          'Use literal launcher references or standard XML escapes.',
        );
      }
      return String.fromCharCode(value);
    },
  );
}

String? _readText(String path, List<int>? bytes) {
  if (bytes == null) return null;
  try {
    final text = utf8.decode(bytes);
    if (utf8.encode(text).length == bytes.length) return text;
  } on FormatException {
    // Report the path without echoing potentially private file content.
  }
  _refuse(path, 'Save the inspected file as UTF-8 without a byte-order mark.');
}

void _validatePaths(Set<String> paths) {
  final spellings = <String, String>{};
  for (final path in paths) {
    try {
      if (GeneratedFileTransaction.normalizeSafeRelativePath(path) != path) {
        throw const FormatException();
      }
    } on ArgumentError {
      _refuse(path, 'Use a canonical project-relative path.');
    } on FormatException {
      _refuse(path, 'Use a canonical project-relative path.');
    }
    var prefix = '';
    for (final segment in path.split('/')) {
      prefix = prefix.isEmpty ? segment : '$prefix/$segment';
      final canonical = spellings.putIfAbsent(
        prefix.toLowerCase(),
        () => prefix,
      );
      if (canonical != prefix || (prefix != path && paths.contains(prefix))) {
        _refuse(
          path,
          'Use distinct file paths with consistent parent spelling.',
        );
      }
    }
  }
}

Never _refuse(String path, String remedy) =>
    throw FormatException('$path: $remedy');
