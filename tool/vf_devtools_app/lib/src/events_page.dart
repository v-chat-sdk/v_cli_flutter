import 'package:vf_contracts/vf_contracts.dart';

/// Verified bounded event page returned by `ext.vf.events`.
final class VfEventsPage {
  VfEventsPage({
    required this.identity,
    required this.status,
    required this.nextSequence,
    required List<VfDiagnosticEvent> events,
    this.gap,
    this.oversized = false,
  }) : events = List<VfDiagnosticEvent>.unmodifiable(events);

  final VfDiagnosticIdentity identity;
  final VfCursorStatus status;
  final int? nextSequence;
  final List<VfDiagnosticEvent> events;
  final VfDiagnosticGap? gap;
  final bool oversized;
}
