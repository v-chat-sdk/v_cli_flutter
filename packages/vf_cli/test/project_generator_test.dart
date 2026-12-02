import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/generated_file_transaction.dart';
import 'package:vf_cli/src/project/project_generator.dart'
    show patchAndroidManifest;
import 'package:vf_cli/vf_cli.dart';

void main() {
  for (final sameDestination in [false, true]) {
    test(
      sameDestination
          ? 'concurrent creates cannot replace the same destination'
          : 'concurrent creates can publish to distinct sibling destinations',
      () async {
        final root = Directory.systemTemp.createTempSync('vf_parallel_create_');
        addTearDown(() => root.deleteSync(recursive: true));
        final stages = <String>{};
        final bothStaged = Completer<void>();

        Future<Object> publish(String name, String source) async {
          try {
            final published = await GeneratedFileTransaction.publishNewProject(
              parent: root.path,
              name: name,
              preflight: () async {},
              materialize: (stage) async {
                stages.add(stage);
                if (stages.length == 2) bothStaged.complete();
                await bothStaged.future.timeout(const Duration(seconds: 3));
                File('$stage/source.txt').writeAsStringSync(source);
                return source;
              },
            );
            return published.result;
          } on TransactionException catch (error) {
            return error;
          }
        }

        final secondName = sameDestination ? 'first' : 'second';
        final results = await Future.wait([
          publish('first', 'first source'),
          publish(secondName, 'second source'),
        ]);
        if (sameDestination) {
          final winner = results.whereType<String>().single;
          expect(results.whereType<TransactionException>(), hasLength(1));
          expect(
            File('${root.path}/first/source.txt').readAsStringSync(),
            winner,
          );
        } else {
          expect(results, ['first source', 'second source']);
          expect(
            File('${root.path}/first/source.txt').readAsStringSync(),
            'first source',
          );
          expect(
            File('${root.path}/second/source.txt').readAsStringSync(),
            'second source',
          );
        }
        expect(
          root.listSync().map(
            (entry) =>
                entry.uri.pathSegments.where((part) => part.isNotEmpty).last,
          ),
          unorderedEquals({'first', secondName}),
        );
      },
      skip: Abi.current() != Abi.macosArm64,
    );
  }

  test('create delegates to flutter create --no-pub, preserves Flutter scaffold and sentinels, and writes thin overlay', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_create_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    final invocations = <(String, List<String>, String)>[];
    final result = await _runCreate(
      ['vf_acceptance', '--minimal', '--json'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            invocations.add((executable, arguments, workingDirectory));
            _writeFakeFlutterScaffold(arguments.last);
            return (exitCode: 0, stdout: 'All done!', stderr: '');
          },
    );

    expect(result.exitCode, 0, reason: result.stderr);
    expect(result.stderr, isEmpty);
    expect(invocations, hasLength(1));
    final (executable, args, cwd) = invocations.single;
    final start = args.indexOf('--no-version-check');
    if (start == 0) {
      expect(File(executable).uri.pathSegments.last, 'flutter');
    } else {
      expect(File(executable).uri.pathSegments.last, anyOf('dart', 'dart.exe'));
      expect(args.take(start), [
        startsWith('--packages='),
        endsWith('flutter_tools.snapshot'),
      ]);
    }
    expect(cwd, sandbox.path);
    expect(args.skip(start).take(args.length - start - 1), [
      '--no-version-check',
      'create',
      '--no-pub',
      '--offline',
      '--platforms=android,ios,web',
      '--org',
      'com.example',
      '--project-name',
      'vf_acceptance',
    ]);
    final stage = Directory(args.last);
    expect(
      stage.uri.pathSegments.where((segment) => segment.isNotEmpty).last,
      'vf_acceptance',
    );
    expect(stage.parent.path, contains('.vf-create-'));
    expect(
      stage.parent.parent.resolveSymbolicLinksSync(),
      sandbox.resolveSymbolicLinksSync(),
    );
    expect(stage.parent.existsSync(), isFalse);

    final payload = jsonDecode(result.stdout) as Map<String, dynamic>;
    expect(payload['schemaVersion'], 1);
    expect(payload['status'], 'ok');
    expect(payload['projectName'], 'vf_acceptance');
    expect(payload['minimal'], isTrue);
    expect(payload['platforms'], ['android', 'ios', 'web']);
    expect(payload['environments'], ['dev', 'staging', 'prod']);
    expect(payload['plan']['dependencyIntents']['v_platform'], '^4.0.0');

    final writtenFiles = (payload['generatedFiles'] as List<dynamic>)
        .cast<String>();
    expect(writtenFiles, contains('pubspec.yaml'));
    expect(writtenFiles, isNot(contains('ios/Flutter/Debug.xcconfig')));
    expect(writtenFiles, isNot(contains('ios/Flutter/Release.xcconfig')));
    expect(
      writtenFiles,
      isNot(contains('ios/Runner.xcworkspace/contents.xcworkspacedata')),
    );
    expect(writtenFiles, contains('ios/Flutter/Profile.xcconfig'));

    final projectDir = Directory(
      '${sandbox.path}${Platform.pathSeparator}vf_acceptance',
    );
    const expectedOverlayFiles = [
      'lib/main.dart',
      'lib/framework/vf.dart',
      'lib/framework/starter_config.dart',
      'vf.yaml',
      'config/.env.dev',
      'config/.env.staging',
      'config/.env.prod',
      'config/.env.example',
      'android/app/build.gradle.kts',
      'android/app/src/main/AndroidManifest.xml',
      'ios/Runner/Info.plist',
      'ios/Runner.xcodeproj/project.pbxproj',
      'ios/Runner.xcodeproj/xcshareddata/xcschemes/dev.xcscheme',
      'ios/Runner.xcodeproj/xcshareddata/xcschemes/staging.xcscheme',
      'ios/Runner.xcodeproj/xcshareddata/xcschemes/prod.xcscheme',
      'ios/Flutter/Profile.xcconfig',
      'ios/Flutter/Debug-dev.xcconfig',
      'ios/Flutter/Profile-dev.xcconfig',
      'ios/Flutter/Release-dev.xcconfig',
      'ios/Flutter/Debug-staging.xcconfig',
      'ios/Flutter/Profile-staging.xcconfig',
      'ios/Flutter/Release-staging.xcconfig',
      'ios/Flutter/Debug-prod.xcconfig',
      'ios/Flutter/Profile-prod.xcconfig',
      'ios/Flutter/Release-prod.xcconfig',
      '.vscode/launch.json',
      '.vscode/tasks.json',
      '.run/Development.run.xml',
      '.run/Staging.run.xml',
      '.run/Production.run.xml',
      'Makefile',
      'AGENTS.md',
      '.gitignore',
    ];
    for (final relativePath in expectedOverlayFiles) {
      expect(
        File('${projectDir.path}/$relativePath').existsSync(),
        isTrue,
        reason: 'Missing overlay file $relativePath',
      );
    }

    // Keep the scaffold and add the selected dependency and offline Web font.
    expect(
      File('${projectDir.path}/pubspec.yaml').readAsStringSync(),
      '${_sentinelPubspec.replaceFirst('dependencies:\n', 'dependencies:\n  vf_flutter: ^0.1.0-dev.1\n  v_platform: ^4.0.0\n')}flutter:\n'
      '  fonts:\n'
      '    - family: Roboto\n'
      '      fonts:\n'
      '        - asset: packages/vf_flutter/starter_fonts/Roboto-Regular.ttf\n'
      '        - asset: packages/vf_flutter/starter_fonts/Roboto-Bold.ttf\n'
      '          weight: 700\n',
    );

    // Flutter-owned base xcconfigs and Runner.xcworkspace are preserved untouched.
    expect(
      File('${projectDir.path}/ios/Flutter/Debug.xcconfig').readAsStringSync(),
      _sentinelDebugXcconfig,
    );
    expect(
      File('${projectDir.path}/ios/Flutter/Release.xcconfig')
          .readAsStringSync(),
      _sentinelReleaseXcconfig,
    );
    expect(
      File('${projectDir.path}/ios/Runner.xcworkspace/contents.xcworkspacedata')
          .readAsStringSync(),
      _sentinelXcworkspace,
    );

    // Android Gradle preserves plugins, SDK, signing, DSL, and sentinels while injecting flavors.
    final gradle = File('${projectDir.path}/android/app/build.gradle.kts')
        .readAsStringSync();
    expect(gradle, contains('id("org.example.sentinel-plugin")'));
    expect(gradle, contains('// SENTINEL_ANDROID_GRADLE_HEADER'));
    expect(gradle, contains('compileSdk = 36'));
    expect(gradle, contains('signingConfigs.getByName("sentinelSigning")'));
    expect(gradle, contains('// SENTINEL_ANDROID_GRADLE_FOOTER'));
    expect(gradle, contains('flavorDimensions += "environment"'));
    expect(gradle, contains('create("dev")'));
    expect(gradle, contains('create("staging")'));
    expect(gradle, contains('create("prod")'));
    expect(gradle, contains('com.example.vf_acceptance.dev'));
    expect(gradle, contains('com.example.vf_acceptance.staging'));
    expect(gradle, contains('com.example.vf_acceptance'));

    // Android manifest and iOS Info.plist wire display name while preserving sentinels.
    final manifest = File(
      '${projectDir.path}/android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(manifest, contains('<!-- SENTINEL_ANDROID_MANIFEST -->'));
    expect(manifest, contains(r'android:label="${appName}"'));
    expect(gradle, isNot(contains('resValue(')));

    final infoPlist = File('${projectDir.path}/ios/Runner/Info.plist')
        .readAsStringSync();
    expect(infoPlist, contains('<key>SentinelPlistKey</key>'));
    expect(infoPlist, contains(r'<string>$(APP_DISPLAY_NAME)</string>'));

    // iOS pbxproj preserves original settings/sentinels and adds env configurations.
    final pbxproj = File(
      '${projectDir.path}/ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(pbxproj, contains('SENTINEL_XCODE_SETTING = YES;'));
    expect(pbxproj, contains('DEVELOPMENT_TEAM = SENTINELTEAM;'));
    expect(
      pbxproj,
      contains('AF0100000000000000000001 /* Profile.xcconfig */'),
    );
    for (final env in ['dev', 'staging', 'prod']) {
      expect(pbxproj, contains('Debug-$env'));
      expect(pbxproj, contains('Profile-$env'));
      expect(pbxproj, contains('Release-$env'));
    }

    // Starter Dart files match expected structure and formatting.
    final mainDart = File('${projectDir.path}/lib/main.dart')
        .readAsStringSync();
    expect(mainDart, isNot(contains('inspection_probe')));
    expect(mainDart, isNot(contains('acceptance_flow')));
    expect(mainDart, contains("import 'framework/vf.dart';"));
    final facade = File('${projectDir.path}/lib/framework/vf.dart')
        .readAsStringSync();
    expect(facade, contains("part 'starter_config.dart';"));
    expect(facade, contains('return VfFlutterBootstrap.start('));
    expect(facade, isNot(contains("package:v_cli_flutter/")));
    final starterConfig = File(
      '${projectDir.path}/lib/framework/starter_config.dart',
    ).readAsStringSync();
    expect(starterConfig, contains("String.fromEnvironment('VF_LOG_LEVEL')"));
    expect(starterConfig, contains('VfAppConfig toAppConfig()'));
    expect(manifest, isNot(contains('android.permission.INTERNET')));
  });

  test(
    'normal create binds managed routing and provider facts to starter bytes',
    () async {
      final sandbox = Directory.systemTemp.createTempSync(
        'vf_managed_starter_',
      );
      addTearDown(() => sandbox.deleteSync(recursive: true));

      for (final (name, options, composition, providers) in [
        (
          'vf_acceptance',
          <String>[],
          'full',
          {
            'state': 'state',
            'navigation': 'router',
            'navigation.flutter_mount': 'router',
            'http': 'http',
            'storage.preferences': 'storage.preferences',
            'storage.native_secure': 'storage.native_secure',
            'cache': 'cache',
            'localization': 'i18n',
          },
        ),
        (
          'custom_app',
          ['--include=state,router'],
          'custom',
          {
            'state': 'state',
            'navigation': 'router',
            'navigation.flutter_mount': 'router',
          },
        ),
        ('minimal_app', ['--minimal'], 'minimal', <String, String>{}),
      ]) {
        final preview = await _runCreate(
          [name, ...options, '--dry-run', '--json'],
          workingDirectory: sandbox.path,
          runProcess: (_, _, {required workingDirectory, required timeout}) =>
              fail('Preview must not launch Flutter.'),
        );
        expect(preview.exitCode, 0, reason: preview.stderr);
        expect(
          Directory.fromUri(sandbox.uri.resolve('$name/')).existsSync(),
          isFalse,
        );
        final plannedFiles =
            (jsonDecode(preview.stdout) as Map)['generatedFiles'] as List;
        expect(plannedFiles, contains('vf.selection.json'));

        final create = await _runCreate(
          [name, ...options, '--json'],
          workingDirectory: sandbox.path,
          runProcess:
              (
                _,
                arguments, {
                required workingDirectory,
                required timeout,
              }) async {
                _writeFakeFlutterScaffold(arguments.last);
                return (exitCode: 0, stdout: '', stderr: '');
              },
        );
        expect(create.exitCode, 0, reason: create.stderr);
        final root = sandbox.uri.resolve('$name/');
        File file(String path) => File.fromUri(root.resolve(path));
        final selection = jsonDecode(
          file('vf.selection.json').readAsStringSync(),
        ) as Map<String, Object?>;
        expect(selection['schemaVersion'], 1);
        expect(selection['template'], 'vf.feature_first');
        expect(selection['projectName'], name);
        expect(selection['composition'], composition);
        expect(selection['providers'], providers);
        expect(selection['targets'], ['android', 'ios', 'web']);
        expect(selection['starterSha256'], {
          for (final path in [
            'lib/main.dart',
            'lib/framework/vf.dart',
            'lib/framework/starter_config.dart',
            'lib/framework/app_preferences_support.dart',
          ])
            path: sha256.convert(file(path).readAsBytesSync()).toString(),
        });

        const aggregatePath = 'lib/framework/generated_routes.dart';
        final hasRouter = providers.containsKey('navigation');
        expect(plannedFiles.contains(aggregatePath), hasRouter);
        expect(file(aggregatePath).existsSync(), hasRouter);
        final facade = file('lib/framework/vf.dart').readAsStringSync();
        expect(facade.contains("import 'generated_routes.dart';"), hasRouter);
        expect(facade.contains('...vfGeneratedRoutes(),'), hasRouter);
        if (hasRouter) {
          expect(facade, contains("name: 'home'"));
          final aggregate = file(aggregatePath).readAsStringSync();
          expect(
            aggregate,
            contains('List<VfRouteDefinition> vfGeneratedRoutes() => [];'),
          );
        }
        expect(
          file('lib/main.dart').readAsStringSync(),
          contains('Widget createApp({'),
        );
      }
    },
  );

  test(
    'adds a single active INTERNET permission and preserves Android comments',
    () {
      const permission =
          '<uses-permission android:name="android.permission.INTERNET"/>';
      const source =
          '<manifest>\r\n    <!-- $permission -->\r\n'
          '    <application android:label="starter"/>\r\n</manifest>';
      final expected = source
          .replaceFirst('<manifest>', '<manifest>\r\n    $permission')
          .replaceFirst('"starter"', r'"${appName}"');
      expect(patchAndroidManifest(source, http: true), expected);
      expect(patchAndroidManifest(expected, http: true), expected);
    },
  );

  for (final (args, mode, packages, modules) in [
    (
      <String>[],
      'full',
      ['v_cli_flutter'],
      ['state', 'router', 'http', 'storage', 'cache', 'i18n'],
    ),
    (
      ['--exclude=http,router'],
      'custom',
      [
        'vf_flutter',
        'vf_contracts',
        'vf_state',
        'vf_storage',
        'vf_cache',
        'vf_i18n',
      ],
      ['state', 'storage', 'cache', 'i18n'],
    ),
    (
      ['--minimal', '--include=http,router'],
      'custom',
      ['vf_flutter', 'vf_router', 'vf_dio'],
      ['router', 'http'],
    ),
    (
      ['--include=storage.native_secure'],
      'custom',
      ['vf_flutter', 'vf_contracts', 'vf_storage'],
      ['storage.native_secure'],
    ),
  ]) {
    test(
      'one selection generates dependencies, facade and registrations for $args',
      () async {
        final sandbox = Directory.systemTemp.createTempSync('vf_p51b_');
        addTearDown(() => sandbox.deleteSync(recursive: true));
        final result = await _runCreate(
          ['probe', ...args],
          workingDirectory: sandbox.path,
          runProcess:
              (_, args, {required workingDirectory, required timeout}) async {
                _writeFakeFlutterScaffold(args.last);
                return (exitCode: 0, stdout: '', stderr: '');
              },
        );
        expect(result.exitCode, 0, reason: result.stderr);
        String read(String path) =>
            File('${sandbox.path}/probe/$path').readAsStringSync();
        final facade = read('lib/framework/vf.dart');
        final pubspec = read('pubspec.yaml');
        final app = read('vf.yaml');
        expect(pubspec, contains('  v_platform: ^4.0.0\n'));
        expect(read('AGENTS.md'), contains('`VPlatformFile`'));
        expect(read('AGENTS.md'), contains('`VPlatformImageBuilder`'));
        expect(
          app,
          contains('  composition: $mode\n  modules: [${modules.join(', ')}]'),
        );
        expect(read('lib/main.dart'), contains('settings: config'));
        expect(
          read('lib/main.dart'),
          contains(
            'additionalModules: [AppPreferences.module(), ...additionalModules]',
          ),
        );

        for (final package in packages) {
          expect(pubspec, contains('  $package: ^0.1.0-dev.1\n'));
          expect(facade, contains("export 'package:$package/$package.dart'"));
        }
        if (mode == 'full') {
          expect(facade, contains('VfFullApp.start('));
          expect(facade, contains('VfOfficialModuleSet('));
        } else {
          expect(facade, isNot(contains('v_cli_flutter')));
          const factories = {
            'state': 'VfStateModule',
            'router': 'VfRouterModule',
            'http': 'VfHttpModule',
            'storage.preferences': 'VfPreferencesModule',
            'storage.native_secure': 'VfSecureStorageModule',
            'cache': 'VfCacheModule',
            'i18n': 'VfLocalizationModule',
          };
          for (final MapEntry(key: name, value: factory) in factories.entries) {
            final storage = name.startsWith('storage.');
            final selected =
                modules.contains(name) ||
                (storage && modules.contains('storage'));
            final package = storage ? 'vf_storage' : 'vf_$name';
            expect(
              facade.contains('$factory.declare('),
              selected,
              reason: factory,
            );
            expect(pubspec.contains('  $package:'), packages.contains(package));
            expect(
              facade.contains('package:$package/'),
              packages.contains(package),
            );
          }
          final secure =
              modules.contains('storage') ||
              modules.contains('storage.native_secure');
          expect(
            facade.contains('validated.target == VfTarget.android'),
            secure,
          );
          expect(facade.contains('validated.target == VfTarget.ios'), secure);
        }
        expect(facade, isNot(contains('VfRegistration<')));
        expect(facade, isNot(contains('package:v_platform/')));
        final main = read('lib/main.dart');
        final selection = jsonDecode(read('vf.selection.json')) as Map;
        expect(selection['starterSourceVersion'], 5);
        expect(main, contains('eventSinks: eventSinks'));
        expect(facade, contains('logSinks: config.consoleLogging'));
        expect(facade, contains('config.eventExportEnabled ? eventSinks'));
        final starterConfig = read('lib/framework/starter_config.dart');
        expect(starterConfig, contains('role != VfEnvironmentRole.production'));
        expect(
          starterConfig,
          contains("bool.fromEnvironment('VF_LOG_EXPORT')"),
        );
        expect(
          read('test/support/app_test_harness.dart'),
          contains('withTestApp'),
        );
        expect(read('lib/utils/app_theme.dart'), contains('Brightness.dark'));
        expect(
          read('lib/utils/app_preferences.dart'),
          contains('setThemeMode'),
        );
        expect(main, contains('themeMode: preferences.themeMode'));
        expect(
          main.contains('locale: preferences.locale'),
          modules.contains('i18n'),
        );
        expect(
          (selection['starterSha256'] as Map).keys,
          everyElement(isNot(startsWith('lib/utils/'))),
        );
        expect(main, isNot(contains('late ')));
        expect(main, isNot(contains('final VfStarterConfig?')));
        expect(
          main.contains('MaterialApp.router('),
          modules.contains('router'),
        );
        expect(main.contains('MaterialApp('), !modules.contains('router'));
        expect(
          main.contains('VfFlutterCapabilities.routerMount'),
          modules.contains('router'),
        );
        expect(main, isNot(contains('as VfGoRouterAdapter')));
        expect(
          main.contains('VfLocalizationModule.resolveMount('),
          modules.contains('i18n'),
        );
        expect(read('test/widget_test.dart'), contains('withTestApp(tester'));
        final config = read('lib/framework/starter_config.dart');
        expect(config, contains('final VfEnvironmentRole role;'));
        expect(config, contains('final bool inspectionEnabled;'));
        expect(config, isNot(contains('role ??')));
        for (final role in ['development', 'staging', 'production']) {
          expect(config, contains('role: VfEnvironmentRole.$role,'));
        }
        final manifest = read('android/app/src/main/AndroidManifest.xml');
        expect(
          manifest.contains('android.permission.INTERNET'),
          modules.contains('http'),
        );
        expect(manifest, isNot(contains('usesCleartextTraffic')));
        final format = await Process.run(Platform.resolvedExecutable, [
          'format',
          '--output=none',
          '--set-exit-if-changed',
          'lib',
        ], workingDirectory: '${sandbox.path}/probe');
        expect(format.exitCode, 0, reason: format.stdout.toString());
      },
    );
  }

  test('preserves existing ios/Flutter/Profile.xcconfig when already provided by Flutter', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_profile_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    const sentinelProfile =
        '#include "Generated.xcconfig"\n// SENTINEL_PROFILE_XCCONFIG\n';
    final result = await _runCreate(
      ['profile_preserved', '--json'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            _writeFakeFlutterScaffold(
              arguments.last,
              existingProfileXcconfig: sentinelProfile,
            );
            return (exitCode: 0, stdout: 'All done!', stderr: '');
          },
    );

    expect(result.exitCode, 0, reason: result.stderr);
    final payload = jsonDecode(result.stdout) as Map<String, dynamic>;
    final writtenFiles = (payload['generatedFiles'] as List<dynamic>)
        .cast<String>();
    expect(writtenFiles, isNot(contains('ios/Flutter/Profile.xcconfig')));
    final projectDir = Directory(
      '${sandbox.path}${Platform.pathSeparator}profile_preserved',
    );
    expect(
      File('${projectDir.path}/ios/Flutter/Profile.xcconfig')
          .readAsStringSync(),
      sentinelProfile,
    );
    final pbxproj = File(
      '${projectDir.path}/ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(pbxproj, isNot(contains('AF0100000000000000000001')));
  });

  test('fails clearly and cleans up when Android Gradle anchor is missing or ambiguous', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_gradle_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    final missingAnchor = await _runCreate(
      ['missing_gradle_anchor'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            _writeFakeFlutterScaffold(
              arguments.last,
              androidGradle: 'android {\n    compileSdk = 36\n}\n',
            );
            return (exitCode: 0, stdout: '', stderr: '');
          },
    );
    expect(missingAnchor.exitCode, 1);
    expect(missingAnchor.stderr, contains('missing "buildTypes {" anchor'));
    expect(
      Directory('${sandbox.path}${Platform.pathSeparator}missing_gradle_anchor')
          .existsSync(),
      isFalse,
    );

    final ambiguousAnchor = await _runCreate(
      ['ambiguous_gradle_anchor'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            _writeFakeFlutterScaffold(
              arguments.last,
              androidGradle: '''
android {
    buildTypes {
        debug {}
    }
    buildTypes {
        release {}
    }
}
''',
            );
            return (exitCode: 0, stdout: '', stderr: '');
          },
    );
    expect(ambiguousAnchor.exitCode, 1);
    expect(ambiguousAnchor.stderr, contains('ambiguous "buildTypes {" anchor'));
    expect(
      Directory(
        '${sandbox.path}${Platform.pathSeparator}ambiguous_gradle_anchor',
      ).existsSync(),
      isFalse,
    );
  });

  test('fails clearly and cleans up when iOS pbxproj is missing or has broken/ambiguous anchors', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_pbx_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    final missingPbx = await _runCreate(
      ['missing_pbx'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            _writeFakeFlutterScaffold(arguments.last, includePbxproj: false);
            return (exitCode: 0, stdout: '', stderr: '');
          },
    );
    expect(missingPbx.exitCode, 1);
    expect(missingPbx.stderr, contains('ios/Runner.xcodeproj/project.pbxproj'));
    expect(
      Directory('${sandbox.path}${Platform.pathSeparator}missing_pbx')
          .existsSync(),
      isFalse,
    );

    final ambiguousPbx = await _runCreate(
      ['ambiguous_pbx'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            _writeFakeFlutterScaffold(
              arguments.last,
              pbxproj:
                  '$_minimalPbxproj\n/* End XCBuildConfiguration section */\n',
            );
            return (exitCode: 0, stdout: '', stderr: '');
          },
    );
    expect(ambiguousPbx.exitCode, 1);
    expect(
      ambiguousPbx.stderr,
      contains('ambiguous "/* End XCBuildConfiguration section */" anchor'),
    );
    expect(
      Directory('${sandbox.path}${Platform.pathSeparator}ambiguous_pbx')
          .existsSync(),
      isFalse,
    );
  });

  test('generated starter Dart files are formatter-clean across multiple project names', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_fmt_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    for (final projectName in const [
      'app',
      'vf_acceptance',
      'very_long_enterprise_flutter_app',
    ]) {
      final result = await _runCreate(
        [projectName],
        workingDirectory: sandbox.path,
        runProcess:
            (
              executable,
              arguments, {
              required workingDirectory,
              required timeout,
            }) async {
              _writeFakeFlutterScaffold(arguments.last);
              return (exitCode: 0, stdout: '', stderr: '');
            },
      );
      expect(result.exitCode, 0, reason: result.stderr);

      final projectPath =
          '${sandbox.path}${Platform.pathSeparator}$projectName';
      final formatCheck = await Process.run(
        Platform.resolvedExecutable,
        const [
          'format',
          '--output=none',
          '--set-exit-if-changed',
          'lib/main.dart',
          'lib/framework/vf.dart',
          'lib/framework/starter_config.dart',
        ],
        workingDirectory: projectPath,
        runInShell: false,
      );
      expect(
        formatCheck.exitCode,
        0,
        reason:
            'Starter files for "$projectName" were not formatter-clean:\n'
            '${formatCheck.stdout}\n${formatCheck.stderr}',
      );
    }
  });

  test(
    'real installed flutter create scaffold works end-to-end with thin overlay',
    () async {
      final sandbox = Directory.systemTemp.createTempSync('vf_p51a_real_');
      addTearDown(() => sandbox.deleteSync(recursive: true));

      final result = await _runCreate(
        ['vf_real_probe', '--minimal', '--json'],
        workingDirectory: sandbox.path,
        runProcess: runProcess,
      );

      expect(result.exitCode, 0, reason: result.stderr);
      final payload = jsonDecode(result.stdout) as Map<String, dynamic>;
      expect(payload['status'], 'ok');
      final writtenFiles = (payload['generatedFiles'] as List<dynamic>)
          .cast<String>();
      expect(writtenFiles, contains('pubspec.yaml'));
      expect(writtenFiles, isNot(contains('ios/Flutter/Debug.xcconfig')));
      expect(writtenFiles, isNot(contains('ios/Flutter/Release.xcconfig')));
      expect(
        writtenFiles,
        isNot(contains('ios/Runner.xcworkspace/contents.xcworkspacedata')),
      );

      final projectPath =
          '${sandbox.path}${Platform.pathSeparator}vf_real_probe';
      final pubspec = File('$projectPath/pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('name: vf_real_probe'));
      expect(pubspec, contains('material_ui:'));
      expect(
        pubspec,
        contains('# The following defines the version and build number'),
      );

      final gradle = File('$projectPath/android/app/build.gradle.kts')
          .readAsStringSync();
      expect(gradle, contains('id("dev.flutter.flutter-gradle-plugin")'));
      expect(gradle, contains('flavorDimensions += "environment"'));
      expect(gradle, contains('create("dev")'));
      expect(gradle, contains('create("staging")'));
      expect(gradle, contains('create("prod")'));

      final formatCheck = await Process.run(
        Platform.resolvedExecutable,
        const ['format', '--output=none', '--set-exit-if-changed', 'lib'],
        workingDirectory: projectPath,
        runInShell: false,
      );
      expect(
        formatCheck.exitCode,
        0,
        reason:
            'Generated lib/ is not formatter-clean:\n'
            '${formatCheck.stdout}\n${formatCheck.stderr}',
      );
    },
  );

  test(
    'actual fresh Flutter starter seed supports an inert connected preview',
    () async {
      final sandbox = Directory.systemTemp.createTempSync('vf_real_seed_');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final result = await _runCreate(
        ['vf_real_seed', '--json'],
        workingDirectory: sandbox.path,
        runProcess: runProcess,
      );
      expect(result.exitCode, 0, reason: result.stderr);

      final project = Directory.fromUri(sandbox.uri.resolve('vf_real_seed/'));
      final lock = File.fromUri(project.uri.resolve('pubspec.lock'));
      final marker = File.fromUri(
        project.uri.resolve('.dart_tool/package_config.json'),
      );
      final graph = File.fromUri(
        project.uri.resolve('.dart_tool/package_graph.json'),
      );
      expect(marker.existsSync(), isFalse);
      expect(graph.existsSync(), isFalse);
      final lockBytes = lock.readAsBytesSync();
      final lockHash = sha256.convert(lockBytes).toString();
      expect(
        lockHash,
        '1daf9c499f5737a438d3c3bb4ff51984a64bbbcb5a9c6c9958ec28e6069a9b48',
      );

      Future<({int code, Map<String, Object?> document})> preview() async {
        final stdout = StringBuffer();
        final code = await runVf(
          ['generate', 'page', 'products', '--dry-run', '--json'],
          context: CommandContext(
            workingDirectory: project.path,
            writeOut: stdout.writeln,
            writeError: (error) => fail(error),
            directoryExists: (path) => Directory(path).exists(),
            runProcess: (_, _, {required workingDirectory, required timeout}) =>
                fail('An inert preview must not invoke a process.'),
          ),
        );
        return (
          code: code,
          document: jsonDecode(stdout.toString()) as Map<String, Object?>,
        );
      }

      final fresh = await preview();
      expect(fresh.code, 0, reason: fresh.document.toString());
      expect(lock.readAsBytesSync(), lockBytes);
      expect(marker.existsSync(), isFalse);
      expect(graph.existsSync(), isFalse);

      marker.createSync(recursive: true);
      marker.writeAsStringSync('{"configVersion":2,"packages":[]}');
      final masked = await preview();
      expect(masked.code, isNonZero);
      expect(masked.document['message'], contains('pubspec.lock'));
      expect(lock.readAsBytesSync(), lockBytes);
    },
  );

  test(
    'dry-run validates inputs without invoking flutter or writing files',
    () async {
      final sandbox = Directory.systemTemp.createTempSync('vf_p51a_dry_');
      addTearDown(() => sandbox.deleteSync(recursive: true));

      final result = await _runCreate(
        ['sample_app', '--dry-run', '--json'],
        workingDirectory: sandbox.path,
        runProcess:
            (
              executable,
              arguments, {
              required workingDirectory,
              required timeout,
            }) {
              fail('dry-run must not invoke external tools');
            },
      );

      expect(result.exitCode, 0, reason: result.stderr);
      final payload = jsonDecode(result.stdout) as Map<String, dynamic>;
      expect(payload['dryRun'], isTrue);
      final planned = (payload['generatedFiles'] as List<dynamic>)
          .cast<String>();
      expect(planned, contains('pubspec.yaml'));
      expect(planned, isNot(contains('ios/Flutter/Debug.xcconfig')));
      expect(planned, isNot(contains('ios/Flutter/Release.xcconfig')));
      expect(
        planned,
        isNot(contains('ios/Runner.xcworkspace/contents.xcworkspacedata')),
      );
      expect(planned, contains('android/app/build.gradle.kts'));
      expect(planned, contains('ios/Runner.xcodeproj/project.pbxproj'));
      expect(
        Directory('${sandbox.path}${Platform.pathSeparator}sample_app')
            .existsSync(),
        isFalse,
      );
    },
  );

  test('refuses to overwrite an existing non-empty target directory', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_conflict_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    final existing = Directory(
      '${sandbox.path}${Platform.pathSeparator}existing_app',
    )..createSync(recursive: true);
    final sentinel = File('${existing.path}${Platform.pathSeparator}README.md')
      ..writeAsStringSync('user content\n');

    final result = await _runCreate(
      ['existing_app'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) {
            fail('conflict check must fail before invoking flutter');
          },
    );

    expect(result.exitCode, 1);
    expect(result.stderr, contains('already exists'));
    expect(sentinel.readAsStringSync(), 'user content\n');
  });

  test(
    'rejects invalid package names and path traversal before execution',
    () async {
      final sandbox = Directory.systemTemp.createTempSync('vf_p51a_invalid_');
      addTearDown(() => sandbox.deleteSync(recursive: true));

      final result = await _runCreate(
        ['../escaped_app'],
        workingDirectory: sandbox.path,
        runProcess:
            (
              executable,
              arguments, {
              required workingDirectory,
              required timeout,
            }) {
              fail('invalid project name must fail before invoking flutter');
            },
      );

      expect(result.exitCode, 64);
      expect(result.stdout, isEmpty);
      expect(result.stderr, isNotEmpty);
    },
  );

  test('transaction rejects unsafe paths, symlinks, conflicts, and rolls back on failure', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_tx_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    expect(
      () =>
          GeneratedFileTransaction.normalizeSafeRelativePath('../outside.txt'),
      throwsArgumentError,
    );
    expect(
      () => GeneratedFileTransaction.normalizeSafeRelativePath('/abs/path.txt'),
      throwsArgumentError,
    );

    final preExisting = File('${sandbox.path}/keep.txt')
      ..writeAsStringSync('original\n');
    final conflictTx = GeneratedFileTransaction(rootDirectory: sandbox.path);
    await expectLater(
      conflictTx.apply(const [
        PlannedFileWrite(relativePath: 'keep.txt', content: 'changed\n'),
      ]),
      throwsA(isA<TransactionException>()),
    );
    expect(preExisting.readAsStringSync(), 'original\n');

    var writesAttempted = 0;
    final rollbackTx = GeneratedFileTransaction(
      rootDirectory: sandbox.path,
      writeFile: (file, content) async {
        writesAttempted++;
        if (writesAttempted == 3) {
          throw const FileSystemException('Simulated disk full');
        }
        await file.writeAsString(content);
      },
    );

    await expectLater(
      rollbackTx.apply(const [
        PlannedFileWrite(
          relativePath: 'keep.txt',
          content: 'mutated\n',
          allowOverwrite: true,
        ),
        PlannedFileWrite(relativePath: 'nested/new_file.txt', content: 'new\n'),
        PlannedFileWrite(
          relativePath: 'nested/fail_file.txt',
          content: 'boom\n',
        ),
      ]),
      throwsA(
        isA<TransactionException>().having(
          (e) => e.rolledBack,
          'rolledBack',
          isTrue,
        ),
      ),
    );
    expect(preExisting.readAsStringSync(), 'original\n');
    expect(File('${sandbox.path}/nested/new_file.txt').existsSync(), isFalse);
    expect(Directory('${sandbox.path}/nested').existsSync(), isFalse);
  });

  test(
    'transaction rejects symbolic link targets without mutating target',
    () async {
      final sandbox = Directory.systemTemp.createTempSync('vf_p51a_link_');
      final outside = Directory.systemTemp.createTempSync('vf_p51a_outside_');
      addTearDown(() {
        sandbox.deleteSync(recursive: true);
        outside.deleteSync(recursive: true);
      });

      final outsideFile = File('${outside.path}/secret.txt')
        ..writeAsStringSync('untouched\n');
      Link('${sandbox.path}/linked.txt').createSync(outsideFile.path);

      final tx = GeneratedFileTransaction(rootDirectory: sandbox.path);
      await expectLater(
        tx.apply(const [
          PlannedFileWrite(
            relativePath: 'linked.txt',
            content: 'overwritten\n',
            allowOverwrite: true,
          ),
        ]),
        throwsA(isA<TransactionException>()),
      );
      expect(outsideFile.readAsStringSync(), 'untouched\n');
    },
  );

  test('flutter create failure cleans up newly created directory', () async {
    final sandbox = Directory.systemTemp.createTempSync('vf_p51a_fail_');
    addTearDown(() => sandbox.deleteSync(recursive: true));

    final result = await _runCreate(
      ['broken_app'],
      workingDirectory: sandbox.path,
      runProcess:
          (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) async {
            Directory(arguments.last).createSync(recursive: true);
            return (exitCode: 2, stdout: '', stderr: 'flutter create failed');
          },
    );

    expect(result.exitCode, 1);
    expect(result.stderr, contains('exit code 2'));
    expect(
      Directory('${sandbox.path}${Platform.pathSeparator}broken_app')
          .existsSync(),
      isFalse,
    );
  });

  test(
    'missing or extra positional arguments exit with usage code 64',
    () async {
      final sandbox = Directory.systemTemp.createTempSync('vf_p51a_usage_');
      addTearDown(() => sandbox.deleteSync(recursive: true));

      final missing = await _runCreate(
        [],
        workingDirectory: sandbox.path,
        runProcess:
            (
              executable,
              arguments, {
              required workingDirectory,
              required timeout,
            }) {
              fail('usage error must fail before invoking flutter');
            },
      );
      expect(missing.exitCode, 64);
      expect(missing.stdout, isEmpty);
      expect(missing.stderr, contains('Expected exactly one project name'));
    },
  );
}

