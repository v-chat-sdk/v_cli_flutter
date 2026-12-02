import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

const _productionIdentity = VfDiagnosticIdentity(
  appId: 'app',
  environment: 'prod',
  instanceId: 'instance',
  sessionId: 'local',
  role: VfDiagnosticRole.production,
  buildMode: VfDiagnosticBuildMode.release,
);

void main() {
  test('admission is shared with sinks when inspection is disabled', () {
    final seen = <VfDiagnosticEvent>[];
    final registry = VfDiagnosticRegistry(
      identity: _productionIdentity,
      config: VfDiagnosticsConfig(
        allowedEventDataKeys: {'statusCode', 'token'},
      ),
      retainEvents: false,
      onEvent: seen.add,
    );
    registry.record(
      category: 'http',
      severity: 'debug',
      operation: 'request.failed',
      data: {'statusCode': 503, 'token': 'synthetic-secret'},
    );
    expect(registry.isEnabled, isFalse);
    expect(registry.retainedEventCount, 0);
    expect(seen.single.severity, 'debug');
    expect(seen.single.eventId, 'instance.1');
    expect(seen.single.data, {'statusCode': 503});
    expect(
      VfDiagnosticEvent.fromJson(seen.single.toJson()).eventId,
      'instance.1',
    );
  });

  test('a policy minimum overrides the fallback for both admission paths', () {
    final seen = <VfDiagnosticEvent>[];
    final registry = VfDiagnosticRegistry(
      identity: _productionIdentity,
      config: VfDiagnosticsConfig(
        approvedEvents: const {'example.bridge/finished': {}},
      ),
      onEvent: seen.add,
      observability: const VfObservabilityPolicy(minimum: VfLogLevel.info),
      fallbackMinimum: VfLogLevel.warning,
    );
    addTearDown(registry.dispose);

    final emitter = registry.emitter('example.bridge');
    emitter.emit(
      category: 'storage',
      event: 'finished',
      level: VfLogLevel.debug,
    );
    emitter.emit(category: 'storage', event: 'finished');
    registry.record(category: 'app', severity: 'debug', operation: 'log');
    registry.record(category: 'app', severity: 'info', operation: 'log');

    expect(seen.map((event) => (event.operation, event.severity)), [
      ('finished', 'info'),
      ('log', 'info'),
    ]);
  });
}
