import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/managed_environment_edit.dart';
import 'package:vf_cli/src/project/managed_environment_manifest.dart';

const _launch = '.vscode/launch.json';
const _extraLaunch = '.vscode/tasks.json';
const _androidGradle = 'android/app/build.gradle.kts';
const _androidManifest = 'android/app/src/main/AndroidManifest.xml';
const _androidIcon = 'android/app/src/main/res/mipmap-hdpi/ic_launcher_alt.png';
const _androidLocalizedDrawable =
    'android/app/src/main/res/drawable-b+es+MX/ic_alt.xml';
const _iosInfo = 'ios/Runner/Info.plist';
const _iosProject = 'ios/Runner.xcodeproj/project.pbxproj';
const _iosProfile = 'ios/Flutter/Profile.xcconfig';
const _iosIcon =
    'ios/Runner/Assets.xcassets/BrandIcon.appiconset/Contents.json';
const _iosIconImage =
    'ios/Runner/Assets.xcassets/BrandIcon.appiconset/Icon-60@2x.png';
const _nativeTargets = {'android', 'ios'};
const _nonUtf8Icon = [0x89, 0x50, 0x4e, 0x47, 0xff];

final _legacy = EnvironmentManifest.defaults(projectName: 'sample_app');
final _webYaml = _legacy
    .renderVfYaml()
    .replaceFirst('    - android\n    - ios\n', '')
    .replaceAll(
      RegExp(
        r'^    (flavor|ios_scheme|android_application_id|ios_bundle_id): .*\n',
        multiLine: true,
      ),
      '',
    );

ManagedEnvironmentEdit _plan(
  String yaml,
  ManagedEnvironmentManifest after,
  String name, {
  String? field,
  String? copyFrom,
  Map<String, String> previous = const {},
  Map<String, String> next = const {},
  Map<String, String?> files = const {},
  Set<String> launchers = const {},
  Set<String> qualifiedNativeTargets = const {},
  Set<String> nativeWitnessPaths = const {},
  Map<String, List<int>?> binaryFiles = const {},
}) {
  final before = ManagedEnvironmentManifest.parse(yaml);
  return planManagedEnvironmentEdit(
    originalYaml: yaml,
    before: before,
    after: after,
    name: name,
    field: field,
    copyFrom: copyFrom,
    beforeArtifacts: previous,
    afterArtifacts: next,
    inspectedFiles: {
      'vf.yaml': utf8.encode(yaml),
      for (final env in before.manifest.environments)
        env.envFile: utf8.encode(before.manifest.renderEnvFile(env)),
      for (final entry in previous.entries) entry.key: utf8.encode(entry.value),
      for (final entry in files.entries)
        entry.key: entry.value == null ? null : utf8.encode(entry.value!),
      ...binaryFiles,
    },
    launcherPaths: launchers,
    qualifiedNativeTargets: qualifiedNativeTargets,
    nativeWitnessPaths: nativeWitnessPaths,
  );
}

String _iosScheme(String scheme) =>
    'ios/Runner.xcodeproj/xcshareddata/xcschemes/$scheme.xcscheme';

Map<String, String> _iosEnvironmentArtifacts(String scheme) => {
  _iosScheme(scheme): '<Scheme label="$scheme" />\n',
  for (final mode in ['Debug', 'Profile', 'Release'])
    'ios/Flutter/$mode-$scheme.xcconfig': 'fake $mode $scheme\n',
};

Map<String, String> _nativeArtifacts(
  ManagedEnvironmentManifest registry, {
  String gradle = 'Gradle',
  String project = 'Xcode project',
}) => {
  if (registry.manifest.platforms.contains('android')) ...{
    _androidGradle: gradle,
    _androidManifest: 'Android manifest',
  },
  if (registry.manifest.platforms.contains('ios')) ...{
    _iosInfo: 'Info plist',
    _iosProject: project,
    for (final env in registry.manifest.environments)
      ..._iosEnvironmentArtifacts(env.iosScheme),
  },
};

Map<String, String> _contents(ManagedEnvironmentEdit plan) => {
  for (final write in plan.writes) write.relativePath: write.content,
};

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

Matcher _refusal(String field) => isA<FormatException>().having(
  (error) => error.message,
  'message',
  contains(field),
);

