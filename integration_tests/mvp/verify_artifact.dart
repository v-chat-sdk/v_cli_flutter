import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'verify_session_parity.dart' as evidence;
import 'verify_session_parity.dart' show JsonObject;

const _targets = ['android', 'ios', 'web'];
const _internalIosWebScope = 'internal-ios-web';
const _environments = ['dev', 'staging', 'prod'];
const _acceptanceAppId = 'com.example.vf_acceptance';
const _acceptanceOverlayFiles = {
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
};
const _fixtureSourceFiles = {'pubspec.yaml', 'pubspec.lock'};
const _fixtureInputKeys = {'VF_API_URL', 'VF_WEB_ORIGIN'};
const _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};
final _protectedGeneratedFiles = {
  'vf.yaml',
  'lib/main.dart',
  'lib/framework/vf.dart',
  'lib/framework/starter_config.dart',
  'config/.env.dev',
  'config/.env.staging',
  'config/.env.prod',
  'android/app/build.gradle.kts',
  'android/app/src/main/AndroidManifest.xml',
  'ios/Runner.xcodeproj/project.pbxproj',
  'ios/Runner/Info.plist',
  'ios/Flutter/Profile.xcconfig',
  for (final configuration in ['Debug', 'Profile', 'Release'])
    for (final environment in _environments)
      'ios/Flutter/$configuration-$environment.xcconfig',
  'ios/Runner.xcodeproj/xcshareddata/xcschemes/dev.xcscheme',
  'ios/Runner.xcodeproj/xcshareddata/xcschemes/staging.xcscheme',
  'ios/Runner.xcodeproj/xcshareddata/xcschemes/prod.xcscheme',
  'web/index.html',
  'Makefile',
  '.vscode/launch.json',
  '.vscode/tasks.json',
  '.run/Development.run.xml',
  '.run/Staging.run.xml',
  '.run/Production.run.xml',
};
final _sha256 = RegExp(r'^[a-f0-9]{64}$');
final _version = RegExp(r'^\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.+-]+)?$');
final _textArtifact = RegExp(
  r'\.(?:txt|log|json|jsonl|ndjson|ya?ml|diff|patch|csv|sha256|xml|md)$',
  caseSensitive: false,
);

Future<void> main(List<String> args) async {
  const usage =
      'Usage: verify_artifact.dart --cases <required_cases.json> '
      '--evidence <directory> [--scope $_internalIosWebScope]';
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(usage);
    return;
  }
  final options = evidence.parseEvidenceOptions(
    args,
    required: {'cases', 'evidence'},
    optional: {'scope'},
  );
  final scope = options?['scope'];
  if (options == null || (scope != null && scope != _internalIosWebScope)) {
    stderr.writeln(usage);
    exitCode = 64;
    return;
  }
  try {
    final matrix = _readCases(File(options['cases']!));
    final cases = scope == _internalIosWebScope
        ? matrix.where(_isInternalIosWebCase).toList()
        : matrix;
    final root = evidence.openEvidenceRoot(options['evidence']!);
    final failures = await _verifyRecords(root, cases);
    if (failures.isEmpty) {
      stdout.writeln(
        'Evidence records verified for ${cases.length} required cases'
        '${scope == null ? '' : ' ($scope)'}.',
      );
    } else {
      for (final error in failures) {
        stderr.writeln('BLOCKED: $error');
      }
      stderr.writeln('${failures.length} evidence checks blocked.');
      exitCode = 1;
    }
  } on FormatException catch (error) {
    stderr.writeln('BLOCKED: ${error.message}');
    exitCode = 1;
  } on FileSystemException {
    stderr.writeln('BLOCKED: could not read the evidence matrix or directory.');
    exitCode = 1;
  }
}

bool _isInternalIosWebCase(JsonObject item) {
  final id = item['id']! as String;
  return item['target'] != 'android' &&
      !id.endsWith('-vscode') &&
      !id.endsWith('-intellij');
}

