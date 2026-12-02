import 'dart:convert';
import 'dart:io';

const _matrix = 'integration_tests/mvp/required_cases.json';
const _roles = {
  'cli': 'vf-inspect',
  'devtools': 'devtools-extension',
  'mcp': 'stdio-mcp',
};
const _sessionId = 'session-contract-001';
const _identity = {
  'appId': 'com.example.vf_acceptance',
  'environment': 'dev',
  'instanceId': 'instance-contract-001',
  'sessionId': _sessionId,
};
const _time = '2026-11-25T10:00:00Z';
const _testSdk = {
  'flutterPath': '/toolchain/flutter',
  'flutterVersion': '3.50.0',
  'dartPath': '/toolchain/dart',
  'dartVersion': '3.14.0',
};
const _testVf = {'executable': '/toolchain/vf', 'version': '0.0.1'};

Future<void> main() async {
  final temporary = Directory(Directory.systemTemp.resolveSymbolicLinksSync());
  final root = temporary.createTempSync('vf-evidence-test-only-');
  try {
    final evidence = Directory('${root.path}/evidence')..createSync();
    final artifact = ['--cases', _matrix, '--evidence', evidence.path];
    await _blocked('artifact', artifact, 'android-dev-run:');
    await _blocked('artifact', artifact, 'web-history-forward:');
    final internal = [...artifact, '--scope', 'internal-ios-web'];
    await _blocked(
      'artifact',
      internal,
      '78 evidence checks blocked.',
      without: ['android-dev-run:', 'ios-dev-vscode:', 'web-dev-intellij:'],
    );
    await _blocked('artifact', internal, 'ios-dev-make:');
    await _blocked('artifact', internal, 'web-history-forward:');
    await _blocked('artifact', internal, 'generated-create:');
    final reduced = File('${root.path}/reduced.json');
    _writeJson(reduced, {'schemaVersion': 1, 'cases': []});
    await _blocked('artifact', [
      '--cases',
      reduced.path,
      '--evidence',
      evidence.path,
    ], 'differs from the checked-in required cases');
    await _blocked('artifact', [
      '--cases',
      reduced.path,
      '--evidence',
      evidence.path,
      '--scope',
      'internal-ios-web',
    ], 'differs from the checked-in required cases');

    final record = _writeBuild(evidence);
    await _blocked('artifact', artifact, 'test-only records cannot verify');
    await _blocked('artifact', artifact, 'android-prod-release-negative:');
    final build = File('${evidence.path}/build.apk');
    build.writeAsStringSync('altered bytes of a test-only fixture');
    await _blocked('artifact', artifact, 'bytes or checksum record');
    final recordFile = File(
      '${evidence.path}/cases/android-dev-debug-build.json',
    );
    const padded = 'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq';
    const paddedDigest =
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1';
    build.writeAsStringSync(padded);
    File('${evidence.path}/build.sha256').writeAsStringSync(paddedDigest);
    _writeJson(recordFile, {
      ...record,
      'observations': {
        ...(record['observations']! as Map<String, Object?>),
        'artifactSha256': paddedDigest,
      },
    });
    await _blocked('artifact', artifact, 'test-only records cannot verify');
    _writeJson(recordFile, {...record, 'mode': 'release'});
    await _blocked(
      'artifact',
      artifact,
      'matching case, target, environment and mode',
    );
    _writeJson(recordFile, {
      ...record,
      'artifacts': {
        ...(record['artifacts']! as Map<String, Object?>),
        'buildArtifact': '../outside.apk',
      },
    });
    await _blocked('artifact', artifact, 'safe relative evidence path');
    build.deleteSync();
    final outside = File('${root.path}/outside.apk')
      ..writeAsStringSync('test-only');
    Link(build.path).createSync(outside.path);
    _writeJson(recordFile, record);
    await _blocked('artifact', artifact, 'symlink or non-file');

    await _checkProvenance(Directory('${root.path}/provenance')..createSync());

    final captures = Directory('${root.path}/captures')..createSync();
    final path = {
      for (final role in _roles.keys) role: '${captures.path}/$role.json',
    };
    final log = File('${captures.path}/events.jsonl');
    final parity = [
      '--session',
      _sessionId,
      for (final entry in path.entries) ...['--${entry.key}', entry.value],
      '--jsonl',
      log.path,
    ];
    await _blocked('session_parity', parity, 'missing evidence');
    for (final role in _roles.keys) {
      _writeJson(File(path[role]!), _capture(role));
    }
    log.writeAsStringSync('${jsonEncode(_event())}\n');
    await _blocked(
      'session_parity',
      parity,
      'test-only captures cannot verify',
    );
    final mcp = _capture('mcp');
    _writeJson(File(path['mcp']!), {
      ...mcp,
      for (final section in ['snapshot', 'events'])
        section: {
          'protocolVersion': '2025-11-25',
          'calledTool': 'vf_$section',
          'listedTools': ['vf_snapshot', 'vf_events'],
          'readOnlyHint': true,
          'childExitCode': 0,
          'responseText': jsonEncode(mcp[section]),
        },
    });
    await _blocked(
      'session_parity',
      parity,
      'test-only captures cannot verify',
    );
    _writeJson(
      File(path['mcp']!),
      _capture('mcp', operation: 'different-action'),
    );
    await _blocked('session_parity', parity, 'metadata disagree');
    _writeJson(File(path['mcp']!), {
      ..._capture('mcp'),
      'captureId': 'capture-cli',
    });
    await _blocked('session_parity', parity, 'distinct, safe captureId');
    _writeJson(File(path['mcp']!), {
      ..._capture('mcp'),
      'providedSecret': {'accessToken': 'synthetic-value'},
    });
    await _blocked('session_parity', parity, 'unredacted sensitive field');
    _writeJson(File(path['mcp']!), _capture('mcp', session: 'another-session'));
    await _blocked('session_parity', parity, 'identity disagrees');
    _writeJson(File(path['mcp']!), _capture('mcp'));
    log.writeAsStringSync('${jsonEncode(_event())}\n${jsonEncode(_event())}\n');
    await _blocked('session_parity', parity, 'duplicate, unordered or gapped');
    log.writeAsStringSync('${jsonEncode(_event(sequence: 2))}\n');
    await _blocked('session_parity', parity, 'missing client event sequences');
    final linked = Link('${root.path}/linked-captures')
      ..createSync(captures.path);
    await _blocked('session_parity', [
      ...parity,
      '--evidence',
      '${linked.path}/',
    ], 'missing evidence directory or symlink');
    await _blocked('session_parity', [
      ...parity,
      '--evidence',
      '${captures.path}/../captures',
    ], 'traversal components');
    stdout.writeln('Test-only evidence validator checks passed.');
  } finally {
    root.deleteSync(recursive: true);
  }
}

