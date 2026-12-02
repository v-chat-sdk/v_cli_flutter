import 'dart:async';
import 'dart:convert';

import 'package:dart_mcp/server.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_mcp/vf_mcp.dart';

const _devIdentity = VfDiagnosticIdentity(
  appId: 'com.example.vf_acceptance',
  environment: 'dev',
  instanceId: 'inst-dev-1',
  sessionId: 'sess-dev-1',
);

const _prodIdentity = VfDiagnosticIdentity(
  appId: 'com.example.vf_acceptance',
  environment: 'prod',
  instanceId: 'inst-prod-1',
  sessionId: 'sess-prod-1',
);

final _fixedTime = DateTime.utc(2026, 11, 25, 12, 0, 0);

Map<String, Object?> _decodeToolText(CallToolResult result) {
  expect(result.content, hasLength(1));
  final content = result.content.single;
  expect(content.isText, isTrue);
  return jsonDecode((content as TextContent).text) as Map<String, Object?>;
}

final class _DomainInspectionError implements Exception {
  const _DomainInspectionError(this.code, this.message);

  final String code;
  final String message;
}

final class _FakeDiagnosticReader implements VfDiagnosticReader {
  _FakeDiagnosticReader({this.onSnapshot, this.onReadEvents});

  FutureOr<VfDiagnosticSnapshot> Function()? onSnapshot;
  FutureOr<VfDiagnosticPage> Function({
    required String sessionId,
    required int after,
    required int limit,
  })?
  onReadEvents;

  int snapshotCalls = 0;
  int eventCalls = 0;
  ({String sessionId, int after, int limit})? lastEventsCall;

  @override
  FutureOr<VfDiagnosticSnapshot> snapshot() {
    snapshotCalls++;
    final handler = onSnapshot;
    if (handler != null) {
      return handler();
    }
    return VfDiagnosticSnapshot(
      identity: _devIdentity,
      sequence: 4,
      time: _fixedTime,
      sections: const <String, Object?>{
        'vf.flutter': <String, Object?>{'scopes': 2, 'controllers': 1},
      },
    );
  }

  @override
  FutureOr<VfDiagnosticPage> readEvents({
    required String sessionId,
    int after = 0,
    int limit = 50,
  }) {
    eventCalls++;
    lastEventsCall = (sessionId: sessionId, after: after, limit: limit);
    final handler = onReadEvents;
    if (handler != null) {
      return handler(sessionId: sessionId, after: after, limit: limit);
    }
    return (
      events: <VfDiagnosticEvent>[
        VfDiagnosticEvent(
          identity: _devIdentity,
          sequence: after + 1,
          time: _fixedTime,
          category: 'scope',
          severity: 'info',
          operation: 'open',
          scopeId: 'root',
          data: const <String, Object?>{'count': 1},
        ),
      ],
      status: VfCursorStatus.current,
      nextSequence: after + 1,
    );
  }
}