List<JsonObject> _readCases(File input) {
  final canonical = File.fromUri(
    Platform.script.resolve('required_cases.json'),
  );
  for (final file in [input, canonical]) {
    evidence.requireEvidence(
      FileSystemEntity.typeSync(file.path, followLinks: false) ==
          FileSystemEntityType.file,
      'required cases are missing or not in a regular matrix file',
    );
  }
  final matrix = evidence.readEvidenceJson(input, 'required cases matrix');
  evidence.requireEvidence(
    _sameJson(matrix, evidence.readEvidenceJson(canonical, 'canonical matrix')),
    'input matrix differs from the checked-in required cases',
  );
  final rows = matrix['cases'];
  evidence.requireEvidence(
    matrix['schemaVersion'] is int &&
        matrix['schemaVersion'] == 1 &&
        rows is List &&
        rows.isNotEmpty,
    'invalid required cases schema',
  );
  final ids = <String>{};
  return [for (final row in rows! as List) _verifyCaseDefinition(row, ids)];
}

JsonObject _verifyCaseDefinition(Object? row, Set<String> ids) {
  final item = evidence.evidenceObject(row, 'required case');
  final id = item['id'];
  final target = item['target'];
  final environment = item['environment'];
  final mode = item['mode'];
  final roles = item['artifacts'];
  final argv = item['argv'];
  final interaction = item['interaction'];
  final expected = evidence.evidenceObject(
    item['expected'],
    'expected outcome',
  );
  final checks = evidence.evidenceObject(expected['checks'], 'expected checks');
  evidence.requireEvidence(
    evidence.isEvidenceIdentifier(id) &&
        ids.add(id! as String) &&
        evidence.isEvidenceIdentifier(item['taskId']) &&
        const {'host', ..._targets}.contains(target) &&
        (environment == null || _environments.contains(environment)) &&
        (mode == null || const {'debug', 'release'}.contains(mode)) &&
        (target != 'host' || (environment == null && mode == null)) &&
        const {
          'live',
          'artifact',
          'ownership',
          'graph',
          'policy',
          'attachment',
          'workflow',
          'provenance',
        }.contains(item['evidenceType']) &&
        const {
          'workspace',
          'outside-workspace',
          'generated-app',
        }.contains(item['workingDirectory']) &&
        item['evidencePath'] == 'cases/$id.json' &&
        evidence.isEvidenceIdentifier(expected['outcome']) &&
        checks.isNotEmpty &&
        roles is List &&
        roles.isNotEmpty &&
        roles.every(evidence.isEvidenceIdentifier) &&
        roles.toSet().length == roles.length &&
        ((argv == null && _nonemptyText(interaction)) ||
            (interaction == null &&
                _textList(argv) &&
                argv is List &&
                argv.isNotEmpty &&
                expected['exitCodes'] is List &&
                (expected['exitCodes']! as List).isNotEmpty &&
                (expected['exitCodes']! as List).every(
                  (value) => value is int,
                ))),
    'invalid or duplicate required case definition',
  );
  return item;
}

Future<List<String>> _verifyRecords(
  Directory root,
  List<JsonObject> cases,
) async {
  final failures = <String>[];
  final valid = <String, JsonObject>{};
  final exclusive = <File>[];
  for (final item in cases) {
    final id = item['id']! as String;
    try {
      final recordFile = evidence.openEvidenceFile(
        root,
        item['evidencePath'],
        id,
      );
      final record = evidence.readEvidenceJson(recordFile, id);
      final uniqueFiles = await _verifyRecord(root, item, record, recordFile);
      evidence.requireEvidence(
        !uniqueFiles.any(
          (file) => exclusive.any(
            (prior) => FileSystemEntity.identicalSync(prior.path, file.path),
          ),
        ),
        'build artifacts and independent capture files must be unique across cases',
      );
      exclusive.addAll(uniqueFiles);
      valid[id] = record;
    } on FormatException catch (error) {
      failures.add('$id: ${error.message}');
    } on FileSystemException {
      failures.add('$id: could not read evidence files');
    }
  }
  await _verifyRelationships(valid, failures);
  return failures;
}

