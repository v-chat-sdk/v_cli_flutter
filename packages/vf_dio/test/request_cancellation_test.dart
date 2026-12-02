import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_dio/vf_dio.dart';

final class _ControlledRequest {
  _ControlledRequest(this.options, this.cancelFuture);

  final RequestOptions options;
  final Future<void>? cancelFuture;
  final Completer<ResponseBody> response = Completer<ResponseBody>();
  bool sawCancelSignal = false;
}

final class _ControlledAdapter implements HttpClientAdapter {
  final List<_ControlledRequest> requests = <_ControlledRequest>[];
  final List<({int count, Completer<void> completer})> _waiters =
      <({int count, Completer<void> completer})>[];
  bool isClosed = false;

  Future<void> waitForRequests(int count) {
    if (requests.length >= count) return Future<void>.value();
    final completer = Completer<void>();
    _waiters.add((count: count, completer: completer));
    return completer.future;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final controlled = _ControlledRequest(options, cancelFuture);
    unawaited(
      cancelFuture?.then<void>((_) {
        controlled.sawCancelSignal = true;
      }),
    );
    requests.add(controlled);
    _waiters.removeWhere((waiter) {
      if (requests.length < waiter.count) return false;
      if (!waiter.completer.isCompleted) waiter.completer.complete();
      return true;
    });
    return controlled.response.future;
  }

  @override
  void close({bool force = false}) {
    isClosed = true;
  }
}

final class _RecordingDiagnostics implements VfDiagnosticWriter {
  final List<String> operations = <String>[];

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
  }
}

