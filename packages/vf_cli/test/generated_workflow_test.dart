import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/vf_cli.dart';

const _hosts = {'dev': '127.0.0.1', 'staging': 'localhost', 'prod': '::1'};

void main() {
  final manifest = EnvironmentManifest.defaults(projectName: 'workflow_app');

  test('workflow files are deterministic and use the public settings', () {
    final files = _renderFiles(manifest);
    expect(_renderFiles(manifest), files);
    final launch = _decode(files['.vscode/launch.json']!);
    final configurations = (launch['configurations'] as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(configurations, hasLength(6));

    for (final (index, env) in manifest.environments.indexed) {
      final native = configurations[index * 2];
      final web = configurations[index * 2 + 1];
      final defineFile = '--dart-define-from-file=${env.envFile}';
      final host = _hosts[env.name]!;
      final localOrigin = Uri(scheme: 'http', host: host, port: env.webPort);
      expect(native['toolArgs'], [
        '--flavor',
        env.flavor,
        defineFile,
        '--dart-define=VF_NATIVE_FLAVOR=${env.flavor}',
      ]);
      expect(web['toolArgs'], [
        defineFile,
        '--web-hostname=$host',
        '--web-port=${env.webPort}',
        '--dart-define=VF_WEB_ORIGIN=$localOrigin',
      ]);
      for (final configuration in [native, web]) {
        expect(configuration['args'], isNull);
        expect(configuration['deviceId'], isNull);
        expect(configuration['cwd'], r'${workspaceFolder}');
        expect(configuration['program'], r'${workspaceFolder}/lib/main.dart');
      }
      expect(
        EnvironmentManifest.parseEnvContent(files[env.envFile]!),
        env.toPublicEnvMap(),
      );
    }

    final tasks = _decode(files['.vscode/tasks.json']!);
    final entries = (tasks['tasks'] as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(entries, hasLength(6));
    for (final (index, env) in manifest.environments.indexed) {
      expect(entries[index]['type'], 'process');
      expect(entries[index]['command'], 'vf');
      expect(entries[index]['args'], [
        'run',
        env.name,
        r'--device=${input:vfDevice}',
      ]);
    }
    expect(tasks['inputs'], [containsPair('id', 'vfDevice')]);
  });

  test('IntelliJ environment files include Native and Web options', () {
    final files = _renderFiles(manifest);
    for (final (label, name) in const [
      ('Development', 'dev'),
      ('Staging', 'staging'),
      ('Production', 'prod'),
    ]) {
      final env = manifest.environmentByName(name);
      final xml = files['.run/$label.run.xml']!;
      expect(xml, contains('name="$label (Native)"'));
      expect(xml, contains('name="$label (Web)"'));
      expect(RegExp('name="buildFlavor"').allMatches(xml), hasLength(1));
      expect(xml, contains('name="buildFlavor" value="${env.iosScheme}"'));
      expect(
        xml,
        contains(r'name="filePath" value="$PROJECT_DIR$/lib/main.dart"'),
      );
      expect(xml, contains('--dart-define-from-file=${env.envFile}'));
      expect(
        RegExp('VF_NATIVE_FLAVOR=${env.flavor}').allMatches(xml),
        hasLength(1),
      );
      expect(xml, contains('name="$label (Web)" type="ShConfigurationType"'));
      expect(
        xml,
        contains('name="SCRIPT_TEXT" value="vf run $name --device web-server"'),
      );
      expect(
        xml,
        contains(r'name="SCRIPT_WORKING_DIRECTORY" value="$PROJECT_DIR$"'),
      );
      expect(xml, contains('name="EXECUTE_IN_TERMINAL" value="true"'));
      expect(xml, contains('name="EXECUTE_SCRIPT_FILE" value="false"'));
    }
  });

  for (final version in StarterSourceVersion.values) {
    test(
      'generated ${version.name} starter validates the Flutter flavor',
      () async {
        final sandbox = Directory.systemTemp.createTempSync(
          'vf_starter_flavor_',
        );
        addTearDown(() => sandbox.deleteSync(recursive: true));
        File('${sandbox.path}/starter_config.dart').writeAsStringSync(
          _renderFiles(
            manifest,
            sourceVersion: version,
          )['lib/framework/starter_config.dart']!,
        );
        final probe = File('${sandbox.path}/vf.dart')
          ..writeAsStringSync(_starterFlavorProbe);

        for (final (defines, expected) in [
          (
            ['VF_NATIVE_FLAVOR=InternalQa', 'FLUTTER_APP_FLAVOR=InternalQa'],
            'staging',
          ),
          (
            ['VF_NATIVE_FLAVOR=InternalQa', 'FLUTTER_APP_FLAVOR=staging'],
            'identityMismatch',
          ),
          (['VF_NATIVE_FLAVOR=InternalQa'], 'identityMismatch'),
          (
            ['VF_NATIVE_FLAVOR=', 'FLUTTER_APP_FLAVOR=staging'],
            'identityMismatch',
          ),
          (['FLUTTER_APP_FLAVOR=staging'], 'staging'),
          (['FLUTTER_APP_FLAVOR=prod'], 'identityMismatch'),
          (<String>[], 'staging'),
          (['PROBE_WEB=true', 'VF_NATIVE_FLAVOR=ignored'], 'staging'),
        ]) {
          final result = await Process.run(Platform.resolvedExecutable, [
            '-DVF_ENV=staging',
            for (final define in defines) '-D$define',
            probe.path,
          ]);
          expect(result.exitCode, 0, reason: '${result.stderr}');
          expect(
            (result.stdout as String).trim(),
            expected,
            reason: '$defines',
          );
        }
      },
    );
  }

  test(
    'resolved config keeps missing and explicit Dart defines distinct',
    () async {
      final sandbox = Directory.systemTemp.createTempSync(
        'vf_starter_defines_',
      );
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/starter_config.dart').writeAsStringSync(
        _renderFiles(
          manifest,
          sourceVersion: StarterSourceVersion.resolved,
        )['lib/framework/starter_config.dart']!,
      );
      final probe = File('${sandbox.path}/vf.dart')
        ..writeAsStringSync(_starterFlavorProbe);
      for (final (defines, expected) in [
        (<String>[], 'dev|development|Workflow App DEV|true'),
        (['VF_ENV=prod'], 'prod|production|Workflow App|false'),
        (
          ['VF_APP_NAME=', 'VF_DEBUG_INSPECTION=false'],
          'dev|development||false',
        ),
        (
          ['VF_DEBUG_INSPECTION=malformed'],
          'dev|development|Workflow App DEV|false',
        ),
        (['VF_ENV=unknown'], 'unknownEnvironment'),
        (['VF_ENV='], 'unknownEnvironment'),
      ]) {
        final result = await Process.run(Platform.resolvedExecutable, [
          '-DPROBE_SETTINGS=true',
          for (final define in defines) '-D$define',
          probe.path,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect((result.stdout as String).trim(), expected, reason: '$defines');
      }
    },
  );

  test('Make run recipes require a device and pass it through the shell environment', () {
    final makefile = _renderFiles(manifest)['Makefile']!;
    expect(makefile, contains(r'override DEVICE := $(value DEVICE)'));
    expect(makefile, contains('export DEVICE'));
    expect(makefile, contains('flutter devices --machine'));
    expect(makefile, contains('DEVICE=web-server'));
    expect(makefile, contains(r'--device="$$DEVICE"'));
    expect(makefile, isNot(contains(r'--device="$(DEVICE)"')));
    for (final env in manifest.environments) {
      expect(makefile, contains('run-${env.name}'));
      for (final target in ['apk', 'ios', 'web']) {
        expect(makefile, contains('vf build $target --env=${env.name}'));
      }
    }
  });

  test('malformed or mismatched settings fail before Flutter starts', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_workflow_test_');
    addTearDown(() => sandbox.deleteSync(recursive: true));
    final files = _renderFiles(manifest);
    File('${sandbox.path}/vf.yaml').writeAsStringSync(files['vf.yaml']!);
    final envFile = File('${sandbox.path}/config/.env.staging')
      ..createSync(recursive: true);
    final original = files['config/.env.staging']!;
    for (final (content, correction) in [
      ('$original\ninvalid assignment\n', 'Use a single KEY=VALUE per line'),
      (
        original.replaceFirst('VF_ENV=staging', 'VF_ENV=prod'),
        'Set VF_ENV=staging',
      ),
      (
        original.replaceFirst('https://staging-api.example.com', 'relative'),
        'Set VF_API_URL',
      ),
    ]) {
      envFile.writeAsStringSync(content);
      final errors = StringBuffer();
      final code = await runVf([
        'run',
        'staging',
        '--device',
        'sample-device',
      ], context: _context(sandbox.path, writeError: errors.writeln));
      expect(code, 64);
      expect(errors.toString(), contains(correction));
    }
  });
}

Map<String, Object?> _decode(String source) =>
    jsonDecode(source) as Map<String, Object?>;

CommandContext _context(String path, {void Function(String)? writeError}) =>
    CommandContext(
      workingDirectory: path,
      writeOut: (_) {},
      writeError: writeError ?? (_) {},
      directoryExists: (path) async => Directory(path).existsSync(),
      runProcess:
          (executable, args, {required workingDirectory, required timeout}) =>
              throw StateError(
                'Unexpected child process: $executable ${args.first}',
              ),
    );

Map<String, String> _renderFiles(
  EnvironmentManifest manifest, {
  StarterSourceVersion sourceVersion = StarterSourceVersion.legacy,
}) => {
  for (final write in ProjectGenerator(_context('.')).buildOverlayWrites(
    manifest,
    selection: ModuleSelection(minimal: true),
    sourceVersion: sourceVersion,
    existingPubspec:
        'name: workflow_app\ndependencies:\n  flutter:\n    sdk: flutter\n',
    existingAndroidGradle: 'android {\n    buildTypes {\n    }\n}\n',
    existingAndroidManifest:
        '<manifest><application android:label="App" /></manifest>',
    existingIosInfoPlist: '<key>CFBundleDisplayName</key><string>App</string>',
    existingPbxproj: _xcodeAnchors(),
    hasExistingProfileXcconfig: true,
  ))
    write.relativePath: write.content,
};

// Only the scaffold anchors needed by buildOverlayWrites. The preflight runs
// against a separate project with the actual installed Flutter scaffold.
String _xcodeAnchors() => [
  '/* End PBXFileReference section */',
  '9740EEB11CF90186004384FC /* Flutter */ = {\nchildren = (\n\t\t\t\t);',
  for (final id in [
    '97C147031CF9000F007C117D',
    '249021D3217E4FDB00AE95B9',
    '97C147041CF9000F007C117D',
    '97C147061CF9000F007C117D',
    '249021D4217E4FDB00AE95B9',
    '97C147071CF9000F007C117D',
    '331C8088294A63A400263BE5',
    '331C808A294A63A400263BE5',
    '331C8089294A63A400263BE5',
  ])
    '\t\t$id /* Default */ = {\n\t\t\tname = Default;\n\t\t};',
  '/* End XCBuildConfiguration section */',
  for (final id in [
    '97C146E91CF9000F007C117D',
    '97C147051CF9000F007C117D',
    '331C8087294A63A400263BE5',
  ])
    '$id /* Default configurations */ = {\nbuildConfigurations = (\n\t\t\t);',
].join('\n');

// Runs the entire generated part in a Dart subprocess with compile-time
// platform inputs and substitutes for the Flutter-facing config types.
const _starterFlavorProbe = r'''
part 'starter_config.dart';

const kIsWeb = bool.fromEnvironment('PROBE_WEB');
const appFlavor = String.fromEnvironment('FLUTTER_APP_FLAVOR') != ''
    ? String.fromEnvironment('FLUTTER_APP_FLAVOR')
    : null;
enum VfConfigErrorCodes { identityMismatch, unknownEnvironment }
enum VfPlatformTarget { web }
enum VfEnvironmentRole { development, staging, production }

class VfFailure implements Exception {
  const VfFailure({required this.code, required String operation, required String message});
  final VfConfigErrorCodes code;
}

extension type VfAppConfig._(String selectedEnvironment) {
  VfAppConfig({required String appId, required String selectedEnvironment,
      required VfPlatformIdentity? actualPlatformIdentity,
      required Map<String, VfEnvironmentConfig> environments}) : this._(selectedEnvironment);
}

extension type VfPlatformIdentity._(Uri? webOrigin) {
  VfPlatformIdentity({required VfPlatformTarget target, required Uri? webOrigin}) : this._(webOrigin);
}

extension type VfEnvironmentConfig._(String name) {
  VfEnvironmentConfig({required String name, required VfEnvironmentRole? role, required Uri? apiBaseUrl,
      required String storageNamespace, required bool? inspectionEnabled,
      required bool mcpEnabled, required VfPlatformIdentity? platformIdentity,
      required Map<String, String> values}) : this._(name);
}

void main() {
  try {
    final config = VfStarterConfig.fromEnvironment();
    if (const bool.fromEnvironment('PROBE_SETTINGS')) {
      final VfEnvironmentRole? role = config.role;
      print('${config.environment}|${role?.name}|${config.appName}|${config.inspectionEnabled}');
    } else {
      print(config.toAppConfig().selectedEnvironment);
    }
  } on VfFailure catch (failure) {
    print(failure.code.name);
  }
}
''';
