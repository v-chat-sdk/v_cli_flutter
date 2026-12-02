import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

import '../inspection/jsonl_capture.dart';
import '../inspection/session_protocol.dart';
import '../inspection/session_reader.dart';
import '../inspection/session_selector.dart';
import '../inspection/session_store.dart';
import '../inspection/session_summary.dart';

/// Owns best-effort automatic capture for the sessions of one `vf run`.
final class RunLogCapture {
  RunLogCapture({required SessionStore store, required this.writeStatus})
    : _reader = SessionReader(store: store);

  final SessionReader _reader;
  final void Function(String) writeStatus;
  Timer? _nextPoll;
  JsonlCapture? _active;
  Future<void> _switch = Future<void>.value();
  bool _closed = false;
  int _generation = 0;

  void attach(SessionSummary summary) {
    if (_closed) return;
    _nextPoll?.cancel();
    final generation = ++_generation;
    final identity = summary.identity;
    final filter = SessionFilter(
      appId: identity.appId,
      environment: identity.environment,
      instanceId: identity.instanceId,
      sessionId: identity.sessionId,
    );
    _switch = _switch.then((_) async {
      await _active?.close(interrupted: true);
      _active = null;
      if (_closed || generation != _generation) return;
      try {
        final verified = await _reader.verifySession(
          filter: filter,
          client: SessionClientRole.automaticCapture,
        );
        final projectId = await loadProjectAppId(summary.projectRoot);
        if (_closed || generation != _generation) return;
        if (verified.identity != identity ||
            verified.recordId != summary.recordId ||
            verified.projectRoot != summary.projectRoot ||
            verified.target != summary.target ||
            projectId != identity.appId ||
            !identity.isRoleAware ||
            identity.role == VfDiagnosticRole.production ||
            identity.buildMode != VfDiagnosticBuildMode.debug) {
          _status(
            'VF logs interrupted. Selected session or project did not match.',
          );
          return;
        }
        late final JsonlCapture capture;
        capture = JsonlCapture(
          session: verified,
          projectId: projectId,
          onStateChanged: (state) {
            final reason = switch (capture.failure) {
              JsonlCaptureFailure.storageLimit =>
                ' Capture storage limit reached.',
              JsonlCaptureFailure.storageUnavailable =>
                ' Capture storage could not be safely checked.',
              _ => '',
            };
            _status(
              'VF logs ${state.name} for ${identity.appId} (${identity.environment}), '
              'instance ${identity.instanceId}, session ${identity.sessionId}. .vf/logs/${identity.sessionId}/$reason',
            );
          },
        );
        _active = capture;
        final reader = _reader.asRoleAwareDiagnosticReader(
          filter: filter,
          client: SessionClientRole.automaticCapture,
        );
        unawaited(_poll(capture, reader, identity));
      } on Object {
        if (!_closed && generation == _generation) {
          _status(
            'VF logs interrupted. Automatic capture was not authorized or is unavailable.',
          );
        }
      }
    });
  }

  Future<void> _poll(
    JsonlCapture capture,
    VfRoleAwareDiagnosticReader reader,
    VfDiagnosticIdentity identity,
  ) async {
    try {
      await capture.poll(
        (after, limit) => reader.readEventPage(
          identity: identity,
          cursor: (
            identity: identity,
            filter: const VfDiagnosticEventFilter(),
            after: after,
          ),
          limit: limit,
        ),
      );
    } on Object {
      if (!_closed && identical(_active, capture)) {
        _status('VF logs interrupted. Could not continue this capture.');
      }
      return;
    }
    if (_closed ||
        !identical(_active, capture) ||
        (capture.failure != null &&
            capture.failure != JsonlCaptureFailure.transport)) {
      return;
    }
    _nextPoll = Timer(
      const Duration(seconds: 1),
      () => unawaited(_poll(capture, reader, identity)),
    );
  }

  void _status(String message) {
    try {
      writeStatus(message);
    } on Object {
      /* status reporting must not affect the app */
    }
  }

  Future<void> close({required bool interrupted}) async {
    _closed = true;
    _generation++;
    _nextPoll?.cancel();
    await _switch;
    await _active?.close(interrupted: interrupted);
  }
}