Future<List<File>> _verifyRecord(
  Directory root,
  JsonObject item,
  JsonObject record,
  File recordFile,
) async {
  evidence.checkRedaction(record, 'case record');
  evidence.requireEvidence(
    record['schemaVersion'] is int &&
        record['schemaVersion'] == 1 &&
        const {'actual', 'test-only'}.contains(record['evidenceKind']) &&
        record['caseId'] == item['id'] &&
        [
          'target',
          'environment',
          'mode',
        ].every((key) => record.containsKey(key) && record[key] == item[key]) &&
        _absolutePath(record['workingDirectory']),
    'record needs matching case, target, environment and mode',
  );
  final sdk = evidence.evidenceObject(record['sdk'], 'SDK');
  final vf = evidence.evidenceObject(record['vf'], 'installed VF CLI');
  evidence.requireEvidence(
    _absolutePath(sdk['flutterPath']) &&
        sdk['flutterVersion'] == '3.50.0' &&
        _absolutePath(sdk['dartPath']) &&
        sdk['dartVersion'] == '3.14.0' &&
        _absolutePath(vf['executable']) &&
        vf['version'] is String &&
        _version.hasMatch(vf['version']! as String),
    'record needs the resolved Flutter 3.50.0, Dart 3.14.0 and installed VF CLI',
  );
  final selection = record['selectedTarget'];
  final origin = _origin(selection);
  evidence.requireEvidence(
    record.containsKey('selectedTarget') &&
        switch (item['target']) {
          'host' => selection == null,
          'web' => origin != null,
          _ => evidence.isEvidenceIdentifier(selection),
        },
    'record needs a selected native target or a Web origin',
  );

  final expected = evidence.evidenceObject(
    item['expected'],
    'expected outcome',
  );
  final observations = evidence.evidenceObject(
    record['observations'],
    'observations',
  );
  evidence.requireEvidence(
    record['outcome'] == expected['outcome'] && record.containsKey('exitCode'),
    'observed outcome does not match the required outcome',
  );
  if (item['argv'] case final List argv) {
    evidence.requireEvidence(
      !record.containsKey('interaction') &&
          record['exitCode'] is int &&
          (expected['exitCodes']! as List).contains(record['exitCode']) &&
          _commandMatches(argv, record['argv'], {
            'vf': vf['executable'],
            'flutter': sdk['flutterPath'],
            'dart': sdk['dartPath'],
            'target': selection,
            'hostname': origin?.host,
            'port': origin?.port.toString(),
            'nativeIdentity': observations['nativeIdentity'],
          }),
      'invocation argv or exit code differs from the required command',
    );
  } else {
    evidence.requireEvidence(
      record['exitCode'] == null &&
          !record.containsKey('argv') &&
          record['interaction'] == item['interaction'],
      'manual action differs from the required interaction',
    );
  }
  for (final entry in (expected['checks']! as JsonObject).entries) {
    evidence.requireEvidence(
      observations.containsKey(entry.key) &&
          _observationMatches(entry.value, observations[entry.key], record),
      'missing or invalid observation ${entry.key}',
    );
  }

  final refs = evidence.evidenceObject(record['artifacts'], 'artifact paths');
  final roles = (item['artifacts']! as List).cast<String>();
  evidence.requireEvidence(
    refs.length == roles.length && refs.keys.toSet().containsAll(roles),
    'artifact roles differ from the required evidence',
  );
  final files = <String, File>{};
  for (final role in roles) {
    final file = evidence.openEvidenceFile(root, refs[role], role);
    evidence.requireEvidence(
      ![
        recordFile,
        ...files.values,
      ].any((other) => FileSystemEntity.identicalSync(other.path, file.path)),
      'artifact roles need distinct files outside their case record',
    );
    files[role] = file;
    if (_textArtifact.hasMatch(file.path) &&
        !const {'cli', 'devtools', 'mcp', 'jsonl'}.contains(role)) {
      _checkTextArtifact(file, role);
    }
  }

  if (item['evidenceType'] == 'attachment') {
    final parsed = evidence.verifySessionParity(
      files,
      sessionId: observations['sessionId']! as String,
    );
    evidence.requireEvidence(
      parsed.identity.environment == record['environment'] &&
          parsed.identity.appId == observations['logicalAppId'] &&
          parsed.identity.instanceId == observations['instanceId'] &&
          parsed.operations[observations['markerSequence']] ==
              observations['markerOperation'],
      'the required live marker or selected identity is absent from parity evidence',
    );
  }
  if (files['checksumRecord'] case final checksum?) {
    final text = evidence.readEvidenceText(checksum, 'checksum record');
    final digest = await _artifactDigest(files['buildArtifact']!);
    evidence.requireEvidence(
      digest == observations['artifactSha256'] &&
          text.split(RegExp(r'\s+')).contains(observations['artifactSha256']),
      'build artifact bytes or checksum record do not match the recorded digest',
    );
  }
  for (final (role, field) in [
    ('generatedHashSet', 'generatedHashes'),
    ('postOverlayHashSet', 'postOverlayHashes'),
  ]) {
    if (files[role] case final ledger?) {
      evidence.requireEvidence(
        _sameJson(evidence.readEvidenceJson(ledger, role), observations[field]),
        '$role must contain the recorded path-to-SHA-256 map',
      );
    }
  }
  evidence.requireEvidence(
    record['evidenceKind'] == 'actual',
    'test-only records cannot verify required evidence',
  );
  return [
    for (final role in [
      'buildArtifact',
      'cli',
      'devtools',
      'mcp',
      'jsonl',
      'artifactExclusion',
      'transportTrace',
    ])
      ?files[role],
  ];
}

