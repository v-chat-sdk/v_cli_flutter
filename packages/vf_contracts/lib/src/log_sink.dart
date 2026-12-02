import 'dart:async';

import 'log_record.dart';

abstract interface class VfLogSink {
  FutureOr<void> write(VfLogRecord record);
}
