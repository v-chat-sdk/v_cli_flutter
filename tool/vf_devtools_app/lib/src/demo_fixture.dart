import 'package:vf_contracts/vf_contracts.dart';

import 'events_page.dart';
import 'session_handshake.dart';

/// Clearly labeled static demo data used only when explicitly requested.
final class VfDemoFixture {
  VfDemoFixture._();

  static const VfDiagnosticIdentity identity = VfDiagnosticIdentity(
    appId: 'com.example.vf_demo',
    environment: 'dev',
    instanceId: 'demo-instance-0001',
    sessionId: 'demo-session-0001',
  );

  static const VfSessionHandshake handshake = VfSessionHandshake(
    identity: identity,
    mcpAllowed: false,
    isolateId: 'isolates/demo',
  );

  static VfDiagnosticSnapshot snapshot() => VfDiagnosticSnapshot(
    identity: identity,
    sequence: 4,
    time: DateTime.utc(2026, 11, 25, 12, 0, 0),
    partial: false,
    sections: const <String, Object?>{
      'vf.flutter': <String, Object?>{
        'schemaVersion': 1,
        'environmentRole': 'development',
        'buildMode': 'debug',
        'effectiveInspectionEnabled': true,
        'effectiveMcpEnabled': false,
        'scopeId': 'scope-root',
        'scopeState': 'open',
        'activeResourceCount': 3,
        'pendingCreations': 0,
      },
      'vf.scopes': <String, Object?>{
        'activeScopes': <Object?>[
          <String, Object?>{
            'scopeId': 'scope-root',
            'state': 'open',
            'activeResourceCount': 3,
          },
          <String, Object?>{
            'scopeId': 'scope-route-home',
            'parentId': 'scope-root',
            'state': 'open',
            'activeResourceCount': 1,
          },
        ],
      },
      'vf.dependencies': <String, Object?>{
        'registrations': <Object?>[
          <String, Object?>{
            'bindingId': 'CounterController',
            'registrationScopeId': 'scope-route-home',
            'ownership': 'scope',
          },
        ],
      },
      'vf.controllers': <String, Object?>{
        'count': 1,
        'controllers': <Object?>[
          <String, Object?>{
            'id': 'counter_controller',
            'scopeId': 'scope-route-home',
            'state': 'ready',
          },
        ],
      },
      'vf.state': <String, Object?>{
        'signals': <Object?>[
          <String, Object?>{
            'id': 'counter.value',
            'scopeId': 'scope-route-home',
            'value': 1,
          },
        ],
      },
    },
  );

  static VfEventsPage eventsPage() => VfEventsPage(
    identity: identity,
    status: VfCursorStatus.current,
    nextSequence: 4,
    events: <VfDiagnosticEvent>[
      VfDiagnosticEvent(
        identity: identity,
        sequence: 1,
        time: DateTime.utc(2026, 11, 25, 12, 0, 0),
        category: 'lifecycle',
        severity: 'info',
        operation: 'runtime.start',
        scopeId: 'scope-root',
        data: const <String, Object?>{'state': 'ready'},
      ),
      VfDiagnosticEvent(
        identity: identity,
        sequence: 2,
        time: DateTime.utc(2026, 11, 25, 12, 0, 1),
        category: 'scope',
        severity: 'debug',
        operation: 'scope.open',
        scopeId: 'scope-route-home',
        data: const <String, Object?>{'ownership': 'route'},
      ),
      VfDiagnosticEvent(
        identity: identity,
        sequence: 3,
        time: DateTime.utc(2026, 11, 25, 12, 0, 2),
        category: 'state',
        severity: 'debug',
        operation: 'controller.ready',
        scopeId: 'scope-route-home',
        moduleId: 'vf_state',
        data: const <String, Object?>{'state': 'ready'},
      ),
    ],
  );
}
