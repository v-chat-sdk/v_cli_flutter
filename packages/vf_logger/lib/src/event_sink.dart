import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

/// An independently filtered, bounded destination for admitted VF events.
final class VfEventSink implements VfLogSink {
  VfEventSink(
    this.writeEvent, {
    this.policy = const VfObservabilityPolicy(),
    this.maxPending = 32,
  }) {
    RangeError.checkValueInInterval(maxPending, 0, 128, 'maxPending');
  }

  final FutureOr<void> Function(VfDiagnosticEvent) writeEvent;
  final VfObservabilityPolicy policy;
  final int maxPending;

  @override
  FutureOr<void> write(VfLogRecord record) {
    if (record.event case final event?) return writeEvent(event);
  }
}