void _checkTextArtifact(File file, String role) {
  final text = evidence.readEvidenceText(
    file,
    role,
    maxBytes: 16 * 1024 * 1024,
  );
  final lower = file.path.toLowerCase();
  if (lower.endsWith('.json')) {
    Object? document;
    try {
      document = jsonDecode(text);
    } on FormatException {
      throw FormatException('$role contains invalid JSON');
    }
    evidence.checkRedaction(document, role);
  } else {
    evidence.checkRedaction(text, role);
  }
}

bool _commandMatches(
  List<Object?> expected,
  Object? provided,
  Map<String, Object?> bindings,
) {
  if (!_textList(provided)) return false;
  final actual = (provided! as List).cast<String>();
  if (actual.length != expected.length) return false;
  final placeholder = RegExp(r'^\{\{([a-zA-Z]+)\}\}$');
  for (var i = 0; i < expected.length; i++) {
    final arg = expected[i]! as String;
    final value = actual[i];
    final symbol = placeholder.firstMatch(arg)?.group(1);
    if (symbol == 'infoPlist') {
      if (!_absolutePath(value) || !value.endsWith('/Info.plist')) return false;
    } else if (symbol == 'apk') {
      if (!_absolutePath(value) || !value.endsWith('.apk')) return false;
    } else if (symbol != null) {
      if (bindings[symbol] != value) return false;
    } else if (i == 0 && _absolutePath(value)) {
      if (Uri.file(value).pathSegments.last != arg) return false;
    } else if (value != arg) {
      return false;
    }
  }
  return true;
}

bool _observationMatches(Object? rule, Object? value, JsonObject record) {
  return switch (rule) {
    'absolutePath' => _absolutePath(value),
    'identifier' => evidence.isEvidenceIdentifier(value),
    'logicalAppId' => value == _acceptanceAppId,
    'nativeIdentity' => value == _nativeIdentity(record),
    'environment' => value == record['environment'],
    'httpDestination' => _httpDestination(value) != null,
    'targetIdentity' =>
      record['target'] == 'web'
          ? _origin(value) != null &&
                _origin(value) == _origin(record['selectedTarget'])
          : value == _nativeIdentity(record),
    'positiveInt' => value is int && value > 0,
    'sha256' => value is String && _sha256.hasMatch(value),
    'stringMap' =>
      value is JsonObject &&
          value.isNotEmpty &&
          value.values.every(_nonemptyText),
    'publicSettings' => value is JsonObject && value.isNotEmpty,
    'hashMap' =>
      value is JsonObject &&
          value.isNotEmpty &&
          value.entries.every(
            (entry) =>
                evidence.isRelativeEvidencePath(entry.key) &&
                entry.value is String &&
                _sha256.hasMatch(entry.value! as String),
          ),
    'overlayPaths' =>
      value is List &&
          value.toSet().length == value.length &&
          value.toSet().containsAll(_acceptanceOverlayFiles) &&
          value.every(
            (path) =>
                _acceptanceOverlayFiles.contains(path) ||
                _fixtureSourceFiles.contains(path),
          ),
    'hotReload' =>
      value == 'verified' ||
          (value is JsonObject &&
              value.length == 2 &&
              value['status'] == 'unsupported' &&
              _nonemptyText(value['reason'])),
    int() => value is int && value == rule,
    bool() => value is bool && value == rule,
    _ => false,
  };
}

