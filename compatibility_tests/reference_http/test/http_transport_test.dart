import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'package:reference_http/reference_http.dart';

void main() {
  final uri = Uri.parse('https://example.test/private?token=hidden');

  test(
    'settles on owner retirement even if a transport ignores abort',
    () async {
      final pending = Completer<http.Response>();
      final started = Completer<void>();
      final transport = MockClient((_) {
        started.complete();
        return pending.future;
      });
      addTearDown(transport.close);
      final owner = VfCancellationSignal();
      final client = PackageHttpVfClient(
        client: transport,
        ownerCancellation: owner,
      );
      addTearDown(client.close);

      final result = expectLater(
        client.request('GET', uri),
        throwsA(_code(VfHttpErrorCode.cancelled)),
      );
      await started.future;
      owner.cancel();
      await result;
      pending.completeError(StateError('late failure'));
    },
  );

  test(
    'maps its whole-request deadline without closing a borrowed transport',
    () async {
      final pending = Completer<http.Response>();
      var count = 0;
      final transport = MockClient((_) async {
        count++;
        if (count == 1) return pending.future;
        return http.Response('second', 200);
      });
      addTearDown(transport.close);
      final client = PackageHttpVfClient(
        client: transport,
        timeout: Duration.zero,
      );
      await expectLater(
        client.request('GET', uri),
        throwsA(_code(VfHttpErrorCode.timeout)),
      );
      client.close();
      expect((await transport.get(uri)).body, 'second');
      pending.complete(http.Response('late', 200));
    },
  );

  test(
    'a baseline replacement reports the missing required capability',
    () async {
      await expectLater(
        VfRuntime.start(
          target: 'macos',
          modules: [referenceHttpModule()],
          requiredCapabilities: {vfHttpCapability, vfHttpSessionCapability},
        ),
        throwsA(_code('capability_missing')),
      );
    },
  );
}

Matcher _code(String expected) =>
    isA<VfFailure>().having((failure) => failure.code, 'code', expected);
