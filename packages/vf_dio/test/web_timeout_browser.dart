import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:dio/dio.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_dio/vf_dio.dart';

import 'support/web_timeout_events.dart';

@JS('vfShowTimeoutResult')
external void _show(JSString value);

@JS('vfStartTimeoutProbe')
external set _start(JSFunction value);

const _connect = Duration(milliseconds: 600);
const _receive = Duration(milliseconds: 260);

final class _Authority implements VfHttpCredentialAuthority {
  @override
  Future<VfHttpCredential?> read(VfSessionAdmission owner) async =>
      owner.isOpen ? (revision: 1, bearer: 'synthetic-loopback') : null;

  @override
  Future<VfHttpRefreshResult> refresh(
    VfSessionAdmission owner, {
    required int rejectedRevision,
  }) async => VfHttpRefreshResult.transientFailure;
}

Future<Map<String, Object?>> _probe(
  Uri origin,
  bool authenticated,
  String phase,
) async {
  final events = WebTimeoutEvents();
  final cancel = VfCancellationSignal();
  final client = VfDioHttpClient(
    baseOptions: BaseOptions(
      connectTimeout: phase == 'receive-only' ? null : _connect,
      receiveTimeout: _receive,
    ),
    diagnostics: events,
    session: authenticated
        ? VfSessionHttpRefresh(
            owner: VfSessionAdmission(
              const VfGenerationId.forWriter((
                store: (appId: 'fixture', environmentId: 'dev'),
                epoch: 1,
              ), 'browser'),
              VfCancellationSignal(),
            ),
            authority: _Authority(),
            audience: origin,
          )
        : null,
    authPolicy: authenticated
        ? VfHttpAuthPolicy(classify: (_) => VfHttpAuthRejection.none)
        : null,
  );
  final name = '${authenticated ? 'fetch' : 'xhr'}/$phase';
  final clock = Stopwatch()..start();
  final timer = phase == 'cancel'
      ? Timer(const Duration(milliseconds: 140), cancel.cancel)
      : null;
  final progress = <int>[];
  final result = <String, Object?>{
    'case': name,
    'connectMs': phase == 'receive-only' ? null : _connect.inMilliseconds,
    'receiveMs': _receive.inMilliseconds,
  };
  try {
    final response = await client.request(
      'GET',
      origin.resolve('/probe/$name'),
      cancellation: cancel,
      onProgress: (event) => progress.add(event.transferredBytes),
    );
    result['status'] = response.statusCode;
    result['body'] = response.data;
  } on VfFailure catch (error) {
    result['error'] = error.code;
    result['dioType'] = error.context['dioType'];
  } on Object catch (error) {
    result['unexpected'] = '${error.runtimeType}';
  } finally {
    timer?.cancel();
    clock.stop();
    result['elapsedMs'] = clock.elapsedMilliseconds;
    result['progressBytes'] = progress;
    result['operations'] = events.operations;
    client.close();
  }
  return result;
}

Future<void> _run() async {
  final origin = Uri.parse(Uri.base.origin);
  final results = <Map<String, Object?>>[];
  for (final authenticated in [false, true]) {
    for (final phase in ['fast', 'headers', 'body', 'receive-only']) {
      results.add(await _probe(origin, authenticated, phase));
    }
  }
  results.add(await _probe(origin, true, 'cancel'));
  results.add(await _probe(origin, true, 'redirect'));
  _show(jsonEncode({'state': 'complete', 'results': results}).toJS);
}

void main() {
  _start = (() => unawaited(_run())).toJS;
  _show('{"state":"ready"}'.toJS);
}
