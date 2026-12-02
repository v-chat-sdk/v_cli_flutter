import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:vf_core/vf_core.dart';

const _indexDigest =
    '950c95e91066f106f4a0c797f68f92c7a0a29793a16f94452e5c4cc7beeddfb8';
const _lockDigest =
    '2c98857b1c44b6ea322f0063f2aec0d746f2bafc3ce3a6f044b0200ce6b83709';
const _leadProductDigest =
    '4e73617289e2814d8058470406a4c74161781779b54a7c950d43666b03819647';
const _capturedFileCount = 501;
const _warmups = 10;
const _trials = 30;
const _iterations = 100;
const _snapshotLimit = 8;
const _routerPath = 'packages/vf_router';
const _contractTest = '$_routerPath/test/navigation_contract_test.dart';
const _generatedRoot = '.dart_tool/vf_mvp_baseline';
const _generatedCheckoutDirectories = {
  '.dart_tool',
  'packages/vf_core/.dart_tool/test',
  '$_routerPath/.dart_tool',
  '$_routerPath/build',
};

Future<void> main(List<String> arguments) async {
  try {
    if (arguments.isNotEmpty && arguments.first == '--runtime-worker') {
      if (arguments.length != 1) {
        throw ArgumentError(
          'The runtime worker does not accept an output path.',
        );
      }
      stdout.writeln(_json(await _captureRuntime()));
      return;
    }
    if (arguments.length < 2 ||
        arguments.length > 3 ||
        arguments.first != '--out' ||
        arguments[1].isEmpty ||
        (arguments.length == 3 && arguments.last != '--verify-only')) {
      throw ArgumentError(
        'Usage: dart run benchmarks/run_mvp_baseline.dart '
        '--out <mvp evidence directory> [--verify-only]',
      );
    }
    final output = Directory(arguments[1]).absolute;
    final checkout = Directory('${output.path}/checkout');
    final source = _verifySource(output, checkout);
    stdout.writeln('Verified ${source['fileCount']} captured files.');
    if (arguments.length == 2) await _capture(output, checkout, source);
  } on Object catch (error, stack) {
    stderr.writeln(error);
    stderr.writeln(stack);
    exitCode = 1;
  }
}