String _nativeIdentity(JsonObject record) {
  final base = record['target'] == 'ios'
      ? 'com.example.vfAcceptance'
      : _acceptanceAppId;
  final environment = record['environment'];
  return environment == 'prod' ? base : '$base.$environment';
}

Future<void> _verifyRelationships(
  Map<String, JsonObject> records,
  List<String> failures,
) async {
  JsonObject? observations(String id) =>
      records[id]?['observations'] as JsonObject?;
  void verify(bool condition, String error) {
    if (!condition) failures.add(error);
  }

  final create = observations('generated-create');
  final overlay = observations('generated-overlay');
  Map<String, Uri>? fixtureWebOrigins;
  if (create != null) {
    final generated = create['generatedHashes']! as JsonObject;
    final directory = create['generatedDirectory']! as String;
    verify(
      directory ==
          _join(
            records['generated-create']!['workingDirectory']! as String,
            'vf_acceptance',
          ),
      'generated-create: recorded project must match vf create working directory',
    );
    verify(
      generated.keys.toSet().containsAll(_protectedGeneratedFiles),
      'generated-create: protected native, environment, starter, facade or entry-point hashes are missing',
    );
    final sameFixture = records.entries.where(
      (entry) =>
          entry.key == 'generated-overlay' ||
          entry.key == 'controlled-ownership' ||
          entry.key.endsWith('-run') ||
          entry.key.endsWith('-build') ||
          entry.key.endsWith('-untouched-starter'),
    );
    for (final row in sameFixture) {
      verify(
        row.value['workingDirectory'] == directory,
        '${row.key}: working directory differs from the retained generated app',
      );
    }
    if (overlay != null) {
      try {
        fixtureWebOrigins = await _verifyOverlay(generated, overlay);
      } on FormatException catch (error) {
        failures.add('generated-overlay: ${error.message}');
      }
    }
    for (final row in records.entries) {
      verify(
        _sameJson(row.value['sdk'], records['generated-create']!['sdk']) &&
            _sameJson(row.value['vf'], records['generated-create']!['vf']),
        '${row.key}: resolved SDK or installed CLI differs from generation',
      );
    }
  }

  final inspectedSessions = <Object?>{};
  final inspectedInstances = <Object?>{};
  for (final target in _targets) {
    final nativeOrWebIdentities = <Object?>{};
    final destinations = <Uri>{};
    final nativeTarget = records['$target-target-selection']?['selectedTarget'];
    for (final env in _environments) {
      final prefix = '$target-$env';
      final run = observations('$prefix-run');
      if (run != null) {
        final identity = run['targetIdentity'];
        verify(
          nativeOrWebIdentities.add(
            target == 'web' ? _origin(identity)!.host : identity,
          ),
          '$prefix-run: native app identity or Web hostname is reused across environments',
        );
        verify(
          destinations.add(_httpDestination(run['apiDestination'])!),
          '$prefix-run: actual API destination is reused across environments',
        );
        for (final entry in ['make', 'vscode', 'intellij']) {
          final workflow = observations('$prefix-$entry');
          if (workflow == null) continue;
          final settings = run['publicSettings']! as JsonObject;
          final workflowApi = _httpDestination(workflow['apiDestination']);
          // The default starter renders its API base. The acceptance scenario
          // makes a request to an endpoint under that base.
          final matchesApi =
              workflowApi == _httpDestination(run['apiDestination']) ||
              workflowApi == _httpDestination(settings['VF_API_URL']);
          verify(
            [
                  'logicalAppId',
                  'targetIdentity',
                  'publicSettings',
                ].every((key) => _sameJson(workflow[key], run[key])) &&
                matchesApi &&
                records['$prefix-$entry']!['selectedTarget'] ==
                    records['$prefix-run']!['selectedTarget'],
            '$prefix-$entry: effective settings or selected target differ from the CLI run',
          );
        }
      }
      final release = observations('$prefix-release-negative');
      final releaseBuild = observations('$prefix-release-build');
      if (target == 'web' && fixtureWebOrigins != null) {
        final fixtureOrigin = fixtureWebOrigins[env];
        for (final suffix in ['release-build', 'release-negative']) {
          final record = records['$prefix-$suffix'];
          if (record == null) continue;
          verify(
            fixtureOrigin != null &&
                _origin(record['selectedTarget']) == fixtureOrigin,
            '$prefix-$suffix: selected Web origin differs from the verified VF_WEB_ORIGIN fixture input',
          );
        }
      }
      if (release != null && releaseBuild != null) {
        verify(
          release['artifactSha256'] == releaseBuild['artifactSha256'],
          '$prefix-release-negative: the digest does not match the release build',
        );
      }
      final debugBuild = observations('$prefix-debug-build');
      if (debugBuild != null && releaseBuild != null) {
        verify(
          debugBuild['artifactSha256'] != releaseBuild['artifactSha256'],
          '$prefix-release-build: debug and release digests are identical',
        );
      }
      final attachment = observations('$prefix-debug-attachment');
      if (attachment != null) {
        verify(
          inspectedSessions.add(attachment['sessionId']) &&
              inspectedInstances.add(attachment['instanceId']),
          '$prefix-debug-attachment: instance or session is reused across variants',
        );
      }
      for (final mode in ['debug', 'release']) {
        final build = observations('$prefix-$mode-build');
        final identified = observations('$prefix-$mode-artifact-identity');
        if (build == null || identified == null) continue;
        verify(
          build['artifactSha256'] == identified['artifactSha256'] &&
              build['nativeIdentity'] == identified['nativeIdentity'],
          '$prefix-$mode-artifact-identity: recorded digest or native identity differs from the build',
        );
      }
      if (run != null) {
        for (final mode in ['debug', 'release']) {
          final build = observations('$prefix-$mode-build');
          if (build == null) continue;
          verify(
            build['logicalAppId'] == run['logicalAppId'] &&
                (target == 'web' ||
                    build['nativeIdentity'] == run['targetIdentity']),
            '$prefix-$mode-build: built app identity differs from the live variant',
          );
        }
        final installed = observations('$prefix-installed-identity');
        if (installed != null) {
          verify(
            installed['nativeIdentity'] == run['targetIdentity'],
            '$prefix-installed-identity: installed identity differs from the live app',
          );
        }
        if (attachment != null) {
          verify(
            attachment['logicalAppId'] == run['logicalAppId'] &&
                records['$prefix-debug-attachment']!['selectedTarget'] ==
                    records['$prefix-run']!['selectedTarget'],
            '$prefix-debug-attachment: inspector identity differs from the live app or target',
          );
        }
      }
    }
    if (target != 'web' && nativeTarget != null) {
      for (final row in records.entries.where(
        (row) => row.value['target'] == target && row.value['mode'] == 'debug',
      )) {
        verify(
          row.value['selectedTarget'] == nativeTarget,
          '${row.key}: native target differs from the recorded target selection',
        );
      }
    }
  }
}

