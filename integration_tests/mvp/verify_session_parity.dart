import 'dart:convert';
import 'dart:io';

typedef JsonObject = Map<String, Object?>;
typedef SessionIdentity = ({
  String appId,
  String environment,
  String instanceId,
  String sessionId,
});
typedef ParityEvidence = ({
  SessionIdentity identity,
  Map<int, String> operations,
});

const _sources = {
  'cli': 'vf-inspect',
  'devtools': 'devtools-extension',
  'mcp': 'stdio-mcp',
};
const _captureLimit = 1024 * 1024;
const _jsonlLimit = 32 * 1024 * 1024;
const _namespaces = {
  'vf.flutter',
  'vf.scopes',
  'vf.dependencies',
  'vf.controllers',
  'vf.state',
};
final _identifier = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$');
final _relativeSegment = RegExp(r'^[A-Za-z0-9_.@-]+$');
final _syntheticIdentifier = RegExp(
  r'(?:^|[._:-])(?:test[._:-]only|synthetic|demo)(?:$|[._:-])',
  caseSensitive: false,
);
final _secretKey = RegExp(
  r'^(?:auth|authorization|bearer|(?:set)?cookies?|credentials?|password|passwd|'
  r'passphrase|secret|(?:access|refresh|id|session|auth|bearer)?token|apikey|'
  r'privatekey|clientsecret|ssid|ssn|cvv|creditcard|cardnumber|'
  r'vmsessionuri|vmserviceuri|serviceuri|debuguri)$',
  caseSensitive: false,
);
final _secretText = RegExp(
  r'''eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'''
  r'''|-----BEGIN [A-Z ]*PRIVATE KEY-----'''
  r'''|\b(?:Bearer|Basic)\s+(?!\[)[A-Za-z0-9._~+/=-]{4,}'''
  r'''|\b(?:[\w-]*token|api[_-]?key|authorization|passwd|password|secret|cookie)'''
  r'''\s*[:=]\s*["']?(?!\[)[^\s&;,"'\[\]}]+'''
  r'''|\b(?:https?|wss?)://[^\s/@]+:[^\s/@]+@'''
  r'''|\b(?:https?|wss?)://[^\s/]+/[A-Za-z0-9_=-]+/(?:ws|\$debug)(?:\b|/)''',
  caseSensitive: false,
);
final _diagnosticUrl = RegExp(
  r'(?:[a-z][a-z0-9+.-]*://|/(?:Users|home)/)',
  caseSensitive: false,
);

void main(List<String> args) {
  const usage =
      'Usage: verify_session_parity.dart --session <id> --cli <capture> '
      '--devtools <capture> --mcp <capture> --jsonl <file> '
      '[--evidence <directory>]';
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(usage);
    return;
  }
  final options = parseEvidenceOptions(
    args,
    required: {'session', ..._sources.keys, 'jsonl'},
    optional: {'evidence'},
  );
  if (options == null) {
    stderr.writeln(usage);
    exitCode = 64;
    return;
  }
  try {
    final cli = File(options['cli']!).absolute;
    final root = openEvidenceRoot(options['evidence'] ?? cli.parent.path);
    final files = {
      for (final role in [..._sources.keys, 'jsonl'])
        role: _resolveInput(root, options[role]!, role),
    };
    verifySessionParity(files, sessionId: options['session']!);
    stdout.writeln('Same-session evidence verified across four sources.');
  } on FormatException catch (error) {
    stderr.writeln('BLOCKED: ${error.message}');
    exitCode = 1;
  } on FileSystemException {
    stderr.writeln('BLOCKED: could not read the session evidence files.');
    exitCode = 1;
  }
}