Map<String, Object?> _verifySource(Directory output, Directory checkout) {
  final manifest = File('${output.path}/source-manifest.json');
  final bytes = manifest.readAsBytesSync();
  final digest = sha256.convert(bytes).toString();
  if (digest != _indexDigest) {
    throw StateError('Source manifest SHA-256 mismatch: $digest');
  }
  final index = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final files = index['entries'] as Map<String, dynamic>;
  final sortedPaths = files.keys.toList()..sort();
  if (sortedPaths.length != _capturedFileCount ||
      !_sameItems(files.keys, sortedPaths) ||
      index['lockSha256'] != _lockDigest ||
      (files['pubspec.lock'] as Map)['sha256'] != _lockDigest) {
    throw StateError('Invalid source manifest inventory or lock digest.');
  }

  final visited = <String>{};
  void inspect(Directory directory, String prefix) {
    for (final entity in directory.listSync(followLinks: false)) {
      final name = entity.path.substring(directory.path.length + 1);
      final path = '$prefix$name';
      if (entity is Directory) {
        if (!_generatedCheckoutDirectories.contains(path)) {
          inspect(entity, '$path/');
        }
        continue;
      }
      if (entity is File && _isWorkspaceReference(path, files)) continue;
      if (entity is! File || !files.containsKey(path)) {
        throw StateError('Unexpected checkout entry: $path');
      }
      final record = files[path] as Map<String, dynamic>;
      final content = entity.readAsBytesSync();
      if (content.length != record['bytes'] ||
          sha256.convert(content).toString() != record['sha256']) {
        throw StateError('Captured file changed: $path');
      }
      visited.add(path);
    }
  }

  if (FileSystemEntity.typeSync(checkout.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw StateError(
      'Expected a captured checkout directory: ${checkout.path}',
    );
  }
  inspect(checkout, '');
  final missing = sortedPaths.where((path) => !visited.contains(path)).toList();
  if (missing.isNotEmpty) throw StateError('Missing captured files: $missing');

  return {
    'fileCount': visited.length,
    'sourceManifestSha256': digest,
    'lockSha256': _lockDigest,
    'leadReportedProductSha256': _leadProductDigest,
    'captureCommand': index['captureCommand'],
    'originalCheckout': index['checkout'],
    'gitHead': index['gitHead'],
    'checkout': checkout.path,
  };
}

String _flutterSdkRoot() {
  final configured = Platform.environment['FLUTTER_ROOT'];
  if (configured != null && configured.isNotEmpty) return configured;
  final dart = Platform.resolvedExecutable;
  final sdkSuffix = RegExp(
    r'[/\\]bin[/\\]cache[/\\]dart-sdk[/\\]bin[/\\]dart(?:\.exe)?$',
  );
  final match = sdkSuffix.firstMatch(dart);
  if (match != null) return dart.substring(0, match.start);
  throw StateError('Set FLUTTER_ROOT to the pinned Flutter SDK.');
}

bool _isWorkspaceReference(String path, Map<String, dynamic> captured) {
  const suffix = '/.dart_tool/pub/workspace_ref.json';
  return path.startsWith('packages/') &&
      path.endsWith(suffix) &&
      captured.containsKey(
        '${path.substring(0, path.length - suffix.length)}/pubspec.yaml',
      );
}

Future<void> _capture(
  Directory output,
  Directory checkout,
  Map<String, Object?> source,
) async {
  _requireOrdinaryDirectory(output);
  _navigationStagingRoot(checkout, create: false);
  final run = output.createTempSync('controlled-');
  stdout.writeln('Writing evidence to ${run.path}');
  _writeJson(File('${run.path}/source-before.json'), source);
  final sdkRoot = _flutterSdkRoot();
  final dart = '$sdkRoot/bin/dart';
  final flutter = '$sdkRoot/bin/flutter';
  final environment = {
    'CI': 'true',
    'FLUTTER_ROOT': sdkRoot,
    'FLUTTER_SKIP_UPDATE_CHECK': 'true',
  };
  final dartVersion = await _recordCommand(
    run,
    'dart-version',
    checkout,
    dart,
    ['--version'],
    environment,
  );
  final flutterVersion = await _recordCommand(
    run,
    'flutter-version',
    checkout,
    flutter,
    ['--version', '--machine'],
    environment,
  );
  final flutterIdentity =
      jsonDecode(flutterVersion.stdout as String) as Map<String, dynamic>;
  final machine = await _recordCommand(
    run,
    'architecture',
    checkout,
    '/usr/bin/uname',
    ['-m'],
    environment,
  );
  final os = await _recordCommand(
    run,
    'macos-version',
    checkout,
    '/usr/bin/sw_vers',
    [],
    environment,
  );
  if (Platform.operatingSystem != 'macos' ||
      (machine.stdout as String).trim() != 'arm64' ||
      !'${dartVersion.stdout}${dartVersion.stderr}'.contains(
        'Dart SDK version: 3.14.0 ',
      ) ||
      flutterIdentity['frameworkVersion'] != '3.50.0' ||
      flutterIdentity['dartSdkVersion'] != '3.14.0') {
    throw StateError(
      'Expected macOS arm64 with Dart 3.14.0 and Flutter 3.50.0.',
    );
  }

  final runtimeResult = File('${run.path}/runtime-raw.json');
  final navigationResult = File('${run.path}/navigation-raw.json');
  try {
    await _recordCommand(run, 'offline-resolution', checkout, dart, [
      'pub',
      'get',
      '--offline',
      '--enforce-lockfile',
    ], environment);
    _verifySource(output, checkout);
    final packageConfig = File(
      '${checkout.path}/.dart_tool/package_config.json',
    );
    _verifyPackageRoots(packageConfig, checkout);
    final runtimeWorker = await _recordCommand(run, 'runtime', checkout, dart, [
      '--packages=${packageConfig.path}',
      Platform.script.toFilePath(),
      '--runtime-worker',
    ], environment);
    _writeExclusive(runtimeResult, runtimeWorker.stdout as String);

    final generated = _stageNavigation(run, checkout);
    final routerDirectory = Directory('${checkout.path}/$_routerPath');
    await _recordCommand(run, 'widget', routerDirectory, flutter, [
      'test',
      '--no-pub',
      '--concurrency=1',
      '--reporter=expanded',
      '--dart-define=VF_MVP_NAVIGATION_OUTPUT=${navigationResult.path}',
      generated.path,
    ], environment);
  } finally {
    _writeJson(
      File('${run.path}/source-after.json'),
      _verifySource(output, checkout),
    );
  }

  final runtime = _readResult(runtimeResult);
  final navigation = _readResult(navigationResult);
  final fixturePaths = [
    _contractTest,
    '$_routerPath/test/support/route_test_frames.dart',
    'packages/vf_testing/lib/src/navigation_conformance.dart',
  ];
  _writeJson(File('${run.path}/baseline.json'), {
    'schemaVersion': 1,
    'source': source,
    'driverSha256': sha256
        .convert(File.fromUri(Platform.script).readAsBytesSync())
        .toString(),
    'fixtures': {
      for (final path in fixturePaths)
        path: sha256
            .convert(File('${checkout.path}/$path').readAsBytesSync())
            .toString(),
      'generated-navigation-input.dart.txt': sha256
          .convert(
            File('${run.path}/generated-navigation-input.dart.txt')
                .readAsBytesSync(),
          )
          .toString(),
    },
    'runner': {
      'dartExecutable': dart,
      'flutterExecutable': flutter,
      'dartVersion': '${dartVersion.stdout}${dartVersion.stderr}'.trim(),
      'flutter': flutterIdentity,
      'architecture': (machine.stdout as String).trim(),
      'os': (os.stdout as String).trim(),
      'concurrency': 1,
    },
    'timing': {
      'warmupSamples': _warmups,
      'measuredSamples': _trials,
      'quantileMethod': 'nearest rank over measured samples (ceil(p * n))',
      'rawUnit': 'Stopwatch ticks; convert using each runner frequency',
    },
    'runtime': {
      'rawEvidence': 'runtime-raw.json',
      'mode': 'Dart VM JIT, one host process, sequential workloads',
      'stopwatchFrequencyHz': runtime['stopwatchFrequencyHz'],
      'startup': _summarize(runtime['startup'], 1),
      'lookup': _summarize(runtime['lookup'], _iterations),
    },
    'navigation': {
      'rawEvidence': 'navigation-raw.json',
      'mode': 'Flutter widget-test host, fake frame time, wall-clock timing',
      'stopwatchFrequencyHz': navigation['stopwatchFrequencyHz'],
      'pushPopPairs': _summarize(navigation['pushPopPairs'], _iterations),
    },
  });
  stdout.writeln('Captured baseline: ${run.path}/baseline.json');
}

void _verifyPackageRoots(File configuration, Directory checkout) {
  final packages = _readResult(configuration)['packages'] as List<dynamic>;
  for (final name in [
    'vf_contracts',
    'vf_core',
    'vf_flutter',
    'vf_router',
    'vf_testing',
  ]) {
    final entry = packages.singleWhere(
      (package) => package['name'] == name,
    ) as Map<String, dynamic>;
    final actual = configuration.uri.resolve(entry['rootUri'] as String);
    final expected = checkout.uri.resolve('packages/$name/');
    if (Directory.fromUri(actual).resolveSymbolicLinksSync() !=
        Directory.fromUri(expected).resolveSymbolicLinksSync()) {
      throw StateError(
        'Package $name does not resolve from the captured checkout.',
      );
    }
  }
}

File _stageNavigation(Directory run, Directory checkout) {
  final fixture = File('${checkout.path}/$_contractTest').readAsStringSync();
  final directory = _navigationStagingRoot(
    checkout,
    create: true,
  ).createTempSync('navigation-');
  const supportImport = "import 'support/route_test_frames.dart';";
  const originalMain = 'void main() {';
  if (!fixture.contains(supportImport) || !fixture.contains(originalMain)) {
    throw StateError('Captured widget fixture entry points are unavailable.');
  }
  final original = fixture
      .replaceFirst(
        supportImport,
        "import '../../../$_routerPath/test/support/route_test_frames.dart';",
      )
      .replaceFirst(originalMain, 'void originalNavigationContractTests() {');
  final workload = _navigationTest
      .replaceAll('__WARMUPS__', '$_warmups')
      .replaceAll('__TRIALS__', '$_trials')
      .replaceAll('__ITERATIONS__', '$_iterations')
      .replaceAll('__SNAPSHOT_LIMIT__', '$_snapshotLimit');
  final source =
      "import 'dart:convert';\nimport 'dart:io';\n$original\n$workload";
  _writeExclusive(
    File('${run.path}/generated-navigation-input.dart.txt'),
    source,
  );
  final staged = File('${directory.path}/navigation_test.dart');
  _writeExclusive(staged, source);
  return staged;
}

Directory _navigationStagingRoot(Directory checkout, {required bool create}) {
  _requireOrdinaryDirectory(checkout);
  final root = Directory('${checkout.path}/$_generatedRoot');
  for (final directory in [root.parent, root]) {
    final type = FileSystemEntity.typeSync(directory.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (create) directory.createSync();
    } else if (type != FileSystemEntityType.directory) {
      throw StateError('Expected an ordinary directory: ${directory.path}');
    }
  }
  return root;
}

void _requireOrdinaryDirectory(Directory directory) {
  final path = directory.absolute.path;
  var prefix = '';
  for (final component in path.split('/')) {
    if (component.isEmpty || component == '.') continue;
    if (component == '..') throw StateError('Unsafe directory path: $path');
    prefix = '$prefix/$component';
    if (FileSystemEntity.typeSync(prefix, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw StateError('Expected an ordinary directory: $prefix');
    }
  }
}

void _writeExclusive(File file, String content) {
  _requireOrdinaryDirectory(file.parent);
  file.createSync(exclusive: true);
  file.writeAsStringSync(content, mode: FileMode.append);
}

Future<ProcessResult> _recordCommand(
  Directory run,
  String name,
  Directory cwd,
  String executable,
  List<String> arguments,
  Map<String, String> environment,
) async {
  final started = DateTime.now().toUtc();
  final result = await Process.run(
    executable,
    arguments,
    workingDirectory: cwd.path,
    environment: environment,
  );
  File('${run.path}/$name.stdout.log')
      .writeAsStringSync(result.stdout as String);
  File('${run.path}/$name.stderr.log')
      .writeAsStringSync(result.stderr as String);
  _writeJson(File('${run.path}/$name.command.json'), {
    'argv': [executable, ...arguments],
    'cwd': cwd.path,
    'environment': environment,
    'startedUtc': started.toIso8601String(),
    'finishedUtc': DateTime.now().toUtc().toIso8601String(),
    'exitCode': result.exitCode,
    'stdout': '$name.stdout.log',
    'stderr': '$name.stderr.log',
  });
  if (result.exitCode != 0) {
    throw StateError('$name exited ${result.exitCode}; see ${run.path}.');
  }
  return result;
}

Future<Map<String, Object?>> _captureRuntime() async {
  final startup = <Map<String, Object?>>[];
  for (var trial = 0; trial < _warmups + _trials; trial++) {
    final watch = Stopwatch()..start();
    final runtime = await VfRuntime.start(snapshotLimit: _snapshotLimit);
    watch.stop();
    late final Map<String, Object?> started;
    try {
      started = _owners(runtime.root, ['open']);
    } finally {
      await runtime.close();
    }
    startup.add({
      ..._sample(trial, watch.elapsedTicks),
      'afterStartup': started,
      'afterClose': _owners(runtime.root, ['closed']),
    });
  }

  const key = VfKey<int>();
  final runtime = await VfRuntime.start(
    registrations: [VfRegistration.value(key, 7)],
    snapshotLimit: _snapshotLimit,
  );
  final lookup = <Map<String, Object?>>[];
  try {
    final requester = runtime.root.openChild();
    for (var trial = 0; trial < _warmups + _trials; trial++) {
      var sum = 0;
      final watch = Stopwatch()..start();
      for (var i = 0; i < _iterations; i++) {
        sum += await requester.resolve(key);
      }
      watch.stop();
      if (sum != 7 * _iterations) {
        throw StateError('Unexpected lookup checksum.');
      }
      lookup.add({
        ..._sample(trial, watch.elapsedTicks),
        'checksum': sum,
        'afterSample': _owners(runtime.root, ['open', 'open']),
      });
    }
  } finally {
    await runtime.close();
  }
  return {
    'stopwatchFrequencyHz': Stopwatch().frequency,
    'startup': startup,
    'lookup': lookup,
    'afterLookupClose': _owners(runtime.root, ['closed']),
  };
}

Map<String, Object?> _sample(int trial, int ticks) => {
  'trial': trial + 1,
  'phase': trial < _warmups ? 'warmup' : 'measured',
  'ticks': ticks,
};

Map<String, Object?> _owners(VfScope scope, List<String> expectedStates) {
  final tree = scope.snapshotTree();
  final rows = tree.scopes;
  if (tree.scopesTruncated ||
      !_sameItems(rows.map((row) => row['state']), expectedStates) ||
      rows.any(
        (row) =>
            row['pendingCreations'] != 0 || row['activeResourceCount'] != 0,
      )) {
    throw StateError('Unexpected retained owners: $rows');
  }
  return {'scopes': rows, 'scopeTreeTruncated': tree.scopesTruncated};
}

bool _sameItems(Iterable<Object?> left, Iterable<Object?> right) {
  final first = left.iterator;
  final second = right.iterator;
  while (first.moveNext()) {
    if (!second.moveNext() || first.current != second.current) return false;
  }
  return !second.moveNext();
}

Map<String, dynamic> _readResult(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

Map<String, Object?> _summarize(Object? values, int operations) {
  final samples = (values as List<dynamic>).cast<Map<String, dynamic>>();
  if (samples.length != _warmups + _trials) {
    throw StateError(
      'Expected ${_warmups + _trials} samples, got ${samples.length}.',
    );
  }
  final ticks = <int>[];
  for (final (index, sample) in samples.indexed) {
    final measured = index >= _warmups;
    final elapsed = sample['ticks'];
    if (sample['trial'] != index + 1 ||
        sample['phase'] != (measured ? 'measured' : 'warmup') ||
        elapsed is! int ||
        elapsed <= 0) {
      throw StateError('Invalid sample at trial ${index + 1}: $sample');
    }
    if (measured) ticks.add(elapsed);
  }
  ticks.sort();
  return {
    'operationsPerSample': operations,
    'measuredSamples': ticks.length,
    'p50TicksPerSample': ticks[(0.50 * ticks.length).ceil() - 1],
    'p95TicksPerSample': ticks[(0.95 * ticks.length).ceil() - 1],
  };
}

String _json(Object? data) => const JsonEncoder.withIndent('  ').convert(data);

void _writeJson(File file, Object? data) =>
    file.writeAsStringSync('${_json(data)}\n');

const _navigationTest = r'''
void main() {
  testWidgets('MVP controlled navigation push/pop', (tester) async {
    const output = String.fromEnvironment('VF_MVP_NAVIGATION_OUTPUT');
    expect(output, isNotEmpty);
    final runtime = await VfRuntime.start(snapshotLimit: __SNAPSHOT_LIMIT__);
    final adapter = VfGoRouterAdapter(parent: runtime.root, routes: _routes);
    final detail = VfNavigationConformanceSuite(createRouter: () => adapter)
        .detailRoute;
    final samples = <Map<String, Object?>>[];
    try {
      await tester.pumpWidget(MaterialApp.router(routerConfig: adapter.native));
      await tester.pumpAndSettle();
      final initial = _navigationOwners(runtime, adapter);
      final initialRows = initial['scopes'] as List<Map<String, Object?>>;
      expect(initialRows.map((row) => row['state']), ['open', 'open']);
      expect(initial['routeCount'], 1);
      expect(adapter.current?.name, 'home');
      expect(find.text('home'), findsOneWidget);
      for (var trial = 0; trial < __WARMUPS__ + __TRIALS__; trial++) {
        final watch = Stopwatch()..start();
        var successfulPops = 0;
        var expectedResults = 0;
        for (var i = 0; i < __ITERATIONS__; i++) {
          final push = adapter.push<String>(detail);
          await tester.pumpAndSettle();
          if (await completeWithFrames(tester, adapter.pop<String>('result'))) {
            successfulPops++;
          }
          if (await completeWithFrames(tester, push) == 'result') {
            expectedResults++;
          }
          await tester.pumpAndSettle();
        }
        watch.stop();
        expect(successfulPops, __ITERATIONS__);
        expect(expectedResults, __ITERATIONS__);
        expect(adapter.current?.name, 'home');
        expect(find.text('home'), findsOneWidget);
        final retained = _navigationOwners(runtime, adapter);
        expect(retained, initial);
        samples.add({
          'trial': trial + 1,
          'phase': trial < __WARMUPS__ ? 'warmup' : 'measured',
          'ticks': watch.elapsedTicks,
          'successfulPops': successfulPops,
          'expectedResults': expectedResults,
          'afterSample': retained,
        });
      }
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
    final closed = _navigationOwners(runtime, adapter);
    final closedRows = closed['scopes'] as List<Map<String, Object?>>;
    expect(closedRows.map((row) => row['state']), ['closed']);
    expect(closed['routeCount'], 0);
    File(output).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({
        'stopwatchFrequencyHz': Stopwatch().frequency,
        'pushPopPairs': samples,
        'afterClose': closed,
      })}\n',
    );
  });
}

Map<String, Object?> _navigationOwners(
  VfRuntime runtime,
  VfGoRouterAdapter adapter,
) {
  final tree = runtime.root.snapshotTree();
  final navigation = adapter.diagnosticSnapshot();
  expect(tree.scopesTruncated, isFalse);
  expect(navigation['truncated'], isFalse);
  for (final owner in tree.scopes) {
    expect(owner['pendingCreations'], 0);
    expect(owner['activeResourceCount'], 0);
  }
  return {
    'scopes': tree.scopes,
    'scopeTreeTruncated': tree.scopesTruncated,
    'routeCount': navigation['routeCount'],
    'routes': navigation['routes'],
  };
}
''';
