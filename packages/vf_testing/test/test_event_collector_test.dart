import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_testing/vf_testing.dart';

void main() {
  test('matches expected failures exactly and reports incomplete coverage', () {
    final collector = VfTestEventCollector(
      runId: 'test-run',
      caseId: 'case-a',
      maxEvents: 2,
    );
    final trace = collector.begin();
    VfDiagnosticEvent failed(int sequence, {String caseId = 'case-a'}) =>
        VfDiagnosticEvent(
          identity: const VfDiagnosticIdentity(
            appId: 'test',
            environment: 'dev',
            instanceId: 'app',
            sessionId: 'session',
          ),
          sequence: sequence,
          time: DateTime.utc(2026),
          category: 'http',
          severity: 'error',
          operation: 'request.finished',
          traceId: trace.traceId,
          data: {
            'testRunId': 'test-run',
            'testCaseId': caseId,
            'errorCode': 'timeout',
            'password': 'synthetic-private-value',
          },
        );
    final expectedFailures = {('request.finished', 'timeout'): 1};
    collector.record(failed(1, caseId: 'other'));
    collector.record(failed(2));
    expect(
      collector.report(expectedFailures: expectedFailures)['passed'],
      isTrue,
    );
    collector.record(failed(3));
    collector.record(failed(4));
    final report = collector.report(
      expectedFailures: expectedFailures,
      requiredOperations: ['scope_closed'],
      deliveryLoss: 2,
      interrupted: true,
    );
    expect(collector.trace(trace.traceId), hasLength(2));
    expect(report['passed'], isFalse);
    expect(report['complete'], isFalse);
    expect(report['dropped'], 3);
    expect(report['missingOperations'], ['scope_closed']);
    expect(report['unexpectedFailureIds'], ['app.3']);
    expect(jsonEncode(report), isNot(contains('synthetic-private-value')));
  });
}