/// Validates independent native snapshot/event payloads against host JSONL.
ParityEvidence verifySessionParity(
  Map<String, File> files, {
  required String sessionId,
}) {
  requireEvidence(
    isEvidenceIdentifier(sessionId),
    'invalid session identifier',
  );
  final distinctFiles = <File>[];
  for (final role in [..._sources.keys, 'jsonl']) {
    final file = files[role];
    requireEvidence(file != null, 'missing evidence for $role');
    requireEvidence(
      !distinctFiles.any(
        (other) => FileSystemEntity.identicalSync(other.path, file!.path),
      ),
      'session capture files must be distinct',
    );
    distinctFiles.add(file!);
  }

  SessionIdentity? expectedIdentity;
  int? snapshotSequence;
  Map<int, JsonObject>? expectedEvents;
  Object? runtimeScope;
  var actualCaptures = true;
  final captureIds = <String>{};
  for (final role in _sources.keys) {
    final capture = readEvidenceJson(files[role]!, '$role capture');
    checkRedaction(capture, '$role capture', diagnostic: true);
    requireEvidence(
      capture['schemaVersion'] is int &&
          capture['schemaVersion'] == 1 &&
          const {'actual', 'test-only'}.contains(capture['evidenceKind']) &&
          capture['client'] == role &&
          capture['source'] == _sources[role],
      '$role capture has invalid provenance',
    );
    actualCaptures = actualCaptures && capture['evidenceKind'] == 'actual';
    final captureId = capture['captureId'];
    requireEvidence(
      isEvidenceIdentifier(captureId) && captureIds.add(captureId! as String),
      '$role capture needs a distinct, safe captureId',
    );
    final capturedAt = _timestamp(capture['capturedAt'], '$role capturedAt');
    final snapshot = _payload(capture, role, 'snapshot');
    final identity = _readIdentity(snapshot, '$role snapshot');
    requireEvidence(
      identity.sessionId == sessionId &&
          (expectedIdentity == null || identity == expectedIdentity),
      '$role snapshot identity disagrees with the selected session',
    );
    expectedIdentity = identity;
    final sequence = _sequence(snapshot['sequence'], '$role snapshot');
    final snapshotTime = _timestamp(snapshot['time'], '$role snapshot');
    final sections = evidenceObject(
      snapshot['sections'],
      '$role snapshot sections',
    );
    requireEvidence(
      !snapshotTime.isAfter(capturedAt) &&
          snapshot['partial'] is bool &&
          snapshot['truncated'] != true &&
          _namespaces.every(
            (namespace) =>
                sections[namespace] is JsonObject &&
                (sections[namespace]! as JsonObject)['status'] != 'unavailable',
          ),
      '$role snapshot has unavailable namespaces, is truncated, or is outside its capture time',
    );
    final runtime = sections['vf.flutter']! as JsonObject;
    requireEvidence(
      runtime['buildMode'] == 'debug' &&
          runtime['environmentRole'] ==
              (identity.environment == 'dev' ? 'development' : 'staging') &&
          runtime['effectiveInspectionEnabled'] == true &&
          runtime['effectiveMcpEnabled'] == true &&
          isEvidenceIdentifier(runtime['scopeId']) &&
          (runtimeScope == null || runtime['scopeId'] == runtimeScope),
      '$role snapshot disagrees with the authorized debug runtime scope',
    );
    runtimeScope = runtime['scopeId'];
    requireEvidence(
      snapshotSequence == null || sequence == snapshotSequence,
      '$role snapshot sequence disagrees; capture a stable session window',
    );
    snapshotSequence = sequence;

    final page = _payload(capture, role, 'events');
    requireEvidence(
      _readIdentity(page, '$role event page') == identity &&
          (page['sessionId'] == null || page['sessionId'] == sessionId) &&
          page['status'] == 'current' &&
          page['truncated'] != true,
      '$role page has a wrong identity or a stale, truncated or gapped cursor',
    );
    final rows = page['events'];
    requireEvidence(
      rows is List && rows.isNotEmpty && rows.length <= 100,
      '$role requires a nonempty, bounded event page',
    );
    final events = <int, JsonObject>{};
    int? previous;
    for (final row in rows! as List) {
      final event = evidenceObject(row, '$role event');
      final number = _verifyEvent(event, identity, '$role event');
      requireEvidence(
        (previous == null || number == previous + 1) &&
            number <= sequence &&
            !_timestamp(event['time'], '$role event').isAfter(snapshotTime),
        '$role event sequence or timestamp is outside the snapshot window',
      );
      events[number] = event;
      previous = number;
    }
    requireEvidence(
      page['nextSequence'] is int &&
          page['nextSequence'] == previous &&
          (!page.containsKey('after') ||
              (page['after'] is int &&
                  page['after'] == events.keys.first - 1)) &&
          (!page.containsKey('limit') ||
              (page['limit'] is int &&
                  (page['limit']! as int) >= events.length &&
                  (page['limit']! as int) <= 100)),
      '$role event cursor disagrees with its sequences',
    );
    if (expectedEvents case final first?) {
      requireEvidence(
        events.length == first.length &&
            events.entries.every(
              (row) => _sameEvent(row.value, first[row.key]),
            ),
        '$role event sequences or metadata disagree with the CLI',
      );
    } else {
      expectedEvents = events;
    }
  }
  final identity = expectedIdentity!;
  final expected = expectedEvents!;
  final log = readEvidenceText(
    files['jsonl']!,
    'host JSONL',
    maxBytes: _jsonlLimit,
  );
  final matched = <int>{};
  int? previous;
  for (final line in const LineSplitter().convert(log)) {
    final event = decodeEvidenceJson(line, 'host JSONL row');
    checkRedaction(event, 'host JSONL row', diagnostic: true);
    final number = _verifyEvent(event, identity, 'host JSONL row');
    requireEvidence(
      previous == null || number == previous + 1,
      'host JSONL contains duplicate, unordered or gapped sequences',
    );
    previous = number;
    if (expected[number] case final expectedEvent?) {
      requireEvidence(
        _sameEvent(event, expectedEvent),
        'host JSONL event metadata disagrees with the three clients',
      );
      matched.add(number);
    }
  }
  requireEvidence(
    matched.length == expected.length,
    'host JSONL is missing client event sequences',
  );
  requireEvidence(
    actualCaptures,
    'test-only captures cannot verify live session parity',
  );
  return (
    identity: identity,
    operations: {
      for (final entry in expected.entries)
        entry.key: entry.value['operation']! as String,
    },
  );
}