Future<Map<String, Uri>> _verifyOverlay(
  JsonObject generated,
  JsonObject overlay,
) async {
  final after = overlay['postOverlayHashes']! as JsonObject;
  final paths = (overlay['overlayPaths']! as List).cast<String>().toSet();
  final inputs = overlay.containsKey('fixtureInputs')
      ? evidence.evidenceObject(overlay['fixtureInputs'], 'fixture inputs')
      : const <String, Object?>{};
  final changedEnvironments = {
    for (final env in _environments)
      if (generated['config/.env.$env'] != after['config/.env.$env'])
        'config/.env.$env': env,
  };
  evidence.requireEvidence(
    inputs.length == changedEnvironments.length &&
        inputs.keys.every(changedEnvironments.containsKey),
    'fixture inputs must cover exactly the changed config/.env.dev, .env.staging or .env.prod files',
  );
  evidence.requireEvidence(
    _acceptanceOverlayFiles.every((path) => !generated.containsKey(path)) &&
        paths.every(after.containsKey) &&
        generated.entries.every(
          (entry) =>
              paths.contains(entry.key) ||
              changedEnvironments.containsKey(entry.key) ||
              after[entry.key] == entry.value,
        ) &&
        after.keys.every(
          (path) => generated.containsKey(path) || paths.contains(path),
        ),
    'recorded overlay omitted additive files, overwrote an existing scenario, or changed protected hashes',
  );

  final origins = <String, Uri>{};
  for (final entry in changedEnvironments.entries) {
    final path = entry.key;
    final input = evidence.evidenceObject(inputs[path], 'fixture input $path');
    final original = input['original'];
    evidence.requireEvidence(
      original is String &&
          input.length > 1 &&
          input.keys.every(
            (key) => key == 'original' || _fixtureInputKeys.contains(key),
          ),
      '$path fixture input requires original text and changed VF_API_URL or VF_WEB_ORIGIN values',
    );
    final originalText = original! as String;
    evidence.requireEvidence(
      !RegExp(r'\r(?!\n)').hasMatch(originalText),
      '$path original fixture input contains a standalone carriage return',
    );
    evidence.requireEvidence(
      await _textDigest(originalText) == generated[path],
      '$path original fixture input SHA-256 differs from the generation ledger',
    );
    final lines = originalText.split('\n');
    for (final key in _fixtureInputKeys.where(input.containsKey)) {
      final value = input[key];
      final uri = _httpDestination(value);
      evidence.requireEvidence(
        uri != null &&
            _loopbackHosts.contains(uri.host) &&
            value == uri.toString() &&
            (key != 'VF_WEB_ORIGIN' || value == uri.origin),
        '$path $key fixture input must be a public loopback HTTP(S) '
        '${key == 'VF_WEB_ORIGIN' ? 'origin' : 'URL'}',
      );
      _replaceFixtureInput(lines, path, key, value! as String);
      if (key == 'VF_WEB_ORIGIN') origins[entry.value] = uri!;
    }
    evidence.requireEvidence(
      await _textDigest(lines.join('\n')) == after[path],
      '$path rebuilt fixture input SHA-256 differs from the post-overlay ledger',
    );
  }
  return origins;
}