void main() {
  test('managed logging switches project into the public environment file', () {
    final original = ManagedEnvironmentManifest.parse(_webYaml);
    final enabled = original.set('prod', 'log_export', true);
    final plan = _contents(
      _plan(_webYaml, enabled, 'prod', field: 'log_export'),
    );
    final yaml = plan['vf.yaml']!;
    expect(yaml, contains('log_export: true'));
    expect(plan['config/.env.prod'], contains('VF_LOG_EXPORT=true\n'));
    expect(plan['config/.env.prod'], isNot(contains('VF_LOG_CONSOLE')));

    final exported = ManagedEnvironmentManifest.parse(yaml);
    final console = exported.set('prod', 'log_console', false);
    final prod = console.manifest.environmentByName('prod');
    expect(prod.toPublicEnvMap(), containsPair('VF_LOG_EXPORT', 'true'));
    expect(prod.toPublicEnvMap(), containsPair('VF_LOG_CONSOLE', 'false'));
  });

  test('add appends exactly one row and binds inspected artifact effects', () {
    final yaml = '$_webYaml# trailing note\ncustom: [keep, me]\n';
    final before = ManagedEnvironmentManifest.parse(yaml);
    final after = before.add('qa-west', from: 'staging');
    const oldLaunch = '{"configurations": []}\n';
    const newLaunch = '{"configurations": [{"name": "qa-west"}]}\n';
    const newIde = '.run/QA West.run.xml';
    final plan = _plan(
      yaml,
      after,
      'qa-west',
      copyFrom: 'staging',
      previous: {_launch: oldLaunch},
      next: {_launch: newLaunch, newIde: '<component />\n'},
      files: {'config/.env.qa-west': null, newIde: null},
    );

    expect(_contents(plan), {
      'vf.yaml':
          '$_webYaml${after.manifest.renderEnvironmentYaml('qa-west')}'
          '# trailing note\ncustom: [keep, me]\n',
      'config/.env.qa-west': after.manifest.renderEnvFile(
        after.manifest.environmentByName('qa-west'),
      ),
      _launch: newLaunch,
      newIde: '<component />\n',
    });
    expect(plan.expectedSha256, {
      'vf.yaml': _hash(yaml),
      'config/.env.qa-west': null,
      _launch: _hash(oldLaunch),
      newIde: null,
    });
    expect(plan.expectedRemovalSha256, isEmpty);
    final source = before.manifest.environmentByName('staging');
    expect(plan.expectedWitnessSha256, {
      source.envFile: _hash(before.manifest.renderEnvFile(source)),
    });
    expect(
      plan.manifest.manifest.renderVfYaml(),
      after.manifest.renderVfYaml(),
    );
    expect(
      plan.writes
          .where((write) => write.allowOverwrite)
          .map((write) => write.relativePath),
      unorderedEquals(['vf.yaml', _launch]),
    );
  });

  test('set splices one YAML scalar and one unchanged dotenv assignment', () {
    final yaml = _webYaml.replaceFirst(
      '    display_name: "Sample App DEV"',
      '    display_name: "Sample App DEV" # label',
    );
    final before = ManagedEnvironmentManifest.parse(yaml);
    final dev = before.manifest.environmentByName('dev');
    final oldEnv = before.manifest
        .renderEnvFile(dev)
        .replaceFirst(
          'VF_API_URL=${dev.apiUrl}',
          'VF_API_URL=https://local.example',
        )
        .replaceFirst('VF_ENV=dev', 'VF_ENV="dev" # selected')
        .replaceAll('\n', '\r\n');
    final after = before.set('dev', 'display_name', 'QA # preview');
    final plan = _plan(
      yaml,
      after,
      'dev',
      field: 'display_name',
      files: {dev.envFile: oldEnv},
    );
    expect(_contents(plan), {
      'vf.yaml': yaml.replaceFirst(
        '"Sample App DEV" # label',
        '"QA # preview" # label',
      ),
      dev.envFile: oldEnv.replaceFirst(
        'VF_APP_NAME=Sample App DEV',
        'VF_APP_NAME="QA # preview"',
      ),
    });
    expect(plan.expectedSha256[dev.envFile], _hash(oldEnv));
  });

  test('set inserts a previously absent scalar at proved indentation', () {
    final yaml = _webYaml.replaceFirst(
      '    web_port: 5171\n',
      '    web_port: 5171\n    # retain\n',
    );
    final before = ManagedEnvironmentManifest.parse(yaml);
    final plan = _plan(
      yaml,
      before.set('dev', 'role', 'development'),
      'dev',
      field: 'role',
    );
    expect(_contents(plan)['vf.yaml'], contains('    role: development\n'));
    expect(_contents(plan)['vf.yaml'], contains('    # retain\n'));
    expect(_contents(plan).keys, ['vf.yaml']);
    expect(plan.expectedWitnessSha256.keys, ['config/.env.dev']);
  });

  test('set rejects edited and duplicate target dotenv values', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final after = before.set('dev', 'display_name', 'Preview');
    final dev = before.manifest.environmentByName('dev');
    final generated = before.manifest.renderEnvFile(dev);
    for (final actual in [
      generated.replaceFirst(
        'VF_APP_NAME=Sample App DEV',
        'VF_APP_NAME=Local app',
      ),
      '$generated VF_APP_NAME = Sample App DEV\n',
    ]) {
      expect(
        () => _plan(
          _webYaml,
          after,
          'dev',
          field: 'display_name',
          files: {dev.envFile: actual},
        ),
        throwsA(_refusal(dev.envFile)),
      );
    }
  });

  test('default removal preserves surrounding comments and witnesses unrelated launchers', () {
    final yaml = _webYaml
        .replaceFirst(
          'environments:\n',
          'default_environment: "dev" # default note\nenvironments:\n',
        )
        .replaceFirst('  staging:', '    # keep between rows\n\n  staging:')
        .replaceFirst('VF_ENV=dev', 'VF_ENV="dev" # selected')
        .replaceAll('\n', '\r\n');
    final before = ManagedEnvironmentManifest.parse(yaml);
    final after = before.remove('dev', replacementDefault: 'staging');
    const oldLauncher = '{"configurations": [{"args": ["--env=dev"]}]}';
    const other = '{"tasks": [{"command": "vf", "args": ["run", "staging"]}]}';
    final plan = _plan(
      yaml,
      after,
      'dev',
      previous: {_launch: oldLauncher},
      files: {_extraLaunch: other},
      launchers: {_extraLaunch},
    );
    final edited = _contents(plan)['vf.yaml']!;
    expect(edited, contains('default_environment: staging # default note\r\n'));
    expect(edited, contains('    # keep between rows\r\n\r\n  staging:'));
    expect(edited, isNot(contains('  dev:')));
    expect(plan.manifest.manifest.defaultEnvironment, 'staging');
    final dev = before.manifest.environmentByName('dev');
    expect(plan.expectedRemovalSha256, {
      dev.envFile: _hash(before.manifest.renderEnvFile(dev)),
      _launch: _hash(oldLauncher),
    });
    expect(plan.expectedWitnessSha256, {_extraLaunch: _hash(other)});
  });

  test('legacy default replacement inserts an explicit top-level key', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final plan = _plan(
      _webYaml,
      before.remove('dev', replacementDefault: 'staging'),
      'dev',
    );
    expect(
      _contents(plan)['vf.yaml'],
      contains('default_environment: staging\nenvironments:'),
    );
  });

  test(
    'removal rejects edited dotenv and edited generated launcher images',
    () {
      final before = ManagedEnvironmentManifest.parse(_webYaml);
      final after = before.remove('staging');
      final staging = before.manifest.environmentByName('staging');
      expect(
        () => _plan(
          _webYaml,
          after,
          'staging',
          files: {
            staging.envFile:
                '${before.manifest.renderEnvFile(staging)}# local\n',
          },
        ),
        throwsA(_refusal(staging.envFile)),
      );
      expect(
        () => _plan(
          _webYaml,
          after,
          'staging',
          previous: {_launch: '{}'},
          files: {_launch: '{"local": true}'},
        ),
        throwsA(_refusal(_launch)),
      );
    },
  );

  test('removal rejects retained and unknown launcher references', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final after = before.remove('staging');
    for (final content in [
      r'{"args":["--env","\u0073taging"]}',
      r'{"command":"vf","args":["run","${input:selectedEnvironment}"]}',
      '{"args":["--dart-define-from-file=config/.env.staging"]}',
      r'{"configurations":[{"type":"dart","toolArgs":["${input:choose}"]}]}',
      "{\"tasks\":[{\"type\":\"shell\",\"command\":\"v'f' ru'n' s'taging\"}]}",
      '{"args":["--env=unknown"]}',
      '{"args":["--dart-define-from-file=config/local.env"]}',
      '{ // unsupported JSONC\n}',
    ]) {
      expect(
        () => _plan(
          _webYaml,
          after,
          'staging',
          files: {_extraLaunch: content},
          launchers: {_extraLaunch},
        ),
        throwsA(_refusal(_extraLaunch)),
      );
    }
  });

  group('VS Code process tasks', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final after = before.remove('staging');

    Map<String, Object> process(List<String> args, {String command = 'vf'}) => {
      'type': 'process',
      'label': 'Continuous verification',
      'command': command,
      'args': args,
    };

    ManagedEnvironmentEdit remove(Map<String, Object> document) => _plan(
      _webYaml,
      after,
      'staging',
      files: {_extraLaunch: jsonEncode(document)},
      launchers: {_extraLaunch},
    );

    test('rejects removed and unknown literal selectors in ordered args', () {
      final documents = [
        {
          'tasks': [
            process(['run', 'staging', '--device', 'web-server']),
          ],
        },
        {
          'tasks': [
            process(['run', 'missing', '--device=web-server']),
          ],
        },
        {
          'tasks': [
            process([
              'run',
              '--device=web-server',
              'staging',
            ], command: '/tools/vf'),
          ],
        },
        {
          'tasks': [
            process(['run', '--device=web-server', '--', 'staging']),
          ],
        },
        {
          'tasks': [
            process(['build', 'web', '--env=staging']),
          ],
        },
        {
          'tasks': [
            process(['build', '--env', 'staging', 'web']),
          ],
        },
        {
          'tasks': [
            process(['build', 'web', '--env', 'missing']),
          ],
        },
        {
          'tasks': [
            process(['build', 'web', '--env=dev', '--env=staging']),
          ],
        },
      ];
      for (final document in documents) {
        expect(
          () => remove(document),
          throwsA(_refusal(_extraLaunch)),
          reason: jsonEncode(document),
        );
      }
    });

    test('checks selectors supplied by platform or document defaults', () {
      final documents = [
        {
          'tasks': [
            {
              ...process(['run', 'dev', '--device=web-server']),
              'windows': {
                'args': ['run', 'staging', '--device=web-server'],
              },
            },
          ],
        },
        {
          'tasks': [
            {
              ...process([
                'run',
                'staging',
                '--device=web-server',
              ], command: 'echo'),
              'linux': {'command': 'vf'},
            },
          ],
        },
        {
          'command': 'vf',
          'type': 'process',
          'tasks': [
            {
              'args': ['run', 'staging', '--device=web-server'],
            },
          ],
        },
        {
          'windows': {'command': 'vf.exe'},
          'tasks': [
            {
              'args': ['run', 'staging', '--device=web-server'],
            },
          ],
        },
        {
          'tasks': [
            {
              ...process(['run', 'dev', '--device=web-server']),
              'osx': {'command': r'${input:command}'},
            },
          ],
        },

        {
          'command': 'vf',
          'tasks': [
            {
              'command': null,
              'args': ['run', 'staging', '--device=web-server'],
            },
          ],
        },
        {
          'windows': {
            'args': ['run', 'staging', '--device=web-server'],
          },
          'tasks': [
            process(['run', 'dev', '--device=web-server']),
          ],
        },
      ];
      for (final document in documents) {
        expect(
          () => remove(document),
          throwsA(_refusal(_extraLaunch)),
          reason: jsonEncode(document),
        );
      }
    });

    test('witnesses surviving selectors and preserves safe metadata', () {
      final document = {
        'tasks': [
          process(['run', 'dev', '--device', 'staging']),
          process([
            'run',
            '--device=web-server',
            '--',
            'dev',
          ], command: '/tools/vf'),
          process(['build', 'web', '--env', 'prod']),
          process(['build', 'web', '--env=dev']),
          {
            ...process(['run', 'dev', '--device=web-server']),
            'osx': {
              'args': ['run', 'prod', '--device=web-server'],
            },
            'windows': {
              'presentation': {'reveal': 'never'},
            },
          },
          {
            'label': 'Document vf run staging',
            'detail': 'Keep the old --env=staging example in the release notes',
            'dependsOn': ['Check wording'],
          },
        ],
      };
      final plan = remove(document);
      expect(plan.expectedWitnessSha256, {
        _extraLaunch: _hash(jsonEncode(document)),
      });
      expect(_contents(plan), isNot(contains(_extraLaunch)));
      expect(plan.expectedRemovalSha256, isNot(contains(_extraLaunch)));
    });

    test('checks the surviving generated task with an input-backed device', () {
      Map<String, Object> task(String name) =>
          process(['run', name, r'--device=${input:vfDevice}']);
      final previous = jsonEncode({
        'tasks': [task('dev'), task('staging')],
      });
      final next = jsonEncode({
        'tasks': [task('dev')],
      });
      final plan = _plan(
        _webYaml,
        after,
        'staging',
        previous: {_extraLaunch: previous},
        next: {_extraLaunch: next},
      );
      expect(_contents(plan)[_extraLaunch], next);
      expect(plan.expectedSha256[_extraLaunch], _hash(previous));
    });
  });

  test('create requires observed absence, even if existing bytes match', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final after = before.add('qa-west');
    final added = after.manifest.environmentByName('qa-west');
    for (final files in [
      const <String, String?>{},
      {added.envFile: after.manifest.renderEnvFile(added)},
    ]) {
      expect(
        () => _plan(_webYaml, after, 'qa-west', files: files),
        throwsA(_refusal(added.envFile)),
      );
    }
  });

  test('mutation rejects an aliased YAML key or enclosing anchor', () {
    for (final yaml in [
      _webYaml
          .replaceFirst(
            '    display_name: "Sample App DEV"\n',
            '    display_name: &port_key web_port\n',
          )
          .replaceFirst('    web_port: 5171', '    ? *port_key\n    : 5171'),
      '${_webYaml.replaceFirst('  dev:\n', '  dev: &dev_row\n')}retained: *dev_row\n',
    ]) {
      final before = ManagedEnvironmentManifest.parse(yaml);
      expect(
        () => _plan(
          yaml,
          before.set('dev', 'web_port', 5184),
          'dev',
          field: 'web_port',
        ),
        throwsA(_refusal('vf.yaml')),
      );
    }
  });

  test('removal proves exact bytes and checks the generated after-image', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final after = before.remove('staging');
    final staging = before.manifest.environmentByName('staging');
    expect(
      () => _plan(
        _webYaml,
        after,
        'staging',
        files: {
          staging.envFile: '\uFEFF${before.manifest.renderEnvFile(staging)}',
        },
      ),
      throwsA(_refusal(staging.envFile)),
    );
    expect(
      () => _plan(
        _webYaml,
        after,
        'staging',
        previous: {_launch: '{}'},
        next: {_launch: '{"args":["--env=staging"]}'},
      ),
      throwsA(_refusal(_launch)),
    );
  });

  test('set refuses an invalid preserved dotenv assignment', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final dev = before.manifest.environmentByName('dev');
    final generated = before.manifest.renderEnvFile(dev);
    for (final suffix in [
      'EXTRA="""oops\n',
      'EXTRA="unfinished\n',
      'EXTRA=two words # ambiguous\n',
    ]) {
      expect(
        () => _plan(
          _webYaml,
          before.set('dev', 'display_name', 'Preview'),
          'dev',
          field: 'display_name',
          files: {dev.envFile: '$generated$suffix'},
        ),
        throwsA(_refusal(dev.envFile)),
      );
    }
  });

  test('removal with a replacement preserves root indentation', () {
    final yaml = _webYaml
        .trimRight()
        .split('\n')
        .map((line) => '  $line')
        .join('\n');
    final before = ManagedEnvironmentManifest.parse(yaml);
    final plan = _plan(
      yaml,
      before.remove('dev', replacementDefault: 'staging'),
      'dev',
    );
    expect(
      _contents(plan)['vf.yaml'],
      contains('\n  default_environment: staging\n  environments:'),
    );
  });

  test('removed launch targets are allowed to disappear from exact generated files', () {
    final before = ManagedEnvironmentManifest.parse(_webYaml);
    final after = before.remove('staging');
    const make = 'Makefile';
    const ide = '.run/Development.run.xml';
    const optional = '.idea/runConfigurations/Unmanaged.xml';
    const compiler = 'lib/framework/starter_config.dart';
    const olderMake =
        'run-dev run-staging:\n\tvf run \$(@:run-%=%) --device="\$\$DEVICE"\n'
        'build-web-staging:\n\tvf build web --env=staging\n';
    const newerMake =
        'run-dev:\n\tvf run \$(@:run-%=%) --device="\$\$DEVICE"\n'
        'build-web-dev:\n\tvf build web --env=dev\n';
    const unchangedIde =
        '<component><configuration type="ShConfigurationType">'
        '<option name="SCRIPT_TEXT" value="vf run dev --device web-server" />'
        '</configuration></component>';
    const beforeArtifacts = {
      make: olderMake,
      ide: unchangedIde,
      compiler: 'old',
    };
    const afterArtifacts = {
      make: newerMake,
      ide: unchangedIde,
      compiler: 'new',
    };
    final plan = _plan(
      _webYaml,
      after,
      'staging',
      previous: beforeArtifacts,
      next: afterArtifacts,
      files: {optional: null},
      launchers: {optional},
    );

    expect(_contents(plan)[make], newerMake);
    expect(plan.expectedSha256[compiler], _hash('old'));
    expect(plan.expectedWitnessSha256, {
      ide: _hash(unchangedIde),
      optional: null,
    });
    expect(
      () => _plan(
        _webYaml,
        after,
        'staging',
        previous: beforeArtifacts,
        next: afterArtifacts,
        files: {compiler: 'developer edit'},
      ),
      throwsA(_refusal(compiler)),
    );
  });

  test('native target mutations report the unqualified anchors', () {
    final yaml = _legacy.renderVfYaml();
    final before = ManagedEnvironmentManifest.parse(yaml);
    expect(
      () => _plan(yaml, before.remove('staging'), 'staging'),
      throwsA(allOf(_refusal('Android'), _refusal('iOS'))),
    );
  });

  test('Android emits only reviewed writes and hashes raw icon bytes', () {
    final yaml = _legacy.renderVfYaml().replaceFirst('    - ios\n', '');
    final before = ManagedEnvironmentManifest.parse(yaml);
    final after = before.set('staging', 'display_name', 'Staging QA');
    final plan = _plan(
      yaml,
      after,
      'staging',
      field: 'display_name',
      previous: _nativeArtifacts(before),
      next: _nativeArtifacts(after, gradle: 'Updated Gradle'),
      qualifiedNativeTargets: {'android'},
      nativeWitnessPaths: {_androidIcon, _androidLocalizedDrawable},
      binaryFiles: {
        _androidIcon: _nonUtf8Icon,
        _androidLocalizedDrawable: utf8.encode('<vector />'),
      },
    );

    expect(_contents(plan), containsPair(_androidGradle, 'Updated Gradle'));
    expect(
      _contents(plan).keys,
      unorderedEquals(['vf.yaml', 'config/.env.staging', _androidGradle]),
    );
    expect(plan.expectedSha256[_androidGradle], _hash('Gradle'));
    expect(plan.expectedRemovalSha256, isEmpty);
    expect(plan.expectedWitnessSha256, {
      _androidManifest: _hash('Android manifest'),
      _androidIcon: sha256.convert(_nonUtf8Icon).toString(),
      _androidLocalizedDrawable: _hash('<vector />'),
    });
  });

  test('iOS removal deletes only the retired generated scheme and modes', () {
    final yaml = _legacy.renderVfYaml().replaceFirst(
      '    ios_scheme: staging\n',
      '    ios_scheme: test-lab\n',
    );
    final before = ManagedEnvironmentManifest.parse(yaml);
    final after = before.remove('staging');
    final retired = _iosEnvironmentArtifacts('test-lab');
    const profileConfig = '#include "Generated.xcconfig"\n';
    final beforeArtifacts = {
      ..._nativeArtifacts(before),
      _iosProfile: profileConfig,
    };
    final afterArtifacts = {
      ..._nativeArtifacts(after, project: 'Updated Xcode project'),
      _iosProfile: profileConfig,
    };
    final developerScheme = _iosScheme('Developer');
    const schemeContent =
        '<Scheme><LaunchAction buildConfiguration="Debug-dev" /></Scheme>';
    final plan = _plan(
      yaml,
      after,
      'staging',
      previous: beforeArtifacts,
      next: afterArtifacts,
      files: {developerScheme: schemeContent},
      launchers: {developerScheme},
      qualifiedNativeTargets: _nativeTargets,
      nativeWitnessPaths: {_iosIcon, _iosIconImage},
      binaryFiles: {
        _iosIcon: utf8.encode('{"images": []}'),
        _iosIconImage: _nonUtf8Icon,
      },
    );

    expect(_contents(plan), containsPair(_iosProject, 'Updated Xcode project'));
    expect(plan.expectedRemovalSha256, {
      'config/.env.staging': _hash(
        before.manifest.renderEnvFile(
          before.manifest.environmentByName('staging'),
        ),
      ),
      for (final entry in retired.entries) entry.key: _hash(entry.value),
    });
    expect(
      plan.expectedWitnessSha256,
      containsPair(
        _iosScheme('dev'),
        _hash(beforeArtifacts[_iosScheme('dev')]!),
      ),
    );
    expect(plan.expectedWitnessSha256[_iosInfo], _hash('Info plist'));
    expect(plan.expectedWitnessSha256[_iosProfile], _hash(profileConfig));
    expect(plan.expectedWitnessSha256[_iosIcon], _hash('{"images": []}'));
    expect(
      plan.expectedWitnessSha256[_iosIconImage],
      sha256.convert(_nonUtf8Icon).toString(),
    );
    expect(plan.expectedWitnessSha256[developerScheme], _hash(schemeContent));
    expect(_contents(plan), isNot(contains(_iosIcon)));
  });

  test(
    'iOS addition requires inspected absence and creates no other files',
    () {
      final yaml = _legacy.renderVfYaml().replaceFirst('    - android\n', '');
      final before = ManagedEnvironmentManifest.parse(yaml);
      final after = before.add('qa', values: {'ios_scheme': 'qa-team'});
      final previous = _nativeArtifacts(before);
      final next = _nativeArtifacts(after, project: 'Updated Xcode project');
      final added = _iosEnvironmentArtifacts('qa-team');
      final absent = {
        'config/.env.qa': null,
        for (final path in added.keys) path: null,
      };
      final plan = _plan(
        yaml,
        after,
        'qa',
        previous: previous,
        next: next,
        files: absent,
        qualifiedNativeTargets: {'ios'},
      );
      expect(
        _contents(plan),
        containsPair(_iosScheme('qa-team'), added[_iosScheme('qa-team')]),
      );
      expect(
        plan.expectedSha256.keys,
        unorderedEquals(['vf.yaml', _iosProject, ...absent.keys]),
      );
      for (final path in absent.keys) {
        expect(plan.expectedSha256[path], isNull);
      }
      expect(plan.expectedRemovalSha256, isEmpty);
      expect(
        () => _plan(
          yaml,
          after,
          'qa',
          previous: previous,
          next: next,
          files: {...absent, _iosScheme('qa-team'): '<Scheme />'},
          qualifiedNativeTargets: {'ios'},
        ),
        throwsA(allOf(_refusal(_iosScheme('qa-team')), _refusal('preimage'))),
      );
    },
  );

  test(
    'every declared target requires its exact preimage and postimage paths',
    () {
      final yaml = _legacy.renderVfYaml();
      final before = ManagedEnvironmentManifest.parse(yaml);
      final after = before.remove('staging');
      final previous = _nativeArtifacts(before);
      final next = _nativeArtifacts(after);
      final retired = _iosScheme('staging');
      final surviving = 'ios/Flutter/Profile-dev.xcconfig';

      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: previous,
          next: next,
          qualifiedNativeTargets: {'android'},
        ),
        throwsA(_refusal('iOS')),
      );
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: {...previous}..remove(_androidManifest),
          next: next,
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(_androidManifest)),
      );
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: {...previous}..remove(retired),
          next: next,
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(retired)),
      );
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: previous,
          next: {...next}..remove(surviving),
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(surviving)),
      );
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: previous,
          next: {...next, retired: previous[retired]!},
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(retired)),
      );
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: previous,
          next: {...next, surviving: 'unexpected edit'},
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(surviving)),
      );
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: {...previous, _iosProfile: 'legacy'},
          next: {...next, _iosProfile: 'rewrite'},
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(_iosProfile)),
      );
    },
  );

  test('a qualifier cannot adopt a desktop or an undeclared native target', () {
    final yaml = _legacy.renderVfYaml().replaceFirst(
      '    - web\n',
      '    - web\n    - linux\n',
    );
    final desktop = ManagedEnvironmentManifest.parse(yaml);
    expect(
      () => _plan(
        yaml,
        desktop,
        'staging',
        qualifiedNativeTargets: {..._nativeTargets, 'linux'},
      ),
      throwsA(_refusal('linux')),
    );
    final web = ManagedEnvironmentManifest.parse(_webYaml);
    expect(
      () => _plan(
        _webYaml,
        web.remove('staging'),
        'staging',
        qualifiedNativeTargets: {'android'},
      ),
      throwsA(_refusal('app.platforms')),
    );
  });

  test('rejects writes to custom native artifacts and absent or unrelated witnesses', () {
    final yaml = _legacy.renderVfYaml();
    final before = ManagedEnvironmentManifest.parse(yaml);
    final after = before.remove('staging');
    final previous = _nativeArtifacts(before);
    final next = _nativeArtifacts(after);
    final customScheme = _iosScheme('developer');
    const unrelated = 'ios/Runner/AppDelegate.swift';

    expect(
      () => _plan(
        yaml,
        after,
        'staging',
        previous: {...previous, customScheme: '<Scheme />'},
        next: next,
        qualifiedNativeTargets: _nativeTargets,
      ),
      throwsA(_refusal(customScheme)),
    );
    expect(
      () => _plan(
        yaml,
        after,
        'staging',
        previous: previous,
        next: {...next, _androidIcon: 'replace'},
        qualifiedNativeTargets: _nativeTargets,
      ),
      throwsA(_refusal(_androidIcon)),
    );
    expect(
      () => _plan(
        yaml,
        after,
        'staging',
        previous: previous,
        next: next,
        qualifiedNativeTargets: _nativeTargets,
        nativeWitnessPaths: {unrelated},
        binaryFiles: {
          unrelated: [0],
        },
      ),
      throwsA(_refusal(unrelated)),
    );
    expect(
      () => _plan(
        yaml,
        after,
        'staging',
        previous: previous,
        next: next,
        qualifiedNativeTargets: _nativeTargets,
        nativeWitnessPaths: {_androidIcon},
        binaryFiles: {_androidIcon: null},
      ),
      throwsA(_refusal(_androidIcon)),
    );
  });

  test(
    'native artifacts reject drift even when the proposed text is unchanged',
    () {
      final yaml = _legacy.renderVfYaml();
      final before = ManagedEnvironmentManifest.parse(yaml);
      final after = before.remove('staging');
      final previous = _nativeArtifacts(before);
      final next = _nativeArtifacts(after, project: 'Updated Xcode project');
      for (final path in [
        _androidManifest,
        _iosProject,
        _iosScheme('staging'),
      ]) {
        expect(
          () => _plan(
            yaml,
            after,
            'staging',
            previous: previous,
            next: next,
            files: {path: 'developer edit'},
            qualifiedNativeTargets: _nativeTargets,
          ),
          throwsA(allOf(_refusal(path), _refusal('preimage'))),
        );
      }
    },
  );

  test('native removal refuses retained custom launcher and scheme references', () {
    final yaml = _legacy.renderVfYaml().replaceFirst(
      '    flavor: staging\n',
      '    flavor: stage_native\n',
    );
    final before = ManagedEnvironmentManifest.parse(yaml);
    final after = before.remove('staging');
    final previous = _nativeArtifacts(before);
    final next = _nativeArtifacts(after);
    final customScheme = _iosScheme('developer');
    const customLaunch = '.vscode/custom.json';
    for (final (path, content) in [
      (
        customLaunch,
        '{"configurations":[{"args":["--flavor","stage_native"]}]}',
      ),
      (
        '.run/custom.run.xml',
        '<component><option value="stage_native" name="buildFlavor"/></component>',
      ),
      (
        '.run/custom.run.xml',
        '<component><configuration type="FlutterRunConfigurationType">'
            r'<option name="additionalArgs" value="$NativeArgs$"/>'
            '</configuration></component>',
      ),
      (
        customScheme,
        '<Scheme><LaunchAction buildConfiguration="Debug-staging" /></Scheme>',
      ),
      (
        customScheme,
        '<Scheme><LaunchAction buildConfiguration="Debug-dev">'
            '<CommandLineArguments><CommandLineArgument '
            'argument="--dart-define-from-file=config/.env.staging" isEnabled="YES"/>'
            '</CommandLineArguments></LaunchAction></Scheme>',
      ),
    ]) {
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          previous: previous,
          next: next,
          files: {path: content},
          launchers: {path},
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(path)),
      );
    }
  });

  test(
    'setting an iOS scheme checks references before retiring its artifacts',
    () {
      final yaml = _legacy.renderVfYaml();
      final before = ManagedEnvironmentManifest.parse(yaml);
      final after = before.set('staging', 'ios_scheme', 'test-lab');
      final newPaths = _iosEnvironmentArtifacts('test-lab');
      final customScheme = _iosScheme('Developer');
      final files = {
        for (final path in newPaths.keys) path: null,
        customScheme: '<Scheme><LaunchAction buildConfiguration="Debug-staging" /></Scheme>',
      };
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          field: 'ios_scheme',
          previous: _nativeArtifacts(before),
          next: _nativeArtifacts(after, project: 'Updated Xcode project'),
          files: files,
          launchers: {customScheme},
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(customScheme)),
      );
      const customTask = '.vscode/custom.json';
      expect(
        () => _plan(
          yaml,
          after,
          'staging',
          field: 'ios_scheme',
          previous: _nativeArtifacts(before),
          next: _nativeArtifacts(after, project: 'Updated Xcode project'),
          files: {
            ...files,
            customTask:
                r'{"tasks":[{"type":"shell","command":"${input:tool}"}]}',
          },
          launchers: {customTask},
          qualifiedNativeTargets: _nativeTargets,
        ),
        throwsA(_refusal(customTask)),
      );
      final plan = _plan(
        yaml,
        after,
        'staging',
        field: 'ios_scheme',
        previous: {
          ..._nativeArtifacts(before),
          _launch: '{"configurations":[{"toolArgs":["--flavor","staging"]}]}',
        },
        next: {
          ..._nativeArtifacts(after, project: 'Updated Xcode project'),
          _launch: '{"configurations":[{"toolArgs":["--flavor","staging"]}]}',
        },
        files: {...files, customScheme: null},
        launchers: {customScheme},
        qualifiedNativeTargets: _nativeTargets,
      );
      expect(
        plan.expectedRemovalSha256.keys,
        unorderedEquals(_iosEnvironmentArtifacts('staging').keys),
      );
      expect(plan.expectedSha256.keys, containsAll(newPaths.keys));
      expect(plan.expectedWitnessSha256, contains(_launch));
    },
  );
}
