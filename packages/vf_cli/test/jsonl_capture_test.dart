import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/inspection/inspection_exception.dart';
import 'package:vf_cli/src/inspection/jsonl_capture.dart';
import 'package:vf_cli/src/inspection/private_host_storage.dart';
import 'package:vf_cli/src/inspection/session_protocol.dart';
import 'package:vf_cli/src/inspection/session_summary.dart';
import 'package:vf_cli/vf_cli.dart';
import 'package:vf_contracts/vf_contracts.dart';

void main() {
  late Directory root;
  late SessionSummary session;
  late List<JsonlCaptureState> states;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('vf-jsonl-test-');
    session = _session(root);
    states = [];
  });

  tearDown(() async => root.delete(recursive: true));

  JsonlCapture capture({int maxSegmentBytes = 1024, int maxSegments = 4}) =>
      JsonlCapture(
        session: session,
        projectId: session.identity.appId,
        maxSegmentBytes: maxSegmentBytes,
        maxSegments: maxSegments,
        onStateChanged: states.add,
      );

  test(
    'exports canonical event rows across pages without CLI envelopes',
    () async {
      session = _session(root, appId: 'com.example.probe');
      await File('${root.path}/vf.yaml').writeAsString(
        'schema_version: 1\napp:\n  org: com.example\n  name: probe\n',
      );
      final writer = capture();
      await writer.poll((_, _) async => _page(session, [1, 2, 3]));
      final output = <String>[];
      final errors = <String>[];
      final firstEvent = Completer<void>();
      final runner = CliRunner(
        CommandContext(
          workingDirectory: root.path,
          writeOut: (row) {
            output.add(row);
            if (!firstEvent.isCompleted) firstEvent.complete();
          },
          writeError: errors.add,
          directoryExists: (_) async => true,
          runProcess: (_, _, {required workingDirectory, required timeout}) =>
              fail('Export must not start another process.'),
        ),
      );
      const args = [
        'logs',
        '--session',
        'session-one',
        '--event-jsonl',
        '--limit',
        '1',
      ];

      expect(await runner.runCli(args), 1);
      expect(output, isEmpty);
      expect(errors.single, contains('--follow'));
      errors.clear();

      final live = runner.runCli([...args, '--follow']);
      await firstEvent.future.timeout(const Duration(seconds: 5));
      await writer.poll((_, _) async => _page(session, [4]));
      await writer.close();
      expect(await live, 0);
      expect(output.map(jsonDecode), [
        for (final sequence in [1, 2, 3, 4]) _event(session, sequence).toJson(),
      ]);
      expect(errors, isEmpty);
      output.clear();

      expect(await runner.runCli([...args, '--after', '1']), 0);
      expect(output.map(jsonDecode), [
        for (final sequence in [2, 3, 4]) _event(session, sequence).toJson(),
      ]);

      session = _session(root, sessionId: 'gap', appId: 'com.example.probe');
      final incomplete = capture();
      await incomplete.poll(
        (_, _) async => _page(
          session,
          [2],
          status: VfDiagnosticPageStatus.retentionGap,
          gap: (first: 1, last: 1),
        ),
      );
      await incomplete.close();
      output.clear();
      expect(
        await runner.runCli(['logs', '--session', 'gap', '--event-jsonl']),
        1,
      );
      expect(output, isEmpty);
      expect(errors.single, contains('incomplete'));
    },
  );

  test(
    'starts detached, writes only received events, and closes cleanly',
    () async {
      final writer = capture();
      expect(writer.state, JsonlCaptureState.disconnected);
      expect(await Directory('${root.path}/.vf').exists(), isFalse);
      await writer.poll((after, limit) async {
        expect(after, 0);
        expect(limit, inInclusiveRange(1, vfMaxEventsLimit));
        expect(writer.state, JsonlCaptureState.disconnected);
        return _page(session, []);
      });
      expect(writer.state, JsonlCaptureState.connected);
      expect(await _rows(root, session), isEmpty);

      await writer.poll((after, limit) async => _page(session, [1, 2]));
      await writer.close();
      await writer.close();
      await writer.poll((_, _) async => throw StateError('closed poll ran'));
      final manifest = await _manifest(root, session);
      expect(manifest['identity'], session.identity.toJson());
      expect(manifest['state'], 'closed');
      expect(manifest['cursor'], 2);
      expect(manifest['lastPersistedSequence'], 2);
      expect(manifest['target'], 'web');
      expect(states, [JsonlCaptureState.connected, JsonlCaptureState.closed]);
      expect((await _rows(root, session)).map((row) => row['sequence']), [
        1,
        2,
      ]);
    },
  );

  test('reconnect resumes the same cursor and retains interruption and gap evidence', () async {
    final writer = capture();
    await writer.poll((_, _) async => _page(session, [1, 2]));
    await writer.poll(
      (_, _) async => throw StateError('private transport detail'),
    );
    expect(writer.failure, JsonlCaptureFailure.transport);
    expect((await _manifest(root, session))['state'], 'interrupted');
    await writer.poll((after, _) async {
      expect(after, 2);
      return _page(
        session,
        [5, 6],
        status: VfDiagnosticPageStatus.retentionGap,
        gap: (first: 3, last: 4),
      );
    });
    expect(writer.state, JsonlCaptureState.connected);
    final manifest = await _manifest(root, session);
    expect(manifest['interruptionCount'], 1);
    expect(manifest['lastInterruption'], 'transport');
    expect(manifest['lastGap'], {
      'after': 2,
      'through': 4,
      'reason': 'runtimeRetention',
    });
    expect(jsonEncode(manifest), isNot(contains('private transport detail')));
    expect((await _rows(root, session)).map((row) => row['sequence']), [
      1,
      2,
      5,
      6,
    ]);
    await writer.close();
  });

  test(
    'reports an empty retention gap and keeps stale capture interrupted',
    () async {
      final writer = capture();
      await writer.poll(
        (_, _) async => _page(
          session,
          [],
          next: 8,
          status: VfDiagnosticPageStatus.retentionGap,
          gap: (first: 1, last: 8),
        ),
      );
      expect((await _manifest(root, session))['cursor'], 8);
      expect((await _manifest(root, session))['lastPersistedSequence'], isNull);
      await writer.poll((after, _) async {
        expect(after, 8);
        return _page(session, [], status: VfDiagnosticPageStatus.staleCursor);
      });
      expect(writer.failure, JsonlCaptureFailure.staleSession);
      await writer.poll(
        (_, _) => fail('A terminal stale capture was retried.'),
      );
      await writer.close();
      final manifest = await _manifest(root, session);
      expect(manifest['state'], 'interrupted');
      expect(manifest['lastInterruption'], 'staleSession');
      expect(manifest['cursor'], 8);
      expect(await _rows(root, session), isEmpty);
    },
  );

  test(
    'rejects unexplained sequence jumps, duplicates, and reversed pages',
    () async {
      for (final sequence in [
        [1, 3],
        [1, 1],
        [2, 1],
      ]) {
        final writer = capture();
        await writer.poll((_, _) => _page(session, sequence));
        expect(writer.failure, JsonlCaptureFailure.invalidPage);
        expect(await _directory(root, session).exists(), isFalse);
        await writer.close();
      }
    },
  );

  test(
    'releases the capture lease after terminal denial during budget contention',
    () async {
      final writer = capture();
      await writer.poll((_, _) => _page(session, [1]));
      final storage = PrivateHostStorage.open(root.path);
      final release = storage.acquireWriter(['.vf', 'logs', '.budget.lock']);
      final lock = ['.vf', 'logs', session.identity.sessionId, '.writer.lock'];
      try {
        expect(storage.writerActive(lock), isTrue);
        final before = await _manifest(root, session);
        await writer.poll(
          (_, _) => throw const InspectionException(
            InspectionErrorCode.authorizationDenied,
            'Automatic capture was denied.',
          ),
        );
        expect(writer.state, JsonlCaptureState.interrupted);
        expect(writer.failure, JsonlCaptureFailure.authorizationDenied);
        expect(storage.writerActive(lock), isFalse);
        expect(await _manifest(root, session), before);
      } finally {
        release();
        storage.close();
        await writer.close();
      }
    },
  );

  test(
    'rotates within exact byte and count bounds in sequence order',
    () async {
      final writer = capture(maxSegmentBytes: 400, maxSegments: 2);
      await writer.poll((_, _) async => _page(session, [1, 2, 3, 4, 5]));
      final manifest = await _manifest(root, session);
      final segments = (manifest['segments'] as List)
          .cast<Map<String, Object?>>();
      expect(segments, hasLength(2));
      expect(manifest['evictedThroughSequence'], 3);
      expect(segments.map((segment) => segment['firstSequence']), [4, 5]);
      expect((await _rows(root, session)).map((row) => row['sequence']), [
        4,
        5,
      ]);
      final files = await _segmentFiles(root, session);
      expect(files, hasLength(2));
      for (final (index, file) in files.indexed) {
        expect(await file.length(), segments[index]['bytes']);
        expect(await file.length(), lessThanOrEqualTo(400));
      }
      await writer.close();
    },
  );

  test(
    'keeps full envelopes inside the byte limit and records oversized drops',
    () async {
      final writer = capture(maxSegmentBytes: 64);
      await writer.poll((_, _) async => _page(session, [1]));
      final manifest = await _manifest(root, session);
      expect(manifest['cursor'], 1);
      expect(manifest['lastGap'], {
        'after': 0,
        'through': 1,
        'reason': 'recordTooLarge',
      });
      expect(await _rows(root, session), isEmpty);
      await writer.close();
    },
  );

  test(
    'omits target addresses and redacts untrusted event fields before writing',
    () async {
      final writer = capture();
      await writer.poll(
        (_, _) => _page(
          session,
          [1],
          events: [
            _event(
              session,
              1,
              operation: 'ws://127.0.0.1:1/private-service-token/ws',
            ),
          ],
        ),
      );
      expect(writer.failure, JsonlCaptureFailure.invalidPage);
      expect(await _directory(root, session).exists(), isFalse);
      await writer.close();

      final authorizedWriter = capture();
      await authorizedWriter.poll(
        (_, _) async => _page(
          session,
          [1],
          events: [
            _event(
              session,
              1,
              data: {
                'state': 'ready',
                'nested': {
                  'Authorization': 'sensitive-value',
                  'message': 'Bearer inline-secret at ws://127.0.0.1:1/private-service-token/ws',
                  'requestBody': 'private-content',
                },
              },
            ),
          ],
        ),
      );
      final row = (await _rows(root, session)).single;
      expect(row['operation'], 'ready');
      expect((row['data'] as Map)['state'], 'ready');
      final text =
          '${jsonEncode(row)} ${jsonEncode(await _manifest(root, session))}';
      for (final private in [
        'private-service-token',
        'private-device',
        'sensitive-value',
        'inline-secret',
        'private-content',
        '127.0.0.1',
        root.path,
      ]) {
        expect(text, isNot(contains(private)));
      }
      await authorizedWriter.close();
    },
  );

  test(
    'rejects a foreign event before writing any event from its page',
    () async {
      final writer = capture();
      final other = _session(root, instanceId: 'other-instance');
      await writer.poll((_, _) async => _page(session, [1]));
      await writer.poll(
        (_, _) async => _page(
          session,
          [2, 3],
          events: [_event(session, 2), _event(other, 3)],
        ),
      );
      expect(writer.state, JsonlCaptureState.interrupted);
      expect(writer.failure, JsonlCaptureFailure.invalidPage);
      expect((await _rows(root, session)).single['sequence'], 1);
      await writer.close();
    },
  );

  test('claims one writer per session and isolates other instances', () async {
    final first = capture();
    final duplicate = capture();
    final other = _session(
      root,
      sessionId: 'session-other',
      instanceId: 'other-instance',
    );
    final second = JsonlCapture(
      session: other,
      projectId: other.identity.appId,
    );
    await first.poll((_, _) async => _page(session, [1]));
    await Future.wait([
      duplicate.poll((_, _) async => _page(session, [1])),
      second.poll((_, _) async => _page(other, [1])),
    ]);
    expect(duplicate.state, JsonlCaptureState.interrupted);
    expect(duplicate.failure, JsonlCaptureFailure.writer);
    expect((await _rows(root, session)).single['sequence'], 1);
    expect(
      (await _rows(root, other)).single['identity'],
      other.identity.toJson(),
    );
    await Future.wait([first.close(), duplicate.close(), second.close()]);
  });

  test(
    'uses exact owner-only permissions for logs, manifest and segments',
    () async {
      final writer = capture();
      await writer.poll((_, _) async => _page(session, [1]));
      expect(
        (await Directory('${root.path}/.vf/logs').stat()).mode & 0xfff,
        0x1c0,
      );
      expect((await _directory(root, session).stat()).mode & 0xfff, 0x1c0);
      expect(
        (await File(
              '${_directory(root, session).path}/manifest.json',
            ).stat()).mode &
            0xfff,
        0x180,
      );
      expect(
        (await (await _segmentFiles(root, session)).single.stat()).mode & 0xfff,
        0x180,
      );
      await writer.close();
    },
    skip: Platform.isWindows,
  );

  test(
    'rejects a symlinked logs directory without modifying its target',
    () async {
      final writer = capture();
      final destination = await Directory('${root.path}/outside').create();
      await Directory('${root.path}/.vf').create();
      await Link('${root.path}/.vf/logs').create(destination.path);
      await writer.poll((_, _) async => _page(session, [1]));
      expect(writer.state, JsonlCaptureState.interrupted);
      expect(await destination.list().isEmpty, isTrue);
      await writer.close();
    },
    skip: Platform.isWindows,
  );

  test(
    'unsafe segment failure is contained and preserves the committed cursor',
    () async {
      final writer = capture();
      await writer.poll((_, _) async => _page(session, [1]));
      final segment = (await _segmentFiles(root, session)).single;
      await segment.delete();
      await Directory(segment.path).create();
      await writer.poll((_, _) async => _page(session, [2]));
      expect(writer.failure, JsonlCaptureFailure.storageUnavailable);
      final manifest = await _manifest(root, session);
      expect(writer.state, JsonlCaptureState.interrupted);
      expect(manifest['lastPersistedSequence'], 1);
      await writer.close();
    },
  );

  test(
    'coalesces polls and ignores responses in flight when stopped',
    () async {
      final writer = capture();
      final reply = Completer<VfDiagnosticEventPage>();
      final first = writer.poll((_, _) => reply.future);
      final overlapping = writer.poll(
        (_, _) async => throw StateError('second read'),
      );
      expect(identical(first, overlapping), isTrue);
      await writer.close();
      reply.complete(_page(session, [1]));
      await first;
      expect(writer.state, JsonlCaptureState.disconnected);
      expect(await _directory(root, session).exists(), isFalse);
    },
  );
  test(
    'invalidates an in-flight response on interruption and resumes its cursor',
    () async {
      final writer = capture();
      await writer.poll((_, _) async => _page(session, [1]));
      final reply = Completer<VfDiagnosticEventPage>();
      final pending = writer.poll((_, _) => reply.future);
      await writer.interrupt();
      expect(writer.state, JsonlCaptureState.interrupted);
      expect((await _manifest(root, session))['state'], 'interrupted');

      reply.complete(_page(session, [2]));
      await pending;
      expect((await _rows(root, session)).single['sequence'], 1);
      await writer.poll((after, _) async {
        expect(after, 1);
        return _page(session, [2]);
      });
      await writer.close(interrupted: true);
      final manifest = await _manifest(root, session);
      expect(manifest['state'], 'interrupted');
      expect(manifest['interruptionCount'], 2);
      expect((await _rows(root, session)).map((row) => row['sequence']), [
        1,
        2,
      ]);
    },
  );

  test('detects a replaced logs ancestor even on an idle poll', () async {
    final writer = capture();
    await writer.poll((_, _) async => _page(session, [1]));
    final original = '${root.path}/.vf/logs';
    final relocated = '${root.path}/relocated';
    await Directory(original).rename(relocated);
    await Link(original).create(relocated);
    final manifest = File(
      '$relocated/${session.identity.sessionId}/manifest.json',
    );
    final before = await manifest.readAsBytes();

    await writer.poll((after, _) async => _page(session, [], next: after));
    expect(writer.state, JsonlCaptureState.interrupted);
    expect(writer.failure, JsonlCaptureFailure.storageUnavailable);
    await writer.close();
    expect(await manifest.readAsBytes(), before);
  }, skip: Platform.isWindows);

  test('blocks an unsafe session path before creating any storage', () async {
    final unsafe = _session(root, sessionId: '../../not-owned');
    final writer = JsonlCapture(
      session: unsafe,
      projectId: unsafe.identity.appId,
    );
    await writer.poll((_, _) async => _page(unsafe, [1]));
    expect(writer.state, JsonlCaptureState.interrupted);
    expect(writer.failure, JsonlCaptureFailure.invalidPage);
    expect(await Directory('${root.path}/.vf').exists(), isFalse);
    await writer.close();
  });
}

