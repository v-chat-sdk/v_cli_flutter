import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_logger/vf_logger.dart';

void main() {
  test('console writes a single JSON line with identity and correlation', () {
    final lines = <String>[];
    VfConsoleLogSink(writeLine: lines.add).write(record('a\nb'));

    expect(lines, hasLength(1));
    expect(lines.single, isNot(contains('\n')));
    final value = jsonDecode(lines.single) as Map;
    expect(value['level'], 'info');
    expect(value['message'], 'a\nb');
    expect(value['traceId'], 'trace');
    expect((value['identity'] as Map)['sessionId'], 'session');
  });

  test('memory sink evicts oldest records from count and byte pressure', () {
    final sink = VfMemoryLogSink(maxRecords: 2, maxBytes: 750);
    sink.write(record('first'));
    sink.write(record('second'));
    sink.write(record('third'));
    expect(sink.lines.map((line) => (jsonDecode(line) as Map)['message']), [
      'second',
      'third',
    ]);

    sink.write(record('x' * 430));
    expect(sink.lines, hasLength(1));
    sink.write(record('x' * 800));
    expect(sink.lines, hasLength(1));
    expect(sink.retainedBytes, lessThanOrEqualTo(750));
    sink.clear();
    expect(sink.retainedBytes, 0);
  });
}

VfLogRecord record(String message) => VfLogRecord(
  time: DateTime.utc(2026, 11, 25),
  level: VfLogLevel.info,
  category: 'test',
  message: message,
  traceId: 'trace',
  identity: const VfDiagnosticIdentity(
    appId: 'app',
    environment: 'dev',
    instanceId: 'instance',
    sessionId: 'session',
  ),
);
