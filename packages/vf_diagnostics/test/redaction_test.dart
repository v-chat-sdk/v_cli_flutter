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

final class _SecretBox {
  const _SecretBox(this.secret);
  final String secret;

  @override
  String toString() => 'SecretBox($secret)';
}

void main() {
  group('VfRedactionPolicy', () {
    test('redacts nested secrets, bodies, tokens, credentials, and absolute URLs including path-embedded debugger auth tokens', () {
      final policy = VfRedactionPolicy();

      final sanitized = policy.sanitize({
        'statusCode': 200,
        'durationMs': 42,
        'authorization': 'Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig',
        'requestBody': '{"password":"abc"}',
        'response_body': 'raw-user-response',
        'credentials': {'password': 'p1', 'apiKey': 'k1'},
        'nested': {
          'accessToken': 'tok-123',
          'cookie': 'sid=xyz',
          'secure_storage': 'vault-value',
          'privateData': 'personal-note',
          'headers': {'Authorization': 'Basic dXNlcjpwYXNz'},
          'endpoint': 'https://user:pass@api.example.com:8443/v1/orders/secret-path-token?token=secret#frag',
          'embedded': 'GET https://alice:pw@api.example.com/v2/reset/secret-id?key=abc failed',
          'flutterVmHttp': 'http://127.0.0.1:54321/AbCdEf12345=/',
          'flutterLocalhost': 'http://localhost:8181/debugAuthCode=/ws',
          'vmWs': 'ws://127.0.0.1:54321/authCode=/ws',
          'remoteWss': 'wss://debug.example.com/authCode=/ws',
          'note': 'Authorization: Bearer secret-bearer-value',
          'jwt': 'eyJhbGciOiJIUzI1NiJ9.eyJ1c2VyIjoiYSJ9.c2lnbmF0dXJl',
        },
        'safeUrl': 'https://api.example.com/v1/health',
      });

      expect(sanitized['statusCode'], 200);
      expect(sanitized['durationMs'], 42);
      expect(sanitized['authorization'], VfRedactionPolicy.redactedPlaceholder);
      expect(sanitized['requestBody'], VfRedactionPolicy.redactedPlaceholder);
      expect(sanitized['response_body'], VfRedactionPolicy.redactedPlaceholder);
      expect(sanitized['credentials'], VfRedactionPolicy.redactedPlaceholder);
      expect(sanitized['safeUrl'], 'https://api.example.com');

      final nested = sanitized['nested'] as Map<String, Object?>;
      expect(nested['accessToken'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['cookie'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['secure_storage'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['privateData'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['headers'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['endpoint'], 'https://api.example.com:8443');
      expect(nested['embedded'], 'GET https://api.example.com failed');
      expect(nested['flutterVmHttp'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['flutterLocalhost'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['vmWs'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['remoteWss'], VfRedactionPolicy.redactedPlaceholder);
      expect(nested['note'], isNot(contains('secret-bearer-value')));
      expect(nested['jwt'], VfRedactionPolicy.redactedPlaceholder);

      final encoded = jsonEncode(sanitized);
      expect(encoded, isNot(contains('pass')));
      expect(encoded, isNot(contains('tok-123')));
      expect(encoded, isNot(contains('vault-value')));
      expect(encoded, isNot(contains('personal-note')));
      expect(encoded, isNot(contains('raw-user-response')));
      expect(encoded, isNot(contains('secret')));
      expect(encoded, isNot(contains('AbCdEf12345')));
      expect(encoded, isNot(contains('debugAuthCode')));
      expect(encoded, isNot(contains('authCode')));
      expect(encoded, isNot(contains('127.0.0.1')));
    });

    test('does not invoke arbitrary object toString and freezes retained/exported data', () {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          allowedEventDataKeys: const {'items', 'opaque'},
        ),
        clock: _fixedClock,
      );

      final inputList = <Object?>['a', 'b'];
      final inputMap = <String, Object?>{
        'items': inputList,
        'opaque': const _SecretBox('do-not-expose'),
      };

      registry.record(
        category: 'state',
        severity: 'info',
        operation: 'update',
        data: inputMap,
      );

      inputList.add('mutated');
      inputMap['added'] = true;

      final page = registry.readEvents(sessionId: _identity.sessionId);
      final eventData = page.events.single.data;
      expect(eventData['opaque'], VfRedactionPolicy.unsupportedPlaceholder);
      expect(eventData['items'], ['a', 'b']);
      expect(eventData.containsKey('added'), isFalse);

      expect(() => eventData['items'] = 'x', throwsUnsupportedError);
      expect(
        () => (eventData['items'] as List<Object?>).add('x'),
        throwsUnsupportedError,
      );
      expect(jsonEncode(eventData), isNot(contains('do-not-expose')));
    });

    test('enforces nesting depth, collection entry count, string length, and byte bounds', () {
      final policy = VfRedactionPolicy(
        maxBytes: 140,
        maxNestingDepth: 2,
        maxEntriesPerCollection: 3,
        maxStringLength: 12,
      );

      final deep = policy.sanitize({
        'l1': {
          'l2': {
            'l3': {'tooDeep': true},
          },
        },
        'long': 'abcdefghijklmnopqrstuvwxyz',
        'list': [1, 2, 3, 4, 5],
      });

      final l1 = deep['l1'] as Map<String, Object?>;
      final l2 = l1['l2'] as Map<String, Object?>;
      expect(l2['l3'], VfRedactionPolicy.truncatedPlaceholder);
      expect((deep['long'] as String).length, lessThanOrEqualTo(12));
      expect((deep['list'] as List<Object?>).length, lessThanOrEqualTo(3));

      final oversized = policy.sanitize({
        for (var i = 0; i < 20; i++) 'k$i': 'value-$i',
      });
      expect(utf8.encode(jsonEncode(oversized)).length, lessThanOrEqualTo(140));
    });

    test('applies second redaction pass at export and still redacts sensitive keys even if allowlisted', () async {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          allowedEventDataKeys: const {
            'custom_internal_field',
            'safe',
            'token',
          },
        ),
        retentionPolicy: VfRedactionPolicy(),
        exportPolicy: VfRedactionPolicy(
          additionalRedactedKeys: const {'custom_internal_field'},
        ),
        clock: _fixedClock,
      );

      registry.record(
        category: 'app',
        severity: 'info',
        operation: 'check',
        data: {
          'custom_internal_field': 'internal-only',
          'safe': 1,
          'token': 'never-exposed',
          'unlisted': 'dropped',
        },
      );
      registry.registerInspector(
        namespace: 'custom',
        ownerId: 'owner-1',
        allowedKeys: const {'custom_internal_field', 'ok', 'password'},
        inspector: () => {
          'custom_internal_field': 'internal-snap',
          'ok': true,
          'password': 'secret',
          'unlisted': 'dropped',
        },
      );

      final page = registry.readEvents(sessionId: _identity.sessionId);
      expect(
        page.events.single.data['custom_internal_field'],
        VfRedactionPolicy.redactedPlaceholder,
      );
      expect(page.events.single.data['safe'], 1);
      expect(
        page.events.single.data['token'],
        VfRedactionPolicy.redactedPlaceholder,
      );
      expect(page.events.single.data.containsKey('unlisted'), isFalse);

      final snap = await registry.snapshot();
      final section = snap.sections['custom'] as Map<String, Object?>;
      expect(
        section['custom_internal_field'],
        VfRedactionPolicy.redactedPlaceholder,
      );
      expect(section['ok'], isTrue);
      expect(section['password'], VfRedactionPolicy.redactedPlaceholder);
      expect(section.containsKey('unlisted'), isFalse);
    });
  });
}
