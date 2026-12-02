import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_dio/vf_dio.dart';

final class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  )
  _handler;

  int fetchCount = 0;
  bool isClosed = false;
  bool? lastForceClose;
  RequestOptions? lastOptions;
  String? lastBody;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    fetchCount++;
    lastOptions = options;
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final bytes = chunks.expand((chunk) => chunk).toList(growable: false);
      lastBody = utf8.decode(bytes);
    } else {
      lastBody = null;
    }
    return _handler(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {
    isClosed = true;
    lastForceClose = force;
  }
}

final class _RecordingDiagnostics implements VfDiagnosticWriter {
  final List<Map<String, Object?>> events = <Map<String, Object?>>[];
  bool shouldThrow = false;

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
    if (shouldThrow) {
      throw StateError('diagnostic sink failure');
    }
    events.add({
      'category': category,
      'severity': severity,
      'operation': operation,
      'scopeId': scopeId,
      'moduleId': moduleId,
      'traceId': traceId,
      'data': data,
    });
  }
}

void main() {
  group('VfDioHttpClient', () {
    test(
      'maps normal GET/POST requests and immutable response headers',
      () async {
        final adapter = _FakeAdapter((options, _, _) async {
          return ResponseBody.fromString(
            jsonEncode({'echo': options.method, 'path': options.uri.path}),
            201,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
              'x-trace-marker': ['ok-1'],
            },
          );
        });
        final diagnostics = _RecordingDiagnostics();
        final VfHttpClient client = VfDioHttpClient.withAdapter(
          adapter: adapter,
          diagnostics: diagnostics,
          moduleId: 'http',
        );
        final response = await client.request(
          'post',
          Uri.parse('https://api.example.com/v1/items'),
          headers: const {'x-client': 'vf-test'},
          body: const {'name': 'widget'},
        );
        expect(adapter.fetchCount, 1);
        expect(adapter.lastOptions?.method, 'POST');
        expect(adapter.lastOptions?.headers['x-client'], 'vf-test');
        expect(adapter.lastBody, '{"name":"widget"}');
        expect(response.statusCode, 201);
        expect(response.data, {'echo': 'POST', 'path': '/v1/items'});
        expect(response.headers['x-trace-marker'], ['ok-1']);
        expect(
          () => response.headers['x-mutated'] = ['nope'],
          throwsUnsupportedError,
        );
        expect(diagnostics.events.map((event) => event['operation']), [
          'http_request_started',
          'http_request_completed',
        ]);
      },
    );

    test('preserves approved interceptors and native Dio escape hatch without retries', () async {
      final observed = <String>[];
      final adapter = _FakeAdapter((options, _, _) async {
        observed.add(
          'adapter:${options.headers['x-ctor']}:${options.headers['x-native']}',
        );
        return ResponseBody.fromString(
          '{"ok":true}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      final externalDio = Dio()..httpClientAdapter = adapter;
      externalDio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            observed.add('preexisting');
            handler.next(options);
          },
        ),
      );
      final client = VfDioHttpClient(
        dio: externalDio,
        interceptors: [
          InterceptorsWrapper(
            onRequest: (options, handler) {
              options.headers['x-ctor'] = 'yes';
              observed.add('ctor');
              handler.next(options);
            },
          ),
        ],
      );
      client.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            options.headers['x-native'] = 'native';
            observed.add('native');
            handler.next(options);
          },
          onResponse: (response, handler) {
            observed.add('response:${response.statusCode}');
            handler.next(response);
          },
        ),
      );
      final response = await client.request(
        'GET',
        Uri.parse('https://api.example.com/v1/health'),
      );
      expect(response.statusCode, 200);
      expect(adapter.fetchCount, 1);
      expect(observed, [
        'preexisting',
        'ctor',
        'native',
        'adapter:yes:native',
        'response:200',
      ]);
      client.close();
      expect(adapter.isClosed, isFalse);
      externalDio.close();
      expect(adapter.isClosed, isTrue);
    });

    for (final (name, status, contentType, payload, expectedCode) in [
      (
        'HTML error page',
        500,
        'text/html',
        '<html>private-fixture-marker</html>',
        VfHttpErrorCode.serverError,
      ),
      (
        'malformed JSON error',
        500,
        'application/json',
        '{"private-fixture-marker":',
        VfHttpErrorCode.serverError,
      ),
      (
        'malformed JSON success',
        200,
        'application/json',
        '{"private-fixture-marker":',
        VfHttpErrorCode.decodeError,
      ),
    ]) {
      test('keeps HTTP status when handling a $name', () async {
        final diagnostics = _RecordingDiagnostics();
        final client = VfDioHttpClient.withAdapter(
          adapter: _FakeAdapter(
            (_, _, _) async => ResponseBody.fromString(
              payload,
              status,
              headers: {
                Headers.contentTypeHeader: [contentType],
              },
            ),
          ),
          diagnostics: diagnostics,
        );
        addTearDown(client.close);
        await expectLater(
          client.request('GET', Uri.parse('https://api.example.test/fixture')),
          throwsA(
            isA<VfFailure>()
                .having((failure) => failure.code, 'code', expectedCode)
                .having(
                  (failure) => failure.context['statusCode'],
                  'HTTP status',
                  status,
                )
                .having(
                  (failure) => failure.context.toString(),
                  'redacted context',
                  isNot(contains('private-fixture-marker')),
                ),
          ),
        );
        expect(diagnostics.events.last['operation'], 'http_request_failed');
        expect(
          diagnostics.events.last['data'],
          containsPair('statusCode', status),
        );
        expect(
          jsonEncode(diagnostics.events),
          isNot(contains('private-fixture-marker')),
        );
      });
    }

    test(
      'maps HTTP status and transport errors to sanitized typed VfFailure',
      () async {
        final cases =
            <
              ({
                String name,
                Future<ResponseBody> Function(RequestOptions options) handler,
                String expectedCode,
                int? expectedStatus,
              })
            >[
              (
                name: '401 unauthorized',
                handler: (_) async =>
                    ResponseBody.fromString('{"secret":"u1"}', 401),
                expectedCode: VfHttpErrorCode.unauthorized,
                expectedStatus: 401,
              ),
              (
                name: '403 forbidden',
                handler: (_) async =>
                    ResponseBody.fromString('{"secret":"f1"}', 403),
                expectedCode: VfHttpErrorCode.forbidden,
                expectedStatus: 403,
              ),
              (
                name: '404 client error',
                handler: (_) async =>
                    ResponseBody.fromString('{"secret":"c1"}', 404),
                expectedCode: VfHttpErrorCode.clientError,
                expectedStatus: 404,
              ),
              (
                name: '503 server error',
                handler: (_) async =>
                    ResponseBody.fromString('{"secret":"s1"}', 503),
                expectedCode: VfHttpErrorCode.serverError,
                expectedStatus: 503,
              ),
              (
                name: 'connection timeout',
                handler: (options) => Future<ResponseBody>.error(
                  DioException.connectionTimeout(
                    timeout: const Duration(seconds: 1),
                    requestOptions: options,
                    error: 'raw_timeout_secret',
                  ),
                ),
                expectedCode: VfHttpErrorCode.timeout,
                expectedStatus: null,
              ),
              (
                name: 'bad certificate',
                handler: (options) => Future<ResponseBody>.error(
                  DioException.badCertificate(
                    requestOptions: options,
                    error: 'raw_cert_secret',
                  ),
                ),
                expectedCode: VfHttpErrorCode.badCertificate,
                expectedStatus: null,
              ),
              (
                name: 'connection error',
                handler: (options) => Future<ResponseBody>.error(
                  DioException.connectionError(
                    requestOptions: options,
                    reason: 'raw_socket_secret',
                  ),
                ),
                expectedCode: VfHttpErrorCode.connectionError,
                expectedStatus: null,
              ),
              (
                name: 'unexpected transport error',
                handler: (_) => Future<ResponseBody>.error(
                  StateError('raw_unknown_secret'),
                ),
                expectedCode: VfHttpErrorCode.transportError,
                expectedStatus: null,
              ),
            ];
        for (final testCase in cases) {
          final adapter = _FakeAdapter(
            (options, _, _) => testCase.handler(options),
          );
          final client = VfDioHttpClient.withAdapter(adapter: adapter);
          await expectLater(
            client.request(
              'GET',
              Uri.parse('https://api.example.com/v1/resource'),
            ),
            throwsA(
              isA<VfFailure>()
                  .having((f) => f.code, 'code', testCase.expectedCode)
                  .having((f) => f.operation, 'operation', 'http.request')
                  .having(
                    (f) => f.context['statusCode'],
                    'statusCode',
                    testCase.expectedStatus,
                  ),
            ),
            reason: testCase.name,
          );
          expect(
            adapter.fetchCount,
            1,
            reason: 'no automatic retries for ${testCase.name}',
          );
          client.close();
        }
      },
    );

    test('redacts credentials, URL tokens, and bodies from errors and diagnostics', () async {
      final diagnostics = _RecordingDiagnostics();
      final adapter = _FakeAdapter((options, _, _) async {
        return ResponseBody.fromString(
          '{"error":"secret_response_body_payload"}',
          401,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
            'set-cookie': ['session=secret_response_cookie'],
          },
        );
      });
      final client = VfDioHttpClient.withAdapter(
        adapter: adapter,
        diagnostics: diagnostics,
      );
      const jwtSegment =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.secret_jwt_sig';
      final sensitiveUri = Uri.parse(
        'https://alice:super_secret_pw@api.example.com:8443/v1/token=secret_path_val/$jwtSegment/reset-code_plain_profile?access_token=secret_query_token&api_key=secret_api_key#id_token=secret_fragment',
      );
      late VfFailure captured;
      try {
        await client.request(
          'POST',
          sensitiveUri,
          headers: const {
            'authorization': 'Bearer secret_bearer_header',
            'cookie': 'sid=secret_request_cookie',
          },
          body: const {'password': 'secret_request_body_payload'},
        );
        fail('Expected VfFailure');
      } on VfFailure catch (failure) {
        captured = failure;
      }
      expect(captured.code, VfHttpErrorCode.unauthorized);
      expect(captured.context['target'], 'https://api.example.com:8443');
      final serialized = [
        captured.toString(),
        captured.message,
        captured.context.toString(),
        jsonEncode(diagnostics.events),
      ].join('\n');
      const forbiddenTokens = [
        'alice',
        'super_secret_pw',
        'secret_path_val',
        'secret_jwt_sig',
        'reset-code_plain_profile',
        'secret_query_token',
        'secret_api_key',
        'secret_fragment',
        'secret_bearer_header',
        'secret_request_cookie',
        'secret_request_body_payload',
        'secret_response_body_payload',
        'secret_response_cookie',
      ];
      for (final token in forbiddenTokens) {
        expect(serialized, isNot(contains(token)), reason: 'Leaked $token');
      }
      client.close();
    });

    test('rejects invalid HTTP method without touching transport and isolates throwing diagnostics', () async {
      final adapter = _FakeAdapter((_, _, _) async {
        return ResponseBody.fromString('ok', 200);
      });
      final diagnostics = _RecordingDiagnostics()..shouldThrow = true;
      final client = VfDioHttpClient.withAdapter(
        adapter: adapter,
        diagnostics: diagnostics,
      );
      await expectLater(
        client.request('   ', Uri.parse('https://api.example.com/v1/items')),
        throwsA(
          isA<VfFailure>().having(
            (f) => f.code,
            'code',
            VfHttpErrorCode.invalidRequest,
          ),
        ),
      );
      expect(adapter.fetchCount, 0);
      final response = await client.request(
        'GET',
        Uri.parse('https://api.example.com/v1/items'),
      );
      expect(response.statusCode, 200);
      expect(adapter.fetchCount, 1);
      client.close();
    });

    test(
      'keeps independent clients isolated with no shared global state',
      () async {
        final runtimeA = await VfRuntime.start();
        final runtimeB = await VfRuntime.start();
        final adapterA = _FakeAdapter(
          (_, _, _) async => ResponseBody.fromString('A', 200),
        );
        final adapterB = _FakeAdapter(
          (_, _, _) async => ResponseBody.fromString('B', 200),
        );
        final clientA = VfDioHttpClient.withAdapter(
          adapter: adapterA,
          scope: runtimeA.root,
        );
        final clientB = VfDioHttpClient.withAdapter(
          adapter: adapterB,
          scope: runtimeB.root,
        );
        await runtimeA.close();
        expect(clientA.isClosed, isTrue);
        expect(adapterA.isClosed, isTrue);
        expect(clientB.isClosed, isFalse);
        expect(adapterB.isClosed, isFalse);
        final responseB = await clientB.request(
          'GET',
          Uri.parse('https://b.example.com/ok'),
        );
        expect(responseB.statusCode, 200);
        expect(responseB.data, 'B');
        await runtimeB.close();
        expect(adapterB.isClosed, isTrue);
      },
    );
  });
}
