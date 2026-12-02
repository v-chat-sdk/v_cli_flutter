import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/project_generator.dart';

const _plist = '''
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>\$(APP_DISPLAY_NAME)</string>
	<key>DeveloperSetting</key>
	<string>Keep this</string>
</dict>
</plist>
''';

const _schemeRoot = 'ios/Runner.xcodeproj/xcshareddata/xcschemes';
final _defaults = EnvironmentManifest.defaults(projectName: 'example_app');
final _qa = _environment('qa');

void main() {
  test(
    'keeps the legacy wizard fixture and canonical witnesses byte exact',
    () {
      final generated = _legacyProject();
      final patch = _patch(generated, _defaults, _defaults);

      expect(
        sha256.convert(generated.codeUnits).toString(),
        'ce6b5e98d8600649e78ce5d09cb13b63569a791ac9aa08aa8eab7419d65bd6fd',
      );
      expect(patch.projectSource, generated);
      expect(patch.beforeFiles, patch.afterFiles);
      expect(patch.beforeFiles, hasLength(14));
      expect(patch.beforeFiles['ios/Runner/Info.plist'], _plist);
      expect(
        patch.beforeFiles['ios/Flutter/Profile.xcconfig'],
        '#include "Generated.xcconfig"\n',
      );
      expect(
        patch.beforeFiles['ios/Flutter/Release-prod.xcconfig'],
        '#include "Release.xcconfig"\n'
        'PRODUCT_BUNDLE_IDENTIFIER = com.example.exampleApp\n'
        'APP_DISPLAY_NAME = Example App\n'
        'INFOPLIST_KEY_CFBundleDisplayName = Example App\n',
      );
      expect(
        patch.beforeFiles['$_schemeRoot/prod.xcscheme'],
        contains('buildConfiguration = "Release-prod"'),
      );
    },
  );

  test('adds QA in all modes and round-trips without touching other bytes', () {
    final old = _legacyProject().replaceFirst(
      '/* End PBXFileReference section */',
      '\t\t/* Developer note */\n/* End PBXFileReference section */',
    );
    final added = _withEnvironments([..._defaults.environments, _qa]);
    final patch = _patch(old, _defaults, added);

    expect(patch.beforeFiles.keys, isNot(contains('$_schemeRoot/qa.xcscheme')));
    expect(patch.afterFiles, hasLength(patch.beforeFiles.length + 4));
    expect(
      patch.afterFiles['$_schemeRoot/qa.xcscheme'],
      contains('Profile-qa'),
    );
    expect(patch.projectSource, contains('\t\t/* Developer note */\n'));
    for (final mode in _bases.keys) {
      final config = '$mode-qa';
      final refs = RegExp('\\b([A-F0-9]{24}) /\\* $config\\.xcconfig \\*/')
          .allMatches(patch.projectSource);
      final refId = refs.first[1];
      expect(refs.map((match) => match[1]), everyElement(refId));
      expect(refs, hasLength(3));
      expect(
        RegExp('\\b[A-F0-9]{24} /\\* $config \\*/ =')
            .allMatches(patch.projectSource),
        hasLength(3),
      );
      for (final listId in _listIds) {
        final listSection = patch.projectSource.split('$listId /*').last;
        expect(
          listSection.split('defaultConfigurationName').first,
          contains(config),
        );
      }
    }

    final removed = _patch(patch.projectSource, added, _defaults);
    expect(removed.projectSource, old);
    expect(removed.afterFiles, patch.beforeFiles);
    expect(removed.beforeFiles, patch.afterFiles);
  });

  test('reordered additions allocate the same IDs and bytes', () {
    final old = _legacyProject();
    final uat = _environment('uat');
    final first = _withEnvironments([..._defaults.environments, _qa, uat]);
    final second = _withEnvironments([
      uat,
      ..._defaults.environments.reversed,
      _qa,
    ]);

    final firstPatch = _patch(old, _defaults, first);
    final secondPatch = _patch(old, _defaults, second);
    expect(firstPatch.projectSource, secondPatch.projectSource);
    expect(
      firstPatch.afterFiles.entries.map((entry) => entry.key),
      secondPatch.afterFiles.entries.map((entry) => entry.key),
    );
  });

  test('sets display name and only the selected Runner icon settings', () {
    final old = _legacyProject();
    final added = _withEnvironments([..._defaults.environments, _qa]);
    final initial = _patch(old, _defaults, added);
    final namedQa = _environment('qa', displayName: 'Quality Assurance');
    final changed = _withEnvironments([..._defaults.environments, namedQa]);
    final patch = _patch(
      initial.projectSource,
      added,
      changed,
      afterIcons: {'qa': 'QAIcon'},
    );

    expect(
      RegExp('ASSETCATALOG_COMPILER_APPICON_NAME = QAIcon;')
          .allMatches(patch.projectSource),
      hasLength(3),
    );
    final runnerQa = RegExp(
      r'/\* (?:Debug|Profile|Release)-qa \*/ = \{\n'
      r'\t\t\tisa = XCBuildConfiguration;\n'
      r'\t\t\tbaseConfigurationReference[^\n]+\n[\s\S]*?\n\t\t\};',
    ).allMatches(patch.projectSource);
    expect(runnerQa, hasLength(3));
    expect(
      runnerQa.map((match) => match[0]),
      everyElement(contains('ASSETCATALOG_COMPILER_APPICON_NAME = QAIcon;')),
    );
    expect(
      patch.afterFiles['ios/Flutter/Debug-qa.xcconfig'],
      contains('APP_DISPLAY_NAME = Quality Assurance\n'),
    );
    expect(
      patch.afterFiles.keys.where((path) => path.contains('.appiconset')),
      isEmpty,
    );
    expect(
      _patch(
        patch.projectSource,
        changed,
        added,
        beforeIcons: {'qa': 'QAIcon'},
      ).projectSource,
      initial.projectSource,
    );
  });

  test('supports a legacy environment identity and scheme edit in place', () {
    final old = _legacyProject();
    final renamed = _withEnvironments([
      _environment(
        'dev',
        scheme: 'development',
        iosBundleId: 'com.example.changed.dev',
      ),
      ..._defaults.environments.skip(1),
    ]);
    final patch = _patch(old, _defaults, renamed);

    expect(
      patch.projectSource,
      contains('AF1000000000000000000001 /* Debug-development */'),
    );
    expect(
      patch.projectSource,
      contains('AF0100000000000000000002 /* Debug-development.xcconfig */'),
    );
    expect(patch.projectSource, isNot(contains('Debug-dev */')));
    expect(
      patch.projectSource,
      contains('PRODUCT_BUNDLE_IDENTIFIER = com.example.changed.dev;'),
    );
    expect(patch.beforeFiles.keys, contains('$_schemeRoot/dev.xcscheme'));
    expect(patch.afterFiles.keys, isNot(contains('$_schemeRoot/dev.xcscheme')));
    expect(
      patch.afterFiles.keys,
      contains('$_schemeRoot/development.xcscheme'),
    );
    expect(_patch(patch.projectSource, renamed, _defaults).projectSource, old);
  });

  test('removes dev and retains the exact staging and prod object IDs', () {
    final old = _legacyProject();
    final survivors = _withEnvironments(
      _defaults.environments.skip(1).toList(),
    );
    final patch = _patch(old, _defaults, survivors);

    expect(patch.projectSource, isNot(contains('-dev')));
    expect(patch.projectSource, isNot(contains('AF2000000000000000000001')));
    expect(
      patch.projectSource,
      contains('AF1000000000000000000004 /* Debug-staging */'),
    );
    expect(
      patch.projectSource,
      contains('AF3000000000000000000009 /* Release-prod */'),
    );
    expect(
      patch.projectSource,
      contains('AF0100000000000000000001 /* Profile.xcconfig */'),
    );
    expect(
      _patch(patch.projectSource, survivors, survivors).projectSource,
      patch.projectSource,
    );
  });

  test(
    'refuses stale, missing, duplicate, misbound or dangling PBX anchors',
    () {
      final old = _legacyProject();
      final survivors = _withEnvironments(
        _defaults.environments.skip(1).toList(),
      );
      const member = '\t\t\t\tAF1000000000000000000001 /* Debug-dev */,\n';
      final alterations = <String, String>{
        'edited config': old.replaceFirst(
          'name = "Debug-dev";',
          'name = "Other";',
        ),
        'edited ref': old.replaceFirst(
          'path = "Flutter/Debug-dev.xcconfig";',
          'path = "Other.xcconfig";',
        ),
        'missing member': old.replaceFirst(member, ''),
        'duplicate member': old.replaceFirst(member, '$member$member'),
        'wrong list': old
            .replaceFirst(member, '')
            .replaceFirst(
              '\t\t\t\tAF2000000000000000000001 /* Debug-dev */,\n',
              '$member\t\t\t\tAF2000000000000000000001 /* Debug-dev */,\n',
            ),
        'dangling ref': old.replaceFirst(
          'archiveVersion = 1;',
          'archiveVersion = 1;\n stray = AF1000000000000000000001;',
        ),
        'dangling configuration name': old.replaceFirst(
          'defaultConfigurationName = Release;',
          'defaultConfigurationName = "Debug-dev";',
        ),
        'wrong target list': old.replaceFirst(
          'buildConfigurationList = 97C147051CF9000F007C117D;',
          'buildConfigurationList = 331C8087294A63A400263BE5;',
        ),
        'folder-backed Flutter group': old.replaceFirst(
          'name = Flutter;',
          'name = Flutter;\n\t\t\tpath = Flutter;',
        ),
        'detached Flutter group': old.replaceFirst(
          '9740EEB11CF90186004384FC /* Flutter */,',
          '',
        ),
        'commented config': old.replaceFirst(member, '/*\n$member*/\n'),
        'unscoped section': old.replaceFirst(
          '/* Begin PBXFileReference section */',
          '',
        ),
      };

      for (final alteration in alterations.entries) {
        expect(alteration.value, isNot(old), reason: alteration.key);
        expect(
          () => _patch(alteration.value, _defaults, survivors),
          throwsA(isA<ProjectGenerationException>()),
          reason: alteration.key,
        );
      }

      expect(
        () => _patch(_stock(), _defaults, survivors),
        throwsA(isA<ProjectGenerationException>()),
      );
    },
  );

  final authorityChanges = <String, String Function(String)>{
    'alternate rootObject': (source) => source.replaceFirst(
      _rootReference,
      '\trootObject = 111111111111111111111111;\n',
    ),
    'alternate rootObject with a nested expected reference': (source) => source
        .replaceFirst(
          _rootReference,
          '\trootObject = 111111111111111111111111;\n',
        )
        .replaceFirst(
          '\t\t\tmainGroup = ',
          '\t\t\tsettings = {rootObject = $_projectId;};\n\t\t\tmainGroup = ',
        ),
    'duplicate rootObject': (source) => source.replaceFirst(
      _rootReference,
      '$_rootReference\t"rootObject" = 111111111111111111111111;\n',
    ),
    'detached Runner': (source) => source.replaceFirst(_runnerMember, ''),
    'detached RunnerTests': (source) =>
        source.replaceFirst(_runnerTestsMember, ''),
    'commented Runner member': (source) =>
        source.replaceFirst(_runnerMember, '\t\t\t\t/* $_runnerTargetId */\n'),
    'Runner member in another project array': (source) => source
        .replaceFirst(_runnerMember, '')
        .replaceFirst(
          '/* End PBXProject section */',
          '\t\t111111111111111111111111 = {\n'
              '\t\t\tisa = PBXProject;\n'
              '\t\t\ttargets = (\n$_runnerMember\t\t\t);\n\t\t};\n'
              '/* End PBXProject section */',
        ),
    'duplicate Runner member': (source) =>
        source.replaceFirst(_runnerMember, '$_runnerMember$_runnerMember'),
    'duplicate active Runner object ID': (source) => source.replaceFirst(
      '/* End PBXNativeTarget section */',
      '\t\t"$_runnerTargetId" = {isa = PBXAggregateTarget;};\n'
          '/* End PBXNativeTarget section */',
    ),
  };
  for (final MapEntry(:key, :value) in authorityChanges.entries) {
    test('refuses an unproved active PBX project for $key', () {
      final old = _legacyProject();
      final altered = value(old);
      expect(altered, isNot(old));
      expect(() {
        _patch(altered, _defaults, _defaults);
      }, throwsA(isA<ProjectGenerationException>()));
    });
  }

  test('preserves an unrelated active target and commented authority decoys', () {
    const extra = '111111111111111111111111';
    final old = _legacyProject()
        .replaceFirst(_rootReference, '// rootObject = DECOY;\n$_rootReference')
        .replaceFirst(
          _runnerMember,
          '$_runnerMember\t\t\t\t$extra /* Helper */,\n',
        )
        .replaceFirst(
          '/* End PBXNativeTarget section */',
          '\t\t$extra /* Helper */ = {isa = PBXNativeTarget; name = Helper;};\n'
              '/* End PBXNativeTarget section */',
        );
    expect(_patch(old, _defaults, _defaults).projectSource, old);
  });

  test('refuses generated ID, configuration name and path collisions', () {
    final old = _legacyProject();
    final added = _withEnvironments([..._defaults.environments, _qa]);
    final healthy = _patch(old, _defaults, added);
    final newId = RegExp(r'([A-F0-9]{24}) /\* Debug-qa \*/')
        .firstMatch(healthy.projectSource)![1]!;
    for (final conflictingLine in [
      '\t\t${newId.toLowerCase()} = {isa = PBXFileReference;};\n',
      '\t\t123456789012345678901234 = {isa = XCBuildConfiguration; name = "Debug-qa";};\n',
      '\t\t123456789012345678901234 = {isa = PBXFileReference; path = "Flutter/Debug-qa.xcconfig";};\n',
    ]) {
      expect(
        () => _patch(
          old.replaceFirst(
            '/* End PBXFileReference section */',
            '$conflictingLine/* End PBXFileReference section */',
          ),
          _defaults,
          added,
        ),
        throwsA(isA<ProjectGenerationException>()),
      );
    }
  });

  test('refuses a stale plist, stock scheme collision and unsafe names', () {
    final old = _legacyProject();
    for (final plist in [
      _plist.replaceFirst(r'$(APP_DISPLAY_NAME)', 'Developer name'),
      _plist.replaceFirst(
        '</dict>',
        '<key>CFBundleDisplayName</key><true/></dict>',
      ),
      _plist.replaceFirst(
        '<key>CFBundleDisplayName</key>',
        '<!-- <key>CFBundleDisplayName</key>',
      ),
    ]) {
      expect(
        () => _patch(old, _defaults, _defaults, plist: plist),
        throwsA(isA<ProjectGenerationException>()),
      );
    }
    for (final env in [
      _environment('qa', scheme: 'Runner'),
      _environment('qa', displayName: 'QA // hidden'),
    ]) {
      expect(
        () => _patch(
          old,
          _defaults,
          _withEnvironments([..._defaults.environments, env]),
        ),
        throwsA(isA<ProjectGenerationException>()),
      );
    }
    expect(
      () => _patch(old, _defaults, _defaults, afterIcons: {'dev': '../icon'}),
      throwsA(isA<ProjectGenerationException>()),
    );
  });

  test('retains an existing developer Profile configuration', () {
    final old = patchIosPbxproj(
      _stock().replaceFirst('/* End PBXFileReference section */', '''
		123456789012345678901234 /* Profile.xcconfig */ = {isa = PBXFileReference; path = Flutter/Profile.xcconfig; };
/* End PBXFileReference section */'''),
      _defaults,
      includeProfileXcconfigRef: false,
    );
    final added = _withEnvironments([..._defaults.environments, _qa]);
    final patch = _patch(old, _defaults, added);

    expect(
      patch.projectSource,
      contains('123456789012345678901234 /* Profile.xcconfig */'),
    );
    expect(
      patch.beforeFiles.keys,
      isNot(contains('ios/Flutter/Profile.xcconfig')),
    );
    expect(
      patch.afterFiles.keys,
      isNot(contains('ios/Flutter/Profile.xcconfig')),
    );
  });
}

