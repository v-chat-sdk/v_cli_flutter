part of 'project_generator.dart';

/// Injects VF environment flavors into Flutter's `android/app/build.gradle.kts`
/// without rewriting plugins, SDK versions, signing, or unrelated DSL.
String patchAndroidGradleKts(String source, EnvironmentManifest manifest) {
  if (RegExp(r'\b(flavorDimensions|productFlavors)\b').hasMatch(source)) {
    throw const ProjectGenerationException(
      'Cannot inject Android product flavors into android/app/build.gradle.kts: '
      'flavorDimensions or productFlavors is already present.',
    );
  }
  final androidMatches = RegExp(
    r'^[ \t]*android\s*\{',
    multiLine: true,
  ).allMatches(source).toList();
  if (androidMatches.isEmpty) {
    throw const ProjectGenerationException(
      'Cannot inject Android product flavors into android/app/build.gradle.kts: '
      'missing "android {" block.',
    );
  }
  if (androidMatches.length > 1) {
    throw ProjectGenerationException(
      'Cannot inject Android product flavors into android/app/build.gradle.kts: '
      'ambiguous "android {" block (found ${androidMatches.length}).',
    );
  }
  final anchorMatches = RegExp(
    r'^([ \t]*)buildTypes\s*\{',
    multiLine: true,
  ).allMatches(source).toList();
  if (anchorMatches.isEmpty) {
    throw const ProjectGenerationException(
      'Cannot inject Android product flavors into android/app/build.gradle.kts: '
      'missing "buildTypes {" anchor.',
    );
  }
  if (anchorMatches.length > 1) {
    throw ProjectGenerationException(
      'Cannot inject Android product flavors into android/app/build.gradle.kts: '
      'ambiguous "buildTypes {" anchor (found ${anchorMatches.length}).',
    );
  }
  final androidMatch = androidMatches.single;
  final anchorMatch = anchorMatches.single;
  if (anchorMatch.start < androidMatch.end) {
    throw const ProjectGenerationException(
      'Cannot inject Android product flavors into android/app/build.gradle.kts: '
      '"buildTypes {" anchor does not appear inside the "android {" block.',
    );
  }
  final indent = anchorMatch.group(1)!;
  final snippet = StringBuffer()
    ..writeln('${indent}flavorDimensions += "environment"')
    ..writeln('${indent}productFlavors {');
  for (final env in manifest.environments) {
    snippet
      ..writeln('$indent    create("${env.flavor}") {')
      ..writeln('$indent        dimension = "environment"')
      ..writeln('$indent        applicationId = "${env.androidApplicationId}"')
      ..writeln(
        '$indent        manifestPlaceholders["appName"] = "${env.displayName}"',
      )
      ..writeln('$indent    }');
  }
  snippet
    ..writeln('$indent}')
    ..writeln();
  return '${source.substring(0, anchorMatch.start)}'
      '$snippet'
      '${source.substring(anchorMatch.start)}';
}

/// Wires the Android application label to the selected flavor's placeholder.
String patchAndroidManifest(String source, {bool http = false}) {
  final matches = RegExp(r'android:label="[^"]*"').allMatches(source).toList();
  if (matches.isEmpty) {
    throw const ProjectGenerationException(
      'Cannot wire Android display name in android/app/src/main/AndroidManifest.xml: '
      'missing android:label attribute.',
    );
  }
  if (matches.length > 1) {
    throw ProjectGenerationException(
      'Cannot wire Android display name in android/app/src/main/AndroidManifest.xml: '
      'ambiguous android:label attribute (found ${matches.length}).',
    );
  }
  final match = matches.single;
  final labeled = source.replaceRange(
    match.start,
    match.end,
    r'android:label="${appName}"',
  );
  if (!http) return labeled;
  final tags = RegExp(
    r'<!--.*?-->|<manifest\b[^>]*>|<uses-permission\b[^>]*>',
    dotAll: true,
  ).allMatches(labeled);
  final permission = RegExp(
    r'''\sandroid:name\s*=\s*["']android\.permission\.INTERNET["']''',
  );
  if (tags.any(
    (tag) =>
        tag[0]!.startsWith('<uses-permission') && permission.hasMatch(tag[0]!),
  )) {
    return labeled;
  }
  final manifest = tags
      .where((tag) => tag[0]!.startsWith('<manifest'))
      .toList();
  if (manifest.length != 1) {
    throw const ProjectGenerationException(
      'Expected one Android manifest root for the INTERNET permission.',
    );
  }
  final offset = manifest.single.end;
  final newline = source.contains('\r\n') ? '\r\n' : '\n';
  return labeled.replaceRange(
    offset,
    offset,
    '$newline    <uses-permission android:name="android.permission.INTERNET"/>',
  );
}

/// Wires `CFBundleDisplayName` in `ios/Runner/Info.plist` to `$(APP_DISPLAY_NAME)`.
String patchIosInfoPlist(String source) {
  final matches = RegExp(
    r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)',
  ).allMatches(source).toList();
  if (matches.isEmpty) {
    throw const ProjectGenerationException(
      'Cannot wire iOS display name in ios/Runner/Info.plist: '
      'missing CFBundleDisplayName entry.',
    );
  }
  if (matches.length > 1) {
    throw ProjectGenerationException(
      'Cannot wire iOS display name in ios/Runner/Info.plist: '
      'ambiguous CFBundleDisplayName entry (found ${matches.length}).',
    );
  }
  final match = matches.single;
  return '${source.substring(0, match.start)}'
      '${match[1]}'
      r'$(APP_DISPLAY_NAME)'
      '${match[2]}'
      '${source.substring(match.end)}';
}

