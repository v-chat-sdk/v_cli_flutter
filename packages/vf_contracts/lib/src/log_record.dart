import 'diagnostic_event.dart';
import 'diagnostic_identity.dart';

enum VfLogLevel { debug, info, warning, error }

final class VfLogRecord {
  VfLogRecord({
    required this.time,
    required this.level,
    required this.category,
    required this.message,
    this.identity,
    this.traceId,
    this.event,
    Map<String, Object?> fields = const {},
  }) : fields = Map.unmodifiable(fields);

  final DateTime time;
  final VfLogLevel level;
  final String category;
  final String message;
  final VfDiagnosticIdentity? identity;
  final String? traceId;

  /// The admitted event for runtime-integrated sinks.
  final VfDiagnosticEvent? event;
  final Map<String, Object?> fields;
}
