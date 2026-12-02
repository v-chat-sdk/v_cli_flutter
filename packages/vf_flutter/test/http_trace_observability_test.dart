import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_flutter/vf_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HTTP previews use the canonical sink in development only', () async {
    for (final role in VfEnvironmentRole.values) {
      final events = <VfDiagnosticEvent>[];
      final app = await VfFlutterBootstrap.start(
        config: VfAppConfig(
          appId: 'test.http_trace',
          selectedEnvironment: role.name,
          environments: {
            role.name: VfEnvironmentConfig(
              name: role.name,
              role: role,
              apiBaseUrl: Uri.parse('https://example.test'),
            ),
          },
        ),
        logSinks: [],
        eventSinks: [VfEventSink(events.add)],
        observability: const VfObservabilityPolicy(minimum: VfLogLevel.debug),
      );
      try {
        final emitter = app.events(VfHttpTracePolicy.namespace);
        emitter.emit(
          category: 'http',
          event: VfHttpTracePolicy.requestEvent,
          level: VfLogLevel.debug,
          data: () => {
            'requestId': '1',
            'method': 'POST',
            'requestFields': [
              {'name': 'quantity', 'count': 2, 'password': 'secret-canary'},
            ],
            'body': 'whole-body-canary',
          },
        );
        await Future<void>.delayed(Duration.zero);
        final traces = events.where(
          (item) => item.moduleId == VfHttpTracePolicy.namespace,
        );
        if (role == VfEnvironmentRole.development) {
          expect(traces.single.data['requestFields'], [
            {'name': 'quantity', 'count': 2},
          ]);
          expect(traces.single.data, isNot(contains('body')));
          expect(
            sanitizeVfDiagnosticFields(traces.single.data),
            traces.single.data,
          );
        } else {
          expect(traces, isEmpty);
        }
      } finally {
        await app.close();
      }
    }
  });
}
