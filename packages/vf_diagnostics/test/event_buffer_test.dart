import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

const _identity = VfDiagnosticIdentity(
  appId: 'demo',
  environment: 'dev',
  instanceId: 'instance-1',
  sessionId: 'session-1',
);

DateTime _fixedClock() => DateTime.utc(2026, 11, 25, 20, 0, 0);

void main() {
  group('VfEventBuffer and VfDiagnosticRegistry events', () {
    test('assigns monotonic sequences per session, preserves correlation, and defaults to empty event payload allowlist', () {
      var tick = 0;
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          allowedEventDataKeys: const {'activeScopes'},
        ),
        clock: () => DateTime.utc(2026, 11, 25, 20, 0, tick++),
      );

      registry.record(
        category: 'lifecycle',
        severity: 'info',
        operation: 'scope.opened',
        scopeId: 'scope-1',
        moduleId: 'core',
        traceId: 'trace-1',
        data: {'activeScopes': 1, 'unlisted': 'dropped'},
      );
      registry.record(
        category: 'lifecycle',
        severity: 'info',
        operation: 'scope.closed',
        scopeId: 'scope-1',
        moduleId: 'core',
        traceId: 'trace-1',
        data: {'activeScopes': 0},
      );

      final page = registry.readEvents(sessionId: _identity.sessionId);
      expect(page.status, VfCursorStatus.current);
      expect(page.nextSequence, 2);
      expect(page.events, hasLength(2));
      expect(page.events[0].sequence, 1);
      expect(page.events[0].scopeId, 'scope-1');
      expect(page.events[0].moduleId, 'core');
      expect(page.events[0].traceId, 'trace-1');
      expect(page.events[0].data, {'activeScopes': 1});
      expect(page.events[1].sequence, 2);
      expect(registry.currentSequence, 2);
      expect(registry.retainedEventCount, 2);
      expect(registry.totalRecordedCount, 2);
      expect(registry.evictedEventCount, 0);

      final wireRoundTrip = VfDiagnosticEvent.fromJson(
        jsonDecode(jsonEncode(page.events[0].toJson())) as Map<String, Object?>,
      );
      expect(wireRoundTrip.toJson(), page.events[0].toJson());

      // Default config has an empty allowlist so unlisted fields are dropped.
      final defaultRegistry = VfDiagnosticRegistry(
        identity: _identity,
        clock: _fixedClock,
      );
      defaultRegistry.record(
        category: 'app',
        severity: 'info',
        operation: 'boot',
        data: {'anyField': 'not-allowlisted'},
      );
      final defaultPage = defaultRegistry.readEvents(
        sessionId: _identity.sessionId,
      );
      expect(defaultPage.events.single.data, isEmpty);
    });

    test('distinguishes current, retentionGap, and staleSession cursors', () {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          maxEvents: 3,
          maxPageSize: 10,
          allowedEventDataKeys: const {'index'},
        ),
        clock: _fixedClock,
      );

      for (var i = 1; i <= 5; i++) {
        registry.record(
          category: 'test',
          severity: 'info',
          operation: 'op.$i',
          data: {'index': i},
        );
      }

      expect(registry.retainedEventCount, 3);
      expect(registry.evictedEventCount, 2);

      final gapPage = registry.readEvents(
        sessionId: _identity.sessionId,
        after: 1,
      );
      expect(gapPage.status, VfCursorStatus.retentionGap);
      expect(gapPage.events.map((e) => e.sequence).toList(), [3, 4, 5]);
      expect(gapPage.nextSequence, 5);

      final exactBoundaryPage = registry.readEvents(
        sessionId: _identity.sessionId,
        after: 2,
      );
      expect(exactBoundaryPage.status, VfCursorStatus.current);
      expect(exactBoundaryPage.events.map((e) => e.sequence).toList(), [
        3,
        4,
        5,
      ]);
      expect(exactBoundaryPage.nextSequence, 5);

      final caughtUp = registry.readEvents(
        sessionId: _identity.sessionId,
        after: 5,
      );
      expect(caughtUp.status, VfCursorStatus.current);
      expect(caughtUp.events, isEmpty);
      expect(caughtUp.nextSequence, 5);

      final wrongSession = registry.readEvents(sessionId: 'old-session');
      expect(wrongSession.status, VfCursorStatus.staleSession);
      expect(wrongSession.events, isEmpty);
      expect(wrongSession.nextSequence, isNull);

      final futureCursor = registry.readEvents(
        sessionId: _identity.sessionId,
        after: 99,
      );
      expect(futureCursor.status, VfCursorStatus.staleSession);
      expect(futureCursor.events, isEmpty);
      expect(futureCursor.nextSequence, isNull);
    });

    test('clamps page size to maxPageSize and paginates deterministically', () {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(maxEvents: 10, maxPageSize: 2),
        clock: _fixedClock,
      );

      for (var i = 1; i <= 5; i++) {
        registry.record(category: 'net', severity: 'info', operation: 'req.$i');
      }

      final page1 = registry.readEvents(
        sessionId: _identity.sessionId,
        after: 0,
        limit: 50,
      );
      expect(page1.status, VfCursorStatus.current);
      expect(page1.events.map((e) => e.sequence).toList(), [1, 2]);
      expect(page1.nextSequence, 2);

      final page2 = registry.readEvents(
        sessionId: _identity.sessionId,
        after: page1.nextSequence!,
        limit: 50,
      );
      expect(page2.status, VfCursorStatus.current);
      expect(page2.events.map((e) => e.sequence).toList(), [3, 4]);
      expect(page2.nextSequence, 4);

      final page3 = registry.readEvents(
        sessionId: _identity.sessionId,
        after: page2.nextSequence!,
        limit: 50,
      );
      expect(page3.status, VfCursorStatus.current);
      expect(page3.events.map((e) => e.sequence).toList(), [5]);
      expect(page3.nextSequence, 5);
    });

    test('bounds full encoded record bytes including metadata and preserves history on invalid/oversize events', () {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          maxEvents: 100,
          maxBufferBytes: 600,
          maxPayloadBytes: 200,
          maxEnvelopeFieldLength: 32,
          allowedEventDataKeys: const {'message'},
        ),
        clock: _fixedClock,
      );

      for (var i = 1; i <= 5; i++) {
        registry.record(
          category: 'metric',
          severity: 'info',
          operation: 'tick.$i',
          data: {'message': 'payload-$i'},
        );
      }

      final page = registry.readEvents(
        sessionId: _identity.sessionId,
        after: 0,
      );
      final actualEncodedTotal = page.events.fold<int>(
        0,
        (sum, event) => sum + utf8.encode(jsonEncode(event.toJson())).length,
      );
      expect(registry.retainedBytes, actualEncodedTotal);
      expect(registry.retainedBytes, lessThanOrEqualTo(600));
      expect(registry.evictedEventCount, greaterThan(0));
      expect(page.status, VfCursorStatus.retentionGap);

      final preservedCount = registry.retainedEventCount;
      final preservedSequence = registry.currentSequence;

      // Invalid or oversize envelope strings are rejected without clearing history.
      expect(
        () => registry.record(category: '', severity: 'info', operation: 'bad'),
        throwsArgumentError,
      );
      expect(
        () => registry.record(
          category: 'metric',
          severity: 'info',
          operation: 'a' * 33,
        ),
        throwsArgumentError,
      );
      expect(
        () => registry.record(
          category: 'metric',
          severity: 'info',
          operation: 'line1\nline2',
        ),
        throwsArgumentError,
      );
      expect(
        () => registry.record(
          category: 'metric',
          severity: 'info',
          operation: 'ok',
          traceId: 't' * 33,
        ),
        throwsArgumentError,
      );
      expect(
        () => registry.record(
          category: 'metric',
          severity: 'info',
          operation: 'ok',
          traceId: 'http://127.0.0.1/a-token/ws',
        ),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.toString(),
            'error text',
            isNot(contains('a-token')),
          ),
        ),
      );

      expect(registry.retainedEventCount, preservedCount);
      expect(registry.currentSequence, preservedSequence);

      // A single event whose encoded metadata exceeds maxBufferBytes is rejected
      // rather than wiping out unrelated valid history.
      final tinyBuffer = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          maxBufferBytes: 240,
          maxEnvelopeFieldLength: 64,
        ),
        clock: _fixedClock,
      );
      tinyBuffer.record(category: 'a', severity: 'i', operation: 'op');
      expect(tinyBuffer.retainedEventCount, 1);
      expect(tinyBuffer.currentSequence, 1);

      expect(
        () => tinyBuffer.record(
          category: 'category',
          severity: 'warning',
          operation: 'operation',
          scopeId: 's' * 40,
          moduleId: 'm' * 40,
          traceId: 't' * 40,
        ),
        throwsArgumentError,
      );
      expect(tinyBuffer.retainedEventCount, 1);
      expect(tinyBuffer.currentSequence, 1);
    });

    test('rejects non-positive bounds and invalid read arguments', () {
      expect(() => VfDiagnosticsConfig(maxEvents: 0), throwsRangeError);
      expect(() => VfDiagnosticsConfig(maxBufferBytes: -1), throwsRangeError);
      expect(() => VfDiagnosticsConfig(maxPayloadBytes: 0), throwsRangeError);
      expect(
        () => VfDiagnosticsConfig(maxEnvelopeFieldLength: 0),
        throwsRangeError,
      );
      expect(() => VfDiagnosticsConfig(maxNestingDepth: 0), throwsRangeError);
      expect(
        () => VfDiagnosticsConfig(maxEntriesPerCollection: 0),
        throwsRangeError,
      );
      expect(() => VfDiagnosticsConfig(maxStringLength: 0), throwsRangeError);
      expect(() => VfDiagnosticsConfig(maxPageSize: 0), throwsRangeError);
      expect(() => VfDiagnosticsConfig(maxInspectors: 0), throwsRangeError);
      expect(
        () => VfDiagnosticsConfig(inspectorTimeout: Duration.zero),
        throwsRangeError,
      );

      final registry = VfDiagnosticRegistry(
        identity: _identity,
        clock: _fixedClock,
      );
      expect(
        () => registry.readEvents(sessionId: _identity.sessionId, after: -1),
        throwsRangeError,
      );
      expect(
        () => registry.readEvents(sessionId: _identity.sessionId, limit: 0),
        throwsRangeError,
      );
    });

    test('disposal clears retained events and ignores further writes', () {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        clock: _fixedClock,
      );
      registry.record(category: 'app', severity: 'info', operation: 'start');
      expect(registry.retainedEventCount, 1);

      registry.dispose();
      expect(registry.isDisposed, isTrue);
      expect(registry.retainedEventCount, 0);

      registry.record(
        category: 'app',
        severity: 'info',
        operation: 'after.dispose',
      );
      expect(registry.retainedEventCount, 0);
      expect(registry.totalRecordedCount, 1);
    });

    test('VfNoOpDiagnostics retains no payloads or inspectors', () async {
      final diagnostics = VfNoOpDiagnostics(
        identity: _identity,
        clock: _fixedClock,
      );
      expect(diagnostics.isEnabled, isFalse);

      var inspectorCalled = false;
      final registration = diagnostics.registerInspector(
        namespace: 'scopes',
        ownerId: 'owner-1',
        allowedKeys: const {'count'},
        inspector: () {
          inspectorCalled = true;
          return {'count': 1};
        },
      );
      expect(registration.isDisposed, isTrue);

      diagnostics.record(
        category: 'auth',
        severity: 'info',
        operation: 'login',
        data: {'token': 'should-not-retain'},
      );

      final page = diagnostics.readEvents(sessionId: _identity.sessionId);
      expect(page.status, VfCursorStatus.current);
      expect(page.events, isEmpty);
      expect(page.nextSequence, 0);

      final stale = diagnostics.readEvents(sessionId: 'other-session');
      expect(stale.status, VfCursorStatus.staleSession);
      expect(stale.nextSequence, isNull);

      final snap = await diagnostics.snapshot();
      expect(inspectorCalled, isFalse);
      expect(snap.sections, isEmpty);
      expect(snap.partial, isFalse);
      expect(snap.sequence, 0);
      expect(diagnostics.unregisterOwner('owner-1'), 0);
    });
  });
}
