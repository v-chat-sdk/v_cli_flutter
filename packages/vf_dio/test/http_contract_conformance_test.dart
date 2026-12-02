import 'package:test/test.dart';
import 'package:vf_dio/vf_dio.dart';
import 'package:vf_testing/http_loopback.dart';

void main() {
  test(
    'the default Dio transport satisfies the portable HTTP contract',
    () async {
      await verifyVfHttpClientConformance(
        createClient: (owner) => VfDioHttpClient(ownerCancellation: owner),
        disposeClient: (client) =>
            (client as VfDioHttpClient).close(force: true),
      );
    },
  );
}