/// Applies targeted environment configuration additions to Flutter's `project.pbxproj`.
String patchIosPbxproj(
  String source,
  EnvironmentManifest manifest, {
  required bool includeProfileXcconfigRef,
}) {
  const fileRefIds = <String, String>{
    'Profile.xcconfig': 'AF0100000000000000000001',
    'Debug-dev.xcconfig': 'AF0100000000000000000002',
    'Profile-dev.xcconfig': 'AF0100000000000000000003',
    'Release-dev.xcconfig': 'AF0100000000000000000004',
    'Debug-staging.xcconfig': 'AF0100000000000000000005',
    'Profile-staging.xcconfig': 'AF0100000000000000000006',
    'Release-staging.xcconfig': 'AF0100000000000000000007',
    'Debug-prod.xcconfig': 'AF0100000000000000000008',
    'Profile-prod.xcconfig': 'AF0100000000000000000009',
    'Release-prod.xcconfig': 'AF010000000000000000000A',
  };

  final fileRefEntries = StringBuffer();
  final flutterGroupEntries = StringBuffer();
  for (final entry in fileRefIds.entries) {
    final name = entry.key;
    final id = entry.value;
    if (name == 'Profile.xcconfig' &&
        (!includeProfileXcconfigRef || source.contains('Profile.xcconfig'))) {
      continue;
    }
    if (!source.contains('$id /* $name */')) {
      fileRefEntries.writeln(
        '\t\t$id /* $name */ = {isa = PBXFileReference; lastKnownFileType = text.xcconfig; name = "$name"; path = "Flutter/$name"; sourceTree = "<group>"; };',
      );
      flutterGroupEntries.writeln('\t\t\t\t$id /* $name */,');
    }
  }

  var updated = _insertBeforeUniqueMarker(
    source,
    '/* End PBXFileReference section */',
    fileRefEntries.toString(),
  );

  updated = _replaceUniquePattern(
    updated,
    RegExp(
      r'(9740EEB11CF90186004384FC /\* Flutter \*/ = \{[\s\S]*?children = \(\n)([\s\S]*?)(\t\t\t\);)',
    ),
    'Flutter PBXGroup (9740EEB11CF90186004384FC)',
    (match) =>
        '${match.group(1)}${match.group(2)}$flutterGroupEntries${match.group(3)}',
  );

  final projectBase = <String, String>{
    'Debug': _extractUniqueConfigBlock(updated, '97C147031CF9000F007C117D'),
    'Profile': _extractUniqueConfigBlock(updated, '249021D3217E4FDB00AE95B9'),
    'Release': _extractUniqueConfigBlock(updated, '97C147041CF9000F007C117D'),
  };
  final runnerBase = <String, String>{
    'Debug': _extractUniqueConfigBlock(updated, '97C147061CF9000F007C117D'),
    'Profile': _extractUniqueConfigBlock(updated, '249021D4217E4FDB00AE95B9'),
    'Release': _extractUniqueConfigBlock(updated, '97C147071CF9000F007C117D'),
  };
  final testsBase = <String, String>{
    'Debug': _extractUniqueConfigBlock(updated, '331C8088294A63A400263BE5'),
    'Profile': _extractUniqueConfigBlock(updated, '331C808A294A63A400263BE5'),
    'Release': _extractUniqueConfigBlock(updated, '331C8089294A63A400263BE5'),
  };

  final newConfigBlocks = StringBuffer();
  final projectListAdditions = StringBuffer();
  final runnerListAdditions = StringBuffer();
  final testsListAdditions = StringBuffer();

  var index = 1;
  for (final env in manifest.environments) {
    for (final mode in const ['Debug', 'Profile', 'Release']) {
      final configName = '$mode-${env.iosScheme}';
      final hex = index.toRadixString(16).toUpperCase().padLeft(2, '0');
      final projectId = 'AF10000000000000000000$hex';
      final runnerId = 'AF20000000000000000000$hex';
      final testsId = 'AF30000000000000000000$hex';
      final xcconfigName = '$configName.xcconfig';
      final xcconfigId = fileRefIds[xcconfigName]!;
      index++;

      newConfigBlocks
        ..writeln(
          _cloneBuildConfiguration(
            template: projectBase[mode]!,
            newId: projectId,
            configName: configName,
          ),
        )
        ..writeln(
          _cloneBuildConfiguration(
            template: runnerBase[mode]!,
            newId: runnerId,
            configName: configName,
            baseConfigurationReference: '$xcconfigId /* $xcconfigName */',
            bundleIdentifier: env.iosBundleId,
            displayName: env.displayName,
          ),
        )
        ..writeln(
          _cloneBuildConfiguration(
            template: testsBase[mode]!,
            newId: testsId,
            configName: configName,
            bundleIdentifier: '${env.iosBundleId}.RunnerTests',
          ),
        );

      projectListAdditions.writeln('\t\t\t\t$projectId /* $configName */,');
      runnerListAdditions.writeln('\t\t\t\t$runnerId /* $configName */,');
      testsListAdditions.writeln('\t\t\t\t$testsId /* $configName */,');
    }
  }

  updated = _insertBeforeUniqueMarker(
    updated,
    '/* End XCBuildConfiguration section */',
    newConfigBlocks.toString(),
  );
  updated = _appendToUniqueConfigList(
    updated,
    '97C146E91CF9000F007C117D',
    projectListAdditions.toString(),
  );
  updated = _appendToUniqueConfigList(
    updated,
    '97C147051CF9000F007C117D',
    runnerListAdditions.toString(),
  );
  updated = _appendToUniqueConfigList(
    updated,
    '331C8087294A63A400263BE5',
    testsListAdditions.toString(),
  );
  return updated;
}