SessionSummary _session(
  Directory root, {
  String sessionId = 'session-one',
  String instanceId = 'instance-one',
  String appId = 'com.example',
}) => SessionSummary(
  recordId: 'discovery-record',
  projectRoot: root.path,
  identity: VfDiagnosticIdentity(
    appId: appId,
    environment: 'dev',
    instanceId: instanceId,
    sessionId: sessionId,
    role: VfDiagnosticRole.development,
    buildMode: VfDiagnosticBuildMode.debug,
  ),
  target: FlutterLaunchTarget.web,
  mcpAllowed: true,
  createdAt: DateTime.utc(2026),
  expiresAt: DateTime.utc(2026, 2),
  deviceId: 'private-device',
  webOrigin: Uri.parse('http://127.0.0.1:5432'),
);

VfDiagnosticEvent _event(
  SessionSummary session,
  int sequence, {
  String operation = 'ready',
  Map<String, Object?> data = const {},
}) => VfDiagnosticEvent(
  identity: session.identity,
  sequence: sequence,
  time: DateTime.utc(2026),
  category: 'log',
  severity: 'info',
  operation: operation,
  data: data,
);

VfDiagnosticEventPage _page(
  SessionSummary session,
  List<int> sequences, {
  int? next,
  VfDiagnosticPageStatus status = VfDiagnosticPageStatus.current,
  VfDiagnosticGap? gap,
  List<VfDiagnosticEvent>? events,
}) => (
  identity: session.identity,
  time: DateTime.utc(2026),
  status: status,
  gap: gap,
  nextCursor: status == VfDiagnosticPageStatus.staleCursor
      ? null
      : (
          identity: session.identity,
          filter: const VfDiagnosticEventFilter(),
          after: next ?? (sequences.isEmpty ? 0 : sequences.last),
        ),
  events:
      events ?? sequences.map((sequence) => _event(session, sequence)).toList(),
  oversized: false,
  droppedCount: gap == null ? 0 : gap.last - gap.first + 1,
);

Directory _directory(Directory root, SessionSummary session) =>
    Directory('${root.path}/.vf/logs/${session.identity.sessionId}');

Future<Map<String, Object?>> _manifest(
  Directory root,
  SessionSummary session,
) async => (jsonDecode(
  await File('${_directory(root, session).path}/manifest.json').readAsString(),
) as Map).cast<String, Object?>();

Future<List<File>> _segmentFiles(Directory root, SessionSummary session) async {
  final files = await _directory(
    root,
    session,
  ).list().where((file) => file.path.endsWith('.jsonl')).cast<File>().toList();
  return files..sort((left, right) => left.path.compareTo(right.path));
}

Future<List<Map<String, Object?>>> _rows(
  Directory root,
  SessionSummary session,
) async => [
  for (final file in await _segmentFiles(root, session))
    for (final line in await file.readAsLines())
      (jsonDecode(line) as Map).cast<String, Object?>(),
];
