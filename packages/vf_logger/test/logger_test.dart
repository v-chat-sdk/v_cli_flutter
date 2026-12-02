import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_logger/vf_logger.dart';

void main() {
  test(
    'level filtering preserves correlation and uses injected field policy',
    () async {
      final records = <VfLogRecord>[];
      final now = DateTime.utc(2026, 11, 25);
      final logger = VfLogger(
        minimum: VfLogLevel.warning,
        clock: () => now,
        sinks: [CallbackSink(records.add)],
        sanitizeFields: (fields) => {'count': fields['count']},
      );

      await logger.log(VfLogLevel.info, 'scope', 'skip');
      await logger.log(
        VfLogLevel.warning,
        'scope',
        'resource closed',
        traceId: 'trace-1',
        fields: {'count': 2, 'authorization': 'private'},
      );

      expect(records, hasLength(1));
      expect(records.single.time, now);
      expect(records.single.level, VfLogLevel.warning);
      expect(records.single.traceId, 'trace-1');
      expect(records.single.fields, {'count': 2});
    },
  );

  test(
    'disabled logging never calls its sinks, clock or field policy',
    () async {
      final logger = VfLogger(
        enabled: false,
        clock: () => throw StateError('clock accessed'),
        sinks: [CallbackSink((_) => throw StateError('sink accessed'))],
        sanitizeFields: (_) => throw StateError('policy accessed'),
      );
      await logger.log(VfLogLevel.error, 'scope', 'not retained');
    },
  );

  test('a sink failure cannot recurse or prevent the other sinks', () async {
    var failures = 0;
    final messages = <String>[];
    late final VfLogger logger;
    logger = VfLogger(
      sinks: [
        CallbackSink((_) => throw StateError('write failed')),
        CallbackSink((record) => messages.add(record.message)),
      ],
      onError: (_, _) async {
        failures++;
        await logger.log(VfLogLevel.error, 'logger', 'fallback');
        throw StateError('report failed');
      },
    );

    await logger.log(VfLogLevel.error, 'scope', 'operation failed');

    expect(failures, 1);
    expect(messages, containsAll(['fallback', 'operation failed']));
  });
}

final class CallbackSink implements VfLogSink {
  const CallbackSink(this.callback);

  final FutureOr<void> Function(VfLogRecord record) callback;

  @override
  FutureOr<void> write(VfLogRecord record) => callback(record);
}
