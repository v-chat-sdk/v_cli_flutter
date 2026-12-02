@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:vf_testing/http_loopback.dart';
import 'package:vf_http/src/package_http_client.dart';

void main() {
  test('satisfies the portable VF HTTP contract', () async {
    await verifyVfHttpClientConformance(
      createClient: (owner) => PackageHttpVfClient(ownerCancellation: owner),
      disposeClient: (client) => (client as PackageHttpVfClient).close(),
    );
  });
}
