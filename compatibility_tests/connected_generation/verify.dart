import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

const _authPackage = 'local_auth';
const _authConstraint = '^3.0.0';
const _authVersion = '3.0.0';
const _authRecipe = 'ecosystem.local-auth';
const _authSources = {
  'local_auth': _authVersion,
  'local_auth_android': '2.0.4',
  'local_auth_darwin': '2.0.1',
  'local_auth_platform_interface': '1.1.0',
  'local_auth_windows': '2.0.1',
  'flutter_plugin_android_lifecycle': '2.0.35',
};
const _authFiles = {
  'lib/features/device_auth/device_auth.dart',
  'lib/features/device_auth/native_device_auth.dart',
  'lib/features/device_auth/unsupported_device_auth.dart',
  'lib/features/device_auth/device_auth_for_platform.dart',
  'lib/features/device_auth/device_auth_controller.dart',
  'lib/features/device_auth/device_auth_page.dart',
  'lib/features/device_auth/device_auth_prompt_gate.dart',
  'lib/features/device_auth/device_auth_route.dart',
};

Future<void> main(List<String> args) async {
  if (args.length != 2 || args.first != '--out') {
    stderr.writeln('Usage: dart run verify.dart --out <outside-checkout-path>');
    exitCode = 64;
    return;
  }
  final workspace = File.fromUri(Platform.script).absolute.parent.parent.parent;
  final output = Directory(args[1]).absolute;
  final workspacePath = workspace.resolveSymbolicLinksSync();
  try {
    _requireOutside(output, workspacePath);
  } on StateError catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
    return;
  }
  output.createSync(recursive: true);
  final run = Directory(output.resolveSymbolicLinksSync())
      .createTempSync('run-');
  final fixtures = run.createTempSync('fixtures-');
  final cache = _directory(fixtures, 'pub-cache')..createSync();
  final versions = _findSdk();
  final journal = _file(run, 'commands.jsonl');
  final path = [
    versions.flutter.parent.path,
    _directory(cache, 'bin').path,
    Platform.environment['PATH'] ?? '',
  ].join(':');
  final seed =
      Platform.environment['VF_CONNECTED_CACHE_SEED'] ??
      Platform.environment['PUB_CACHE'] ??
      '${Platform.environment['HOME']}/.pub-cache';
  final env = {
    'PUB_CACHE': cache.path,
    'PATH': path,
    'CI': 'true',
    'DART_SUPPRESS_ANALYTICS': 'true',
    'FLUTTER_SUPPRESS_ANALYTICS': 'true',
    'FLUTTER_SKIP_UPDATE_CHECK': 'true',
    'http_proxy': 'http://127.0.0.1:9',
    'https_proxy': 'http://127.0.0.1:9',
    'HTTP_PROXY': 'http://127.0.0.1:9',
    'HTTPS_PROXY': 'http://127.0.0.1:9',
    'no_proxy': 'localhost,127.0.0.1',
    'NO_PROXY': 'localhost,127.0.0.1',
  };
  final outcomes = <String, Object?>{};

  Future<String> runCommand(
    String step,
    String executable,
    List<String> arguments,
    Directory cwd,
  ) async {
    final record = <String, Object?>{
      'step': step,
      'cwd': cwd.path,
      'executable': executable,
      'arguments': arguments,
    };
    try {
      final result = await Process.run(
        executable,
        arguments,
        workingDirectory: cwd.path,
        environment: env,
      );
      final stdoutText = result.stdout as String;
      final stderrText = result.stderr as String;
      record.addAll({
        'exitCode': result.exitCode,
        'stdout': stdoutText,
        'stderr': stderrText,
      });
      if (result.exitCode != 0) {
        throw StateError(
          '$step exited ${result.exitCode}\n$stdoutText$stderrText',
        );
      }
      stdout.writeln('$step passed');
      return stdoutText;
    } on ProcessException catch (error) {
      record['error'] = error.toString();
      rethrow;
    } finally {
      journal.writeAsStringSync(
        '${jsonEncode(record)}\n',
        mode: FileMode.append,
      );
    }
  }

  final dart = versions.dart.path;
  final flutter = versions.flutter.path;
  final vf = _file(cache, 'bin/vf').path;
  final recipe = _directory(workspace, 'ecosystem/local_auth_recipe');
  try {
    await runCommand('dart-version', dart, ['--version'], workspace);
    final flutterVersion = _json(
      await runCommand('flutter-version', flutter, [
        '--no-version-check',
        '--version',
        '--machine',
      ], workspace),
    );
    _check(
      flutterVersion['frameworkVersion'] == '3.50.0' &&
          flutterVersion['dartSdkVersion'] == '3.14.0',
      'Expected Flutter 3.50.0 and Dart 3.14.0.',
    );
    _seedCache(Directory(seed), cache, {
      ..._hostedVersions(_file(workspace, 'pubspec.lock')),
      'cupertino_icons': '1.0.9',
      'flutter_lints': '6.0.0',
    });
    final packageConfig = _file(workspace, '.dart_tool/package_config.json');
    _check(packageConfig.existsSync(), 'Resolve the workspace offline first.');
    final stage = _json(
      await runCommand('stage-sources', dart, [
        '--packages=${packageConfig.path}',
        _file(
          workspace,
          'compatibility_tests/standalone_cli/stage_local_sources.dart',
        ).path,
        fixtures.path,
        'vf_cli',
        'v_cli_flutter',
      ], workspace),
    );
    final sources = (stage['packages'] as Map<String, Object?>)
        .cast<String, String>();
    final cli = Directory(sources['vf_cli']!);
    await runCommand('resolve-cli-offline', dart, [
      'pub',
      'get',
      '--offline',
    ], cli);
    final cliGraph = await runCommand('standalone-cli-graph', dart, [
      'pub',
      'deps',
      '--json',
    ], cli);
    _file(run, 'standalone-cli-graph.json').writeAsStringSync(cliGraph);
    final cliPackages = _json(cliGraph)['packages'] as List<Object?>;
    _check(
      !cliPackages.cast<Map<String, Object?>>().any(
        (package) =>
            const {'flutter', 'flutter_test'}.contains(package['name']),
      ),
      'The standalone CLI acquired a Flutter SDK dependency.',
    );
    await runCommand('activate-cli-from-path', dart, [
      'pub',
      'global',
      'activate',
      '--source',
      'path',
      cli.path,
    ], fixtures);
    await runCommand('installed-vf-version', vf, [
      '--version',
      '--json',
    ], fixtures);

    for (final name in [
      'connected_full',
      'connected_custom',
      'connected_external',
    ]) {
      final custom = name == 'connected_custom';
      final external = name == 'connected_external';
      final app = _directory(fixtures, name);
      try {
        await runCommand('$name-create', vf, [
          'create',
          name,
          '--output',
          fixtures.path,
          '--json',
          if (custom) ...['--include', 'state,router'],
        ], fixtures);
        final hostedManifest = _file(app, 'pubspec.yaml').readAsStringSync();
        final startup = _file(app, 'lib/main.dart').readAsStringSync();
        final selection = _file(app, 'vf.selection.json').readAsStringSync();
        final generated = _json(
          await runCommand('$name-generate-page', vf, [
            'generate',
            'page',
            'details',
            '--path',
            '/details/:id',
            '--json',
          ], app),
        );
        _check(
          generated['readiness'] == 'files_ready',
          'Page did not commit as ready.',
        );
        final routes = _file(
          app,
          'lib/framework/generated_routes.dart',
        ).readAsStringSync();
        _check(
          routes.contains('DetailsRoute.definition'),
          'Managed route missing.',
        );
        _check(
          _file(app, 'pubspec.yaml').readAsStringSync() == hostedManifest,
          'Page generation changed the hosted dependency manifest.',
        );

        if (external) {
          await runCommand('external-add-recipe', vf, [
            'generator',
            'add',
            recipe.path,
          ], app);
          final info = _json(
            await runCommand('external-inspect-recipe', vf, [
              'generator',
              'info',
              'local-auth',
              '--json',
            ], app),
          );
          _check(
            info['id'] == _authRecipe &&
                _sameSequence(info['operations'], [
                  ...List.filled(_authFiles.length, 'file.create'),
                  'dependency.propose',
                ]),
            'Unexpected external recipe or operation.',
          );
          final before = _projectFiles(app);
          final preview = await runCommand('external-preview-exact-plan', vf, [
            'generate',
            'use',
            'local-auth',
            '--dry-run',
            '--json',
          ], app);
          _check(
            _sameFiles(before, _projectFiles(app)),
            'Dry run wrote to the consumer.',
          );
          _file(app, 'plan.json').writeAsStringSync(preview);
          _file(run, 'plan.json').writeAsStringSync(preview);
          final plan = _json(preview);
          final id = _reviewAuthPlan(plan, app, hostedManifest);
          final applied = _json(
            await runCommand('external-apply-reviewed-plan', vf, [
              'plan',
              'apply',
              'plan.json',
              '--approve',
              id,
              '--json',
            ], app),
          );
          _check(
            applied['planId'] == id &&
                applied['fileOutcome'] == 'committed' &&
                applied['readiness'] == 'pending_dependency_resolution',
            'File apply did not report separate pending dependency readiness.',
          );
          for (final effect
              in (plan['effects'] as List).cast<Map<String, Object?>>()) {
            final file = _file(app, effect['path'] as String);
            _check(
              file.readAsStringSync() == effect['content'],
              'Unreviewed bytes in ${file.path}.',
            );
          }
          _verifyAppliedPaths(app, before, plan, id, hostedManifest, run);
          _check(
            _file(
                      app,
                      'lib/framework/generated_routes.dart',
                    ).readAsStringSync() ==
                    routes &&
                _file(app, 'lib/main.dart').readAsStringSync() == startup &&
                _file(app, 'vf.selection.json').readAsStringSync() ==
                    selection &&
                !_file(app, '.dart_tool/package_config.json').existsSync(),
            'External recipe changed starter wiring or resolved dependencies implicitly.',
          );
          final approval = {
            'planId': id,
            'package': _authPackage,
            'constraint': _authConstraint,
            'allowedCachedVersion': _authVersion,
            'resolution': 'offline_pub_after_reviewed_file_apply',
          };
          _file(
            run,
            'fixture-dependency-approval.json',
          ).writeAsStringSync(jsonEncode(approval));
          _seedCache(Directory(seed), cache, _authSources);
        }

        final manifest = _file(app, 'pubspec.yaml');
        final generatedManifest = manifest.readAsStringSync();
        _file(
          run,
          '$name.hosted.pubspec.yaml',
        ).writeAsStringSync(generatedManifest);
        final stagedManifest = _useStagedSources(generatedManifest, sources);
        manifest.writeAsStringSync(stagedManifest);
        await runCommand('$name-resolve-offline', flutter, [
          '--no-version-check',
          'pub',
          'get',
          '--offline',
        ], app);
        final actualLock = _file(app, 'pubspec.lock');
        actualLock.copySync(_file(run, '$name.resolved.pubspec.lock').path);
        _verifyResolvedGraph(
          actualLock,
          custom: custom,
          external: external,
          consumer: app,
          sources: sources,
        );

        final fixturesToCopy = {
          'connected_navigation_test.dart':
              'test/connected_navigation_test.dart',
          if (external) ...{
            'device_auth_test.dart': 'test/device_auth_test.dart',
            'device_auth_probe_app.dart': 'lib/device_auth_probe_app.dart',
            'device_auth_probe.dart': 'lib/device_auth_probe.dart',
            'fake_local_authentication.dart':
                'test/fake_local_authentication.dart',
          },
        };
        for (final MapEntry(key: source, value: destination)
            in fixturesToCopy.entries) {
          final example = _file(recipe, 'examples/$source.template')
              .readAsStringSync()
              .replaceAll("import '../lib/", "import 'package:$name/");
          _file(app, destination).writeAsStringSync(example);
        }
        final generatedSources = {
          for (final path in [
            ...(generated['generatedFiles'] as List).cast<String>(),
            if (external) ..._authFiles,
          ])
            path: _file(app, path).readAsStringSync(),
        };
        await runCommand('$name-fix', dart, ['fix', '--apply'], app);
        await runCommand('$name-format', dart, [
          'format',
          'lib/features',
          'lib/framework/generated_routes.dart',
          'test/features',
          'test/connected_navigation_test.dart',
          if (external) ...[
            'lib/device_auth_probe.dart',
            'lib/device_auth_probe_app.dart',
            'test/device_auth_test.dart',
            'test/fake_local_authentication.dart',
          ],
        ], app);
        _check(
          generatedSources.entries.every(
            (entry) => _file(app, entry.key).readAsStringSync() == entry.value,
          ),
          'A generated source required fixes or formatting after apply.',
        );
        await runCommand('$name-analyze', flutter, [
          '--no-version-check',
          'analyze',
          '--no-pub',
        ], app);
        await runCommand('$name-connected-tests', flutter, [
          '--no-version-check',
          'test',
          '--no-pub',
          'test/features/details',
          'test/connected_navigation_test.dart',
          if (external) 'test/device_auth_test.dart',
        ], app);
        outcomes[name] = {'status': 'PASS', 'path': app.path};
      } on Object catch (error) {
        outcomes[name] = {'status': 'FAIL', 'error': error.toString()};
        stderr.writeln('$name: $error');
        exitCode = 1;
      }
    }
  } on Object catch (error) {
    outcomes['setup'] = {'status': 'FAIL', 'error': error.toString()};
    stderr.writeln(error);
    exitCode = 1;
  } finally {
    final disposition = {
      'host': Platform.operatingSystem,
      'dart': Platform.version,
      'flutter': '3.50.0',
      'consumers': outcomes,
      'web': {
        'status': 'BLOCKED',
        'reason': 'Requires the named Playwright slot and a separate Web evidence run.',
      },
      'physicalAuthentication': {
        'status': 'BLOCKED',
        'reason': 'Requires native host setup and authorized physical-device authentication.',
      },
      'fixtureRoot': fixtures.path,
      'pubCache': cache.path,
    };
    _file(run, 'driver-disposition.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(disposition),
    );
    stdout.writeln('Evidence: ${run.path}');
  }
}

