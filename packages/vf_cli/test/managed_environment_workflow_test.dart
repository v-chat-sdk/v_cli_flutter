import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/flutter/flutter_launch_environment.dart';
import 'package:vf_cli/src/project/generation_plan.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  final installedFlutter = File.fromUri(
    File(Platform.resolvedExecutable).uri.resolve('../../../flutter'),
  );
  final skip = !Platform.isMacOS || !installedFlutter.existsSync()
      ? 'Requires the installed Flutter SDK and a macOS reviewed-publication host.'
      : false;

  test(
    'Web-only add, set, and remove use one reviewed environment workflow',
    () async {
      final root = await _createWebStarter(installedFlutter);
      expect(Directory.fromUri(root.uri.resolve('web/')).existsSync(), isTrue);
      for (final target in ['android', 'ios', 'macos', 'windows', 'linux']) {
        expect(
          Directory.fromUri(root.uri.resolve('$target/')).existsSync(),
          isFalse,
        );
      }
      final notes = _file(root, 'developer-notes.txt')
        ..writeAsStringSync('developer-owned bytes\n');
      final before = _snapshot(root);
      final added = _success(
        await _vf(root, [
          'env',
          'add',
          'qa',
          '--from',
          'staging',
          '--role',
          'production',
          '--set',
          'web_hostname="127.0.0.2"',
          '--dry-run',
        ]),
      );
      expect(_snapshot(root), before);
      expect(added['effects'], isNotEmpty);
      expect(
        (added['effects'] as List).every(
          (effect) => !(effect as Map).containsKey('content'),
        ),
        isTrue,
      );
      final addResult = _success(await _apply(root, added));
      expect(addResult['generatedFiles'], contains('config/.env.qa'));
      final cloned = await FlutterLaunchEnvironment.load(root.path, 'qa');
      final source = await FlutterLaunchEnvironment.load(root.path, 'staging');
      expect(cloned.defines['VF_API_URL'], source.defines['VF_API_URL']);

      final set = _success(
        await _vf(root, [
          'env',
          'set',
          'qa',
          'log_level',
          'warning',
          '--dry-run',
        ]),
      );
      _success(await _apply(root, set));
      final configured = _success(
        await _vf(root, [
          'config',
          'set',
          'environments.qa.api_url',
          'https://qa-api.example.com',
          '--dry-run',
        ]),
      );
      _success(await _apply(root, configured));

      final noReplacement = await _vf(root, [
        'env',
        'remove',
        'dev',
        '--dry-run',
      ]);
      expect(noReplacement.code, 1);
      expect(noReplacement.data['message'], contains('--default'));
      expect(_file(root, 'config/.env.dev').existsSync(), isTrue);
      final beforeRemoval = _snapshot(root);
      final remove = _success(
        await _vf(root, [
          'env',
          'remove',
          'dev',
          '--default',
          'qa',
          '--dry-run',
        ]),
      );
      expect(_snapshot(root), beforeRemoval);
      final removeEffects = remove['effects'] as List;
      final dotenvRemoval = removeEffects.singleWhere(
        (effect) => effect['path'] == 'config/.env.dev',
      );
      expect(dotenvRemoval['disposition'], 'remove');
      expect(dotenvRemoval['beforeSha256'], isA<String>());
      expect(dotenvRemoval['afterSha256'], isNull);
      final removed = _success(await _apply(root, remove));
      expect(removed['removedPaths'], contains('config/.env.dev'));
      expect(_file(root, 'config/.env.dev').existsSync(), isFalse);
      expect(notes.readAsStringSync(), 'developer-owned bytes\n');
      expect(
        base64Encode(_file(root, 'config/.env.staging').readAsBytesSync()),
        beforeRemoval['config/.env.staging'],
      );

      final listing = _success(await _vf(root, ['env', 'list']));
      expect(listing['defaultEnvironment'], 'qa');
      final environments = listing['environments'] as List;
      expect(
        environments.singleWhere((item) => item['id'] == 'qa')['role'],
        'production',
      );
      _success(
        await _vf(root, [
          'config',
          'validate',
          '--env',
          'qa',
          '--target',
          'web',
        ]),
      );
      final launch = await FlutterLaunchEnvironment.load(root.path, null);
      expect(launch.name, 'qa');
      expect(launch.defines['VF_ENV_ROLE'], 'production');
      expect(launch.defines['VF_LOG_LEVEL'], 'warning');
      expect(launch.defines['VF_API_URL'], 'https://qa-api.example.com');
      expect(launch.webHostname, '127.0.0.2');

      final starterConfig = _file(
        root,
        'lib/framework/starter_config.dart',
      ).readAsStringSync();
      expect(starterConfig, contains("defaultValue: 'qa'"));
      expect(starterConfig, contains('VfEnvironmentRole.production'));

      final page = _success(
        await _vf(root, ['generate', 'page', 'orders', '--dry-run']),
      );
      final connected = _success(await _apply(root, page));
      expect(
        connected['generatedFiles'],
        contains('lib/framework/generated_routes.dart'),
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'managed plans reject tampered effects, stale witnesses, and unsafe requests',
    () async {
      final root = await _createWebStarter(installedFlutter);
      final args = [
        'env',
        'add',
        'qa',
        '--set',
        'web_hostname="127.0.0.2"',
        '--dry-run',
      ];
      final preview = _success(await _vf(root, args));
      final forged = Map<String, Object?>.from(preview)
        ..['effects'] = [
          ...(preview['effects'] as List),
          {'path': 'outside.txt', 'beforeSha256': null, 'afterSha256': null},
        ];
      final original = _snapshot(root);
      expect((await _apply(root, forged)).code, 1);
      expect(_snapshot(root), original);

      final launcher = _file(root, '.run/Development.run.xml');
      launcher.writeAsStringSync(
        '<!-- outside edit -->\n',
        mode: FileMode.append,
      );
      final edited = _snapshot(root);
      final stale = await _apply(root, preview);
      expect(stale.code, 1);
      expect(_snapshot(root), edited);
      expect(_file(root, 'config/.env.qa').existsSync(), isFalse);

      final repeat = await _vf(root, [
        'env',
        'add',
        'qa',
        '--set',
        'web_port=5333',
        '--set',
        'web_port=5334',
      ]);
      expect(repeat.code, 64);
      final icon = await _vf(root, ['env', 'set', 'dev', 'icon', 'asset.png']);
      expect(icon.code, 1);
      expect(icon.data['message'], contains('icon'));
      expect(_snapshot(root), edited);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'retained launcher references and developer-edited dotenv block removal',
    () async {
      final root = await _createWebStarter(installedFlutter);
      final args = [
        'env',
        'remove',
        'dev',
        '--default',
        'staging',
        '--dry-run',
      ];
      final workspace = _file(root, 'developer.code-workspace')
        ..writeAsStringSync(
          jsonEncode({
            'tasks': {
              'version': '2.0.0',
              'tasks': [
                {
                  'label': 'Developer run task',
                  'type': 'process',
                  'command': 'vf',
                  'args': ['run', 'dev', '--device=web-server'],
                },
              ],
            },
          }),
        );
      final referenced = _snapshot(root);
      final denial = await _vf(root, args);
      expect(denial.code, 1);
      expect(denial.data['message'], contains('developer.code-workspace'));
      expect(denial.data, isNot(contains('planId')));
      expect(_snapshot(root), referenced);

      workspace.deleteSync();
      _file(root, 'config/.env.dev').writeAsStringSync(
        '# Preserve this developer note.\n',
        mode: FileMode.append,
      );
      final edited = _snapshot(root);
      final modified = await _vf(root, args);
      expect(modified.code, 1);
      expect(modified.data['message'], contains('config/.env.dev'));
      expect(modified.data, isNot(contains('planId')));
      expect(_snapshot(root), edited);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'nested VS Code workspace retains a literal reference to the project',
    () async {
      final root = await _createWebStarter(installedFlutter);
      final workspace = _file(root, '.vscode/developer.code-workspace')
        ..writeAsStringSync(
          jsonEncode({
            'folders': [
              {'path': '..'},
            ],
            'tasks': {
              'version': '2.0.0',
              'tasks': [
                {
                  'label': 'Developer Run',
                  'type': 'process',
                  'command': 'vf',
                  'args': ['run', 'dev', '--device=web-server'],
                },
              ],
            },
          }),
        );
      final original = _snapshot(root);
      final result = await _vf(root, [
        'env',
        'remove',
        'dev',
        '--default',
        'staging',
        '--dry-run',
      ]);
      expect(result.code, 1);
      expect(
        result.data['message'],
        contains('.vscode/developer.code-workspace'),
      );
      expect(result.data, isNot(contains('planId')));
      expect(workspace.existsSync(), isTrue);
      expect(_snapshot(root), original);
      workspace.writeAsStringSync(
        workspace.readAsStringSync().replaceFirst('"dev"', '"staging"'),
      );
      final surviving = _snapshot(root);
      final plan = _success(
        await _vf(root, [
          'env',
          'remove',
          'dev',
          '--default',
          'staging',
          '--dry-run',
        ]),
      );
      final witnesses = (plan['intent'] as Map)['witnesses'] as Map;
      expect(witnesses['.vscode/developer.code-workspace'], isA<String>());
      expect(_snapshot(root), surviving);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final path in ['vf.yaml', 'config/.env.dev']) {
    test(
      'projected launch config rejects UTF-8 overflow in $path',
      () async {
        final root = await _createWebStarter(installedFlutter);
        final file = _file(root, path);
        const limit = flutterLaunchConfigMaxBytes;
        _padWithUnicodeComment(file, limit - 1);
        expect(file.lengthSync(), limit - 1);
        final launch = await FlutterLaunchEnvironment.load(root.path, 'dev');
        expect(launch.defines['VF_LOG_LEVEL'], 'debug');
        final original = _snapshot(root);
        final result = await _vf(root, [
          'env',
          'set',
          'dev',
          'log_level',
          'warning',
          '--dry-run',
        ]);
        expect(result.code, 1);
        expect(result.data['message'], contains(path));
        expect(result.data['message'], contains('64 KiB'));
        expect(result.data, isNot(contains('planId')));
        expect(_snapshot(root), original);
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'launch config after-images at exactly 64 KiB can be applied and loaded',
    () async {
      final root = await _createWebStarter(installedFlutter);
      final yaml = _file(root, 'vf.yaml');
      final dotenv = _file(root, 'config/.env.dev');
      const limit = flutterLaunchConfigMaxBytes;
      for (final file in [yaml, dotenv]) {
        _padWithUnicodeComment(file, limit - 2);
      }
      final original = _snapshot(root);
      final plan = _success(
        await _vf(root, [
          'env',
          'set',
          'dev',
          'log_level',
          'warning',
          '--dry-run',
        ]),
      );
      expect(_snapshot(root), original);
      _success(await _apply(root, plan));
      expect(yaml.lengthSync(), limit);
      expect(dotenv.lengthSync(), limit);
      final launch = await FlutterLaunchEnvironment.load(root.path, 'dev');
      expect(launch.defines['VF_LOG_LEVEL'], 'warning');
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'workspace inventory ignores caches and refuses an unproved symbolic link',
    () async {
      final root = await _createWebStarter(installedFlutter);
      for (final path in ['.git', '.dart_tool', 'build']) {
        Directory.fromUri(root.uri.resolve('$path/'))
            .createSync(recursive: true);
        _file(
          root,
          '$path/cached.code-workspace',
        ).writeAsStringSync('unreadable as JSON');
      }
      final args = [
        'env',
        'remove',
        'dev',
        '--default',
        'staging',
        '--dry-run',
      ];
      final cached = _snapshot(root);
      _success(await _vf(root, args));
      expect(_snapshot(root), cached);

      final outside = Directory.fromUri(root.parent.uri.resolve('unowned/'))
        ..createSync();
      _file(
        outside,
        'external.code-workspace',
      ).writeAsStringSync('outside project');
      final link = Link.fromUri(root.uri.resolve('linked'))
        ..createSync(outside.path);
      final linked = _snapshot(root);
      final result = await _vf(root, args);
      expect(result.code, 1);
      expect(result.data['message'], contains('symbolic link'));
      expect(result.data['message'], contains('linked'));
      expect(result.data, isNot(contains('planId')));
      expect(link.existsSync(), isTrue);
      expect(_snapshot(root), linked);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'workspace inventory refuses removal when its depth budget is exhausted',
    () async {
      final root = await _createWebStarter(installedFlutter);
      final deep = List.generate(33, (i) => 'nested-$i').join('/');
      Directory.fromUri(root.uri.resolve('$deep/')).createSync(recursive: true);
      _file(root, '$deep/required.code-workspace').writeAsStringSync('{}');
      final original = _snapshot(root);
      final result = await _vf(root, [
        'env',
        'remove',
        'dev',
        '--default',
        'staging',
        '--dry-run',
      ]);
      expect(result.code, 1);
      expect(result.data['message'], contains('inventory'));
      expect(result.data['message'], contains('directory levels'));
      expect(result.data, isNot(contains('planId')));
      expect(_snapshot(root), original);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'Android iOS and Web use one reviewed native environment workflow',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'android,ios,web',
      );
      final icons = _installFixtureIcons(root);
      final neighbor = _file(root, 'android/app/src/quality/notes.txt');
      neighbor.parent.createSync(recursive: true);
      neighbor.writeAsStringSync('Developer Android source-set neighbor.');
      final iosNeighbor = _file(root, 'ios/Runner/notes.txt')
        ..writeAsStringSync('Developer iOS neighbor.');
      final original = _snapshot(root);
      final added = _success(
        await _vf(root, [
          'env',
          'add',
          'qa',
          '--from',
          'staging',
          '--dry-run',
          '--set',
          'android_icon="@mipmap/qa_mark"',
          '--set',
          'ios_icon="QaAppIcon"',
          '--set',
          'web_hostname="127.0.0.2"',
        ]),
      );
      expect(_snapshot(root), original);
      final intent = added['intent'] as Map;
      expect(intent['targets'], ['android', 'ios', 'web']);
      expect((intent['witnesses'] as Map).keys, containsAll(icons));
      final edited = _success(await _apply(root, added));
      expect(
        edited['generatedFiles'],
        containsAll([
          'android/app/build.gradle.kts',
          'android/app/src/main/AndroidManifest.xml',
          'ios/Runner.xcodeproj/project.pbxproj',
          'ios/Flutter/Debug-qa.xcconfig',
          'ios/Runner.xcodeproj/xcshareddata/xcschemes/qa.xcscheme',
        ]),
      );
      expect(
        _file(root, 'android/app/build.gradle.kts').readAsStringSync(),
        contains('@mipmap/qa_mark'),
      );
      expect(
        _file(root, 'ios/Runner.xcodeproj/project.pbxproj').readAsStringSync() +
            _file(root, 'ios/Flutter/Debug-qa.xcconfig').readAsStringSync(),
        contains('QaAppIcon'),
      );
      final validated = _success(
        await _vf(root, ['config', 'validate', '--env', 'qa']),
      );
      final qa = (validated['environments'] as List).single as Map;
      expect(qa['targets']['android']['icon'], '@mipmap/qa_mark');
      expect(qa['targets']['ios']['icon'], 'QaAppIcon');
      final selection = await FlutterLaunchEnvironment.load(root.path, 'qa');
      expect(selection.androidFlavor, 'qa');
      expect(selection.iosScheme, 'qa');

      for (final (field, value) in [
        ('android_application_id', 'com.example.marketplace.quality'),
        ('ios_bundle_id', 'com.example.marketplace.quality'),
      ]) {
        final beforeSet = _snapshot(root);
        final plan = _success(
          await _vf(root, ['env', 'set', 'qa', field, value, '--dry-run']),
        );
        expect(_snapshot(root), beforeSet);
        _success(await _apply(root, plan));
      }
      expect(
        _file(root, 'android/app/build.gradle.kts').readAsStringSync(),
        contains('com.example.marketplace.quality'),
      );
      expect(
        _file(root, 'ios/Flutter/Debug-qa.xcconfig').readAsStringSync(),
        contains('com.example.marketplace.quality'),
      );

      final xcconfig = _file(root, 'ios/Flutter/Debug-qa.xcconfig');
      final originalConfig = xcconfig.readAsStringSync();
      xcconfig.writeAsStringSync('$originalConfig// outside edit\n');
      final staleView = await _vf(root, ['config', 'validate', '--env', 'qa']);
      expect(staleView.code, 1);
      expect(staleView.data['message'], contains('Debug-qa.xcconfig'));
      xcconfig.writeAsStringSync(originalConfig);

      const qaScheme =
          'ios/Runner.xcodeproj/xcshareddata/xcschemes/qa.xcscheme';
      const retained =
          'ios/Runner.xcodeproj/xcshareddata/xcschemes/Developer.xcscheme';
      final developer = _file(
        root,
        qaScheme,
      ).copySync(_file(root, retained).path);
      final referenced = _snapshot(root);
      final denied = await _vf(root, ['env', 'remove', 'qa', '--dry-run']);
      expect(denied.code, 1);
      expect(denied.data['message'], contains('Developer.xcscheme'));
      expect(denied.data, isNot(contains('planId')));
      expect(_snapshot(root), referenced);
      developer.deleteSync();

      final beforeRemove = _snapshot(root);
      final removal = _success(
        await _vf(root, ['env', 'remove', 'qa', '--dry-run']),
      );
      expect(_snapshot(root), beforeRemove);
      final removed = _success(await _apply(root, removal));
      expect(
        removed['removedPaths'],
        containsAll([
          'config/.env.qa',
          'ios/Flutter/Debug-qa.xcconfig',
          'ios/Flutter/Profile-qa.xcconfig',
          'ios/Flutter/Release-qa.xcconfig',
          'ios/Runner.xcodeproj/xcshareddata/xcschemes/qa.xcscheme',
        ]),
      );
      final finalFiles = _snapshot(root);
      for (final resource in [
        ...icons,
        'android/app/src/quality/notes.txt',
        'ios/Runner/notes.txt',
      ]) {
        expect(finalFiles[resource], original[resource], reason: resource);
      }
      expect(neighbor.existsSync(), isTrue);
      expect(iosNeighbor.existsSync(), isTrue);
      expect(_file(root, 'config/.env.qa').existsSync(), isFalse);
      _success(await _vf(root, ['config', 'validate', '--env', 'staging']));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'native environment add refuses an overlapping Android source set',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'android',
      );
      final overlay = _file(
        root,
        'android/app/src/androidTestQaDebug/dev-notes.txt',
      );
      overlay.parent.createSync(recursive: true);
      overlay.writeAsStringSync('Developer source-set work.');
      final before = _snapshot(root);
      final response = await _vf(root, ['env', 'add', 'qa', '--dry-run']);
      expect(response.code, 1);
      expect(response.data['message'], contains('androidTestQaDebug'));
      expect(response.data, isNot(contains('planId')));
      expect(_snapshot(root), before);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'Android source-set aliases and reserved build types refuse at preview',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'android',
      );
      final combined = await _createWebStarter(
        installedFlutter,
        platforms: 'android,web',
      );
      final profile = Directory.fromUri(
        combined.uri.resolve('android/app/src/profile/'),
      );
      expect(profile.existsSync(), isTrue);
      profile.deleteSync(recursive: true);
      final original = _snapshot(root);
      final originalCombined = _snapshot(combined);
      final applyFailures = <String>[];
      for (final (workdir, args, hint) in [
        (root, ['env', 'set', 'dev', 'flavor', 'DEV', '--dry-run'], 'case'),
        (combined, ['env', 'add', 'profile', '--dry-run'], 'reserved'),
        (
          root,
          ['env', 'set', 'staging', 'flavor', 'devDebug', '--dry-run'],
          'case',
        ),
      ]) {
        final preview = await _vf(workdir, args);
        expect(_snapshot(root), original);
        expect(_snapshot(combined), originalCombined);
        if (preview.code == 0) {
          final applied = await _apply(workdir, preview.data);
          applyFailures.add('${args.join(' ')}: ${applied.data}');
          continue;
        }
        expect(preview.code, 1);
        expect(preview.data['message'], contains(hint));
        expect(preview.data, isNot(contains('planId')));
      }
      expect(applyFailures, isEmpty);
      expect(_snapshot(root), original);
      expect(_snapshot(combined), originalCombined);

      final valid = _success(
        await _vf(combined, ['env', 'add', 'qa', '--dry-run']),
      );
      final intent = valid['intent'] as Map;
      final witnesses = intent['witnesses'] as Map;
      expect(
        witnesses,
        containsPair('android/app/src/profile/AndroidManifest.xml', null),
      );
      expect(witnesses, isNot(contains('android/app/src/profile')));
      _success(await _apply(combined, valid));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the merged reviewed witness limit is enforced before approval',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'ios,web',
      );
      final iconSet = Directory.fromUri(
        root.uri.resolve('ios/Runner/Assets.xcassets/QaAppIcon.appiconset/'),
      )..createSync();
      final contents = File.fromUri(iconSet.uri.resolve('Contents.json'));
      void createIcons(int count) {
        final images = <Map<String, String>>[];
        for (var index = 0; index < count; index++) {
          final name = 'Icon-$index.png';
          File.fromUri(iconSet.uri.resolve(name)).writeAsBytesSync([0x89]);
          images.add({'filename': name});
        }
        contents.writeAsStringSync(jsonEncode({'images': images}));
      }

      const args = [
        'env',
        'add',
        'qa',
        '--dry-run',
        '--set',
        'ios_icon="QaAppIcon"',
      ];
      createIcons(1);
      final singleIcon = _success(await _vf(root, args));
      final intent = singleIcon['intent'] as Map;
      final witnessCount = (intent['witnesses'] as Map).length;
      createIcons(1 + 256 - witnessCount);
      final maxAllowed = _success(await _vf(root, args));
      expect((maxAllowed['intent'] as Map)['witnesses'], hasLength(256));
      createIcons(1 + 257 - witnessCount);
      final original = _snapshot(root);
      final preview = await _vf(root, args);
      if (preview.code == 0) {
        expect((preview.data['intent'] as Map)['witnesses'], hasLength(257));
        final applied = await _apply(root, preview.data);
        fail('Preview approved 257 witnesses: ${applied.data}');
      }
      expect(preview.code, 1);
      expect(preview.data['message'], contains('witnesses exceed'));
      expect(preview.data, isNot(contains('planId')));
      expect(_snapshot(root), original);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'iOS removal ignores generated internals and still reviews developer launchers',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'ios,web',
      );
      final added = _success(
        await _vf(root, ['env', 'add', 'qa', '--dry-run']),
      );
      _success(await _apply(root, added));
      final generatedLinks = [
        for (final path in [
          'ios/Pods',
          'ios/.symlinks',
          'ios/Flutter/ephemeral',
        ])
          Link.fromUri(root.uri.resolve('$path/generated-link')),
      ];
      for (final link in generatedLinks) {
        link.parent.createSync(recursive: true);
        link.createSync('/missing-generated-target');
      }
      final workspace = _file(root, 'ios/Runner/Developer.code-workspace')
        ..writeAsStringSync(
          jsonEncode({
            'folders': [
              {'path': '../..'},
            ],
            'tasks': {
              'version': '2.0.0',
              'tasks': [
                {
                  'label': 'Developer Run',
                  'type': 'process',
                  'command': 'vf',
                  'args': ['run', 'qa'],
                },
              ],
            },
          }),
        );
      const args = ['env', 'remove', 'qa', '--dry-run'];
      final blocked = await _vf(root, args);
      expect(blocked.code, 1);
      expect(
        blocked.data['message'],
        contains('ios/Runner/Developer.code-workspace'),
      );
      expect(blocked.data, isNot(contains('planId')));
      workspace.deleteSync();

      final unknown = Link.fromUri(root.uri.resolve('ios/Runner/local-link'))
        ..createSync('/missing-developer-target');
      final unreviewable = await _vf(root, args);
      expect(unreviewable.code, 1);
      expect(unreviewable.data['message'], contains('Runner/local-link'));
      expect(unreviewable.data, isNot(contains('planId')));
      unknown.deleteSync();

      final original = _snapshot(root);
      final removal = _success(await _vf(root, args));
      expect(_snapshot(root), original);
      _success(await _apply(root, removal));
      expect(_file(root, 'config/.env.qa').existsSync(), isFalse);
      for (final link in generatedLinks) {
        expect(link.targetSync(), '/missing-generated-target');
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'reviewed native binary icons honor the executor image byte limit',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'android',
      );
      const path = 'android/app/src/main/res/mipmap-mdpi/qa_mark.png';
      _file(
        root,
        'android/app/src/main/res/mipmap-mdpi/ic_launcher.png',
      ).copySync(_file(root, path).path);
      final icon = _file(root, path);
      void resizeIcon(int bytes) {
        final data = icon.openSync(mode: FileMode.append);
        try {
          data.truncateSync(bytes);
        } finally {
          data.closeSync();
        }
      }

      const byteLimit = 8 * 1024 * 1024;
      const args = [
        'env',
        'add',
        'qa',
        '--dry-run',
        '--set',
        'android_icon="@mipmap/qa_mark"',
      ];
      resizeIcon(byteLimit + 1);
      final tooLarge = await _vf(root, args);
      expect(tooLarge.code, 1);
      expect(tooLarge.data['message'], contains('exceeds the allowed size'));
      expect(tooLarge.data, isNot(contains('planId')));
      resizeIcon(byteLimit);

      final vector = _file(
        root,
        'android/app/src/main/res/drawable/qa_mark.xml',
      );
      vector.createSync(recursive: true);
      vector.writeAsStringSync('<vector />${' ' * (1024 * 1024)}');
      final oversizedText = await _vf(root, [
        'env',
        'add',
        'qa',
        '--dry-run',
        '--set',
        'android_icon="@drawable/qa_mark"',
      ]);
      expect(oversizedText.code, 1);
      expect(
        oversizedText.data['message'],
        allOf(contains('qa_mark.xml'), contains('exceeds the allowed size')),
      );

      final preview = _success(await _vf(root, args));
      final witness = preview['intent'] as Map;
      expect((witness['witnesses'] as Map)[path], isA<String>());
      _success(await _apply(root, preview));
      expect(icon.lengthSync(), byteLimit);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'native mutation refuses undeclared platform directories',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'android',
      );
      Directory.fromUri(root.uri.resolve('ios/')).createSync();
      final before = _snapshot(root);
      final invalid = await _vf(root, ['env', 'add', 'qa', '--dry-run']);
      expect(invalid.code, 1);
      expect(invalid.data['message'], contains('undeclared "ios"'));
      expect(invalid.data, isNot(contains('planId')));
      expect(_snapshot(root), before);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'markerless native scalar config retains its historical reviewed plan',
    () async {
      final root = await _createWebStarter(
        installedFlutter,
        platforms: 'android,web',
      );
      final before = _snapshot(root);
      final legacy = GenerationPlan.publicSetting(
        root,
        'dev',
        'log_level',
        'warning',
      ).toJson();
      final plan = _success(
        await _vf(root, [
          'config',
          'set',
          'environments.dev.log_level',
          'warning',
          '--dry-run',
        ]),
      );
      expect(plan, legacy);
      expect((plan['intent'] as Map)['recipeId'], 'vf.project.public_setting');
      expect(_snapshot(root), before);
      _success(await _apply(root, plan));
      expect(
        _file(root, 'config/.env.dev').readAsStringSync(),
        contains('VF_LOG_LEVEL=warning'),
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<Directory> _createWebStarter(
  File flutter, {
  String platforms = 'web',
}) async {
  final parent = await Directory.systemTemp.createTemp('vf env workflow متجر ');
  addTearDown(() => parent.deleteSync(recursive: true));
  final creation = await _vf(parent, [
    'create',
    'marketplace',
    '--platforms',
    platforms,
    '--composition',
    'full',
    '--non-interactive',
    '--flutter',
    flutter.path,
  ], execute: runProcess);
  _success(creation);
  return Directory.fromUri(parent.uri.resolve('marketplace/'));
}

void _padWithUnicodeComment(File file, int length) {
  final source = file.readAsStringSync();
  final budget = length - utf8.encode(source).length - 3;
  if (budget < 0) {
    throw StateError('Fixture already exceeds the requested size.');
  }
  file.writeAsStringSync(
    '$source# ${'ع' * (budget ~/ 2)}${'x' * (budget % 2)}\n',
  );
}

List<String> _installFixtureIcons(Directory root) {
  final installed = <String>[];
  final res = Directory.fromUri(root.uri.resolve('android/app/src/main/res/'));
  for (final directory in res.listSync().whereType<Directory>()) {
    final source = File.fromUri(directory.uri.resolve('ic_launcher.png'));
    if (!source.existsSync()) continue;
    final icon = source.copySync(
      File.fromUri(directory.uri.resolve('qa_mark.png')).path,
    );
    installed.add(
      Uri.decodeFull(icon.uri.toString().substring(root.uri.toString().length)),
    );
  }
  final source = Directory.fromUri(
    root.uri.resolve('ios/Runner/Assets.xcassets/AppIcon.appiconset/'),
  );
  final destination = Directory.fromUri(
    root.uri.resolve('ios/Runner/Assets.xcassets/QaAppIcon.appiconset/'),
  )..createSync();
  for (final item in source.listSync().whereType<File>()) {
    final icon = item.copySync(
      File.fromUri(destination.uri.resolve(item.uri.pathSegments.last)).path,
    );
    installed.add(
      Uri.decodeFull(icon.uri.toString().substring(root.uri.toString().length)),
    );
  }
  expect(installed, isNotEmpty);
  return installed;
}

File _file(Directory root, String path) => File.fromUri(root.uri.resolve(path));

Map<String, String> _snapshot(Directory root) => {
  for (final entity
      in root.listSync(recursive: true, followLinks: false).whereType<File>())
    Uri.decodeFull(entity.uri.toString().substring(root.uri.toString().length)):
        base64Encode(entity.readAsBytesSync()),
};

Future<({int code, Map<String, Object?> data})> _apply(
  Directory project,
  Map<String, Object?> plan,
) async {
  final saved = await project.parent.createTemp('reviewed ');
  addTearDown(() => saved.deleteSync(recursive: true));
  final file = _file(saved, 'plan.json')..writeAsStringSync(jsonEncode(plan));
  return _vf(project, [
    'plan',
    'apply',
    file.path,
    '--approve',
    plan['planId']! as String,
  ]);
}

Future<({int code, Map<String, Object?> data})> _vf(
  Directory root,
  List<String> arguments, {
  ProcessExecutor? execute,
}) async {
  final out = <String>[];
  final err = <String>[];
  final code = await runVf(
    [...arguments, '--json'],
    context: CommandContext(
      workingDirectory: root.path,
      writeOut: out.add,
      writeError: err.add,
      directoryExists: (path) => Directory(path).exists(),
      runProcess:
          execute ??
          (exe, args, {required workingDirectory, required timeout}) async {
            fail('Unexpected child process $exe in ${arguments.join(' ')}');
          },
    ),
  );
  expect(err, isEmpty, reason: arguments.join(' '));
  expect(out, hasLength(1), reason: arguments.join(' '));
  return (code: code, data: jsonDecode(out.single) as Map<String, Object?>);
}

Map<String, Object?> _success(({int code, Map<String, Object?> data}) result) {
  expect(result.code, 0, reason: result.data.toString());
  return result.data;
}