/// Proposes the owned iOS environment changes without reading or writing files.
///
/// Verify [projectSource] and [beforeFiles] against disk before publication,
/// including unchanged shared witnesses. Newly introduced paths must be absent.
/// When the wizard retained a developer-owned Profile.xcconfig, the caller
/// witnesses that existing include separately.
/// Icon maps are keyed by environment ID and select existing app icon sets
/// without their extension. The caller witnesses the asset catalog separately.
({
  String projectSource,
  Map<String, String> beforeFiles,
  Map<String, String> afterFiles,
})
patchManagedIosEnvironments({
  required String projectSource,
  required String infoPlistSource,
  required EnvironmentManifest before,
  required EnvironmentManifest after,
  Map<String, String> beforeIcons = const {},
  Map<String, String> afterIcons = const {},
}) {
  _verifyIosDisplayNameBridge(infoPlistSource);
  final previous = _iosManagedEnvironments(before, beforeIcons);
  final next = _iosManagedEnvironments(after, afterIcons);
  final names = {...previous.keys, ...next.keys};
  final ids = {
    for (final name in {..._iosLegacyEnvironments, ...names})
      name: [
        for (final (modeIndex, mode) in _iosStockConfigs.keys.indexed)
          _iosEnvironmentIds(name, mode, modeIndex),
      ],
  };
  final profileId = _iosSharedProfileId;
  final allIds = [
    profileId,
    for (final modes in ids.values) ...modes.expand((ids) => ids),
  ];
  if (allIds.toSet().length != allIds.length) {
    _refuseIosPatch('managed object identifiers collide.');
  }

  final anchors = _iosMaskPbxComments(projectSource, keepInline: true);
  final refs = _iosSection(anchors, 'PBXFileReference');
  final configs = _iosSection(anchors, 'XCBuildConfiguration');
  final groups = _iosSection(anchors, 'PBXGroup');
  final lists = _iosSection(anchors, 'XCConfigurationList');
  _verifyIosConfigurationOwners(anchors, groups);
  final regions = {
    'refs': refs,
    'configs': configs,
    'flutter': _iosObjectList(
      anchors,
      groups,
      _iosFlutterGroupId,
      'PBXGroup',
      'children',
    ),
    for (final owner in _iosConfigOwners)
      owner.listId: _iosObjectList(
        anchors,
        lists,
        owner.listId,
        'XCConfigurationList',
        'buildConfigurations',
      ),
  };

  final stockConfigSource = projectSource.substring(configs.start, configs.end);
  final stockConfigAnchors = anchors.substring(configs.start, configs.end);
  final templates = {
    for (final entry in _iosStockConfigs.entries)
      entry.key: [
        for (final (index, id) in entry.value.indexed)
          _iosStockConfig(
            stockConfigSource,
            stockConfigAnchors,
            id,
            entry.key,
            index,
          ),
      ],
  };

  final sharedProfile = RegExp(
    '\\b$profileId\\b',
    caseSensitive: false,
  ).hasMatch(_iosMaskPbxComments(projectSource));
  final oldFragments = _iosPbxFragments(
    previous,
    beforeIcons,
    ids,
    templates,
    sharedProfile,
  );
  final newFragments = _iosPbxFragments(
    next,
    afterIcons,
    ids,
    templates,
    sharedProfile,
  );

  final edits = <({int start, int end, String replacement})>[];
  for (final MapEntry(key: region, value: range) in regions.entries) {
    final oldEntries = oldFragments[region]!;
    final newEntries = newFragments[region]!;
    final chunk = projectSource.substring(range.start, range.end);
    for (final MapEntry(key: id, value: fragment) in oldEntries.entries) {
      final match = _iosUnique(
        chunk,
        RegExp('^${RegExp.escape(fragment)}', multiLine: true),
        'canonical $region fragment for $id',
      );
      final start = range.start + match.start;
      if (anchors.codeUnitAt(start) != 9) {
        _refuseIosPatch('commented out $region fragment for $id.');
      }
      edits.add((
        start: start,
        end: range.start + match.end,
        replacement: newEntries[id] ?? '',
      ));
    }
    final additions = newEntries.entries
        .where((entry) => !oldEntries.containsKey(entry.key))
        .map((entry) => entry.value)
        .join();
    if (additions.isNotEmpty) {
      edits.add((start: range.end, end: range.end, replacement: additions));
    }
  }
  edits.sort((first, second) => first.start.compareTo(second.start));

  final remainder = StringBuffer();
  final proposed = StringBuffer();
  var position = 0;
  for (final edit in edits) {
    if (edit.start < position) {
      _refuseIosPatch('overlapping managed object fragments.');
    }
    final untouched = projectSource.substring(position, edit.start);
    remainder.write(untouched);
    proposed
      ..write(untouched)
      ..write(edit.replacement);
    position = edit.end;
  }
  final tail = projectSource.substring(position);
  remainder.write(tail);
  proposed.write(tail);
  _verifyIosUnownedSource(remainder.toString(), allIds.toSet(), {
    for (final env in [...previous.values, ...next.values])
      for (final mode in _iosStockConfigs.keys) ...[
        '$mode-${env.iosScheme}'.toLowerCase(),
        '$mode-${env.iosScheme}.xcconfig'.toLowerCase(),
      ],
    if (sharedProfile) 'profile.xcconfig',
  });

  return (
    projectSource: proposed.toString(),
    beforeFiles: _iosManagedFiles(previous, infoPlistSource, sharedProfile),
    afterFiles: _iosManagedFiles(next, infoPlistSource, sharedProfile),
  );
}

