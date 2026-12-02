import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_storage/vf_storage.dart';

final class _RecordedEvent {
  const _RecordedEvent({
    required this.category,
    required this.severity,
    required this.operation,
    required this.data,
    this.scopeId,
    this.moduleId,
  });

  final String category;
  final String severity;
  final String operation;
  final String? scopeId;
  final String? moduleId;
  final Map<String, Object?> data;

  Map<String, Object?> toJson() => {
    'category': category,
    'severity': severity,
    'operation': operation,
    'scopeId': scopeId,
    'moduleId': moduleId,
    'data': data,
  };
}

final class _RecordingDiagnosticWriter implements VfDiagnosticWriter {
  final List<_RecordedEvent> events = <_RecordedEvent>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    events.add(
      _RecordedEvent(
        category: category,
        severity: severity,
        operation: operation,
        scopeId: scopeId,
        moduleId: moduleId,
        data: data,
      ),
    );
  }
}

final class _MemorySecureBackend implements VfSecureStorageBackend {
  final Map<String, String> store = <String, String>{};
  Object? nextError;
  Future<String?>? pendingRead;

  @override
  Future<String?> read(String key) async {
    if (nextError != null) {
      throw nextError!;
    }
    final pending = pendingRead;
    return pending == null ? store[key] : await pending;
  }

  @override
  Future<void> write(String key, String value) async {
    if (nextError != null) {
      throw nextError!;
    }
    store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (nextError != null) {
      throw nextError!;
    }
    store.remove(key);
  }

  @override
  Future<Set<String>> readKeys() async {
    if (nextError != null) {
      throw nextError!;
    }
    return store.keys.toSet();
  }
}

void main() {
  group('Storage privacy and session isolation', () {
    test('a pending secure read cannot deliver a value after close', () async {
      final pending = Completer<String?>();
      final adapter = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(appId: 'example', environment: 'dev'),
        backend: _MemorySecureBackend()..pendingRead = pending.future,
        isWeb: false,
        targetPlatform: TargetPlatform.iOS,
      );
      final verify = expectLater(
        adapter.read('token'),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.code,
            'code',
            VfStorageErrorCodes.closed,
          ),
        ),
      );

      adapter.close();
      pending.complete('unusable late secret');
      await verify;
    });
    test('never exposes secret values, raw keys, or session IDs in diagnostics or snapshots', () async {
      const secretToken =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyIn0.signature123';
      const secretKey = 'oauth_refresh_token_private';
      const rawSessionId = 'session-secret-id-987654';
      final writer = _RecordingDiagnosticWriter();
      final backend = _MemorySecureBackend();
      final adapter = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(
          appId: 'com.example.vault',
          environment: 'prod',
          namespace: 'auth',
          sessionId: rawSessionId,
        ),
        backend: backend,
        diagnosticWriter: writer,
        scopeId: 'session-scope',
        isWeb: false,
        targetPlatform: TargetPlatform.iOS,
      );
      await adapter.write(secretKey, secretToken);
      expect(await adapter.read(secretKey), secretToken);
      expect(await adapter.read('missing_key'), isNull);
      await adapter.remove(secretKey);
      await adapter.write(secretKey, secretToken);
      await adapter.clear();
      adapter.close();
      final snapshot = adapter.diagnosticSnapshot();
      final serializedEvents = jsonEncode([
        for (final event in writer.events) event.toJson(),
      ]);
      final serializedSnapshot = jsonEncode(snapshot);
      for (final forbidden in [secretToken, secretKey, rawSessionId]) {
        expect(serializedEvents, isNot(contains(forbidden)));
        expect(serializedSnapshot, isNot(contains(forbidden)));
      }
      expect(snapshot['adapter'], VfNativeSecureStorageAdapter.adapterName);
      expect(snapshot['supported'], isTrue);
      expect(snapshot['closed'], isTrue);
      expect(snapshot['counts'], {
        'reads': 2,
        'hits': 1,
        'misses': 1,
        'writes': 2,
        'removes': 1,
        'clears': 1,
        'failures': 0,
      });
    });

    test('redacts backend exception details and serializer failures from errors and diagnostics', () async {
      const leakedSecret = 'Bearer super-secret-password-value';
      final writer = _RecordingDiagnosticWriter();
      final backend = _MemorySecureBackend()
        ..nextError = const VfFailure(
          code: 'private-backend-error',
          operation: 'read',
          message: leakedSecret,
          context: {'secret': leakedSecret},
        );
      final adapter = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(
          appId: 'com.example.app',
          environment: 'dev',
        ),
        backend: backend,
        diagnosticWriter: writer,
        isWeb: false,
        targetPlatform: TargetPlatform.android,
      );
      VfFailure? backendFailure;
      try {
        await adapter.write('token', leakedSecret);
      } on VfFailure catch (failure) {
        backendFailure = failure;
      }
      expect(backendFailure, isNotNull);
      expect(backendFailure!.code, VfStorageErrorCodes.backendError);
      expect(backendFailure.toString(), isNot(contains(leakedSecret)));
      expect(jsonEncode(backendFailure.context), isNot(contains(leakedSecret)));

      backend.nextError = null;
      backend.store[adapter.namespace.scopeKey('corrupt')] =
          'not-json-$leakedSecret';
      VfFailure? decodeFailure;
      try {
        await adapter.read('corrupt');
      } on VfFailure catch (failure) {
        decodeFailure = failure;
      }
      expect(decodeFailure, isNotNull);
      expect(decodeFailure!.code, VfStorageErrorCodes.deserializationFailed);
      expect(decodeFailure.toString(), isNot(contains(leakedSecret)));
      expect(jsonEncode(decodeFailure.context), isNot(contains(leakedSecret)));

      final serializedEvents = jsonEncode([
        for (final event in writer.events) event.toJson(),
      ]);
      expect(serializedEvents, isNot(contains(leakedSecret)));
      expect(adapter.diagnosticSnapshot()['counts'], {
        'reads': 0,
        'hits': 0,
        'misses': 0,
        'writes': 0,
        'removes': 0,
        'clears': 0,
        'failures': 2,
      });
    });

    test(
      'session-owned cleanup isolates and clears only the target session',
      () async {
        final backend = _MemorySecureBackend();
        final baseNamespace = VfStorageNamespace(
          appId: 'com.example.app',
          environment: 'staging',
          namespace: 'credentials',
        );
        final baseAdapter = VfNativeSecureStorageAdapter(
          namespace: baseNamespace,
          backend: backend,
          isWeb: false,
          targetPlatform: TargetPlatform.android,
        );
        final sessionOne = VfNativeSecureStorageAdapter(
          namespace: baseNamespace.forSession('user-1'),
          backend: backend,
          isWeb: false,
          targetPlatform: TargetPlatform.android,
        );
        final sessionTwo = VfNativeSecureStorageAdapter(
          namespace: baseNamespace.forSession('user-2'),
          backend: backend,
          isWeb: false,
          targetPlatform: TargetPlatform.android,
        );
        await baseAdapter.write('device_id', 'device-abc');
        await sessionOne.write('access_token', 'token-1');
        await sessionTwo.write('access_token', 'token-2');
        await sessionOne.clear();
        sessionOne.close();
        expect(await baseAdapter.read('device_id'), 'device-abc');
        expect(await sessionTwo.read('access_token'), 'token-2');
        expect(
          backend.store.containsKey(
            sessionOne.namespace.scopeKey('access_token'),
          ),
          isFalse,
        );
      },
    );
  });
}
