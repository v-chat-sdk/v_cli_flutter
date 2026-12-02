import 'package:test/test.dart';
import 'package:vf_testing/http_loopback.dart';

import 'package:reference_http/reference_http.dart';

void main() {
  test('package:http satisfies the portable HTTP contract', () async {
    await verifyVfHttpClientConformance(
      createClient: (owner) => PackageHttpVfClient(ownerCancellation: owner),
      disposeClient: (client) => (client as PackageHttpVfClient).close(),
    );
  });
}