Map<String, Object?> _writeBuild(Directory root) {
  const checksum =
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
  const cases = 'android-dev-debug-build';
  final entry = <String, Object?>{
    'schemaVersion': 1,
    'evidenceKind': 'test-only',
    'caseId': cases,
    'target': 'android',
    'environment': 'dev',
    'mode': 'debug',
    'workingDirectory': '/fixture/vf_acceptance',
    'sdk': _testSdk,
    'vf': _testVf,
    'selectedTarget': 'physical-target-fixture',
    'argv': [
      '/toolchain/vf',
      'build',
      'apk',
      '--env=dev',
      '--debug',
      '--target',
      'lib/acceptance_main.dart',
    ],
    'outcome': 'built',
    'exitCode': 0,
    'observations': {
      'acceptanceEntryPointChecked': true,
      'effectiveEnvironment': 'dev',
      'logicalAppId': 'com.example.vf_acceptance',
      'nativeIdentity': 'com.example.vf_acceptance.dev',
      'artifactSha256': checksum,
    },
    'artifacts': {
      'buildLog': 'build.log',
      'buildArtifact': 'build.apk',
      'checksumRecord': 'build.sha256',
      'artifactMetadata': 'metadata.json',
    },
  };
  Directory('${root.path}/cases').createSync();
  _writeJson(File('${root.path}/cases/$cases.json'), entry);
  File('${root.path}/build.log')
      .writeAsStringSync('Test-only build transcript');
  File('${root.path}/build.apk').writeAsStringSync('abc');
  File('${root.path}/build.sha256').writeAsStringSync('$checksum  build.apk');
  _writeJson(File('${root.path}/metadata.json'), {'evidenceKind': 'test-only'});
  return entry;
}