({File dart, File flutter}) _findSdk() {
  final dart = File(
    File(Platform.resolvedExecutable).resolveSymbolicLinksSync(),
  );
  final flutter = _file(dart.parent.parent.parent.parent, 'flutter');
  _check(
    Platform.version.startsWith('3.14.0 ') && flutter.existsSync(),
    'Run with the installed Dart 3.14.0 from the Flutter 3.50.0 SDK.',
  );
  return (dart: dart, flutter: flutter);
}

Map<String, String> _hostedVersions(File lock) {
  final packages =
      (loadYaml(lock.readAsStringSync()) as YamlMap)['packages'] as YamlMap;
  return {
    for (final entry in packages.entries)
      if (entry.value is YamlMap &&
          (entry.value as YamlMap)['source'] == 'hosted')
        entry.key as String: (entry.value as YamlMap)['version'] as String,
  };
}

void _seedCache(Directory seed, Directory cache, Map<String, String> versions) {
  final hosted = _directory(cache, 'hosted/pub.dev')
    ..createSync(recursive: true);
  final metadata = _directory(hosted, '.cache')..createSync();
  final hashes = _directory(cache, 'hosted-hashes/pub.dev')
    ..createSync(recursive: true);
  for (final MapEntry(key: name, value: version) in versions.entries) {
    final slug = '$name-$version';
    final source = _directory(seed, 'hosted/pub.dev/$slug');
    final checksum = _file(seed, 'hosted-hashes/pub.dev/$slug.sha256');
    _check(
      source.existsSync() && checksum.existsSync(),
      'Missing cached source or digest: $slug.',
    );
    final link = Link.fromUri(hosted.uri.resolve(slug));
    if (!link.existsSync()) link.createSync(source.absolute.path);
    checksum.copySync(_file(hashes, '$slug.sha256').path);
    final metadataFile = _file(
      seed,
      'hosted/pub.dev/.cache/$name-versions.json',
    );
    if (metadataFile.existsSync()) {
      metadataFile.copySync(_file(metadata, '$name-versions.json').path);
    }
  }
}

