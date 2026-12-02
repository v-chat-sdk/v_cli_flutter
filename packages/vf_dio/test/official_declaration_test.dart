import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_dio/vf_dio.dart';

void main() {
  test(
    'default and qualified clients use distinct canonical bindings',
    () async {
      final defaultUri = Uri.parse('https://example.test/api/');
      final billingUri = Uri.parse('https://billing.example.test/api/');
      final diagnostics = _RecordingDiagnostics();
      final defaultModule = VfHttpModule.declare(baseUri: defaultUri);
      final billingModule = VfHttpModule.declare(
        baseUri: billingUri,
        qualifier: 'billing',
        diagnostics: diagnostics,
      );
      final defaultCapability = VfHttpModule.capability;
      final billingCapability = VfHttpModule.capabilityFor('billing');

      expect(defaultCapability, const VfCapabilityKey<VfHttpClient>('http'));
      expect(
        billingCapability,
        const VfCapabilityKey<VfHttpClient>('http.billing'),
      );
      expect(defaultModule.providedCapabilities, {
        defaultCapability: const VfKey<VfHttpClient>(),
      });
      expect(billingModule.providedCapabilities, {
        billingCapability: const VfKey<VfHttpClient>(qualifier: 'billing'),
      });
      for (final (module, id) in [
        (defaultModule, 'http'),
        (billingModule, 'http.billing'),
      ]) {
        final descriptor = module.projectDescriptor();
        expect(module.id, id);
        expect(descriptor.providerId, id);
        expect(descriptor.targets, unorderedEquals(VfTarget.values));
        expect(descriptor.provides, [(id: id, bindingId: id)]);
      }

      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [defaultModule, billingModule],
      );
      addTearDown(runtime.close);
      expect(runtime.root.snapshot().pendingCreations, 0);
      expect(runtime.root.snapshot().creations, 0);
      final defaultClient =
          await runtime.require(defaultCapability) as VfDioHttpClient;
      final billingClient =
          await runtime.require(billingCapability) as VfDioHttpClient;
      expect(defaultClient, same(await runtime.root.resolve(VfHttpModule.key)));
      expect(
        billingClient,
        same(await runtime.root.resolve(VfHttpModule.keyFor('billing'))),
      );
      expect(defaultClient, isNot(same(billingClient)));
      expect(defaultClient.dio.options.baseUrl, defaultUri.toString());
      expect(billingClient.dio.options.baseUrl, billingUri.toString());

      billingClient.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.uri, billingUri.resolve('invoice'));
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 200),
            );
          },
        ),
      );
      final response = await billingClient.request('GET', Uri.parse('invoice'));
      expect(response.statusCode, 200);
      expect(diagnostics.moduleIds, isNotEmpty);
      expect(diagnostics.moduleIds.toSet(), {'http.billing'});

      await runtime.close();
      expect(defaultClient.isClosed, isTrue);
      expect(billingClient.isClosed, isTrue);
    },
  );

  test('invalid qualifiers cannot address or declare a client', () {
    for (final qualifier in [
      '',
      ' ',
      'billing v2',
      'billing\n',
      'billing\x00',
    ]) {
      expect(
        () => VfHttpModule.declare(
          baseUri: Uri.parse('https://example.test'),
          qualifier: qualifier,
        ),
        throwsArgumentError,
      );
      expect(() => VfHttpModule.keyFor(qualifier), throwsArgumentError);
      expect(() => VfHttpModule.capabilityFor(qualifier), throwsArgumentError);
    }
  });
}

final class _RecordingDiagnostics implements VfDiagnosticWriter {
  final moduleIds = <String?>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    moduleIds.add(moduleId);
  }
}