Future<void> _checkProvenance(Directory root) async {
  const envPath = 'config/.env.dev';
  const original =
      '# Public runtime configuration for the dev environment.\n'
      'VF_ENV=dev\n'
      'VF_API_URL=https://dev-api.example.com\n'
      'VF_WEB_ORIGIN=https://dev.example.com\n'
      'VF_DEBUG_INSPECTION=true\n';
  const originalHash =
      '2d8b03a03721286a705ebe0af64e978abb82e11c48be2ae715f580ac2ab88b8c';
  const fixtureHash =
      '5cc8ba5f3498c06a5096e139dd7236dde2e8d0e7830f5a19a52d15cf57a64abc';
  const controlEditHash =
      'c34fca95079924f127bc57c49744ea96b9ceb150e8dbf985ce265186153a6f8c';
  const webOrigin = 'http://127.0.0.1:5171';
  const fixtureInputs = {
    envPath: {
      'original': original,
      'VF_API_URL': 'http://127.0.0.1:8787',
      'VF_WEB_ORIGIN': webOrigin,
    },
  };
  const additions = [
    'lib/acceptance_main.dart',
    'lib/acceptance_app.dart',
    'lib/acceptance_flow.dart',
    'lib/acceptance_home.dart',
    'lib/acceptance_detail.dart',
    'lib/acceptance_controller.dart',
    'test/acceptance_flow_test.dart',
    'test/acceptance_test_actions.dart',
    'test/acceptance_test_transport.dart',
    'integration_test/acceptance_flow_test.dart',
  ];
  const environments = ['dev', 'staging', 'prod'];
  final generated = {
    for (final path in [
      'vf.yaml',
      'lib/main.dart',
      'lib/framework/vf.dart',
      'lib/framework/starter_config.dart',
      for (final env in environments) 'config/.env.$env',
      'android/app/build.gradle.kts',
      'android/app/src/main/AndroidManifest.xml',
      'ios/Runner.xcodeproj/project.pbxproj',
      'ios/Runner/Info.plist',
      'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage@2x.png',
      'ios/Flutter/Profile.xcconfig',
      for (final mode in ['Debug', 'Profile', 'Release'])
        for (final env in environments) 'ios/Flutter/$mode-$env.xcconfig',
      for (final env in environments)
        'ios/Runner.xcodeproj/xcshareddata/xcschemes/$env.xcscheme',
      'web/index.html',
      'Makefile',
      '.vscode/launch.json',
      '.vscode/tasks.json',
      '.run/Development.run.xml',
      '.run/Staging.run.xml',
      '.run/Production.run.xml',
    ])
      path: originalHash,
  };
  final withAdditions = {
    ...generated,
    for (final path in additions) path: originalHash,
  };
  final withFixture = {...withAdditions, envPath: fixtureHash};
  final matrix = jsonDecode(File(_matrix).readAsStringSync()) as Map;
  final cases = (matrix['cases'] as List).cast<Map<String, Object?>>();

  void writeRecord(
    String id,
    Map<String, Object?> observations,
    Map<String, String> artifacts, {
    List<String>? argv,
    String? selectedTarget,
  }) {
    final definition = cases.singleWhere((row) => row['id'] == id);
    final expected = definition['expected'] as Map;
    final record = File('${root.path}/cases/$id.json');
    record.parent.createSync(recursive: true);
    // Synthetic records reach relationship checks in a matrix that must block.
    _writeJson(record, {
      'schemaVersion': 1,
      'evidenceKind': 'actual',
      'caseId': id,
      for (final key in ['target', 'environment', 'mode']) key: definition[key],
      'workingDirectory': id == 'generated-create'
          ? '/fixture'
          : '/fixture/vf_acceptance',
      'sdk': _testSdk,
      'vf': _testVf,
      'selectedTarget': selectedTarget,
      if (argv != null)
        'argv': argv
      else
        'interaction': definition['interaction'],
      'exitCode': argv == null ? null : 0,
      'outcome': expected['outcome'],
      'observations': observations,
      'artifacts': artifacts,
    });
  }

  void writeOverlay(
    Map<String, Object?> hashes, {
    Map<String, Object?>? inputs,
    List<String> paths = additions,
  }) {
    _writeJson(File('${root.path}/after.json'), hashes);
    writeRecord(
      'generated-overlay',
      {
        'sourceVersionsChecked': true,
        'scriptedAdditionsOnly': true,
        'overlayPaths': paths,
        'postOverlayHashes': hashes,
        'fixtureInputs': ?inputs,
      },
      {
        'overlayDiff': 'overlay.diff',
        'sourceVersions': 'versions.txt',
        'postOverlayHashSet': 'after.json',
      },
    );
  }

  for (final name in ['generate.log', 'overlay.diff', 'versions.txt']) {
    File('${root.path}/$name')
        .writeAsStringSync('Synthetic provenance fixture');
  }
  void writeCreate(Map<String, Object?> hashes) {
    _writeJson(File('${root.path}/before.json'), hashes);
    writeRecord(
      'generated-create',
      {
        'freshOutsideWorkspace': true,
        'generatedDirectory': '/fixture/vf_acceptance',
        'inputVersions': {'vf_cli': '0.0.1'},
        'generatedHashes': hashes,
      },
      {'generationLog': 'generate.log', 'generatedHashSet': 'before.json'},
      argv: ['/toolchain/vf', 'create', 'vf_acceptance'],
    );
  }

  final args = ['--cases', _matrix, '--evidence', root.path];
  writeCreate(generated);
  writeOverlay(withAdditions);
  await _blocked(
    'artifact',
    args,
    'android-dev-run:',
    without: ['generated-create:', 'generated-overlay:'],
  );

  writeOverlay(withFixture, inputs: fixtureInputs);
  await _blocked(
    'artifact',
    args,
    'android-dev-run:',
    without: ['generated-create:', 'generated-overlay:'],
  );

  writeOverlay(withFixture);
  await _blocked('artifact', args, 'generated-overlay:');
  writeOverlay(
    withFixture,
    inputs: fixtureInputs,
    paths: additions.skip(1).toList(),
  );
  await _blocked('artifact', args, 'generated-overlay:');
  writeOverlay({
    ...withFixture,
    envPath: controlEditHash,
  }, inputs: fixtureInputs);
  await _blocked('artifact', args, 'fixture input SHA-256');
  writeOverlay(
    withFixture,
    inputs: {
      envPath: {...fixtureInputs[envPath]!, 'original': '$original\n'},
    },
  );
  await _blocked('artifact', args, 'fixture input SHA-256');
  final standaloneCr = original.replaceFirst(
    'example.com\n',
    'example.com\rVF_LOG_LEVEL=debug\n',
  );
  writeCreate({
    ...generated,
    envPath: 'f11e9c51a9911c60258355563ec43d2c2c26ff709ebacc0ab3ffc2033778fc6c',
  });
  writeOverlay(
    withFixture,
    inputs: {
      envPath: {...fixtureInputs[envPath]!, 'original': standaloneCr},
    },
  );
  await _blocked('artifact', args, 'standalone carriage return');
  writeCreate(generated);
  writeOverlay(
    withFixture,
    inputs: {
      envPath: {...fixtureInputs[envPath]!, 'VF_DEBUG_INSPECTION': 'false'},
    },
  );
  await _blocked('artifact', args, 'fixture input');
  writeOverlay(
    withFixture,
    inputs: {
      envPath: {
        ...fixtureInputs[envPath]!,
        'VF_WEB_ORIGIN': 'https://remote.example.com',
      },
    },
  );
  await _blocked('artifact', args, 'loopback');
  writeOverlay({
    ...withFixture,
    'lib/main.dart': controlEditHash,
  }, inputs: fixtureInputs);
  await _blocked('artifact', args, 'changed protected hashes');

  const releaseDigest =
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
  for (final name in [
    'build.log',
    'metadata.txt',
    'exclusion.txt',
    'transport.txt',
  ]) {
    File('${root.path}/$name')
        .writeAsStringSync('Synthetic Web release fixture');
  }
  File('${root.path}/release.zip').writeAsStringSync('abc');
  File('${root.path}/release.sha256').writeAsStringSync(releaseDigest);
  writeRecord(
    'web-dev-release-build',
    {
      'acceptanceEntryPointChecked': true,
      'effectiveEnvironment': 'dev',
      'logicalAppId': _identity['appId'],
      'artifactSha256': releaseDigest,
    },
    {
      'buildLog': 'build.log',
      'buildArtifact': 'release.zip',
      'checksumRecord': 'release.sha256',
      'artifactMetadata': 'metadata.txt',
    },
    argv: [
      '/toolchain/vf',
      'build',
      'web',
      '--env=dev',
      '--release',
      '--target',
      'lib/acceptance_main.dart',
    ],
    selectedTarget: webOrigin,
  );
  void writeReleaseRun(String origin) => writeRecord(
    'web-dev-release-negative',
    {
      'registrationExcluded': true,
      'artifactSha256': releaseDigest,
      'exactReleaseArtifactRan': true,
      'transportEndpointAbsent': true,
    },
    {'artifactExclusion': 'exclusion.txt', 'transportTrace': 'transport.txt'},
    selectedTarget: origin,
  );

  writeOverlay(withFixture, inputs: fixtureInputs);
  writeReleaseRun(webOrigin);
  await _blocked(
    'artifact',
    args,
    'android-dev-run:',
    without: [
      'generated-overlay:',
      'web-dev-release-build:',
      'web-dev-release-negative:',
    ],
  );
  writeReleaseRun('http://127.0.0.1:5179');
  await _blocked(
    'artifact',
    args,
    'web-dev-release-negative: selected Web origin differs',
    without: ['web-dev-release-build:'],
  );
  writeOverlay(withAdditions);
  await _blocked(
    'artifact',
    args,
    'web-dev-release-build: selected Web origin differs',
  );
}

