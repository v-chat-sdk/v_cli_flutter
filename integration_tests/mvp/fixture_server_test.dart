import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:vf_dio/vf_dio.dart';

import 'fixture_server.dart';

const _webOrigin = 'http://127.0.0.1:9393';
const _secondWebOrigin = 'http://localhost:9394';
const _markerHeader = 'x-vf-fixture-marker';
const _deadline = Duration(seconds: 5);
const _fixtureScript = 'integration_tests/mvp/fixture_server.dart';

typedef _Reply = ({int status, HttpHeaders headers, String body});

void main() {
  test('CLI rejects invalid arguments without echoing their values', () async {
    for (final (arguments, message) in [
      (
        ['--origin', 'http://user:private-fixture-input@localhost:9393'],
        'loopback origin',
      ),
      (['--origin', 'http://example.test:9393'], 'loopback origin'),
      (['--origin', 'http://127.0.0.1:9393/'], 'loopback origin'),
      (['--port', '65536'], 'Invalid port'),
      (['--port'], 'requires a value'),
      (['--private-fixture-input'], 'Unknown fixture option'),
    ]) {
      final result = await Process.run(Platform.resolvedExecutable, [
        _fixtureScript,
        ...arguments,
      ]);
      expect(result.exitCode, 64, reason: result.stderr as String);
      expect(result.stderr, contains(message));
      expect(result.stderr, isNot(contains('private-fixture-input')));
      expect(result.stdout, isEmpty);
    }
  });

  test('CLI announces the bound address and honors repeated origins', () async {
    final process = await Process.start(Platform.resolvedExecutable, [
      _fixtureScript,
      '--port',
      '0',
      '--origin',
      _webOrigin,
      '--origin',
      _secondWebOrigin,
    ]);
    addTearDown(() async {
      process.kill();
      await process.exitCode.timeout(_deadline);
    });
    final announcement = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(_deadline);
    expect(announcement, startsWith('VF_FIXTURE_URL=http://127.0.0.1:'));
    final baseUrl = Uri.parse(announcement.split('=').last);
    expect(baseUrl.port, greaterThan(0));
    final client = HttpClient()..findProxy = null;
    addTearDown(() => client.close(force: true));
    for (final origin in [_webOrigin, _secondWebOrigin]) {
      final result = await _call(
        client,
        baseUrl,
        'dev/value',
        headers: {'origin': origin},
      );
      expect(result.status, HttpStatus.ok);
      expect(result.headers.value('access-control-allow-origin'), origin);
    }
  });

  late FixtureServer fixture;
  late HttpClient observer;

  group('fixture over loopback sockets', () {
    setUp(() async {
      fixture = await FixtureServer.bind(port: 0, origins: [_webOrigin]);
      observer = HttpClient()..findProxy = null;
      addTearDown(() async {
        observer.close(force: true);
        await fixture.close();
      });
    });

    test('serves fixed environment values and isolated counters', () async {
      for (final environment in ['dev', 'staging', 'prod']) {
        expect(await _stats(observer, fixture.baseUrl, environment), _counts());
        final response = await _call(
          observer,
          fixture.baseUrl,
          '$environment/value',
          headers: {'authorization': 'synthetic-unused-value'},
        );
        expect(response.status, HttpStatus.ok);
        expect(response.headers.value('cache-control'), 'no-store');
        expect(response.headers.value('access-control-allow-origin'), isNull);
        expect(jsonDecode(response.body), _payload(environment));
        expect(
          await _stats(observer, fixture.baseUrl, environment),
          _counts(value: 1),
        );
      }

      final other = await FixtureServer.bind(port: 0);
      addTearDown(other.close);
      expect(await _stats(observer, other.baseUrl, 'dev'), _counts());
    });

    test(
      'permits exact CORS origin, route method, and marker header',
      () async {
        const baseHeaders = {
          'origin': _webOrigin,
          'access-control-request-method': 'GET',
          'access-control-request-headers': 'X-VF-Fixture-Marker',
        };
        final preflight = await _call(
          observer,
          fixture.baseUrl,
          'dev/value',
          method: 'OPTIONS',
          headers: baseHeaders,
        );
        expect(preflight.status, HttpStatus.noContent);
        expect(preflight.body, isEmpty);
        expect(
          preflight.headers.value('access-control-allow-origin'),
          _webOrigin,
        );
        expect(
          preflight.headers.value('access-control-allow-headers'),
          _markerHeader,
        );
        expect(preflight.headers.value('access-control-allow-methods'), 'GET');
        expect(
          preflight.headers.value('access-control-allow-credentials'),
          isNull,
        );
        expect(
          preflight.headers.value('vary'),
          contains('Access-Control-Request-Headers'),
        );

        for (final origin in [
          _secondWebOrigin,
          'http://127.0.0.1:93930',
          'null',
        ]) {
          final rejected = await _call(
            observer,
            fixture.baseUrl,
            'dev/value',
            method: 'OPTIONS',
            headers: {...baseHeaders, 'origin': origin},
          );
          expect(rejected.status, HttpStatus.forbidden);
          expect(rejected.headers.value('access-control-allow-origin'), isNull);
        }
        for (final headers in [
          {...baseHeaders, 'access-control-request-headers': 'authorization'},
          {...baseHeaders, 'access-control-request-method': 'POST'},
        ]) {
          final rejected = await _call(
            observer,
            fixture.baseUrl,
            'dev/value',
            method: 'OPTIONS',
            headers: headers,
          );
          expect(rejected.status, HttpStatus.forbidden);
          expect(
            rejected.headers.value('access-control-allow-methods'),
            isNull,
          );
        }
        final controlPreflight = await _call(
          observer,
          fixture.baseUrl,
          'dev/release',
          method: 'OPTIONS',
          headers: {
            'origin': _webOrigin,
            'access-control-request-method': 'POST',
          },
        );
        expect(controlPreflight.status, HttpStatus.noContent);
        expect(
          controlPreflight.headers.value('access-control-allow-methods'),
          'POST',
        );
        expect(await _stats(observer, fixture.baseUrl, 'dev'), _counts());
      },
    );

    test('rejects unexpected targets, methods, and request bodies', () async {
      for (final (target, status, error) in [
        ('unknown/value', HttpStatus.notFound, 'unknown_route'),
        ('dev/anything', HttpStatus.notFound, 'unknown_route'),
        (
          'dev/value?key=synthetic-unused-value',
          HttpStatus.badRequest,
          'invalid_target',
        ),
        ('dev/${'x' * 129}', HttpStatus.requestUriTooLong, 'target_too_long'),
      ]) {
        final rejected = await _call(observer, fixture.baseUrl, target);
        expect(rejected.status, status);
        expect(jsonDecode(rejected.body), {'error': error});
      }
      final method = await _call(
        observer,
        fixture.baseUrl,
        'dev/value',
        method: 'POST',
      );
      expect(method.status, HttpStatus.methodNotAllowed);
      expect(method.headers.value('allow'), 'GET, OPTIONS');
      final body = await _call(
        observer,
        fixture.baseUrl,
        'dev/release',
        method: 'POST',
        body: 'unused',
      );
      expect(body.status, HttpStatus.requestEntityTooLarge);
      expect(jsonDecode(body.body), {'error': 'body_not_allowed'});
      final foreignHost = await _call(
        observer,
        fixture.baseUrl,
        'dev/value',
        headers: {'host': 'example.test'},
      );
      expect(foreignHost.status, HttpStatus.forbidden);
      expect(await _stats(observer, fixture.baseUrl, 'dev'), _counts());
    });

    test(
      'one delayed request per environment waits for its own release',
      () async {
        final baseUrl = fixture.baseUrl;
        final noPending = await _call(
          observer,
          baseUrl,
          'dev/release',
          method: 'POST',
        );
        expect(noPending.status, HttpStatus.conflict);

        var devCompleted = false;
        final devResult = expectLater(
          _call(
            observer,
            baseUrl,
            'dev/delayed',
            headers: {_markerHeader: 'p3.4-dio'},
          ).then((reply) {
            devCompleted = true;
            return jsonDecode(reply.body);
          }),
          completion(_payload('dev', marker: true)),
        );
        final stagingResult = expectLater(
          _call(
            observer,
            baseUrl,
            'staging/delayed',
          ).then((reply) => jsonDecode(reply.body)),
          completion(_payload('staging')),
        );
        expect(
          await _waitForPending(observer, baseUrl, 'dev'),
          _counts(delayed: 1, pending: 1, marker: 1),
        );
        expect(
          await _waitForPending(observer, baseUrl, 'staging'),
          _counts(delayed: 1, pending: 1),
        );
        final duplicate = await _call(observer, baseUrl, 'dev/delayed');
        expect(duplicate.status, HttpStatus.conflict);
        expect(jsonDecode(duplicate.body), {'error': 'delay_already_pending'});
        final denied = await _call(
          observer,
          baseUrl,
          'dev/release',
          method: 'POST',
          headers: {'origin': _secondWebOrigin},
        );
        expect(denied.status, HttpStatus.forbidden);

        await _release(observer, baseUrl, 'staging');
        await stagingResult;
        expect(devCompleted, isFalse);
        expect(
          await _stats(observer, baseUrl, 'dev'),
          _counts(delayed: 1, pending: 1, marker: 1),
        );
        await _release(observer, baseUrl, 'dev');
        await devResult;
        expect(
          await _stats(observer, baseUrl, 'dev'),
          _counts(delayed: 1, marker: 1),
        );
      },
    );

    test(
      'actual VF Dio interceptor arrives and cancellation precedes release',
      () async {
        final client = VfDioHttpClient(
          interceptors: [
            InterceptorsWrapper(
              onRequest: (options, handler) {
                options.headers[_markerHeader] = 'p3.4-dio';
                handler.next(options);
              },
            ),
          ],
        );
        addTearDown(() => client.close(force: true));
        final baseUrl = fixture.baseUrl;
        final uri = baseUrl.resolve('/fixture/dev/value');
        final value = await client.request('GET', uri).timeout(_deadline);
        expect(value.statusCode, HttpStatus.ok);
        expect(value.data, _payload('dev', marker: true));

        final cancellation = VfCancellationSignal();
        final cancelled = expectLater(
          client
              .request(
                'GET',
                baseUrl.resolve('/fixture/dev/delayed'),
                cancellation: cancellation,
              )
              .timeout(_deadline),
          throwsA(
            isA<VfFailure>().having(
              (failure) => failure.code,
              'code',
              VfHttpErrorCode.cancelled,
            ),
          ),
        );
        expect(
          await _waitForPending(observer, baseUrl, 'dev'),
          _counts(value: 1, delayed: 1, pending: 1, marker: 2),
        );
        cancellation.cancel();
        await cancelled;
        expect(
          (await _stats(observer, baseUrl, 'dev'))['pendingDelayedRequests'],
          1,
        );
        await _release(observer, baseUrl, 'dev');

        final sibling = await client.request('GET', uri).timeout(_deadline);
        expect(sibling.data, _payload('dev', marker: true));
        expect(
          await _stats(observer, baseUrl, 'dev'),
          _counts(value: 2, delayed: 1, marker: 3),
        );
      },
    );

    test(
      'closing the fixture drops pending sockets and permits rebinding',
      () async {
        final baseUrl = fixture.baseUrl;
        final outstanding = expectLater(
          _call(observer, baseUrl, 'prod/delayed'),
          throwsA(anyOf(isA<SocketException>(), isA<HttpException>())),
        );
        await _waitForPending(observer, baseUrl, 'prod');
        await fixture.close();
        await outstanding;
        observer.close(force: true);
        final rebound = await FixtureServer.bind(port: baseUrl.port);
        addTearDown(rebound.close);
        final freshClient = HttpClient()..findProxy = null;
        addTearDown(() => freshClient.close(force: true));
        expect(await _stats(freshClient, rebound.baseUrl, 'prod'), _counts());
      },
    );
  });
}

