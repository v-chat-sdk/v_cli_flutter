import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_flutter/src/diagnostics/debug_inspection_registration.dart';
import 'package:vf_flutter/vf_flutter.dart';

const _appId = 'com.example.inspection';
const _session = 'ext.vf.session';
const _snapshot = 'ext.vf.snapshot';
const _events = 'ext.vf.events';

VfAppConfig _config({
  String environment = 'dev',
  VfEnvironmentRole? role,
  VfBuildMode mode = VfBuildMode.debug,
  bool? inspectionEnabled,
  bool mcpEnabled = false,
}) => VfAppConfig(
  appId: _appId,
  buildMode: mode,
  selectedEnvironment: environment,
  environments: {
    environment: VfEnvironmentConfig(
      name: environment,
      role: role,
      apiBaseUrl: Uri.parse(
        'https://example.test/private?token=fixture-secret',
      ),
      inspectionEnabled: inspectionEnabled,
      mcpEnabled: mcpEnabled,
    ),
  },
);

Map<String, String> _selector([String environment = 'dev']) => {
  'appId': _appId,
  'environment': environment,
};

Map<String, String> _identity(VfFlutterBootstrap started) =>
    started.diagnostics.identity.toJson().cast<String, String>();

Map<String, Object?> _error(String code) => {'version': 1, 'error': code};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, developer.ServiceExtensionHandler> handlers;
  late DebugInspectionRegistration registration;

  setUp(() {
    handlers = {};
    registration = DebugInspectionRegistration((method, handler) {
      expect(handlers, isNot(contains(method)));
      handlers[method] = handler;
    });
  });

  Future<VfFlutterBootstrap> start(
    VfAppConfig config, {
    Iterable<VfRegistration<Object>> registrations = const [],
    VfDiagnosticsConfig? diagnosticsConfig,
  }) async {
    final started = await VfFlutterBootstrap.start(
      config: config,
      registrations: registrations,
      diagnosticsConfig: diagnosticsConfig,
    );
    addTearDown(started.close);
    registration.register(
      config: started.config,
      root: started.runtime.root,
      diagnostics: started.diagnostics,
    );
    return started;
  }

  Future<Map<String, Object?>> call(
    String method,
    Map<String, String> parameters,
  ) async {
    final response = await handlers[method]!(method, {
      'isolateId': 'isolates/1',
      ...parameters,
    });
    expect(response.isError(), isFalse);
    return (jsonDecode(response.result!) as Map).cast<String, Object?>();
  }

  test('v2 binds pages and cursors to the exact live runtime', () async {
    final runtime = await start(
      _config(role: VfEnvironmentRole.development, mcpEnabled: true),
    );
    final sibling = await start(_config(role: VfEnvironmentRole.development));
    final selection = {
      ..._identity(runtime),
      'projectId': _appId,
      'client': 'cli',
    };
    final handshake = VfDiagnosticHandshake.fromJson(
      await call(_session, selection),
    );
    expect(handshake.identity, runtime.diagnostics.identity);
    expect(handshake.identity.role, VfDiagnosticRole.development);
    expect(handshake.identity.buildMode, VfDiagnosticBuildMode.debug);
    expect(handshake.mcpEnabled, isTrue);
    expect(
      await call(_session, {...selection, 'projectId': 'other'}),
      _error('session_not_found'),
    );
    expect(
      await call(_events, {
        ...selection,
        'sessionId': sibling.diagnostics.identity.sessionId,
      }),
      _error('session_not_found'),
    );

    for (var index = 0; index < 2; index++) {
      runtime.diagnostics.record(
        category: 'fixture',
        severity: 'info',
        operation: 'observed',
        traceId: 'trace-fixture',
      );
    }
    final query = {
      ...selection,
      'filter': '{"traceId":"trace-fixture"}',
      'limit': '1',
    };
    final first = await call(_events, query);
    expect(first['version'], vfDiagnosticHandshakeVersion);
    expect(first['identity'], handshake.identity.toJson());
    expect(first['events'], hasLength(1));
    final second = await call(_events, {
      ...query,
      'cursor': jsonEncode(first['nextCursor']),
    });
    expect(second['events'], hasLength(1));
    expect(second['events'], isNot(first['events']));
    final snapshot = await call(_snapshot, selection);
    expect(snapshot['version'], vfDiagnosticHandshakeVersion);
    expect(snapshot['sections'], isNotEmpty);

    await runtime.close();
    expect(await call(_events, selection), _error('session_not_found'));
  });

  test('v2 uses the explicit role for renamed production', () async {
    final runtime = await start(
      _config(
        environment: 'operations',
        role: VfEnvironmentRole.production,
        inspectionEnabled: true,
      ),
    );
    final selection = {..._identity(runtime), 'projectId': _appId};
    final handshake = VfDiagnosticHandshake.fromJson(
      await call(_session, {...selection, 'client': 'devtools'}),
    );
    expect(handshake.identity.role, VfDiagnosticRole.production);
    expect(handshake.mcpEnabled, isFalse);
    expect(handshake.automaticCaptureEnabled, isFalse);
    for (final client in ['mcp', 'automaticCapture']) {
      expect(
        await call(_events, {...selection, 'client': client}),
        _error('production_denied'),
      );
    }
  });

  test(
    'does not register with disabled inspection or default production',
    () async {
      await start(_config(inspectionEnabled: false));
      await start(_config(environment: 'prod'));
      expect(handlers, isEmpty);

      final open = await start(_config(role: VfEnvironmentRole.development));
      for (final mode in [VfBuildMode.profile, VfBuildMode.release]) {
        final attemptedHandlers = <String>[];
        DebugInspectionRegistration(
          (method, _) => attemptedHandlers.add(method),
        ).register(
          config: const VfConfigValidator().validate(
            _config(
              role: VfEnvironmentRole.development,
              mode: mode,
              inspectionEnabled: true,
            ),
          ),
          root: open.runtime.root,
          diagnostics: open.diagnostics,
        );
        expect(attemptedHandlers, isEmpty);
      }
    },
  );

  test(
    'uses version 1 and the existing snapshot and event wire shapes',
    () async {
      const key = VfKey<Object>(qualifier: 'lazy');
      var creations = 0;
      final started = await start(
        _config(role: VfEnvironmentRole.development, mcpEnabled: true),
        registrations: [
          VfRegistration.factory(key, (_) {
            creations++;
            return Object();
          }),
        ],
        diagnosticsConfig: VfDiagnosticsConfig(allowedEventDataKeys: {'code'}),
      );
      expect(handlers.keys, unorderedEquals([_session, _snapshot, _events]));
      final identity = _identity(started);
      expect(await call(_session, {..._selector(), 'client': 'mcp'}), {
        'version': 1,
        'identity': identity,
        'mcpAllowed': true,
      });

      final snapshot = await call(_snapshot, identity);
      expect(VfDiagnosticSnapshot.fromJson(snapshot).toJson(), snapshot);
      expect(snapshot['identity'], identity);
      expect(snapshot['sections'], contains('vf.flutter'));
      expect(snapshot.toString(), isNot(contains('fixture-secret')));
      expect(creations, 0);

      started.diagnostics.record(
        category: 'test',
        severity: 'debug',
        operation: 'test',
        data: {'code': 'observed', 'password': 'fixture-secret'},
      );
      final stored = await started.diagnostics.readEvents(
        sessionId: identity['sessionId']!,
      );
      expect(await call(_events, {...identity, 'client': 'mcp'}), {
        'version': 1,
        'identity': identity,
        'status': stored.status.name,
        'nextSequence': stored.nextSequence,
        'events': stored.events.map((event) => event.toJson()).toList(),
      });
      expect(stored.events.last.data, {'code': 'observed'});
    },
  );

  test(
    'checks MCP policy on every method including opted-in production debug',
    () async {
      for (final (environment, role) in [
        ('dev', VfEnvironmentRole.development),
        ('prod', VfEnvironmentRole.production),
      ]) {
        final started = await start(
          _config(
            environment: environment,
            role: role,
            inspectionEnabled: true,
          ),
        );
        final identity = _identity(started);
        expect(await call(_session, _selector(environment)), {
          'version': 1,
          'identity': identity,
          'mcpAllowed': false,
        });
        expect(
          await call(_session, {..._selector(environment), 'client': 'mcp'}),
          _error('unauthorized'),
        );
        expect(await call(_snapshot, identity), contains('sections'));
        for (final method in [_snapshot, _events]) {
          expect(
            await call(method, {...identity, 'client': 'mcp'}),
            _error('unauthorized'),
          );
        }
      }
    },
  );

  test(
    'isolates concurrent runtimes and fences closing and stale sessions',
    () async {
      final first = await start(_config(role: VfEnvironmentRole.development));
      final second = await start(_config(role: VfEnvironmentRole.development));
      final firstIdentity = _identity(first);
      final secondIdentity = _identity(second);
      expect(firstIdentity['instanceId'], isNot(secondIdentity['instanceId']));
      expect(await call(_session, _selector()), _error('ambiguous_session'));
      final snapshots = await Future.wait([
        call(_snapshot, firstIdentity),
        call(_snapshot, secondIdentity),
      ]);
      expect(snapshots.map((snapshot) => snapshot['identity']), [
        firstIdentity,
        secondIdentity,
      ]);

      for (final field in firstIdentity.keys) {
        expect(
          await call(_snapshot, {...firstIdentity, field: 'mismatch'}),
          _error('session_not_found'),
        );
      }
      expect(await call(_snapshot, _selector()), _error('invalid_params'));
      expect(
        await call(_snapshot, {...firstIdentity, 'client': 'unknown'}),
        _error('invalid_params'),
      );
      final close = first.runtime.close();
      expect(await call(_events, firstIdentity), _error('session_not_found'));
      expect((await call(_session, _selector()))['identity'], secondIdentity);
      await close;
      await second.close();
      expect(await call(_session, _selector()), _error('session_not_found'));
    },
  );

  test('suppresses an in-flight snapshot when the owner closes', () async {
    final started = await start(_config(role: VfEnvironmentRole.development));
    final reading = Completer<void>();
    final result = Completer<Map<String, Object?>>();
    started.diagnostics.registerInspector(
      namespace: 'test',
      ownerId: started.runtime.root.id,
      allowedKeys: {'state'},
      inspector: () {
        reading.complete();
        return result.future;
      },
    );
    final pending = call(_snapshot, _identity(started));
    await reading.future;
    await started.close();
    result.complete({'state': 'closed'});
    expect(await pending, _error('session_not_found'));
  });

  test(
    'bounds decimal pagination and preserves registry cursor states',
    () async {
      final started = await start(
        _config(role: VfEnvironmentRole.development),
        diagnosticsConfig: VfDiagnosticsConfig(
          maxEvents: 110,
          maxPageSize: 150,
        ),
      );
      final identity = _identity(started);
      for (var i = 0; i < 120; i++) {
        started.diagnostics.record(
          category: 'test',
          severity: 'debug',
          operation: 'test',
        );
      }
      final initial = await call(_events, identity);
      expect(initial['status'], 'retentionGap');
      expect(initial['events'], hasLength(50));
      final next = await call(_events, {
        ...identity,
        'after': initial['nextSequence'].toString(),
        'limit': '100',
      });
      expect(next['status'], 'current');
      expect(next['events'], hasLength(60));
      final stale = await call(_events, {
        ...identity,
        'after': '9007199254740991',
      });
      expect(stale['status'], 'staleSession');
      expect(stale['nextSequence'], isNull);
      expect(stale['events'], isEmpty);
      for (final input in [
        ('after', '9007199254740992'),
        ('after', '0x10'),
        ('after', '-1'),
        ('limit', '0'),
        ('limit', '101'),
        ('limit', '+1'),
        ('limit', '10\n'),
        ('limit', '1.0'),
        ('limit', ''),
      ]) {
        expect(
          await call(_events, {...identity, input.$1: input.$2}),
          _error('invalid_params'),
          reason: '${input.$1} ${input.$2}',
        );
      }
    },
  );
}
