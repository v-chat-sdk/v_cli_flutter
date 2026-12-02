import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';

VfAppConfig _productionConfig({String? logLevel}) => VfAppConfig(
  appId: 'test.observation',
  selectedEnvironment: 'live',
  environments: {
    'live': VfEnvironmentConfig(
      name: 'live',
      role: VfEnvironmentRole.production,
      apiBaseUrl: Uri.parse('https://example.test'),
      values: {'logLevel': ?logLevel},
    ),
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'production event sinks are independent, bounded, and share event IDs',
    () async {
      final held = Completer<void>();
      final seen = <VfDiagnosticEvent>[];
      final slow = VfEventSink((_) => held.future, maxPending: 0);
      final healthy = VfEventSink(
        seen.add,
        policy: const VfObservabilityPolicy(disabledCategories: {'ignored'}),
      );
      final app = await VfFlutterBootstrap.start(
        config: _productionConfig(),
        logSinks: [],
        eventSinks: [slow, healthy],
        observability: const VfObservabilityPolicy(minimum: VfLogLevel.debug),
        diagnosticsConfig: VfDiagnosticsConfig(
          allowedEventDataKeys: {'code'},
          approvedEvents: const {
            'example.bridge/finished': {'durationMs'},
          },
        ),
      );
      addTearDown(() async {
        held.complete();
        await app.close();
      });
      final emitter = app.events('example.bridge');
      final context = VfOperationContext.start();
      context.run(() {
        emitter.emit(
          category: 'storage',
          event: 'finished',
          data: () => {
            'durationMs': 12,
            'code': 'unapproved',
            'password': 'synthetic',
          },
        );
        emitter.emit(category: 'ignored', event: 'finished');
      });
      await app.logger.warn('application event', fields: {'code': 'ready'});
      await Future<void>.delayed(Duration.zero);
      expect(app.config.effectiveInspectionEnabled, isFalse);
      expect(app.config.effectiveMcpEnabled, isFalse);
      expect(app.diagnostics.isEnabled, isFalse);
      final event = seen.singleWhere((event) => event.operation == 'finished');
      expect(event.traceId, context.traceId);
      expect(event.data['durationMs'], 12);
      expect(event.data.containsKey('code'), isFalse);
      expect(event.data.containsKey('password'), isFalse);
      expect(healthy.policy.enabled, isTrue);
      expect(app.logger.filteredFor(healthy), 1);
      expect(app.logger.lostFor(slow), greaterThanOrEqualTo(2));
      expect(app.logger.lostFor(healthy), 0);
      expect(seen.map((item) => item.eventId).toSet().length, seen.length);
    },
  );

  for (final (configuredLevel, minimum) in [
    (null, VfLogLevel.warning),
    ('error', VfLogLevel.error),
  ]) {
    test(
      'production policy filters inherit the ${minimum.name} minimum',
      () async {
        final seen = <VfDiagnosticEvent>[];
        final app = await VfFlutterBootstrap.start(
          config: _productionConfig(logLevel: configuredLevel),
          logSinks: [],
          eventSinks: [VfEventSink(seen.add)],
          observability: const VfObservabilityPolicy(
            disabledCategories: {'ignored'},
            categoryMinimum: {'verbose': VfLogLevel.debug},
          ),
          diagnosticsConfig: VfDiagnosticsConfig(
            approvedEvents: const {
              'example.bridge/finished': {'durationMs'},
            },
          ),
        );
        addTearDown(app.close);
        expect(app.config.environmentRole, VfEnvironmentRole.production);
        expect(app.config.effectiveInspectionEnabled, isFalse);

        final emitter = app.events('example.bridge');
        var filteredPayloadBuilds = 0;
        final belowMinimum = VfLogLevel.values[minimum.index - 1];
        emitter.emit(
          category: 'storage',
          event: 'finished',
          level: belowMinimum,
          data: () {
            filteredPayloadBuilds++;
            return {'durationMs': 30};
          },
        );
        emitter.emit(category: 'storage', event: 'finished', level: minimum);
        await app.logger.log(belowMinimum, 'app', 'below minimum');
        await app.logger.log(minimum, 'app', 'at minimum');
        await app.logger.error('excluded', category: 'ignored');
        await app.logger.debug('override', category: 'verbose');
        await Future<void>.delayed(Duration.zero);

        expect(
          seen
              .where(
                (event) => {
                  'storage',
                  'app',
                  'ignored',
                  'verbose',
                }.contains(event.category),
              )
              .map(
                (event) => (event.category, event.operation, event.severity),
              ),
          [
            ('storage', 'finished', minimum.name),
            ('app', 'log', minimum.name),
            ('verbose', 'log', 'debug'),
          ],
        );
        expect(filteredPayloadBuilds, 0);
      },
    );
  }

  test('a disabled emitter never calls its metadata builder', () {
    const emitter = VfEventEmitter.noop();
    var invoked = false;
    emitter.emit(
      category: 'storage',
      event: 'commit',
      data: () {
        invoked = true;
        return {};
      },
    );
    expect(invoked, isFalse);
  });
}