void main() {
  group('VfDioHttpClient cancellation and ownership', () {
    test('rejects pre-cancelled request and owner signals without calling transport', () async {
      final adapter = _ControlledAdapter();
      final client = VfDioHttpClient.withAdapter(adapter: adapter);
      final requestSignal = VfCancellationSignal()..cancel();
      await expectLater(
        client.request(
          'GET',
          Uri.parse('https://api.example.com/v1/pre-request'),
          cancellation: requestSignal,
        ),
        throwsA(
          isA<VfFailure>()
              .having((f) => f.code, 'code', VfHttpErrorCode.cancelled)
              .having(
                (f) => f.context['reason'],
                'reason',
                'request_cancelled',
              ),
        ),
      );
      expect(adapter.requests, isEmpty);
      client.close();

      final ownerSignal = VfCancellationSignal()..cancel();
      final ownedAdapter = _ControlledAdapter();
      final ownedClient = VfDioHttpClient.withAdapter(
        adapter: ownedAdapter,
        ownerCancellation: ownerSignal,
      );
      await expectLater(
        ownedClient.request(
          'GET',
          Uri.parse('https://api.example.com/v1/pre-owner'),
        ),
        throwsA(
          isA<VfFailure>()
              .having((f) => f.code, 'code', VfHttpErrorCode.cancelled)
              .having((f) => f.context['reason'], 'reason', 'owner_cancelled'),
        ),
      );
      expect(ownedAdapter.requests, isEmpty);
      ownedClient.close();
    });

    test(
      'fences new requests after owner scope closure or explicit client close',
      () async {
        final runtime = await VfRuntime.start();
        final routeScope = runtime.root.openChild();
        final adapter = _ControlledAdapter();
        final client = VfDioHttpClient.withAdapter(
          adapter: adapter,
          scope: routeScope,
        );
        await routeScope.close();
        expect(client.isClosed, isTrue);
        expect(adapter.isClosed, isTrue);
        await expectLater(
          client.request(
            'GET',
            Uri.parse('https://api.example.com/v1/after-scope-close'),
          ),
          throwsA(
            isA<VfFailure>()
                .having((f) => f.code, 'code', VfHttpErrorCode.scopeClosed)
                .having((f) => f.context['reason'], 'reason', 'owner_closed')
                .having((f) => f.context['scopeId'], 'scopeId', routeScope.id),
          ),
        );
        expect(adapter.requests, isEmpty);

        final directAdapter = _ControlledAdapter();
        final directClient = VfDioHttpClient.withAdapter(
          adapter: directAdapter,
        );
        directClient.close();
        await expectLater(
          directClient.request(
            'GET',
            Uri.parse('https://api.example.com/v1/after-client-close'),
          ),
          throwsA(
            isA<VfFailure>()
                .having((f) => f.code, 'code', VfHttpErrorCode.scopeClosed)
                .having((f) => f.context['reason'], 'reason', 'client_closed'),
          ),
        );
        expect(directAdapter.requests, isEmpty);
        await runtime.close();
      },
    );

    test('owner VfScope.close cancels in-flight requests without affecting sibling scopes', () async {
      final runtime = await VfRuntime.start();
      final scopeA = runtime.root.openChild();
      final scopeB = runtime.root.openChild();
      final adapterA = _ControlledAdapter();
      final adapterB = _ControlledAdapter();
      final clientA = VfDioHttpClient.withAdapter(
        adapter: adapterA,
        scope: scopeA,
      );
      final clientB = VfDioHttpClient.withAdapter(
        adapter: adapterB,
        scope: scopeB,
      );
      final futureA = clientA.request(
        'GET',
        Uri.parse('https://api.example.com/v1/a'),
      );
      final futureB = clientB.request(
        'GET',
        Uri.parse('https://api.example.com/v1/b'),
      );
      await Future.wait([
        adapterA.waitForRequests(1),
        adapterB.waitForRequests(1),
      ]);

      final expectationA = expectLater(
        futureA,
        throwsA(
          isA<VfFailure>()
              .having((f) => f.code, 'code', VfHttpErrorCode.cancelled)
              .having((f) => f.context['reason'], 'reason', 'owner_closed'),
        ),
      );
      await scopeA.close();
      await expectationA;
      expect(adapterA.requests.single.sawCancelSignal, isTrue);
      expect(adapterA.isClosed, isTrue);
      expect(adapterB.requests.single.sawCancelSignal, isFalse);
      expect(adapterB.isClosed, isFalse);

      adapterB.requests.single.response.complete(
        ResponseBody.fromString('sibling-ok', 200),
      );
      final responseB = await futureB;
      expect(responseB.statusCode, 200);
      expect(responseB.data, 'sibling-ok');
      await runtime.close();
    });

    test('singleton client isolates per-request route scope cancellation and request signals', () async {
      final runtime = await VfRuntime.start();
      final routeA = runtime.root.openChild();
      final routeB = runtime.root.openChild();
      final adapter = _ControlledAdapter();
      final singletonClient = VfDioHttpClient.withAdapter(
        adapter: adapter,
        scope: runtime.root,
      );
      final signalC = VfCancellationSignal();
      final futureA = singletonClient.request(
        'GET',
        Uri.parse('https://api.example.com/v1/route-a'),
        cancellation: routeA.cancellation,
      );
      final futureB = singletonClient.request(
        'GET',
        Uri.parse('https://api.example.com/v1/route-b'),
        cancellation: routeB.cancellation,
      );
      final futureC = singletonClient.request(
        'GET',
        Uri.parse('https://api.example.com/v1/request-c'),
        cancellation: signalC,
      );
      await adapter.waitForRequests(3);

      final expectationA = expectLater(
        futureA,
        throwsA(
          isA<VfFailure>()
              .having((f) => f.code, 'code', VfHttpErrorCode.cancelled)
              .having(
                (f) => f.context['reason'],
                'reason',
                'request_cancelled',
              ),
        ),
      );
      final expectationC = expectLater(
        futureC,
        throwsA(
          isA<VfFailure>()
              .having((f) => f.code, 'code', VfHttpErrorCode.cancelled)
              .having(
                (f) => f.context['reason'],
                'reason',
                'request_cancelled',
              ),
        ),
      );
      await routeA.close();
      signalC.cancel();
      await expectationA;
      await expectationC;

      expect(adapter.requests[0].sawCancelSignal, isTrue);
      expect(adapter.requests[1].sawCancelSignal, isFalse);
      expect(adapter.requests[2].sawCancelSignal, isTrue);
      expect(singletonClient.isClosed, isFalse);

      adapter.requests[1].response.complete(
        ResponseBody.fromString('route-b-ok', 200),
      );
      final responseB = await futureB;
      expect(responseB.statusCode, 200);
      expect(responseB.data, 'route-b-ok');
      await runtime.close();
    });

    test(
      'suppresses late success and late error from non-cooperative transports',
      () async {
        final uncaught = <Object>[];
        final diagnostics = _RecordingDiagnostics();
        final adapter = _ControlledAdapter();
        final done = Completer<void>();
        final work = runZonedGuarded(() async {
          try {
            final client = VfDioHttpClient.withAdapter(
              adapter: adapter,
              diagnostics: diagnostics,
            );
            final signalSuccess = VfCancellationSignal();
            final signalError = VfCancellationSignal();
            final futureLateSuccess = client.request(
              'GET',
              Uri.parse('https://api.example.com/v1/late-success'),
              cancellation: signalSuccess,
            );
            final futureLateError = client.request(
              'GET',
              Uri.parse('https://api.example.com/v1/late-error'),
              cancellation: signalError,
            );
            await adapter.waitForRequests(2);

            final expectSuccessCancelled = expectLater(
              futureLateSuccess,
              throwsA(
                isA<VfFailure>().having(
                  (f) => f.code,
                  'code',
                  VfHttpErrorCode.cancelled,
                ),
              ),
            );
            final expectErrorCancelled = expectLater(
              futureLateError,
              throwsA(
                isA<VfFailure>().having(
                  (f) => f.code,
                  'code',
                  VfHttpErrorCode.cancelled,
                ),
              ),
            );
            signalSuccess.cancel();
            signalError.cancel();
            await expectSuccessCancelled;
            await expectErrorCancelled;

            // Non-cooperative transport ignores cancelFuture and resolves/fails later.
            adapter.requests[0].response.complete(
              ResponseBody.fromString('stale-payload', 200),
            );
            adapter.requests[1].response.completeError(
              StateError('stale-transport-error'),
            );
            await Future<void>.delayed(const Duration(milliseconds: 20));
            client.close();
            done.complete();
          } catch (error, stackTrace) {
            done.completeError(error, stackTrace);
          }
        }, (error, _) => uncaught.add(error));
        unawaited(work);
        await done.future;
        expect(uncaught, isEmpty);
        expect(diagnostics.operations, [
          'http_request_started',
          'http_request_started',
          'http_request_cancelled',
          'http_request_cancelled',
        ]);
      },
    );
  });
}
