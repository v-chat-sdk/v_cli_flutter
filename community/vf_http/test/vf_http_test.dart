import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_http/vf_http.dart';

void main() {
  test(
    'HTTP module displaces the official unit and serves the typed port',
    () async {
      const key = VfKey<VfHttpClient>();
      final baseUri = Uri.https('example.test', '/api/');
      final config = const VfConfigValidator().validate(
        VfAppConfig(
          appId: 'com.example.kit',
          selectedEnvironment: 'dev',
          environments: {
            'dev': VfEnvironmentConfig(name: 'dev', apiBaseUrl: baseUri),
          },
        ),
      );
      final original = VfModule(
        'http',
        providedCapabilities: {vfHttpCapability: key},
        registrations: [
          VfRegistration<VfHttpClient>.singleton(
            key,
            (_) => throw StateError('Displaced original activated.'),
            bindingId: 'http',
          ),
        ],
      );
      final transport = _TrackedClient((request) async {
        expect(request.method, 'GET');
        expect(request.url, baseUri.resolve('health'));
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final replacement = buildVfHttpModule(const {
        'http': 'http',
      }, createClient: () => transport);
      expect(replacement.projectDescriptor().providerId, 'community.vf_http');
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.value(const VfKey<VfValidatedConfig>(), config),
        ],
        modules: [original, replacement],
        target: 'android',
        requiredCapabilities: {vfHttpCapability},
      );
      addTearDown(runtime.close);
      final client = await runtime.require(vfHttpCapability);
      expect(client, same(await runtime.root.resolve(key)));
      expect(
        (await client.request('GET', Uri(path: 'health'))).statusCode,
        200,
      );
      expect(transport.closeCount, 0);
      await runtime.close();
      expect(transport.closeCount, 1);
    },
  );
}

final class _TrackedClient extends MockClient {
  _TrackedClient(super.fn);

  int closeCount = 0;

  @override
  void close() {
    closeCount++;
    super.close();
  }
}
