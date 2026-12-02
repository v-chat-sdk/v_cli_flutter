import 'diagnostic_identity.dart';

final class VfDiagnosticEvent {
  VfDiagnosticEvent({
    required this.identity,
    required this.sequence,
    required this.time,
    required this.category,
    required this.severity,
    required this.operation,
    this.scopeId,
    this.moduleId,
    this.traceId,
    Map<String, Object?> data = const {},
  }) : data = Map.unmodifiable(data);

  factory VfDiagnosticEvent.fromJson(Map<String, Object?> json) {
    requireProtocolVersion(json);
    return VfDiagnosticEvent(
      identity: VfDiagnosticIdentity.fromJson(wireMap(json, 'identity')),
      sequence: wireSequence(json),
      time: wireTime(json),
      category: wireString(json, 'category'),
      severity: wireString(json, 'severity'),
      operation: wireString(json, 'operation'),
      scopeId: _optionalString(json, 'scopeId'),
      moduleId: _optionalString(json, 'moduleId'),
      traceId: _optionalString(json, 'traceId'),
      data: wireMap(json, 'data'),
    );
  }

  final VfDiagnosticIdentity identity;
  final int sequence;
  final DateTime time;
  final String category;
  final String severity;
  final String operation;
  final String? scopeId;
  final String? moduleId;
  final String? traceId;
  final Map<String, Object?> data;

  /// Stable across capture, replay and downstream retry.
  String get eventId => '${identity.instanceId}.$sequence';

  Map<String, Object?> toJson() => {
    'version': vfDiagnosticProtocolVersion,
    'identity': identity.toJson(),
    'sequence': sequence,
    'eventId': eventId,
    'time': time.toUtc().toIso8601String(),
    'category': category,
    'severity': severity,
    'operation': operation,
    if (scopeId != null) 'scopeId': scopeId,
    if (moduleId != null) 'moduleId': moduleId,
    if (traceId != null) 'traceId': traceId,
    'data': data,
  };
}

String? _optionalString(Map<String, Object?> json, String field) =>
    json[field] == null ? null : wireString(json, field);