Map<String, Object?> _event({
  int sequence = 1,
  String operation = 'route.open',
  String session = _sessionId,
}) => {
  'version': 1,
  'identity': {..._identity, 'sessionId': session},
  'sequence': sequence,
  'time': _time,
  'category': 'route',
  'operation': operation,
  'severity': 'info',
  'data': {'password': '[REDACTED]'},
};

Map<String, Object?> _capture(
  String role, {
  String operation = 'route.open',
  String session = _sessionId,
}) {
  final identity = {..._identity, 'sessionId': session};
  return {
    'schemaVersion': 1,
    'evidenceKind': 'test-only',
    'client': role,
    'source': _roles[role],
    'captureId': 'capture-$role',
    'capturedAt': _time,
    'snapshot': {
      'version': 1,
      'identity': identity,
      'sequence': 1,
      'time': _time,
      'partial': false,
      'sections': {
        'vf.flutter': {
          'buildMode': 'debug',
          'scopeId': 'scope-contract-001',
          'environmentRole': 'development',
          'effectiveInspectionEnabled': true,
          'effectiveMcpEnabled': true,
        },
        for (final section in [
          'scopes',
          'dependencies',
          'controllers',
          'state',
        ])
          'vf.$section': <String, Object?>{},
      },
    },
    'events': {
      'version': 1,
      'identity': identity,
      'status': 'current',
      'nextSequence': 1,
      'events': [_event(operation: operation, session: session)],
    },
  };
}

void _writeJson(File file, Map<String, Object?> value) =>
    file.writeAsStringSync(jsonEncode(value));

Future<void> _blocked(
  String tool,
  List<String> arguments,
  String detail, {
  List<String> without = const [],
}) async {
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['integration_tests/mvp/verify_$tool.dart', ...arguments],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 1 ||
      !result.stderr.toString().contains(detail) ||
      without.any(result.stderr.toString().contains) ||
      result.stdout.toString().isNotEmpty) {
    final firstLines = const LineSplitter()
        .convert(result.stderr.toString())
        .where((line) => without.isEmpty || without.any(line.contains))
        .take(3);
    throw StateError(
      'Expected $tool to block ($detail): ${firstLines.join('\n')}',
    );
  }
}