({
  String projectSource,
  Map<String, String> beforeFiles,
  Map<String, String> afterFiles,
})
_patch(
  String project,
  EnvironmentManifest before,
  EnvironmentManifest after, {
  String plist = _plist,
  Map<String, String> beforeIcons = const {},
  Map<String, String> afterIcons = const {},
}) => patchManagedIosEnvironments(
  projectSource: project,
  infoPlistSource: plist,
  before: before,
  after: after,
  beforeIcons: beforeIcons,
  afterIcons: afterIcons,
);

EnvironmentSpec _environment(
  String name, {
  String? scheme,
  String? iosBundleId,
  String? displayName,
}) {
  return EnvironmentSpec(
    name: name,
    flavor: name,
    iosScheme: scheme ?? name,
    androidApplicationId: 'com.example.example_app.$name',
    iosBundleId: iosBundleId ?? 'com.example.exampleApp.$name',
    displayName: displayName ?? name.toUpperCase(),
    envFile: 'config/.env.$name',
    apiUrl: 'https://api.$name.example.com',
    webOrigin: 'https://$name.example.com',
    webPort: 5174,
    storageNamespace: 'example_app_$name',
    logLevel: 'debug',
    debugInspectionEnabled: true,
    mcpEnabled: true,
  );
}

EnvironmentManifest _withEnvironments(List<EnvironmentSpec> environments) =>
    EnvironmentManifest(
      projectName: _defaults.projectName,
      organization: _defaults.organization,
      displayName: _defaults.displayName,
      minimal: false,
      environments: environments,
      defaultEnvironment: environments.first.name,
    );

