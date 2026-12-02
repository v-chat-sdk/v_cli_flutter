import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_http/vf_http.dart';

void main() {
  test('captures selected request fields and a rejected response safely', () async {
    final writer = _TraceWriter();
    final runtime = await _start(writer);
    addTearDown(runtime.close);
    final client = await runtime.require(vfHttpCapability);
    await expectLater(
      client.request(
        'POST',
        Uri.parse(
          'https://example.test/orders/path-canary?limit=2&token=query-canary',
        ),
        headers: {
          'Authorization': 'header-canary',
          'Content-Type': 'application/json',
        },
        body: {'quantity': 3, 'password': 'body-canary'},
      ),
      throwsA(
        isA<VfFailure>().having(
          (failure) => failure.context['statusCode'],
          'HTTP status',
          400,
        ),
      ),
    );
    final response = await writer.response.future.timeout(
      const Duration(seconds: 2),
    );
    final request = writer.request!;
    expect(request['pathSegments'], ['orders', 'redacted']);
    expect(request['parameters'], [
      {'name': 'limit', 'count': 2},
    ]);
    expect(request['requestFields'], [
      {'name': 'quantity', 'count': 3},
    ]);
    expect(response['responseFields'], [
      {'name': 'state', 'label': 'rejected'},
    ]);
    expect(response['statusCode'], 400);
    expect(response['requestId'], request['requestId']);
    expect('$request $response', isNot(contains('canary')));
  });

  test(
    'requires an explicit policy and a development debug configuration',
    () async {
      for (final scenario in [
        (role: 'dev', mode: VfBuildMode.debug, enabled: false),
        (role: 'dev', mode: VfBuildMode.release, enabled: true),
        (role: 'staging', mode: VfBuildMode.debug, enabled: true),
      ]) {
        final writer = _TraceWriter();
        final runtime = await _start(
          writer,
          environment: scenario.role,
          mode: scenario.mode,
          enabled: scenario.enabled,
        );
        try {
          final client = await runtime.require(vfHttpCapability);
          await expectLater(
            client.request('GET', Uri.parse('https://example.test/orders')),
            throwsA(isA<VfFailure>()),
          );
          expect(writer.request, isNull);
          expect(writer.response.isCompleted, isFalse);
        } finally {
          await runtime.close();
        }
      }
    },
  );

  test(
    'a stalled error preview releases its stream after the caller fails',
    () async {
      final released = Completer<void>();
      final body = StreamController<List<int>>(onCancel: released.complete);
      addTearDown(body.close);
      final writer = _TraceWriter();
      final runtime = await _start(
        writer,
        createClient: () => MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            body.stream,
            503,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(runtime.close);
      final client = await runtime.require(vfHttpCapability);
      await expectLater(
        client.request('GET', Uri.parse('https://example.test/orders')),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.context['statusCode'],
            'HTTP status',
            503,
          ),
        ),
      );
      final trace = await writer.response.future.timeout(
        const Duration(seconds: 2),
      );
      expect(trace['truncated'], isTrue);
      expect(trace['responseFields'], isEmpty);
      await released.future.timeout(const Duration(seconds: 2));
    },
  );
}

Future<VfRuntime> _start(
  _TraceWriter writer, {
  String environment = 'dev',
  VfBuildMode mode = VfBuildMode.debug,
  bool enabled = true,
  http.Client Function()? createClient,
}) async {
  final config = const VfConfigValidator().validate(
    VfAppConfig(
      appId: 'test.http_trace',
      selectedEnvironment: environment,
      buildMode: mode,
      environments: {
        environment: VfEnvironmentConfig(
          name: environment,
          apiBaseUrl: Uri.parse('https://example.test'),
        ),
      },
    ),
  );
  return VfRuntime.start(
    registrations: [
      VfRegistration.value(const VfKey<VfValidatedConfig>(), config),
    ],
    modules: [
      buildVfHttpModule(
        const {},
        tracePolicy: enabled
            ? VfHttpTracePolicy(
                pathSegments: {'orders'},
                parameterNames: {'limit', 'token'},
                fieldNames: {'quantity', 'state', 'password'},
                labels: {'rejected'},
              )
            : null,
        createClient:
            createClient ??
            () => MockClient(
              (_) async => http.Response(
                '{"state":"rejected","password":"response-canary"}',
                400,
                headers: {'content-type': 'application/json'},
              ),
            ),
      ),
    ],
    target: 'android',
    diagnostics: writer,
  );
}

final class _TraceWriter implements VfDiagnosticWriter, VfEventEmitterFactory {
  Map<String, Object?>? request;
  final response = Completer<Map<String, Object?>>();

  @override
  VfEventEmitter emitter(String namespace, {String? scopeId}) => VfEventEmitter(
    writer: this,
    namespace: namespace,
    scopeId: scopeId,
    accepts: (_, _, _) => true,
  );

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
    if (operation == 'http_request_trace') request = data;
    if (operation == 'http_response_trace') response.complete(data);
  }
}
