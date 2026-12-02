import 'dart:async';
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
  group('VfSnapshotRegistry', () {
    test('captures allowlisted namespaced inspectors with explicit key projection and unregisters on owner disposal', () async {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        config: VfDiagnosticsConfig(
          allowedNamespaces: const {
            'runtime.scopes',
            'router.stack',
            'empty.default',
          },
        ),
        clock: _fixedClock,
      );

      final scopeReg = registry.registerInspector(
        namespace: 'runtime.scopes',
        ownerId: 'scope-root',
        allowedKeys: const {'active'},
        inspector: () => {'active': 2, 'unlisted': 'should-drop'},
      );
      registry.registerInspector(
        namespace: 'router.stack',
        ownerId: 'router-owner',
        allowedKeys: const {'depth'},
        inspector: () async => {'depth': 3, 'rawArgs': 'private'},
      );
      // Omitting allowedKeys defaults to empty safe projection.
      registry.registerInspector(
        namespace: 'empty.default',
        ownerId: 'router-owner',
        inspector: () => {'unexpected': true},
      );

      expect(
        () => registry.registerInspector(
          namespace: 'disallowed.ns',
          ownerId: 'other',
          inspector: () => {'x': 1},
        ),
        throwsArgumentError,
      );
      expect(
        () => registry.registerInspector(
          namespace: 'runtime.scopes',
          ownerId: 'another-owner',
          inspector: () => {'active': 99},
        ),
        throwsStateError,
      );

      final snap1 = await registry.snapshot();
      expect(snap1.partial, isFalse);
      expect(snap1.sections, {
        'runtime.scopes': {'active': 2},
        'router.stack': {'depth': 3},
        'empty.default': const <String, Object?>{},
      });

      final roundTrip = VfDiagnosticSnapshot.fromJson(
        jsonDecode(jsonEncode(snap1.toJson())) as Map<String, Object?>,
      );
      expect(roundTrip.toJson(), snap1.toJson());

      expect(registry.unregisterOwner('router-owner'), 2);
      expect(registry.unregisterOwner('router-owner'), 0);

      final snap2 = await registry.snapshot();
      expect(snap2.sections.keys, ['runtime.scopes']);

      scopeReg.dispose();
      scopeReg.dispose();
      expect(scopeReg.isDisposed, isTrue);

      final snap3 = await registry.snapshot();
      expect(snap3.sections, isEmpty);
    });

    test('isolates synchronous and async inspector failures without leaking errors', () async {
      final registry = VfDiagnosticRegistry(
        identity: _identity,
        clock: _fixedClock,
      );

      registry.registerInspector(
        namespace: 'healthy',
        ownerId: 'owner-a',
        allowedKeys: const {'ok'},
        inspector: () => {'ok': true},
      );
      registry.registerInspector(
        namespace: 'sync_fail',
        ownerId: 'owner-b',
        inspector: () => throw StateError('secret_token_should_not_leak'),
      );
      registry.registerInspector(
        namespace: 'async_fail',
        ownerId: 'owner-c',
        inspector: () async {
          await Future<void>.delayed(Duration.zero);
          throw Exception('Bearer super-secret-jwt');
        },
      );

      final snap = await registry.snapshot();
      expect(snap.partial, isTrue);
      expect(snap.sections['healthy'], {'ok': true});
      expect(snap.sections['sync_fail'], {
        'status': 'unavailable',
        'reason': 'inspector_error',
      });
      expect(snap.sections['async_fail'], {
        'status': 'unavailable',
        'reason': 'inspector_error',
      });

      final serialized = jsonEncode(snap.toJson());
      expect(serialized, isNot(contains('secret_token_should_not_leak')));
      expect(serialized, isNot(contains('super-secret-jwt')));
    });

    test(
      'isolates hanging inspector via timeout without blocking others',
      () async {
        final registry = VfDiagnosticRegistry(
          identity: _identity,
          config: VfDiagnosticsConfig(
            inspectorTimeout: const Duration(milliseconds: 25),
          ),
          clock: _fixedClock,
        );

        final hanging = Completer<Map<String, Object?>>();
        registry.registerInspector(
          namespace: 'fast',
          ownerId: 'owner-fast',
          allowedKeys: const {'ready'},
          inspector: () => {'ready': true},
        );
        registry.registerInspector(
          namespace: 'slow',
          ownerId: 'owner-slow',
          allowedKeys: const {'late'},
          inspector: () => hanging.future,
        );

        final snap = await registry.snapshot();
        expect(snap.partial, isTrue);
        expect(snap.sections['fast'], {'ready': true});
        expect(snap.sections['slow'], {
          'status': 'unavailable',
          'reason': 'inspector_timeout',
        });

        hanging.complete({'late': true});
        await Future<void>.delayed(Duration.zero);
      },
    );

    test(
      'omits inspector state when owner disposes while snapshot is in flight',
      () async {
        final registry = VfDiagnosticRegistry(
          identity: _identity,
          config: VfDiagnosticsConfig(
            inspectorTimeout: const Duration(seconds: 2),
          ),
          clock: _fixedClock,
        );

        final started = Completer<void>();
        final gate = Completer<Map<String, Object?>>();

        registry.registerInspector(
          namespace: 'ephemeral',
          ownerId: 'route-1',
          allowedKeys: const {'disposedData'},
          inspector: () {
            started.complete();
            return gate.future;
          },
        );
        registry.registerInspector(
          namespace: 'stable',
          ownerId: 'root',
          allowedKeys: const {'alive'},
          inspector: () => {'alive': true},
        );

        final snapFuture = registry.snapshot();
        await started.future;

        expect(registry.unregisterOwner('route-1'), 1);
        gate.complete({'disposedData': 42});

        final snap = await snapFuture;
        expect(snap.sections.containsKey('ephemeral'), isFalse);
        expect(snap.sections['stable'], {'alive': true});
      },
    );

    test(
      'enforces maxInspectors and rejects invalid namespaces or empty owners',
      () {
        final registry = VfDiagnosticRegistry(
          identity: _identity,
          config: VfDiagnosticsConfig(maxInspectors: 1),
          clock: _fixedClock,
        );

        expect(
          () => registry.registerInspector(
            namespace: 'Bad Namespace!',
            ownerId: 'owner-1',
            inspector: () => const {},
          ),
          throwsArgumentError,
        );
        expect(
          () => registry.registerInspector(
            namespace: 'valid.ns',
            ownerId: '',
            inspector: () => const {},
          ),
          throwsArgumentError,
        );

        registry.registerInspector(
          namespace: 'first',
          ownerId: 'owner-1',
          inspector: () => const {},
        );

        expect(
          () => registry.registerInspector(
            namespace: 'second',
            ownerId: 'owner-2',
            inspector: () => const {},
          ),
          throwsStateError,
        );
      },
    );
  });
}