void _replaceFixtureInput(
  List<String> lines,
  String path,
  String key,
  String value,
) {
  final assignment = RegExp('^\\s*$key\\s*=');
  final lineNumbers = [
    for (final (index, line) in lines.indexed)
      if (assignment.hasMatch(line)) index,
  ];
  evidence.requireEvidence(
    lineNumbers.length == 1 && lines[lineNumbers.single].startsWith('$key='),
    '$path original fixture input must define $key on exactly one generated line',
  );
  final index = lineNumbers.single;
  final original = lines[index];
  final replacement = '$key=$value${original.endsWith('\r') ? '\r' : ''}';
  evidence.requireEvidence(
    original != replacement,
    '$path $key fixture input is unchanged',
  );
  lines[index] = replacement;
}

String _join(String parent, String name) =>
    '${parent.endsWith(Platform.pathSeparator) ? parent : '$parent${Platform.pathSeparator}'}$name';

bool _absolutePath(Object? value) =>
    value is String &&
    File(value).isAbsolute &&
    !value.contains('\x00') &&
    !value.split(RegExp(r'[/\\]')).contains('..');

bool _nonemptyText(Object? value) => value is String && value.trim().isNotEmpty;

bool _textList(Object? value) => value is List && value.every(_nonemptyText);

Uri? _origin(Object? value) {
  final uri = _httpDestination(value);
  if (uri == null || (uri.path.isNotEmpty && uri.path != '/')) return null;
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.port);
}

