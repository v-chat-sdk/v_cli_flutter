import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_dio/vf_dio.dart';

void main() {
  final baseUri = Uri.parse('https://example.test');

  test('default HTTP stays replaceable with only the baseline capability', () {
    final module = VfHttpModule.declare(baseUri: baseUri);
    expect(module.providedCapabilities.keys, [vfHttpCapability]);
  });

  test(
    'download progress is explicit and resolves to the same scoped client',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.contentLength = 5;
        request.response.write('hello');
        await request.response.close();
      });
      final endpoint = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
      );
      final runtime = await VfRuntime.start(
        target: 'macos',
        modules: [
          VfHttpModule.declare(baseUri: endpoint, exposeDownloadProgress: true),
        ],
        requiredCapabilities: {vfHttpDownloadProgressCapability},
      );
      addTearDown(runtime.close);
      final normal = await runtime.root.resolve(VfHttpModule.key);
      final advanced = await runtime.require(vfHttpDownloadProgressCapability);
      expect(advanced, same(normal));
      final progress = <VfTransferProgress>[];
      final response = await advanced.request(
        'GET',
        endpoint,
        onProgress: progress.add,
      );
      expect(response.data, 'hello');
      expect(progress.last, (
        direction: VfTransferDirection.download,
        transferredBytes: 5,
        totalBytes: 5,
        attempt: 1,
      ));
    },
  );

  test(
    'required session HTTP is rejected before startup without auth setup',
    () {
      expect(
        VfRuntime.start(
          target: 'macos',
          modules: [VfHttpModule.declare(baseUri: baseUri)],
          requiredCapabilities: {vfHttpSessionCapability},
        ),
        throwsA(
          isA<VfFailure>().having((f) => f.code, 'code', 'capability_missing'),
        ),
      );
    },
  );
}
