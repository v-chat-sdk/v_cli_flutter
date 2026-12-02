import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:dio/dio.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_dio/vf_dio.dart';

@JS('vfCorsApiOrigin')
external JSString get _apiOrigin;

@JS('vfShowCorsResult')
external void _show(JSString value);

@JS('vfStartCorsProbe')
external set _start(JSFunction value);

final class _Authority implements VfHttpCredentialAuthority {
  @override
  Future<VfHttpCredential?> read(VfSessionAdmission owner) async =>
      owner.isOpen ? (revision: 1, bearer: 'synthetic-cors') : null;

  @override
  Future<VfHttpRefreshResult> refresh(
    VfSessionAdmission owner, {
    required int rejectedRevision,
  }) async => VfHttpRefreshResult.transientFailure;
}

Future<void> _run() async {
  final api = Uri.parse(_apiOrigin.toDart);
  final results = <Map<String, Object?>>[];
  for (final authenticated in [false, true]) {
    final client = VfDioHttpClient(
      baseOptions: BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
      session: authenticated
          ? VfSessionHttpRefresh(
              owner: VfSessionAdmission(
                const VfGenerationId.forWriter((
                  store: (appId: 'fixture', environmentId: 'dev'),
                  epoch: 1,
                ), 'cors-fixture'),
                VfCancellationSignal(),
              ),
              authority: _Authority(),
              audience: api,
            )
          : null,
      authPolicy: authenticated
          ? VfHttpAuthPolicy(classify: (_) => VfHttpAuthRejection.none)
          : null,
    );
    try {
      for (final phase in ['unauthorized', 'unsupported', 'blocked', 'patch']) {
        final mode = authenticated ? 'fetch' : 'xhr';
        final result = <String, Object?>{'case': '$mode/$phase'};
        final (method, headers, body) = switch (phase) {
          'unsupported' => (
            'POST',
            const {'content-type': 'application/x-vf-fixture'},
            'unsupported fixture media type',
          ),
          'patch' => (
            'patch',
            const {'content-type': 'application/json'},
            const {'fixture': 'patch', 'active': true},
          ),
          _ => ('GET', const <String, String>{}, null),
        };
        try {
          final response = await client.request(
            method,
            api.resolve('/probe/$mode/$phase'),
            headers: headers,
            body: body,
          );
          result['status'] = response.statusCode;
          result['body'] = response.data;
        } on VfFailure catch (error) {
          result['error'] = error.code;
          result['status'] = error.context['statusCode'];
          result['dioType'] = error.context['dioType'];
          result['target'] = error.context['target'];
        } on Object catch (error) {
          result['unexpected'] = '${error.runtimeType}';
        }
        results.add(result);
      }
    } finally {
      client.close();
    }
  }
  _show(jsonEncode({'state': 'complete', 'results': results}).toJS);
}

void main() {
  _start = (() => unawaited(_run())).toJS;
  _show('{"state":"ready"}'.toJS);
}
