// Browser fixture. Compile to JS and drive with the Playwright MCP browser.
import 'dart:js_interop';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_dio/vf_dio.dart';

@JS('vfHttpFixtureResult')
external void _result(JSString value);

final class _Authority implements VfHttpCredentialAuthority {
  @override
  Future<VfHttpCredential?> read(VfSessionAdmission owner) async =>
      owner.isOpen ? (revision: 1, bearer: 'synthetic-fixture') : null;

  @override
  Future<VfHttpRefreshResult> refresh(
    VfSessionAdmission owner, {
    required int rejectedRevision,
  }) async => VfHttpRefreshResult.transientFailure;
}

Future<void> main() async {
  final origin = Uri.parse(Uri.base.origin);
  final client = VfDioHttpClient(
    session: VfSessionHttpRefresh(
      owner: VfSessionAdmission(
        const VfGenerationId.forWriter((
          store: (appId: 'fixture', environmentId: 'dev'),
          epoch: 1,
        ), 'browser'),
        VfCancellationSignal(),
      ),
      authority: _Authority(),
      audience: origin,
    ),
    authPolicy: VfHttpAuthPolicy(classify: (_) => VfHttpAuthRejection.none),
  );
  try {
    final known = <VfTransferProgress>[];
    final unknown = <VfTransferProgress>[];
    final ok = await client.request(
      'GET',
      origin.resolve('/auth'),
      onProgress: known.add,
    );
    final streamed = await client.request(
      'GET',
      origin.resolve('/unknown'),
      onProgress: unknown.add,
    );
    var rejected = false;
    try {
      await client.request('GET', origin.resolve('/redirect'));
    } on VfFailure {
      rejected = true;
    }
    if (ok.statusCode != 200 ||
        streamed.statusCode != 200 ||
        known.last.totalBytes != 7 ||
        unknown.last.totalBytes != null ||
        known.last.transferredBytes != 7 ||
        unknown.last.transferredBytes != 7 ||
        !rejected) {
      throw StateError('Unexpected transfer or redirect result.');
    }
    _result('PASS known, unknown and redirect refusal'.toJS);
  } on Object catch (error) {
    _result('FAIL ${error.runtimeType}'.toJS);
  } finally {
    client.close(force: true);
  }
}