Uri? _httpDestination(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri;
}

bool _sameJson(Object? first, Object? second) {
  if (first is JsonObject && second is JsonObject) {
    return first.length == second.length &&
        first.entries.every(
          (entry) =>
              second.containsKey(entry.key) &&
              _sameJson(entry.value, second[entry.key]),
        );
  }
  if (first is List && second is List) {
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (!_sameJson(first[i], second[i])) return false;
    }
    return true;
  }
  return first.runtimeType == second.runtimeType && first == second;
}

// SHA-256 (FIPS 180-4). Stream evidence so native binaries and Web archives
// are checked byte for byte without loading them into memory or invoking tools.
Future<String> _artifactDigest(File file) => _sha256Digest(file.openRead());

Future<String> _textDigest(String text) =>
    _sha256Digest(Stream.value(utf8.encode(text)));

Future<String> _sha256Digest(Stream<List<int>> chunks) async {
  final state = Uint32List.fromList([
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ]);
  final block = Uint8List(64);
  final words = Uint32List(64);
  var buffered = 0;
  var length = 0;
  await for (final bytes in chunks) {
    length += bytes.length;
    for (var offset = 0; offset < bytes.length;) {
      final available = bytes.length - offset;
      final remaining = block.length - buffered;
      final count = available < remaining ? available : remaining;
      block.setRange(buffered, buffered + count, bytes, offset);
      buffered += count;
      offset += count;
      if (buffered == block.length) {
        _hashBlock(block, words, state);
        buffered = 0;
      }
    }
  }

  block[buffered++] = 0x80;
  if (buffered > 56) {
    block.fillRange(buffered, block.length, 0);
    _hashBlock(block, words, state);
    buffered = 0;
  }
  block.fillRange(buffered, 56, 0);
  ByteData.sublistView(block).setUint64(56, length * 8);
  _hashBlock(block, words, state);
  return state.map((word) => word.toRadixString(16).padLeft(8, '0')).join();
}

void _hashBlock(Uint8List block, Uint32List words, Uint32List state) {
  final input = ByteData.sublistView(block);
  for (var i = 0; i < 16; i++) {
    words[i] = input.getUint32(i * 4);
  }
  for (var i = 16; i < words.length; i++) {
    final x = words[i - 15];
    final y = words[i - 2];
    final sigma0 = _rotateRight(x, 7) ^ _rotateRight(x, 18) ^ (x >>> 3);
    final sigma1 = _rotateRight(y, 17) ^ _rotateRight(y, 19) ^ (y >>> 10);
    words[i] = words[i - 16] + sigma0 + words[i - 7] + sigma1;
  }

  var a = state[0];
  var b = state[1];
  var c = state[2];
  var d = state[3];
  var e = state[4];
  var f = state[5];
  var g = state[6];
  var h = state[7];
  for (var i = 0; i < words.length; i++) {
    final sigma1 =
        _rotateRight(e, 6) ^ _rotateRight(e, 11) ^ _rotateRight(e, 25);
    final choice = (e & f) ^ (~e & g);
    final sum1 = h + sigma1 + choice + _roundConstants[i] + words[i];
    final sigma0 =
        _rotateRight(a, 2) ^ _rotateRight(a, 13) ^ _rotateRight(a, 22);
    final majority = (a & b) ^ (a & c) ^ (b & c);
    final sum0 = sigma0 + majority;
    h = g;
    g = f;
    f = e;
    e = (d + sum1) & 0xffffffff;
    d = c;
    c = b;
    b = a;
    a = (sum1 + sum0) & 0xffffffff;
  }
  state[0] += a;
  state[1] += b;
  state[2] += c;
  state[3] += d;
  state[4] += e;
  state[5] += f;
  state[6] += g;
  state[7] += h;
}

int _rotateRight(int value, int shift) =>
    (value >>> shift) | ((value << (32 - shift)) & 0xffffffff);

const _roundConstants = [
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];