String _reviewAuthPlan(
  Map<String, Object?> plan,
  Directory app,
  String hostedManifest,
) {
  final id = plan['planId'];
  final intent = plan['intent'] as Map<String, Object?>;
  _check(
    plan['status'] == 'ok' &&
        id is String &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(id) &&
        intent['recipeId'] == _authRecipe &&
        intent['projectRoot'] == app.path &&
        _sameSequence(intent['targets'], ['android', 'ios', 'web']),
    'Recipe intent or approval ID differed from the approved consumer plan.',
  );
  final effects = (plan['effects'] as List).cast<Map<String, Object?>>();
  final paths = effects.map((effect) => effect['path']).toSet();
  _check(
    effects.length == _authFiles.length + 1 &&
        paths.containsAll({..._authFiles, 'pubspec.yaml'}),
    'Recipe proposed unapproved paths: $paths.',
  );
  final proposal =
      (plan['dependencyProposals'] as List).single as Map<String, Object?>;
  _check(
    proposal['package'] == _authPackage &&
        proposal['constraint'] == _authConstraint &&
        proposal['source'] == 'hosted' &&
        proposal['buildHooks'] == 'unverified' &&
        proposal['resolution'] == 'requires_separate_approval',
    'Recipe proposed an unapproved dependency or execution policy.',
  );
  final content =
      effects.singleWhere(
            (effect) => effect['path'] == 'pubspec.yaml',
          )['content']
          as String;
  final dependencyLine = '  $_authPackage: ${jsonEncode(_authConstraint)}';
  _check(
    content.split('\n').where((line) => line == dependencyLine).length == 1 &&
        content.replaceFirst('$dependencyLine\n', '') == hostedManifest,
    'Recipe changed more than the approved hosted dependency.',
  );
  return id as String;
}