const _iosLegacyEnvironments = ['dev', 'staging', 'prod'];
const _iosSharedProfileId = 'AF0100000000000000000001';
const _iosFlutterGroupId = '9740EEB11CF90186004384FC';
const _iosRootGroupId = '97C146E51CF9000F007C117D';

const _iosConfigOwners = [
  (
    name: 'Project object',
    type: 'PBXProject',
    id: '97C146E61CF9000F007C117D',
    listId: '97C146E91CF9000F007C117D',
  ),
  (
    name: 'Runner',
    type: 'PBXNativeTarget',
    id: '97C146ED1CF9000F007C117D',
    listId: '97C147051CF9000F007C117D',
  ),
  (
    name: 'RunnerTests',
    type: 'PBXNativeTarget',
    id: '331C8080294A63A400263BE5',
    listId: '331C8087294A63A400263BE5',
  ),
];

const _iosStockConfigs = {
  'Debug': [
    '97C147031CF9000F007C117D',
    '97C147061CF9000F007C117D',
    '331C8088294A63A400263BE5',
  ],
  'Profile': [
    '249021D3217E4FDB00AE95B9',
    '249021D4217E4FDB00AE95B9',
    '331C808A294A63A400263BE5',
  ],
  'Release': [
    '97C147041CF9000F007C117D',
    '97C147071CF9000F007C117D',
    '331C8089294A63A400263BE5',
  ],
};

