import 'diagnostic_field_policy.dart';

enum VfDiagnosticRole { development, staging, production }

enum VfDiagnosticBuildMode { debug, profile, release }

const int vfDiagnosticProtocolVersion = 1;

/// Identifies one authorized running instance and diagnostic session.
final class VfDiagnosticIdentity {
  const VfDiagnosticIdentity({
    required this.appId,
    required this.environment,
    required this.instanceId,
    required this.sessionId,
    this.role,
    this.buildMode,
  }) : assert((role == null) == (buildMode == null));

  factory VfDiagnosticIdentity.fromJson(Map<String, Object?> json) {
    final hasRole = json.containsKey('role');
    final hasBuildMode = json.containsKey('buildMode');
    if (hasRole != hasBuildMode) {
      throw const FormatException('Incomplete role-aware diagnostic identity.');
    }
    final identity = VfDiagnosticIdentity(
      appId: wireString(json, 'appId'),
      environment: wireString(json, 'environment'),
      instanceId: wireString(json, 'instanceId'),
      sessionId: wireString(json, 'sessionId'),
      role: hasRole ? _wireEnum(json, 'role', VfDiagnosticRole.values) : null,
      buildMode: hasBuildMode
          ? _wireEnum(json, 'buildMode', VfDiagnosticBuildMode.values)
          : null,
    );
    if (hasRole && !identity.hasSafeIdentifiers) {
      throw const FormatException('Invalid role-aware diagnostic identifiers.');
    }
    return identity;
  }

  final String appId;
  final String environment;
  final String instanceId;
  final String sessionId;
  final VfDiagnosticRole? role;
  final VfDiagnosticBuildMode? buildMode;

  bool get isRoleAware => role != null && buildMode != null;

  bool get hasSafeIdentifiers =>
      isVfDiagnosticId(appId) &&
      isVfDiagnosticId(environment) &&
      isVfDiagnosticId(instanceId) &&
      isVfDiagnosticId(sessionId);

  @override
  bool operator ==(Object other) =>
      other is VfDiagnosticIdentity &&
      appId == other.appId &&
      environment == other.environment &&
      instanceId == other.instanceId &&
      sessionId == other.sessionId &&
      role == other.role &&
      buildMode == other.buildMode;

  @override
  int get hashCode =>
      Object.hash(appId, environment, instanceId, sessionId, role, buildMode);

  Map<String, Object?> toJson() => {
    'appId': appId,
    'environment': environment,
    'instanceId': instanceId,
    'sessionId': sessionId,
    if (role case final value?) 'role': value.name,
    if (buildMode case final value?) 'buildMode': value.name,
  };
}

void requireProtocolVersion(Map<String, Object?> json) {
  if (json['version'] is! int ||
      json['version'] != vfDiagnosticProtocolVersion) {
    throw const FormatException('Unsupported diagnostic protocol version.');
  }
}

String wireString(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('Expected a non-empty string for $field.');
}

Map<String, Object?> wireMap(Map<String, Object?> json, String field) {
  final value = json[field];
  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, Object?>.from(value);
  }
  throw FormatException('Expected an object for $field.');
}

int wireSequence(Map<String, Object?> json) {
  final value = json['sequence'];
  if (value is int && value >= 0) return value;
  throw const FormatException('Expected a nonnegative diagnostic sequence.');
}

DateTime wireTime(Map<String, Object?> json) {
  final parsed = DateTime.tryParse(wireString(json, 'time'));
  if (parsed != null) return parsed.toUtc();
  throw const FormatException('Expected a valid diagnostic timestamp.');
}

T _wireEnum<T extends Enum>(
  Map<String, Object?> json,
  String field,
  List<T> allowed,
) {
  final value = wireString(json, field);
  for (final candidate in allowed) {
    if (value == candidate.name) return candidate;
  }
  throw FormatException('Unknown diagnostic value for $field.');
}