Future<({int exitCode, String stdout, String stderr})> _runCreate(
  List<String> arguments, {
  required String workingDirectory,
  required ProcessExecutor runProcess,
}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final context = CommandContext(
    workingDirectory: workingDirectory,
    writeOut: out.writeln,
    writeError: err.writeln,
    directoryExists: (path) => Directory(path).exists(),
    fileExists: (path) => File(path).exists(),
    runProcess: runProcess == _realProcess
        ? runProcess
        : (
            executable,
            arguments, {
            required workingDirectory,
            required timeout,
          }) => arguments.contains('--version')
              ? Future.value((
                  exitCode: 0,
                  stdout: '{"frameworkVersion":"3.50.0"}',
                  stderr: '',
                ))
              : runProcess(
                  executable,
                  arguments,
                  workingDirectory: workingDirectory,
                  timeout: timeout,
                ),
  );
  final exitCode = await runVf(['create', ...arguments], context: context);
  return (exitCode: exitCode, stdout: out.toString(), stderr: err.toString());
}

final ProcessExecutor _realProcess = runProcess;

void _writeFakeFlutterScaffold(
  String targetPath, {
  String? androidGradle,
  String? pbxproj,
  bool includePbxproj = true,
  String? existingProfileXcconfig,
}) {
  final root = Directory(targetPath)..createSync(recursive: true);
  void write(String rel, String content) {
    final file = File('${root.path}/$rel');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  final name = root.uri.pathSegments
      .where((segment) => segment.isNotEmpty)
      .last;
  write(
    'pubspec.yaml',
    _sentinelPubspec.replaceFirst('name: vf_acceptance', 'name: $name'),
  );
  write('lib/main.dart', 'void main() {}\n');
  write('.gitignore', '.dart_tool/\n/build/\n');
  write('web/index.html', '<html></html>');
  write(
    'android/app/build.gradle.kts',
    androidGradle ?? _sentinelAndroidGradle,
  );
  write(
    'android/app/src/main/AndroidManifest.xml',
    '<!-- SENTINEL_ANDROID_MANIFEST -->\n'
        '<manifest><application android:label="vf_acceptance"/></manifest>\n',
  );
  write(
    'ios/Runner/Info.plist',
    '<plist><dict>'
        '<key>SentinelPlistKey</key><string>SENTINEL_PLIST</string>'
        '<key>CFBundleDisplayName</key><string>Vf Acceptance</string>'
        '</dict></plist>\n',
  );
  write('ios/Flutter/Debug.xcconfig', _sentinelDebugXcconfig);
  write('ios/Flutter/Release.xcconfig', _sentinelReleaseXcconfig);
  if (existingProfileXcconfig != null) {
    write('ios/Flutter/Profile.xcconfig', existingProfileXcconfig);
  }
  write(
    'ios/Runner.xcworkspace/contents.xcworkspacedata',
    _sentinelXcworkspace,
  );
  if (includePbxproj) {
    write('ios/Runner.xcodeproj/project.pbxproj', pbxproj ?? _minimalPbxproj);
  }
}

const _sentinelPubspec = '''
# SENTINEL_FLUTTER_PUBSPEC
name: vf_acceptance
description: "A new Flutter project."
publish_to: 'none'
version: 1.0.0+1

environment:
  sdk: ^3.14.0

dependencies:
  flutter:
    sdk: flutter
  material_ui: ^1.1.0
  sentinel_dep: ^2.3.4
''';

const _sentinelDebugXcconfig =
    '#include "Generated.xcconfig"\n// SENTINEL_DEBUG_XCCONFIG\n';

const _sentinelReleaseXcconfig =
    '#include "Generated.xcconfig"\n// SENTINEL_RELEASE_XCCONFIG\n';

const _sentinelXcworkspace = '''
<?xml version="1.0" encoding="UTF-8"?>
<!-- SENTINEL_XCWORKSPACE -->
<Workspace version = "1.0">
</Workspace>
''';

const _sentinelAndroidGradle = '''
// SENTINEL_ANDROID_GRADLE_HEADER
plugins {
    id("com.android.application")
    id("org.example.sentinel-plugin")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.vf_acceptance"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    defaultConfig {
        applicationId = "com.example.vf_acceptance"
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("sentinelSigning")
        }
    }
}

// SENTINEL_ANDROID_GRADLE_FOOTER
flutter {
    source = "../.."
}
''';

const _minimalPbxproj = '''
// !\$*UTF8*\$!
{
	archiveVersion = 1;
	classes = {
	};
	objectVersion = 54;
	objects = {

/* Begin PBXFileReference section */
		7AFA3C8E1D35360C0083082E /* Release.xcconfig */ = {isa = PBXFileReference; lastKnownFileType = text.xcconfig; name = Release.xcconfig; path = Flutter/Release.xcconfig; sourceTree = "<group>"; };
		9740EEB21CF90195004384FC /* Debug.xcconfig */ = {isa = PBXFileReference; fileEncoding = 4; lastKnownFileType = text.xcconfig; name = Debug.xcconfig; path = Flutter/Debug.xcconfig; sourceTree = "<group>"; };
/* End PBXFileReference section */

/* Begin PBXGroup section */
		9740EEB11CF90186004384FC /* Flutter */ = {
			isa = PBXGroup;
			children = (
				9740EEB21CF90195004384FC /* Debug.xcconfig */,
				7AFA3C8E1D35360C0083082E /* Release.xcconfig */,
			);
			name = Flutter;
			sourceTree = "<group>";
		};
/* End PBXGroup section */

/* Begin XCBuildConfiguration section */
		249021D3217E4FDB00AE95B9 /* Profile */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				SDKROOT = iphoneos;
				SENTINEL_XCODE_SETTING = YES;
			};
			name = Profile;
		};
		249021D4217E4FDB00AE95B9 /* Profile */ = {
			isa = XCBuildConfiguration;
			baseConfigurationReference = 7AFA3C8E1D35360C0083082E /* Release.xcconfig */;
			buildSettings = {
				DEVELOPMENT_TEAM = SENTINELTEAM;
				PRODUCT_BUNDLE_IDENTIFIER = com.example.vfAcceptance;
			};
			name = Profile;
		};
		331C8088294A63A400263BE5 /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = com.example.vfAcceptance.RunnerTests;
			};
			name = Debug;
		};
		331C8089294A63A400263BE5 /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = com.example.vfAcceptance.RunnerTests;
			};
			name = Release;
		};
		331C808A294A63A400263BE5 /* Profile */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = com.example.vfAcceptance.RunnerTests;
			};
			name = Profile;
		};
		97C147031CF9000F007C117D /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				SDKROOT = iphoneos;
				SENTINEL_XCODE_SETTING = YES;
			};
			name = Debug;
		};
		97C147041CF9000F007C117D /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				SDKROOT = iphoneos;
				SENTINEL_XCODE_SETTING = YES;
			};
			name = Release;
		};
		97C147061CF9000F007C117D /* Debug */ = {
			isa = XCBuildConfiguration;
			baseConfigurationReference = 9740EEB21CF90195004384FC /* Debug.xcconfig */;
			buildSettings = {
				DEVELOPMENT_TEAM = SENTINELTEAM;
				PRODUCT_BUNDLE_IDENTIFIER = com.example.vfAcceptance;
			};
			name = Debug;
		};
		97C147071CF9000F007C117D /* Release */ = {
			isa = XCBuildConfiguration;
			baseConfigurationReference = 7AFA3C8E1D35360C0083082E /* Release.xcconfig */;
			buildSettings = {
				DEVELOPMENT_TEAM = SENTINELTEAM;
				PRODUCT_BUNDLE_IDENTIFIER = com.example.vfAcceptance;
			};
			name = Release;
		};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		331C8087294A63A400263BE5 /* Build configuration list for PBXNativeTarget "RunnerTests" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				331C8088294A63A400263BE5 /* Debug */,
				331C8089294A63A400263BE5 /* Release */,
				331C808A294A63A400263BE5 /* Profile */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
		97C146E91CF9000F007C117D /* Build configuration list for PBXProject "Runner" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				97C147031CF9000F007C117D /* Debug */,
				97C147041CF9000F007C117D /* Release */,
				249021D3217E4FDB00AE95B9 /* Profile */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
		97C147051CF9000F007C117D /* Build configuration list for PBXNativeTarget "Runner" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				97C147061CF9000F007C117D /* Debug */,
				97C147071CF9000F007C117D /* Release */,
				249021D4217E4FDB00AE95B9 /* Profile */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
/* End XCConfigurationList section */
	};
	rootObject = 97C146E61CF9000F007C117D /* Project object */;
}
''';