void _verifyAppliedPaths(
  Directory app,
  Map<String, String> before,
  Map<String, Object?> plan,
  String id,
  String hostedManifest,
  Directory run,
) {
  final after = _projectFiles(app);
  final marked = {
    for (final path in {...before.keys, ...after.keys})
      if (before[path] != after[path]) path,
  }..remove('plan.json');
  final receiptPattern = RegExp(
    '^([.]vf/retained-transaction-$id-[0-9]+)/committed'
    r'$',
  );
  final receipts = marked.where(receiptPattern.hasMatch).toList();
  _check(
    receipts.length == 1,
    'Expected the reviewed transaction receipt for $id.',
  );
  final receipt = receipts.single;
  final stage = receiptPattern.firstMatch(receipt)![1]!;
  final contents = _file(app, receipt).readAsLinesSync();
  final settlement = _json(contents[1]);
  final effects = (plan['effects'] as List).cast<Map<String, Object?>>();
  final settledPaths = (settlement['files'] as List)
      .cast<Map<String, Object?>>();
  _check(
    contents.first == 'committed' &&
        settlement['id'] == id &&
        _sameSequence(
          settledPaths.map((entry) => entry['path']).toList(),
          effects.map((entry) => entry['path'] as String).toList(),
        ),
    'Retained transaction receipt did not match the approved plan.',
  );
  final retainedManifest =
      '$stage/file-${effects.indexWhere((entry) => entry['path'] == 'pubspec.yaml')}';
  _check(
    _file(app, retainedManifest).readAsStringSync() == hostedManifest,
    'Retained manifest pre-image differed from the original hosted manifest.',
  );
  marked.removeAll({receipt, retainedManifest});
  _check(
    marked.length == _authFiles.length + 1 &&
        marked.containsAll({..._authFiles, 'pubspec.yaml'}),
    'External apply changed an unapproved file: $marked.',
  );
  _file(
    app,
    receipt,
  ).copySync(_file(run, 'external-transaction-receipt.txt').path);
}