JsonObject _payload(JsonObject capture, String role, String name) {
  final value = evidenceObject(capture[name], '$role $name');
  if (role != 'mcp' || !value.containsKey('responseText')) return value;
  final listed = value['listedTools'];
  requireEvidence(
    value['calledTool'] == 'vf_$name' &&
        value['childExitCode'] is int &&
        value['childExitCode'] == 0 &&
        value['readOnlyHint'] == true &&
        value['protocolVersion'] is String &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$')
            .hasMatch(value['protocolVersion']! as String) &&
        listed is List &&
        listed.contains('vf_snapshot') &&
        listed.contains('vf_events') &&
        value['responseText'] is String,
    'MCP $name needs a successful read from the independent STDIO client',
  );
  final payload = decodeEvidenceJson(
    value['responseText']! as String,
    'MCP $name',
  );
  checkRedaction(payload, 'MCP $name', diagnostic: true);
  return payload;
}

SessionIdentity _readIdentity(JsonObject payload, String label) {
  requireEvidence(
    payload['version'] is int && payload['version'] == 1,
    '$label needs diagnostic protocol version 1',
  );
  final identity = evidenceObject(payload['identity'], '$label identity');
  requireEvidence(
    identity.length == 4 &&
        [
          'appId',
          'environment',
          'instanceId',
          'sessionId',
        ].every((field) => isEvidenceIdentifier(identity[field])) &&
        const {'dev', 'staging'}.contains(identity['environment']),
    '$label needs a real dev or staging identity',
  );
  return (
    appId: identity['appId']! as String,
    environment: identity['environment']! as String,
    instanceId: identity['instanceId']! as String,
    sessionId: identity['sessionId']! as String,
  );
}

int _verifyEvent(JsonObject event, SessionIdentity identity, String label) {
  requireEvidence(
    _readIdentity(event, label) == identity,
    '$label identity disagrees',
  );
  final sequence = _sequence(event['sequence'], label);
  _timestamp(event['time'], label);
  requireEvidence(
    sequence > 0 &&
        [
          'category',
          'severity',
          'operation',
        ].every((key) => isEvidenceIdentifier(event[key])) &&
        ['scopeId', 'moduleId', 'traceId'].every(
          (key) => event[key] == null || isEvidenceIdentifier(event[key]),
        ) &&
        event['data'] is Map,
    '$label has malformed diagnostic metadata',
  );
  return sequence;
}

// Exports apply different data redaction and size limits. Compare stable
// metadata, including the original event timestamp, rather than payload text.
bool _sameEvent(JsonObject event, JsonObject? expected) =>
    expected != null &&
    [
      'category',
      'severity',
      'operation',
      'scopeId',
      'moduleId',
      'traceId',
    ].every((field) => event[field] == expected[field]) &&
    DateTime.parse(event['time']! as String) ==
        DateTime.parse(expected['time']! as String);

int _sequence(Object? value, String label) {
  requireEvidence(value is int && value >= 0, '$label has an invalid sequence');
  return value! as int;
}

DateTime _timestamp(Object? value, String label) {
  final parsed = value is String && value.endsWith('Z')
      ? DateTime.tryParse(value)
      : null;
  requireEvidence(parsed != null, '$label needs a UTC ISO-8601 timestamp');
  return parsed!;
}

bool isEvidenceIdentifier(Object? value) =>
    value is String &&
    _identifier.hasMatch(value) &&
    !_syntheticIdentifier.hasMatch(value) &&
    !_secretText.hasMatch(value);

void requireEvidence(bool condition, String message) {
  if (!condition) throw FormatException(message);
}

Map<String, String>? parseEvidenceOptions(
  List<String> args, {
  required Set<String> required,
  Set<String> optional = const {},
}) {
  if (args.length.isOdd) return null;
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    final flag = args[i];
    if (!flag.startsWith('--') || args[i + 1].trim().isEmpty) return null;
    final option = flag.substring(2);
    if ((!required.contains(option) && !optional.contains(option)) ||
        options.containsKey(option)) {
      return null;
    }
    options[option] = args[i + 1];
  }
  return options.keys.toSet().containsAll(required) ? options : null;
}

