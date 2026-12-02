import 'dart:io';

import 'package:reference_http/reference_http.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    request.response.headers.contentType = ContentType.json;
    request.response.write('{"message":"Hello from the VF HTTP adapter"}');
    await request.response.close();
  });
  VfRuntime? runtime;
  try {
    runtime = await VfRuntime.start(
      modules: [referenceHttpModule()],
      requiredCapabilities: {vfHttpCapability},
      target: Platform.operatingSystem,
    );
    final client = await runtime.require(vfHttpCapability);
    final response = await client.request(
      'GET',
      Uri(scheme: 'http', host: '127.0.0.1', port: server.port),
    );
    stdout.writeln(response.data);
  } finally {
    try {
      await runtime?.close();
    } finally {
      await server.close(force: true);
    }
  }
}
