import 'dart:collection';
import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'console_log_sink.dart';

/// A bounded in-memory buffer of immutable JSON lines.
final class VfMemoryLogSink implements VfLogSink {
  VfMemoryLogSink({this.maxRecords = 128, this.maxBytes = 64 * 1024}) {
    if (maxRecords < 1) throw ArgumentError.value(maxRecords, 'maxRecords');
    if (maxBytes < 1) throw ArgumentError.value(maxBytes, 'maxBytes');
  }

  final int maxRecords;
  final int maxBytes;
  final _entries = Queue<({String line, int bytes})>();
  int _retainedBytes = 0;

  int get retainedBytes => _retainedBytes;
  List<String> get lines =>
      List.unmodifiable(_entries.map((entry) => entry.line));

  @override
  void write(VfLogRecord record) {
    final line = encodeLogRecord(record);
    final bytes = utf8.encode(line).length;
    if (bytes > maxBytes) return;
    while (_entries.length >= maxRecords || _retainedBytes + bytes > maxBytes) {
      _retainedBytes -= _entries.removeFirst().bytes;
    }
    _entries.addLast((line: line, bytes: bytes));
    _retainedBytes += bytes;
  }

  void clear() {
    _entries.clear();
    _retainedBytes = 0;
  }
}