Directory openEvidenceRoot(String path) {
  _requireNoTraversal(path);
  final raw = Directory(path).absolute;
  final normalized = raw.uri.normalizePath().toFilePath();
  final directory = Directory(
    raw.parent.path == raw.path
        ? raw.path
        : normalized.replaceFirst(RegExp(r'[/\\]+$'), ''),
  );
  var component = directory;
  while (true) {
    requireEvidence(
      FileSystemEntity.typeSync(component.path, followLinks: false) ==
          FileSystemEntityType.directory,
      'missing evidence directory or symlink in its path',
    );
    final parent = component.parent;
    if (parent.path == component.path) break;
    component = parent;
  }
  return directory;
}

File _resolveInput(Directory root, String input, String role) {
  _requireNoTraversal(input);
  final absolute = File(input).absolute.path;
  final prefix = root.path.endsWith(Platform.pathSeparator)
      ? root.path
      : '${root.path}${Platform.pathSeparator}';
  if (!absolute.startsWith(prefix)) {
    requireEvidence(
      !File(input).isAbsolute,
      '$role is outside the evidence directory',
    );
    return openEvidenceFile(root, input, role);
  }
  return openEvidenceFile(
    root,
    absolute.substring(prefix.length).replaceAll(Platform.pathSeparator, '/'),
    role,
  );
}

void _requireNoTraversal(String path) {
  requireEvidence(
    !path.split(RegExp(r'[/\\]')).contains('..') && !path.contains('\x00'),
    'evidence paths cannot contain traversal components',
  );
}

bool isRelativeEvidencePath(Object? value) =>
    value is String &&
    value.length <= 400 &&
    value
        .split('/')
        .every(
          (part) =>
              part != '.' && part != '..' && _relativeSegment.hasMatch(part),
        );

File openEvidenceFile(Directory root, Object? relativePath, String label) {
  requireEvidence(
    isRelativeEvidencePath(relativePath),
    '$label needs a safe relative evidence path',
  );
  final parts = (relativePath! as String).split('/');
  var path = root.path;
  for (var i = 0; i < parts.length; i++) {
    path = '$path${Platform.pathSeparator}${parts[i]}';
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    requireEvidence(
      type ==
          (i + 1 == parts.length
              ? FileSystemEntityType.file
              : FileSystemEntityType.directory),
      '$label is missing evidence or references a symlink or non-file',
    );
  }
  final file = File(path);
  requireEvidence(file.lengthSync() > 0, '$label evidence file is empty');
  return file;
}

JsonObject evidenceObject(Object? value, String label) {
  requireEvidence(value is JsonObject, '$label must be an object');
  return value! as JsonObject;
}

JsonObject decodeEvidenceJson(String value, String label) {
  Object? parsed;
  try {
    parsed = jsonDecode(value);
  } on FormatException {
    throw FormatException('$label contains invalid JSON');
  }
  return evidenceObject(parsed, label);
}

JsonObject readEvidenceJson(File file, String label) =>
    decodeEvidenceJson(readEvidenceText(file, label), label);

String readEvidenceText(
  File file,
  String label, {
  int maxBytes = _captureLimit,
}) {
  final input = file.openSync();
  try {
    final bytes = input.readSync(maxBytes + 1);
    requireEvidence(
      bytes.isNotEmpty && bytes.length <= maxBytes,
      '$label is empty or exceeds the size limit',
    );
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw FormatException('$label must contain valid UTF-8');
    }
  } finally {
    input.closeSync();
  }
}

void checkRedaction(
  Object? value,
  String label, {
  bool diagnostic = false,
  int depth = 0,
}) {
  requireEvidence(depth <= 32, '$label exceeds the JSON nesting limit');
  if (value is String) {
    requireEvidence(
      !_secretText.hasMatch(value) &&
          (!diagnostic || !_diagnosticUrl.hasMatch(value)) &&
          !value.contains('\x1b'),
      '$label contains unredacted credentials, a diagnostic URI/path or escape data',
    );
  } else if (value is JsonObject) {
    for (final entry in value.entries) {
      final normalized = entry.key.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      requireEvidence(
        !_secretKey.hasMatch(normalized) ||
            entry.value == null ||
            (entry.value is String &&
                RegExp(
                  r'^\[redacted(?:[-_][a-z]+)?\]$',
                  caseSensitive: false,
                ).hasMatch(entry.value! as String)),
        '$label contains an unredacted sensitive field',
      );
      checkRedaction(
        entry.key,
        label,
        diagnostic: diagnostic,
        depth: depth + 1,
      );
      checkRedaction(
        entry.value,
        label,
        diagnostic: diagnostic,
        depth: depth + 1,
      );
    }
  } else if (value is List) {
    for (final item in value) {
      checkRedaction(item, label, diagnostic: diagnostic, depth: depth + 1);
    }
  }
}