Map<String, EnvironmentSpec> _iosManagedEnvironments(
  EnvironmentManifest manifest,
  Map<String, String> icons,
) {
  final byName = <String, EnvironmentSpec>{};
  final names = <String>{};
  final bundleIds = <String>{};
  final schemes = <String>{'runner'};
  final environments = manifest.environments.toList()
    ..sort((first, second) => first.name.compareTo(second.name));
  for (final env in environments) {
    if (!EnvironmentManifest.isEnvironmentId(env.name) ||
        !names.add(env.name.toLowerCase()) ||
        !EnvironmentManifest.isEnvironmentId(env.iosScheme) ||
        !schemes.add(env.iosScheme.toLowerCase())) {
      _refuseIosPatch(
        'choose distinct environment IDs and iOS schemes other than Runner.',
      );
    }
    if (!RegExp(r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+$')
            .hasMatch(env.iosBundleId) ||
        !bundleIds.add(env.iosBundleId.toLowerCase())) {
      _refuseIosPatch(
        'environment "${env.name}" needs a distinct, valid iOS bundle identifier.',
      );
    }
    final name = env.displayName;
    if (name.isEmpty ||
        name.trim() != name ||
        RegExp(r'[\x00-\x1f\x7f"\\]|//|/\*|\$[(\{]').hasMatch(name)) {
      _refuseIosPatch(
        'environment "${env.name}" has a display name that cannot be safely rendered in xcconfig.',
      );
    }
    byName[env.name] = env;
  }
  for (final MapEntry(key: environment, value: icon) in icons.entries) {
    if (!byName.containsKey(environment) ||
        !EnvironmentManifest.isEnvironmentId(icon)) {
      _refuseIosPatch(
        'select an existing named app icon set for "$environment".',
      );
    }
  }
  return byName;
}

List<String> _iosEnvironmentIds(String name, String mode, int modeIndex) {
  final legacyIndex = _iosLegacyEnvironments.indexOf(name);
  if (legacyIndex >= 0) {
    String hex(int number) =>
        number.toRadixString(16).toUpperCase().padLeft(2, '0');
    final slot = legacyIndex * _iosStockConfigs.length + modeIndex + 1;
    return [
      'AF01000000000000000000${hex(slot + 1)}',
      for (final prefix in ['AF10', 'AF20', 'AF30'])
        '${prefix}000000000000000000${hex(slot)}',
    ];
  }
  return [
    for (final role in ['file', 'project', 'runner', 'tests'])
      'AF02${sha256.convert(utf8.encode('vf-ios/$name/$mode/$role')).toString().substring(0, 20).toUpperCase()}',
  ];
}

Map<String, Map<String, String>> _iosPbxFragments(
  Map<String, EnvironmentSpec> environments,
  Map<String, String> icons,
  Map<String, List<List<String>>> ids,
  Map<String, List<String>> templates,
  bool sharedProfile,
) {
  final refs = <String, String>{};
  final configs = <String, String>{};
  final flutter = <String, String>{};
  final lists = [for (final _ in _iosConfigOwners) <String, String>{}];
  void addFileReference(String id, String name) {
    refs[id] =
        '\t\t$id /* $name */ = {isa = PBXFileReference; lastKnownFileType = text.xcconfig; name = "$name"; path = "Flutter/$name"; sourceTree = "<group>"; };\n';
    flutter[id] = _iosPbxListEntry(id, name);
  }

  if (sharedProfile) addFileReference(_iosSharedProfileId, 'Profile.xcconfig');
  for (final env in environments.values) {
    for (final (modeIndex, mode) in _iosStockConfigs.keys.indexed) {
      final modeIds = ids[env.name]![modeIndex];
      final configName = '$mode-${env.iosScheme}';
      final xcconfigName = '$configName.xcconfig';
      final fileId = modeIds.first;
      addFileReference(fileId, xcconfigName);
      for (final (index, template) in templates[mode]!.indexed) {
        final id = modeIds[index + 1];
        final runner = index == 1;
        final icon = runner ? icons[env.name] : null;
        var config = _cloneBuildConfiguration(
          template: template,
          newId: id,
          configName: configName,
          baseConfigurationReference: runner
              ? '$fileId /* $xcconfigName */'
              : null,
          bundleIdentifier: switch (index) {
            1 => env.iosBundleId,
            2 => '${env.iosBundleId}.RunnerTests',
            _ => null,
          },
          displayName: runner ? env.displayName : null,
        );
        if (icon != null) {
          const key = 'ASSETCATALOG_COMPILER_APPICON_NAME';
          final anchor = _iosStockSetting(config, key, '$configName Runner');
          config = config.replaceRange(
            anchor.start,
            anchor.end,
            '\t\t\t\t$key = $icon;',
          );
        }
        configs[id] = '$config\n';
        lists[index][id] = _iosPbxListEntry(id, configName);
      }
    }
  }
  return {
    'refs': refs,
    'configs': configs,
    'flutter': flutter,
    for (final (index, owner) in _iosConfigOwners.indexed)
      owner.listId: lists[index],
  };
}

String _iosPbxListEntry(String id, String name) => '\t\t\t\t$id /* $name */,\n';

Map<String, String> _iosManagedFiles(
  Map<String, EnvironmentSpec> environments,
  String infoPlistSource,
  bool sharedProfile,
) => Map.unmodifiable({
  ProjectGenerator._iosInfoPlistPath: infoPlistSource,
  if (sharedProfile)
    ProjectGenerator._iosProfileXcconfigPath: '#include "Generated.xcconfig"\n',
  for (final env in environments.values) ...{
    for (final mode in _iosStockConfigs.keys)
      'ios/Flutter/$mode-${env.iosScheme}.xcconfig': _renderIosEnvXcconfig(
        mode,
        env,
      ),
    'ios/Runner.xcodeproj/xcshareddata/xcschemes/${env.iosScheme}.xcscheme':
        _renderIosScheme(env),
  },
});

void _verifyIosDisplayNameBridge(String source) {
  final contents = source.replaceAll(
    RegExp(r'<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>'),
    '',
  );
  final keys = RegExp(r'<key>\s*CFBundleDisplayName\s*</key>')
      .allMatches(contents);
  if (keys.length != 1 ||
      contents.contains('<!--') ||
      contents.contains('<![CDATA[') ||
      patchIosInfoPlist(contents) != contents) {
    throw const ProjectGenerationException(
      'Cannot patch iOS environments: restore the generated CFBundleDisplayName '
      'bridge in ios/Runner/Info.plist.',
    );
  }
  final enclosing = <String>[];
  final containers = RegExp(r'<(/?)(dict|array)\s*>')
      .allMatches(contents.substring(0, keys.single.start));
  for (final container in containers) {
    final kind = container[2]!;
    if (container[1]!.isEmpty) {
      enclosing.add(kind);
    } else if (enclosing.isEmpty || enclosing.removeLast() != kind) {
      throw const ProjectGenerationException(
        'Cannot patch iOS environments: malformed dictionary in ios/Runner/Info.plist.',
      );
    }
  }
  if (enclosing.length != 1 || enclosing.single != 'dict') {
    throw const ProjectGenerationException(
      'Cannot patch iOS environments: CFBundleDisplayName must be in the root '
      'dictionary in ios/Runner/Info.plist.',
    );
  }
}

typedef _IosRange = ({int start, int end});

_IosRange _iosSection(String source, String name) {
  Match marker(String side) => _iosUnique(
    source,
    RegExp('^/\\* $side $name section \\*/\$', multiLine: true),
    '$side $name section marker',
  );
  final begin = marker('Begin');
  final end = marker('End');
  if (begin.end >= end.start) {
    _refuseIosPatch('invalid $name section bounds.');
  }
  return (start: begin.end + 1, end: end.start);
}

Match _iosUnique(String source, Pattern pattern, String anchor) {
  final matches = pattern.allMatches(source).iterator;
  if (!matches.moveNext()) _refuseIosPatch('missing $anchor.');
  final first = matches.current;
  if (matches.moveNext()) _refuseIosPatch('ambiguous $anchor.');
  return first;
}

String _iosPbxObject(String source, String id, String type) => _iosUnique(
  source,
  RegExp(
    '^\\t\\t$id(?: /\\* [^\\n]+ \\*/)? = \\{\\n'
    '\\t\\t\\tisa = $type;\\n'
    r'(?:(?!\t{2}(?:[A-Fa-f0-9]{24}\b|\};))[^\n]*\n)*'
    r'^\t{2}\};$',
    multiLine: true,
  ),
  '$type object $id',
)[0]!;

_IosRange _iosObjectList(
  String source,
  _IosRange section,
  String id,
  String type,
  String field,
) {
  final sectionSource = source.substring(section.start, section.end);
  final object = _iosPbxObject(sectionSource, id, type);
  if (type == 'PBXGroup') _verifyIosPathlessGroup(object, id);
  final list = _iosUnique(
    object,
    RegExp('^\\t{3}$field = \\(\\n([\\s\\S]*?)^\\t{3}\\);\$', multiLine: true),
    '$field in $type $id',
  );
  final offset = section.start + sectionSource.indexOf(object) + list.start;
  return (
    start: offset + '\t\t\t$field = (\n'.length,
    end: offset + list[0]!.length - '\t\t\t);'.length,
  );
}

void _verifyIosConfigurationOwners(String source, _IosRange groups) {
  final contents = _iosMaskPbxComments(source);
  final root = _iosPbxDirectFields(contents, 0, document: true);
  final rootReference = _iosPbxField(root, 'rootObject', 'top-level project');
  final expectedProject = _iosConfigOwners.first.id;
  final rootValue = RegExp(r'\s*=\s*' + _iosPbxIdValue + r'\s*;')
      .matchAsPrefix(contents, rootReference.end);
  if ((rootValue?[1] ?? rootValue?[2]) != expectedProject) {
    _refuseIosPatch(
      'unexpected top-level rootObject. Expected $expectedProject.',
    );
  }

  final objectsReference = _iosPbxField(root, 'objects', 'top-level project');
  final objectsStart = RegExp(r'\s*=\s*\{')
      .matchAsPrefix(contents, objectsReference.end);
  if (objectsStart == null) {
    _refuseIosPatch('expected a top-level objects dictionary.');
  }
  final objects = _iosPbxDirectFields(contents, objectsStart.end - 1);

  for (final owner in _iosConfigOwners) {
    final section = _iosSection(source, owner.type);
    final sectionSource = source.substring(section.start, section.end);
    final object = _iosPbxObject(sectionSource, owner.id, owner.type);
    final objectStart = section.start + sectionSource.indexOf(object);
    final definition = _iosPbxField(objects, owner.id, 'top-level objects');
    if (definition.start != objectStart + '\t\t'.length) {
      _refuseIosPatch('inactive ${owner.name} object ${owner.id}.');
    }

    _verifyIosObjectReference(
      object,
      'buildConfigurationList',
      owner.listId,
      owner.name,
    );
    if (owner.type == 'PBXProject') {
      final projectStart = objectStart + object.indexOf('{\n');
      _verifyIosProjectTargets(contents, projectStart);
      _verifyIosObjectReference(
        object,
        'mainGroup',
        _iosRootGroupId,
        owner.name,
      );
    }
  }

  final rootChildren = _iosObjectList(
    source,
    groups,
    _iosRootGroupId,
    'PBXGroup',
    'children',
  );
  final flutter = RegExp(
    '^\\t{4}$_iosFlutterGroupId(?: /\\* [^\\n]+ \\*/)?,\$',
    multiLine: true,
  );
  _iosUnique(
    source.substring(rootChildren.start, rootChildren.end),
    flutter,
    'Flutter group in the project root group',
  );
}

const _iosPbxIdValue = r'(?:"([A-F0-9]{24})"|([A-F0-9]{24}))';

void _verifyIosProjectTargets(String contents, int projectStart) {
  final project = _iosPbxDirectFields(contents, projectStart);
  final targetsKey = _iosPbxField(project, 'targets', 'active PBXProject');
  final array = RegExp(r'\s*=\s*\(([^()]*)\)\s*;')
      .matchAsPrefix(contents, targetsKey.end);
  if (array == null) {
    _refuseIosPatch('expected an active PBXProject targets list.');
  }

  final members = array[1]!.trim();
  final member = RegExp(r'\s*' + _iosPbxIdValue + r'\s*(?:,|$)');
  final memberIds = <String>[];
  var offset = 0;
  while (offset < members.length) {
    final match = member.matchAsPrefix(members, offset);
    if (match == null) {
      _refuseIosPatch('invalid active PBXProject target member.');
    }
    memberIds.add((match[1] ?? match[2])!);
    offset = match.end;
  }
  for (final target in _iosConfigOwners.skip(1)) {
    if (memberIds.where((id) => id == target.id).length != 1) {
      _refuseIosPatch(
        'expected one ${target.name} target in the active PBXProject.',
      );
    }
  }
}

final _iosPbxToken = RegExp(r'"(?:[^"\\]|\\[\s\S])*"|[{}()=;,]|[^\s"{}()=;,]+');

final _iosPbxObjectKey = RegExp(r'^[A-Fa-f0-9]{24}$');

/// Finds only direct dictionary fields in the comment-masked PBX source.
/// Quoted strings are one token, including strings with braces or assignments.
Map<String, List<RegExpMatch>> _iosPbxDirectFields(
  String contents,
  int start, {
  bool document = false,
}) {
  final tokens = _iosPbxToken.allMatches(contents, start).iterator;
  if (!tokens.moveNext() || tokens.current[0] != '{') {
    _refuseIosPatch('expected an OpenStep dictionary.');
  }
  final fields = <String, List<RegExpMatch>>{};
  final closing = ['}'];
  var previous = tokens.current;
  while (tokens.moveNext()) {
    final token = tokens.current;
    switch (token[0]!) {
      case '{':
        closing.add('}');
      case '(':
        closing.add(')');
      case '}' || ')':
        if (closing.removeLast() != token[0]) {
          _refuseIosPatch('unbalanced OpenStep delimiters.');
        }
        if (closing.isEmpty) {
          if (document && tokens.moveNext()) {
            _refuseIosPatch('unexpected text after the top-level dictionary.');
          }
          return fields;
        }
      case '=' when closing.length == 1:
        final raw = previous[0]!;
        final name = raw.startsWith('"')
            ? raw.substring(1, raw.length - 1)
            : raw;
        if (name.contains(r'\')) {
          _refuseIosPatch(
            'unsupported escaped key in an authority dictionary.',
          );
        }
        final key = _iosPbxObjectKey.hasMatch(name) ? name.toUpperCase() : name;
        (fields[key] ??= []).add(previous);
    }
    previous = token;
  }
  _refuseIosPatch('unterminated OpenStep dictionary.');
}

RegExpMatch _iosPbxField(
  Map<String, List<RegExpMatch>> fields,
  String name,
  String owner,
) {
  final matches = fields[name] ?? const [];
  if (matches.length != 1) {
    _refuseIosPatch('expected one $name field in $owner.');
  }
  return matches.single;
}

void _verifyIosObjectReference(
  String object,
  String field,
  String expected,
  String owner,
) {
  final reference = _iosUnique(
    object,
    RegExp(
      '^\\t{3}$field = ([A-F0-9]{24})(?: /\\* [^\\n]+ \\*/)?;\$',
      multiLine: true,
    ),
    '$field reference for $owner',
  );
  if (reference[1] != expected) {
    _refuseIosPatch('unexpected $field reference for $owner.');
  }
}

void _verifyIosPathlessGroup(String object, String id) {
  final sourceTree = _iosUnique(
    object,
    RegExp(r'^\t{3}sourceTree = [^\n]+;$', multiLine: true),
    'source tree of group $id',
  );
  if (sourceTree[0] != '\t\t\tsourceTree = "<group>";' ||
      RegExp(r'^\t{3}"?path"?\s*=', multiLine: true).hasMatch(object)) {
    _refuseIosPatch(
      'group $id no longer resolves from its containing directory.',
    );
  }
}

/// Uses the exact stock templates retained by the legacy wizard. A changed
/// template which can no longer reproduce the generated objects fails closed.
String _iosStockConfig(
  String source,
  String anchors,
  String id,
  String mode,
  int ownerIndex,
) {
  final original = _extractUniqueConfigBlock(source, id);
  final start = source.indexOf(original);
  if (anchors.codeUnitAt(start) != 9 ||
      (start != 0 && source.codeUnitAt(start - 1) != 10)) {
    _refuseIosPatch('inactive stock configuration $id.');
  }
  final config = anchors.substring(start, start + original.length);
  final description = '$mode ${_iosConfigOwners[ownerIndex].name} template';
  _iosUnique(
    config,
    RegExp(r'^\t{3}isa = XCBuildConfiguration;$', multiLine: true),
    'type in $description',
  );
  _iosUnique(
    config,
    RegExp('^\\t{3}name = $mode;\$', multiLine: true),
    'mode name in $description',
  );
  _iosUnique(
    config,
    RegExp(r'^\t{3}buildSettings = \{$', multiLine: true),
    'build settings in $description',
  );
  if (ownerIndex != 0) {
    _iosStockSetting(config, 'PRODUCT_BUNDLE_IDENTIFIER', description);
  }
  if (ownerIndex == 1) {
    _iosUnique(
      config,
      RegExp(
        r'^\t{3}baseConfigurationReference = [A-F0-9]{24}(?: /\* [^\n]+ \*/)?;$',
        multiLine: true,
      ),
      'base configuration reference in $description',
    );
    final plist = _iosStockSetting(config, 'INFOPLIST_FILE', description);
    if (plist[1] != 'Runner/Info.plist' && plist[1] != '"Runner/Info.plist"') {
      _refuseIosPatch('unexpected Info.plist path in $description.');
    }
    if (RegExp(
      r'^\t{4}"?(?:APP_DISPLAY_NAME|INFOPLIST_KEY_CFBundleDisplayName)(?=[[" =])',
      multiLine: true,
    ).hasMatch(config)) {
      _refuseIosPatch('display name already exists in $description.');
    }
  }
  return original;
}

Match _iosStockSetting(String config, String key, String description) {
  final assignments = RegExp(
    '^\\t{4}"?$key(?=[\\[" =])[^\\n]*',
    multiLine: true,
  );
  final candidate = _iosUnique(config, assignments, '$key in $description');
  final value = RegExp(
    '^\\t{4}$key = ([^;\\n]+);\$',
    multiLine: true,
  ).matchAsPrefix(config, candidate.start);
  if (value == null) _refuseIosPatch('unsupported $key in $description.');
  return value;
}

// Match quoted values first so that comment punctuation in build settings
// stays literal. Mask comments without shifting offsets used for replacements.
String _iosMaskPbxComments(String source, {bool keepInline = false}) =>
    source.replaceAllMapped(
      RegExp(r'"(?:[^"\\]|\\[\s\S])*"|//[^\n]*|/\*[\s\S]*?(?:\*/|$)'),
      (match) {
        final token = match[0]!;
        if (token.startsWith('"')) return token;
        if (token.startsWith('/*') && !token.endsWith('*/')) {
          _refuseIosPatch('unterminated comment.');
        }
        if (keepInline && token.startsWith('/*') && !token.contains('\n')) {
          return token;
        }
        return token.replaceAll(RegExp(r'[^\n]'), ' ');
      },
    );

void _verifyIosUnownedSource(
  String source,
  Set<String> ids,
  Set<String> names,
) {
  final contents = _iosMaskPbxComments(source);
  for (final token in RegExp(r'\b[A-Fa-f0-9]{24}\b').allMatches(contents)) {
    final id = token[0]!.toUpperCase();
    if (ids.contains(id)) _refuseIosPatch('conflicting reference to $id.');
  }
  final fields = RegExp(
    r'\b(?:name|path|defaultConfigurationName|baseConfigurationReferenceRelativePath)'
    r'\s*=\s*(?:"([^"\r\n]+)"|([^"\s;]+))\s*(?:/\*[^\n]*?\*/\s*)?;',
  );
  for (final field in fields.allMatches(contents)) {
    final value = (field[1] ?? field[2])!;
    final name = value.split('/').last.toLowerCase();
    if (names.contains(name)) _refuseIosPatch('conflicting use of "$value".');
  }
}

Never _refuseIosPatch(String reason) => throw ProjectGenerationException(
  'Cannot patch iOS environments in ios/Runner.xcodeproj/project.pbxproj: $reason',
);

String _insertBeforeUniqueMarker(
  String source,
  String marker,
  String addition,
) {
  final matches = RegExp(RegExp.escape(marker)).allMatches(source).toList();
  if (matches.isEmpty) {
    throw ProjectGenerationException(
      'Cannot patch ios/Runner.xcodeproj/project.pbxproj: '
      'missing "$marker" anchor.',
    );
  }
  if (matches.length > 1) {
    throw ProjectGenerationException(
      'Cannot patch ios/Runner.xcodeproj/project.pbxproj: '
      'ambiguous "$marker" anchor (found ${matches.length}).',
    );
  }
  if (addition.isEmpty) return source;
  final position = matches.single.start;
  return '${source.substring(0, position)}$addition${source.substring(position)}';
}

String _replaceUniquePattern(
  String source,
  RegExp pattern,
  String description,
  String Function(Match match) replacement,
) {
  final matches = pattern.allMatches(source).toList();
  if (matches.isEmpty) {
    throw ProjectGenerationException(
      'Cannot patch ios/Runner.xcodeproj/project.pbxproj: '
      'missing $description.',
    );
  }
  if (matches.length > 1) {
    throw ProjectGenerationException(
      'Cannot patch ios/Runner.xcodeproj/project.pbxproj: '
      'ambiguous $description (found ${matches.length}).',
    );
  }
  final match = matches.single;
  return '${source.substring(0, match.start)}'
      '${replacement(match)}'
      '${source.substring(match.end)}';
}

String _extractUniqueConfigBlock(String source, String objectId) {
  final pattern = RegExp(
    r'\t\t' + objectId + r' /\* [^\n]+ \*/ = \{[\s\S]*?\n\t\t\};',
  );
  final matches = pattern.allMatches(source).toList();
  if (matches.isEmpty) {
    throw ProjectGenerationException(
      'Cannot patch ios/Runner.xcodeproj/project.pbxproj: '
      'missing expected XCBuildConfiguration "$objectId".',
    );
  }
  if (matches.length > 1) {
    throw ProjectGenerationException(
      'Cannot patch ios/Runner.xcodeproj/project.pbxproj: '
      'ambiguous XCBuildConfiguration "$objectId" (found ${matches.length}).',
    );
  }
  return matches.single.group(0)!;
}

String _cloneBuildConfiguration({
  required String template,
  required String newId,
  required String configName,
  String? baseConfigurationReference,
  String? bundleIdentifier,
  String? displayName,
}) {
  var block = template.replaceFirst(
    RegExp(r'\t\t[0-9A-F]{24} /\* [^\n]+ \*/ = \{'),
    '\t\t$newId /* $configName */ = {',
  );
  block = block.replaceFirst(
    RegExp(r'\t\t\tname = [^;]+;'),
    '\t\t\tname = "$configName";',
  );
  if (baseConfigurationReference != null) {
    block = block.replaceFirst(
      RegExp(r'\t\t\tbaseConfigurationReference = [^;]+;'),
      '\t\t\tbaseConfigurationReference = $baseConfigurationReference;',
    );
  }
  if (bundleIdentifier != null) {
    block = block.replaceFirst(
      RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = [^;]+;'),
      'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier;',
    );
  }
  if (displayName != null) {
    final escaped = displayName.replaceAll('"', r'\"');
    block = block.replaceFirst(
      'buildSettings = {\n',
      'buildSettings = {\n'
          '\t\t\t\tAPP_DISPLAY_NAME = "$escaped";\n'
          '\t\t\t\tINFOPLIST_KEY_CFBundleDisplayName = "$escaped";\n',
    );
  }
  return block;
}

String _appendToUniqueConfigList(
  String source,
  String listId,
  String additions,
) {
  return _replaceUniquePattern(
    source,
    RegExp(
      '($listId /\\* [^\\n]+ \\*/ = \\{[\\s\\S]*?buildConfigurations = \\(\\n)([\\s\\S]*?)(\\t\\t\\t\\);)',
    ),
    'XCConfigurationList ($listId)',
    (match) => '${match.group(1)}${match.group(2)}$additions${match.group(3)}',
  );
}
