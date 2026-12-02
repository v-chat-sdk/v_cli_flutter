import 'verify_session_parity.dart';

void main() {
  final identity = <String, Object?>{
    'appId': 'fixture',
    'environment': 'dev',
    'instanceId': 'fixture-instance',
    'sessionId': 'fixture-session',
    'role': 'development',
    'buildMode': 'debug',
  };
  final row = <String, Object?>{
    'version': 1,
    'identity': identity,
    'sequence': 3,
    'time': '2026-11-27T00:00:00.000Z',
    'category': 'runtime',
    'severity': 'error',
    'operation': 'controlled_failure',
    'scopeId': 'scope-2',
    'traceId': 'fixture-trace',
    'data': {'code': 'registration_missing'},
  };
  final page = <String, Object?>{
    'identity': identity,
    'status': 'current',
    'events': [row],
  };
  if (verifySessionParity('fixture-trace', [
        page,
        page,
        page,
        page,
      ])['status'] !=
      'pass') {
    throw StateError('Expected full parity.');
  }
  for (final changed in <Map<String, Object?>>[
    {
      ...page,
      'status': 'retentionGap',
      'gap': {'first': 1, 'last': 2},
    },
    {...page, 'oversized': true, 'events': []},
    {
      ...page,
      'identity': {...identity, 'role': 'production'},
    },
    {
      ...page,
      'identity': {...identity, 'sessionId': 'different'},
    },
    {
      ...page,
      'events': [
        {...row, 'severity': 'debug'},
      ],
    },
    {
      ...page,
      'events': [
        {
          ...row,
          'data': {'unclassified': 'fixture'},
        },
      ],
    },
  ]) {
    var rejected = false;
    try {
      verifySessionParity('fixture-trace', [page, page, page, changed]);
    } on FormatException {
      rejected = true;
    }
    if (!rejected) {
      throw StateError('Expected incomplete or changed proof to fail.');
    }
  }
  print('Verified parity and six refusal cases.');
}
