@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_dio/vf_dio.dart';

void main() {
  test(
    'native receive timeout settles before a held response is sent',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final received = Completer<HttpRequest>();
      final requests = <Uri>[];
      server.listen((request) {
        requests.add(request.uri);
        request.response.done.ignore();
        if (!received.isCompleted) received.complete(request);
      });

      final origin = Uri(
        scheme: 'http',
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
      );
      final diagnostics = _TimeoutDiagnostics();
      final dio = Dio(BaseOptions(receiveTimeout: const Duration(seconds: 1)));
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () =>
          HttpClient()..findProxy = (_) => 'DIRECT';
      final client = VfDioHttpClient(
        dio: dio,
        ownsDio: true,
        diagnostics: diagnostics,
      );
      addTearDown(client.close);

      final uri = origin.replace(
        path: '/held',
        queryParameters: {'fixture': 'request-only-marker'},
      );
      final outcome = client.request('GET', uri);
      await Future.wait<void>([
        received.future.then((request) {
          expect(request.method, 'GET');
          expect(request.uri.path, '/held');
          expect(request.uri.queryParameters['fixture'], 'request-only-marker');
        }),
        expectLater(
          outcome,
          throwsA(
            isA<VfFailure>()
                .having(
                  (failure) => failure.code,
                  'code',
                  VfHttpErrorCode.timeout,
                )
                .having(
                  (failure) => failure.context['dioType'],
                  'Dio type',
                  DioExceptionType.receiveTimeout.name,
                )
                .having(
                  (failure) => failure.context['target'],
                  'sanitized target',
                  origin.toString(),
                ),
          ),
        ),
      ], eagerError: true).timeout(const Duration(seconds: 10));

      final response = (await received.future).response;
      try {
        response.statusCode = HttpStatus.ok;
        response.write('late success');
        await response.close().timeout(const Duration(seconds: 5));
      } on IOException {
        // Dio may already have closed the connection when its timer expired.
      }

      expect(requests, hasLength(1));
      expect(diagnostics.operations, [
        'http_request_started',
        'http_request_failed',
      ]);
      expect(
        diagnostics.failure,
        containsPair('errorCode', VfHttpErrorCode.timeout),
      );
      expect(diagnostics.failure, containsPair('target', origin.toString()));
      expect(
        diagnostics.failure.toString(),
        isNot(contains('request-only-marker')),
      );
    },
  );
}

final class _TimeoutDiagnostics implements VfDiagnosticWriter {
  final operations = <String>[];
  Map<String, Object?>? failure;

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
    operations.add(operation);
    if (operation == 'http_request_failed') failure = data;
  }
}