String _legacyProject() =>
    patchIosPbxproj(_stock(), _defaults, includeProfileXcconfigRef: true);

const _runnerTargetId = '97C146ED1CF9000F007C117D';
const _runnerTestsTargetId = '331C8080294A63A400263BE5';
const _projectId = '97C146E61CF9000F007C117D';
const _rootReference = '\trootObject = $_projectId /* Project object */;\n';
const _runnerMember = '\t\t\t\t$_runnerTargetId /* Runner */,\n';
const _runnerTestsMember = '\t\t\t\t$_runnerTestsTargetId /* RunnerTests */,\n';

const _listIds = [
  '97C146E91CF9000F007C117D',
  '97C147051CF9000F007C117D',
  '331C8087294A63A400263BE5',
];
const _bases = {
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

String _stock() {
  const debugRef = '9740EEB21CF90195004384FC /* Debug.xcconfig */';
  const releaseRef = '7AFA3C8E1D35360C0083082E /* Release.xcconfig */';
  String owner(
    String name,
    String id,
    String type,
    String list, {
    String extra = '',
  }) =>
      '''
		$id /* $name */ = {
			isa = $type;
			buildConfigurationList = $list;
$extra			name = $name;
		};
''';
  String configuration(String mode, String id, int owner) {
    final lines = switch (owner) {
      0 => '\t\t\t\tSENTINEL = YES;\n',
      1 =>
        '\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;\n'
            '\t\t\t\tINFOPLIST_FILE = Runner/Info.plist;\n'
            '\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.example.exampleApp;\n',
      _ => '\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.example.exampleApp.RunnerTests;\n',
    };
    final base = owner == 1
        ? '\t\t\tbaseConfigurationReference = ${mode == 'Debug' ? debugRef : releaseRef};\n'
        : '';
    return '''
		$id /* $mode */ = {
			isa = XCBuildConfiguration;
$base			buildSettings = {
$lines			};
			name = $mode;
		};
''';
  }

  String list(String listId, int owner) {
    final members = _bases.entries
        .map((entry) => '\t\t\t\t${entry.value[owner]} /* ${entry.key} */,\n')
        .join();
    return '''
		$listId /* Configuration list */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
$members			);
			defaultConfigurationName = Release;
		};
''';
  }

  return '''
// !\$*UTF8*\$!
{
	archiveVersion = 1;
	objects = {
/* Begin PBXFileReference section */
		$debugRef = {isa = PBXFileReference; path = Flutter/Debug.xcconfig; };
		$releaseRef = {isa = PBXFileReference; path = Flutter/Release.xcconfig; };
/* End PBXFileReference section */
/* Begin PBXGroup section */
		9740EEB11CF90186004384FC /* Flutter */ = {
			isa = PBXGroup;
			children = (
				$debugRef,
				$releaseRef,
			);
			name = Flutter;
			sourceTree = "<group>";
		};
		97C146E51CF9000F007C117D = {
			isa = PBXGroup;
			children = (
				9740EEB11CF90186004384FC /* Flutter */,
			);
			sourceTree = "<group>";
		};
/* End PBXGroup section */
/* Begin PBXNativeTarget section */
${owner('Runner', _runnerTargetId, 'PBXNativeTarget', _listIds[1])}${owner('RunnerTests', _runnerTestsTargetId, 'PBXNativeTarget', _listIds[2])}/* End PBXNativeTarget section */
/* Begin PBXProject section */
${owner('Project object', _projectId, 'PBXProject', _listIds[0], extra: '\t\t\tmainGroup = 97C146E51CF9000F007C117D;\n\t\t\ttargets = (\n$_runnerMember$_runnerTestsMember\t\t\t);\n')}/* End PBXProject section */
/* Begin XCBuildConfiguration section */
${_bases.entries.expand((entry) => [for (final (index, id) in entry.value.indexed) configuration(entry.key, id, index)]).join()}/* End XCBuildConfiguration section */
/* Begin XCConfigurationList section */
${_listIds.indexed.map((entry) => list(entry.$2, entry.$1)).join()}/* End XCConfigurationList section */
	};
$_rootReference}
''';
}
