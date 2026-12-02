import 'probe_failure.dart';

const probeAppId = 'vf_acceptance';
const probeSnapshotMethod = 'ext.vf.probeSnapshot';
const probeEventKind = 'vf.probeEvent';

/// The six bounded fixture fields eligible for capture.
final class ProbeSample {
  const ProbeSample._({
    required this.environment,
    required this.instanceId,
    required this.sessionId,
    required this.marker,
    required this.sequence,
  });

  factory ProbeSample.parse(
    Map<String, Object?>? data, {
    required String environment,
    required String privateToken,
  }) {
    if (data == null ||
        data['appId'] != probeAppId ||
        data['environment'] != environment) {
      throw const ProbeFailure(
        'The probe returned the wrong app or environment.',
      );
    }
    final instance = data['instanceId'];
    final session = data['sessionId'];
    final marker = data['marker'];
    final sequence = data['sequence'];
    if (!_isSafeLabel(instance, privateToken) ||
        !_isSafeLabel(session, privateToken) ||
        !_isSafeLabel(marker, privateToken) ||
        sequence is! int ||
        sequence < 0 ||
        sequence > 0x7fffffff) {
      throw const ProbeFailure('The probe returned an invalid fixture sample.');
    }
    return ProbeSample._(
      environment: environment,
      instanceId: instance as String,
      sessionId: session as String,
      marker: marker as String,
      sequence: sequence,
    );
  }

  final String environment;
  final String instanceId;
  final String sessionId;
  final String marker;
  final int sequence;

  Map<String, String> get selection => {
    'expectedInstance': instanceId,
    'expectedSession': sessionId,
  };

  bool matchesIdentity(Map<String, Object?>? data) =>
      data?['appId'] == probeAppId &&
      data?['environment'] == environment &&
      data?['instanceId'] == instanceId &&
      data?['sessionId'] == sessionId;

  bool matches(ProbeSample other) =>
      other.environment == environment &&
      other.instanceId == instanceId &&
      other.sessionId == sessionId &&
      other.marker == marker;

  Map<String, Object> toJson() => {
    'appId': probeAppId,
    'environment': environment,
    'instanceId': instanceId,
    'sessionId': sessionId,
    'marker': marker,
    'sequence': sequence,
  };
}

final _label = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$');

bool _isSafeLabel(Object? value, String privateToken) =>
    value is String &&
    _label.hasMatch(value) &&
    !value.contains(privateToken.replaceAll('=', ''));