Future<_Reply> _call(
  HttpClient client,
  Uri baseUrl,
  String target, {
  String method = 'GET',
  Map<String, String> headers = const {},
  String? body,
}) async {
  final request = await client
      .openUrl(method, baseUrl.resolve('/fixture/$target'))
      .timeout(_deadline);
  headers.forEach(request.headers.set);
  if (body != null) request.write(body);
  final response = await request.close().timeout(_deadline);
  final responseBody = await response
      .transform(utf8.decoder)
      .join()
      .timeout(_deadline);
  return (
    status: response.statusCode,
    headers: response.headers,
    body: responseBody,
  );
}

Future<Map<String, Object?>> _stats(
  HttpClient client,
  Uri url,
  String environment,
) async {
  final reply = await _call(client, url, '$environment/stats');
  expect(reply.status, HttpStatus.ok);
  return jsonDecode(reply.body) as Map<String, Object?>;
}

Future<Map<String, Object?>> _waitForPending(
  HttpClient client,
  Uri url,
  String environment,
) async {
  final elapsed = Stopwatch()..start();
  while (elapsed.elapsed < _deadline) {
    final stats = await _stats(client, url, environment);
    if (stats['pendingDelayedRequests'] == 1) return stats;
  }
  throw StateError('Timed out waiting for the $environment delayed request.');
}

Future<void> _release(HttpClient client, Uri url, String environment) async {
  final reply = await _call(
    client,
    url,
    '$environment/release',
    method: 'POST',
  );
  expect(reply.status, HttpStatus.ok);
  expect(jsonDecode(reply.body), {'released': true});
}

Map<String, Object> _counts({
  int value = 0,
  int delayed = 0,
  int pending = 0,
  int marker = 0,
}) => {
  'valueRequests': value,
  'delayedRequests': delayed,
  'pendingDelayedRequests': pending,
  'markerRequests': marker,
};

Map<String, Object> _payload(String environment, {bool marker = false}) => {
  'environment': environment,
  'value': '$environment-fixture-value',
  'markerReceived': marker,
};