void main() {
  group('VfMcpServerConfig', () {
    test('rejects invalid bounds, empty names, and unsafe session IDs', () {
      expect(
        () => const VfMcpServerConfig(serverName: ' ').validate(),
        throwsArgumentError,
      );
      expect(
        () => const VfMcpServerConfig(serverVersion: '').validate(),
        throwsArgumentError,
      );
      expect(
        () => const VfMcpServerConfig(sessionId: 'bad session/id').validate(),
        throwsArgumentError,
      );
      expect(
        () => const VfMcpServerConfig(maxRequestBytes: 0).validate(),
        throwsRangeError,
      );
      expect(
        () => const VfMcpServerConfig(maxResponseBytes: -1).validate(),
        throwsRangeError,
      );
      expect(
        () => const VfMcpServerConfig(maxIncomingFrameBytes: 0).validate(),
        throwsRangeError,
      );
      expect(
        () => const VfMcpServerConfig(maxEventsLimit: 101).validate(),
        throwsRangeError,
      );
      expect(
        () => const VfMcpServerConfig(
          maxEventsLimit: 20,
          defaultEventsLimit: 25,
        ).validate(),
        throwsRangeError,
      );
      expect(
        () => const VfMcpServerConfig(toolTimeout: Duration.zero).validate(),
        throwsRangeError,
      );
    });
  });

  group('VfInspectionTools metadata and schema', () {
    test(
      'exposes only read-only snapshot and event tools with strict schemas',
      () {
        final boundTools = VfInspectionTools(
          reader: _FakeDiagnosticReader(),
          config: const VfMcpServerConfig(sessionId: 'sess-dev-1'),
        );
        expect(boundTools.tools.map((t) => t.name).toList(), [
          vfMcpSnapshotToolName,
          vfMcpEventsToolName,
        ]);
        for (final tool in boundTools.tools) {
          final annotations = tool.toolAnnotations;
          expect(annotations, isNotNull);
          expect(annotations!.readOnlyHint, isTrue);
          expect(annotations.destructiveHint, isFalse);
          expect(annotations.idempotentHint, isTrue);
          expect(annotations.openWorldHint, isFalse);
          expect(
            (tool.inputSchema as Map<String, Object?>)['additionalProperties'],
            isFalse,
          );
        }
        final boundEventsSchema =
            boundTools.eventsTool.inputSchema as Map<String, Object?>;
        expect(boundEventsSchema.containsKey('required'), isFalse);

        final unboundTools = VfInspectionTools(reader: _FakeDiagnosticReader());
        final unboundEventsSchema =
            unboundTools.eventsTool.inputSchema as Map<String, Object?>;
        expect(unboundEventsSchema['required'], ['sessionId']);
      },
    );
  });

  group('vf_snapshot tool', () {
    test(
      'returns version 1 diagnostic snapshot JSON and redacts secrets',
      () async {
        final reader = _FakeDiagnosticReader(
          onSnapshot: () => VfDiagnosticSnapshot(
            identity: _devIdentity,
            sequence: 9,
            time: _fixedTime,
            sections: const <String, Object?>{
              'vf.flutter': <String, Object?>{
                'scopes': 3,
                'apiUrl': 'https://api.example.test/private?token=secret123',
                'debugUri': 'ws://127.0.0.1:8181/secret-auth-token/ws',
                'authorization': 'Bearer top-secret-token',
                'note': 'Bearer inline-secret-value',
              },
            },
          ),
        );
        final tools = VfInspectionTools(
          reader: reader,
          config: const VfMcpServerConfig(sessionId: 'sess-dev-1'),
        );
        final result = await tools.callSnapshot(const <String, Object?>{});
        expect(result.isError, isNot(isTrue));
        final payload = _decodeToolText(result);
        final roundTrip = VfDiagnosticSnapshot.fromJson(payload);
        expect(roundTrip.toJson(), payload);
        expect(roundTrip.identity.sessionId, 'sess-dev-1');
        final flutterSection =
            roundTrip.sections['vf.flutter'] as Map<String, Object?>;
        expect(flutterSection['scopes'], 3);
        expect(flutterSection['apiUrl'], 'https://api.example.test');
        expect(flutterSection['debugUri'], '[REDACTED]');
        expect(flutterSection['authorization'], '[REDACTED]');
        expect(flutterSection['note'], 'Bearer [REDACTED]');
        final serialized = jsonEncode(payload);
        expect(serialized, isNot(contains('secret123')));
        expect(serialized, isNot(contains('secret-auth-token')));
        expect(serialized, isNot(contains('top-secret-token')));
        expect(serialized, isNot(contains('inline-secret-value')));
      },
    );

    test('rejects unexpected arguments, oversized arguments, prod, and session mismatch', () async {
      final reader = _FakeDiagnosticReader();
      final tools = VfInspectionTools(
        reader: reader,
        config: const VfMcpServerConfig(
          sessionId: 'sess-dev-1',
          maxRequestBytes: 32,
        ),
      );
      final unexpected = await tools.callSnapshot(const {'eval': '1+1'});
      expect(unexpected.isError, isTrue);
      expect(_decodeToolText(unexpected)['error'], 'invalid_arguments');
      expect(reader.snapshotCalls, 0);

      final oversized = await tools.callSnapshot({'pad': 'x' * 64});
      expect(oversized.isError, isTrue);
      expect(_decodeToolText(oversized)['error'], 'invalid_arguments');
      expect(reader.snapshotCalls, 0);

      reader.onSnapshot = () => VfDiagnosticSnapshot(
        identity: _prodIdentity,
        sequence: 1,
        time: _fixedTime,
      );
      final prodDenied = await tools.callSnapshot(const {});
      expect(prodDenied.isError, isTrue);
      expect(_decodeToolText(prodDenied)['error'], 'mcp_denied');

      reader.onSnapshot = () => VfDiagnosticSnapshot(
        identity: const VfDiagnosticIdentity(
          appId: 'com.example.vf_acceptance',
          environment: 'dev',
          instanceId: 'inst-dev-2',
          sessionId: 'sess-restarted-2',
        ),
        sequence: 1,
        time: _fixedTime,
      );
      final stale = await tools.callSnapshot(const {});
      expect(stale.isError, isTrue);
      expect(_decodeToolText(stale)['error'], 'stale_session');
    });

    test('truncates oversized snapshot sections and rejects impossible response caps', () async {
      final reader = _FakeDiagnosticReader(
        onSnapshot: () => VfDiagnosticSnapshot(
          identity: _devIdentity,
          sequence: 2,
          time: _fixedTime,
          sections: <String, Object?>{
            'alpha': const <String, Object?>{'ok': true},
            'beta': <String, Object?>{'blob': 'a' * 400},
          },
        ),
      );
      final boundedTools = VfInspectionTools(
        reader: reader,
        config: const VfMcpServerConfig(
          sessionId: 'sess-dev-1',
          maxResponseBytes: 320,
        ),
      );
      final trimmed = await boundedTools.callSnapshot(const {});
      expect(trimmed.isError, isNot(isTrue));
      final trimmedText = (trimmed.content.single as TextContent).text;
      expect(utf8.encode(trimmedText).length, lessThanOrEqualTo(320));
      final trimmedJson = jsonDecode(trimmedText) as Map<String, Object?>;
      expect(trimmedJson['partial'], isTrue);
      expect(trimmedJson['truncated'], isTrue);
      final sections = trimmedJson['sections'] as Map<String, Object?>;
      expect(sections.containsKey('alpha'), isTrue);
      expect(sections.containsKey('beta'), isFalse);

      final tinyTools = VfInspectionTools(
        reader: reader,
        config: const VfMcpServerConfig(
          sessionId: 'sess-dev-1',
          maxResponseBytes: 80,
        ),
      );
      final tooLarge = await tinyTools.callSnapshot(const {});
      expect(tooLarge.isError, isTrue);
      expect(_decodeToolText(tooLarge)['error'], 'response_too_large');
    });
  });

  group('vf_events tool', () {
    test('paginates with bound defaults, explicit cursors, and retention/stale statuses', () async {
      final reader = _FakeDiagnosticReader();
      final tools = VfInspectionTools(
        reader: reader,
        config: const VfMcpServerConfig(sessionId: 'sess-dev-1'),
      );
      final initial = await tools.callEvents(const {});
      expect(initial.isError, isNot(isTrue));
      expect(reader.lastEventsCall, (
        sessionId: 'sess-dev-1',
        after: 0,
        limit: 50,
      ));
      final initialJson = _decodeToolText(initial);
      expect(initialJson['version'], vfDiagnosticProtocolVersion);
      expect(initialJson['sessionId'], 'sess-dev-1');
      expect(initialJson['status'], 'current');
      expect(initialJson['nextSequence'], 1);
      expect(initialJson['events'], hasLength(1));

      reader.onReadEvents =
          ({required sessionId, required after, required limit}) => (
            events: const <VfDiagnosticEvent>[],
            status: VfCursorStatus.staleSession,
            nextSequence: null,
          );
      final staleCursor = await tools.callEvents(const {
        'after': 999,
        'limit': 10,
      });
      expect(staleCursor.isError, isNot(isTrue));
      final staleJson = _decodeToolText(staleCursor);
      expect(staleJson['status'], 'staleSession');
      expect(staleJson['nextSequence'], isNull);
      expect(staleJson['events'], isEmpty);
    });

    test('validates arguments, enforces bound session match, and rejects prod/mismatch events', () async {
      final reader = _FakeDiagnosticReader();
      final boundTools = VfInspectionTools(
        reader: reader,
        config: const VfMcpServerConfig(sessionId: 'sess-dev-1'),
      );
      final wrongSession = await boundTools.callEvents(const {
        'sessionId': 'sess-other',
      });
      expect(wrongSession.isError, isTrue);
      expect(_decodeToolText(wrongSession)['error'], 'stale_session');
      expect(reader.eventCalls, 0);

      for (final badArgs in const <Map<String, Object?>>[
        {'after': -1},
        {'after': 1.5},
        {'after': '0'},
        {'limit': 0},
        {'limit': 101},
        {'limit': 10.2},
        {'unexpected': true},
      ]) {
        final bad = await boundTools.callEvents(badArgs);
        expect(bad.isError, isTrue, reason: '$badArgs');
        expect(_decodeToolText(bad)['error'], 'invalid_arguments');
      }
      expect(reader.eventCalls, 0);

      final unboundTools = VfInspectionTools(reader: reader);
      final missingSession = await unboundTools.callEvents(const {'after': 0});
      expect(missingSession.isError, isTrue);
      expect(_decodeToolText(missingSession)['error'], 'invalid_arguments');

      reader.onReadEvents =
          ({required sessionId, required after, required limit}) => (
            events: <VfDiagnosticEvent>[
              VfDiagnosticEvent(
                identity: _prodIdentity,
                sequence: 1,
                time: _fixedTime,
                category: 'log',
                severity: 'info',
                operation: 'emit',
              ),
            ],
            status: VfCursorStatus.current,
            nextSequence: 1,
          );
      final prodEvent = await boundTools.callEvents(const {});
      expect(prodEvent.isError, isTrue);
      expect(_decodeToolText(prodEvent)['error'], 'mcp_denied');
    });

    test(
      'bounds oversized event pages and trims to maxResponseBytes',
      () async {
        final events = List<VfDiagnosticEvent>.generate(
          5,
          (index) => VfDiagnosticEvent(
            identity: _devIdentity,
            sequence: index + 1,
            time: _fixedTime,
            category: 'log',
            severity: 'info',
            operation: 'emit',
            data: <String, Object?>{
              'payload': 'x' * 120,
              'password': 'secret-$index',
            },
          ),
        );
        final reader = _FakeDiagnosticReader(
          onReadEvents:
              ({required sessionId, required after, required limit}) => (
                events: events,
                status: VfCursorStatus.current,
                nextSequence: 5,
              ),
        );
        final tools = VfInspectionTools(
          reader: reader,
          config: const VfMcpServerConfig(
            sessionId: 'sess-dev-1',
            maxResponseBytes: 900,
          ),
        );
        final result = await tools.callEvents(const {'after': 0, 'limit': 5});
        expect(result.isError, isNot(isTrue));
        final text = (result.content.single as TextContent).text;
        expect(utf8.encode(text).length, lessThanOrEqualTo(900));
        expect(text, isNot(contains('secret-')));
        final payload = jsonDecode(text) as Map<String, Object?>;
        expect(payload['truncated'], isTrue);
        final returnedEvents = payload['events'] as List<Object?>;
        expect(returnedEvents.length, inInclusiveRange(1, 4));
        final lastEvent = returnedEvents.last as Map<String, Object?>;
        expect(payload['nextSequence'], lastEvent['sequence']);

        final tinyTools = VfInspectionTools(
          reader: reader,
          config: const VfMcpServerConfig(
            sessionId: 'sess-dev-1',
            maxResponseBytes: 180,
          ),
        );
        final singleTooLarge = await tinyTools.callEvents(const {
          'after': 0,
          'limit': 5,
        });
        expect(singleTooLarge.isError, isTrue);
        expect(_decodeToolText(singleTooLarge)['error'], 'response_too_large');
      },
    );
  });

  group('timeouts and sanitized error mapping', () {
    test('enforces toolTimeout without unhandled late errors', () async {
      final completer = Completer<VfDiagnosticSnapshot>();
      final reader = _FakeDiagnosticReader(onSnapshot: () => completer.future);
      final tools = VfInspectionTools(
        reader: reader,
        config: const VfMcpServerConfig(
          sessionId: 'sess-dev-1',
          toolTimeout: Duration(milliseconds: 40),
        ),
      );
      final result = await tools.callSnapshot(const {});
      expect(result.isError, isTrue);
      expect(_decodeToolText(result)['error'], 'timeout');
      completer.completeError(StateError('late failure after timeout'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    test(
      'uses custom errorMapper and strips secrets and stack traces',
      () async {
        final reader = _FakeDiagnosticReader(
          onSnapshot: () => throw const _DomainInspectionError(
            'mcp_denied',
            'Denied for ws://127.0.0.1:9191/super-secret-token/ws',
          ),
        );
        final tools = VfInspectionTools(
          reader: reader,
          config: VfMcpServerConfig(
            sessionId: 'sess-dev-1',
            errorMapper: (error) => error is _DomainInspectionError
                ? VfMcpToolError(code: error.code, message: error.message)
                : null,
          ),
        );
        final mapped = await tools.callSnapshot(const {});
        expect(mapped.isError, isTrue);
        final mappedJson = _decodeToolText(mapped);
        expect(mappedJson['error'], 'mcp_denied');
        expect(mappedJson['message'], isNot(contains('super-secret-token')));
        expect(mappedJson['message'], contains('[REDACTED]'));

        reader.onSnapshot = () => throw const VfFailure(
          code: 'session_not_found',
          operation: 'snapshot',
          message: 'No active session.',
        );
        final vfFailure = await tools.callSnapshot(const {});
        expect(vfFailure.isError, isTrue);
        expect(_decodeToolText(vfFailure)['error'], 'session_not_found');

        reader.onSnapshot = () =>
            throw StateError('internal crash token=raw-leak-123');
        final unmapped = await tools.callSnapshot(const {});
        expect(unmapped.isError, isTrue);
        final unmappedJson = _decodeToolText(unmapped);
        expect(unmappedJson['error'], 'inspection_failed');
        expect(jsonEncode(unmappedJson), isNot(contains('raw-leak-123')));
        expect(jsonEncode(unmappedJson), isNot(contains('#0')));
      },
    );
  });
}
