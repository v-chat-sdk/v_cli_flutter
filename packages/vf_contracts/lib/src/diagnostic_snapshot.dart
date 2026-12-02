import 'diagnostic_identity.dart';

final class VfDiagnosticSnapshot {
  VfDiagnosticSnapshot({
    required this.identity,
    required this.sequence,
    required this.time,
    this.partial = false,
    Map<String, Object?> sections = const {},
  }) : sections = Map.unmodifiable(sections);

  factory VfDiagnosticSnapshot.fromJson(Map<String, Object?> json) {
    requireProtocolVersion(json);
    final partial = json['partial'];
    if (partial is! bool) {
      throw const FormatException('Expected a diagnostic partial flag.');
    }
    return VfDiagnosticSnapshot(
      identity: VfDiagnosticIdentity.fromJson(wireMap(json, 'identity')),
      sequence: wireSequence(json),
      time: wireTime(json),
      partial: partial,
      sections: wireMap(json, 'sections'),
    );
  }

  final VfDiagnosticIdentity identity;
  final int sequence;
  final DateTime time;
  final bool partial;
  final Map<String, Object?> sections;

  Map<String, Object?> toJson() => {
    'version': vfDiagnosticProtocolVersion,
    'identity': identity.toJson(),
    'sequence': sequence,
    'time': time.toUtc().toIso8601String(),
    'partial': partial,
    'sections': sections,
  };
}