String _useStagedSources(String manifest, Map<String, String> sources) {
  final pattern = RegExp(
    r'^  ((?:vf_[a-z_]+|v_cli_flutter)): [^\n]+$',
    multiLine: true,
  );
  var count = 0;
  final mapped = manifest.replaceAllMapped(pattern, (match) {
    final name = match[1]!;
    final source = sources[name];
    _check(source != null, 'Missing staged source for $name.');
    count++;
    return '  $name:\n    path: ${jsonEncode(source)}';
  });
  _check(count > 0, 'The generated manifest had no official VF dependencies.');
  return mapped;
}

void _verifyResolvedGraph(
  File lock, {
  required bool custom,
  required bool external,
  required Directory consumer,
  required Map<String, String> sources,
}) {
  final packages =
      (loadYaml(lock.readAsStringSync()) as YamlMap)['packages'] as YamlMap;
  final config = _json(
    _file(consumer, '.dart_tool/package_config.json').readAsStringSync(),
  );
  final resolved = (config['packages'] as List).cast<Map<String, Object?>>();
  for (final package in resolved) {
    final name = package['name'] as String;
    final source = sources[name];
    if (source == null) continue;
    final root = _file(
      consumer,
      '.dart_tool/package_config.json',
    ).uri.resolve(package['rootUri'] as String).toFilePath();
    _check(
      Directory(root).resolveSymbolicLinksSync() ==
          Directory(source).resolveSymbolicLinksSync(),
      '$name did not resolve to the staged public source.',
    );
  }
  _check(
    packages.containsKey('v_cli_flutter') != custom &&
        packages.containsKey('vf_router') &&
        packages.containsKey('vf_state') &&
        !packages.containsKey('vf_cli') &&
        (!custom ||
            !const [
              'vf_cache',
              'vf_dio',
              'vf_i18n',
              'vf_storage',
            ].any(packages.containsKey)),
    'Unexpected VF composition after offline resolution.',
  );
  _check(
    packages.containsKey(_authPackage) == external,
    'Unexpected local_auth resolution.',
  );
  if (external) {
    final auth = packages[_authPackage] as YamlMap;
    _check(
      auth['version'] == _authVersion && auth['source'] == 'hosted',
      'The fixture must resolve the approved cached hosted local_auth $_authVersion.',
    );
  }
}

