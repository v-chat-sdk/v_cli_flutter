import 'dart:async';
import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

/// Writes one structured line per record in the current Dart console.
final class VfConsoleLogSink implements VfLogSink {
  const VfConsoleLogSink({this.writeLine = _printLine});

  final void Function(String line) writeLine;

  @override
  void write(VfLogRecord record) => writeLine(encodeLogRecord(record));
}

String encodeLogRecord(VfLogRecord record) => jsonEncode({
  'time': record.time.toUtc().toIso8601String(),
  'level': record.level.name,
  'category': record.category,
  'message': record.message,
  if (record.identity case final identity?) 'identity': identity.toJson(),
  'traceId': ?record.traceId,
  'eventId': ?record.event?.eventId,
  if (record.fields.isNotEmpty) 'fields': record.fields,
});

void _printLine(String line) => Zone.current.print(line);