Map<String, String> _projectFiles(Directory app) => {
  for (final file
      in app.listSync(recursive: true, followLinks: false).whereType<File>())
    file.path.substring(app.path.length + 1): base64Encode(
      file.readAsBytesSync(),
    ),
};

bool _sameFiles(Map<String, String> before, Map<String, String> after) =>
    before.length == after.length &&
    before.entries.every((entry) => after[entry.key] == entry.value);

bool _sameSequence(Object? actual, List<String> expected) =>
    actual is List &&
    actual.length == expected.length &&
    actual.indexed.every((entry) => entry.$2 == expected[entry.$1]);

Map<String, Object?> _json(String input) =>
    jsonDecode(input) as Map<String, Object?>;

Directory _directory(Directory parent, String path) =>
    Directory.fromUri(parent.uri.resolve(path));

File _file(Directory parent, String path) =>
    File.fromUri(parent.uri.resolve(path));

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void _requireOutside(Directory output, String workspacePath) {
  var existing = output;
  while (!existing.existsSync()) {
    existing = existing.parent;
  }
  final path = existing.resolveSymbolicLinksSync();
  _check(
    path != workspacePath &&
        !path.startsWith('$workspacePath${Platform.pathSeparator}'),
    'Evidence and consumer apps must live outside the source checkout.',
  );
}
