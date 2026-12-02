import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_dio/vf_dio.dart';

final class _Authority implements VfHttpCredentialAuthority {
  final refreshing = Completer<void>();
  final release = Completer<void>();
  var calls = 0;
  var revision = 1;

  @override
  Future<VfHttpCredential?> read(VfSessionAdmission owner) async =>
      owner.isOpen ? (revision: revision, bearer: 'fixture-v$revision') : null;

  @override
  Future<VfHttpRefreshResult> refresh(
    VfSessionAdmission owner, {
    required int rejectedRevision,
  }) async {
    calls++;
    refreshing.complete();
    await release.future;
    if (!owner.isOpen) return VfHttpRefreshResult.invalidSession;
    expect(revision, rejectedRevision);
    revision++;
    return VfHttpRefreshResult.replaced;
  }
}

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions, Stream<Uint8List>?)
  respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => respond(options, requestStream);

  @override
  void close({bool force = false}) {}
}

VfSessionAdmission _owner() => VfSessionAdmission(
  const VfGenerationId.forWriter((
    store: (appId: 'fixture', environmentId: 'dev'),
    epoch: 1,
  ), 'fixture-generation'),
  VfCancellationSignal(),
);

void main() {
  final origin = Uri.parse('https://api.example.test');
  final policy = VfHttpAuthPolicy(
    classify: (_) => VfHttpAuthRejection.rejectedBeforeExecution,
  );

  test(
    'configured session HTTP satisfies an explicit runtime requirement',
    () async {
      final session = VfSessionHttpRefresh(
        owner: _owner(),
        authority: _Authority(),
        audience: origin,
      );
      final runtime = await VfRuntime.start(
        target: 'macos',
        modules: [
          VfHttpModule.declare(
            baseUri: origin,
            session: session,
            authPolicy: policy,
          ),
        ],
        requiredCapabilities: {vfHttpSessionCapability},
      );
      addTearDown(runtime.close);
      expect(
        await runtime.require(vfHttpSessionCapability),
        same(await runtime.require(vfHttpCapability)),
      );
    },
  );

  test(
    'named clients share one refresh and only cancel the retiring waiter',
    () async {
      final authority = _Authority();
      final session = VfSessionHttpRefresh(
        owner: _owner(),
        authority: authority,
        audience: origin,
      );
      final observed = <String>[];
      final adapter = _Adapter((options, _) async {
        expect(options.followRedirects, isFalse);
        final bearer = options.headers['authorization'] as String;
        observed.add(bearer);
        return ResponseBody.fromString(
          'fixture',
          bearer.endsWith('v1') ? 401 : 200,
        );
      });
      VfDioHttpClient client() {
        final selected = VfDioHttpClient.withAdapter(
          adapter: adapter,
          session: session,
          authPolicy: policy,
        );
        addTearDown(selected.close);
        return selected;
      }

      final cancel = VfCancellationSignal();
      final first = client().request(
        'GET',
        origin.resolve('/first'),
        cancellation: cancel,
      );
      final cancelled = expectLater(
        first,
        throwsA(
          isA<VfFailure>().having((e) => e.code, 'code', 'http_cancelled'),
        ),
      );
      final second = client().request('GET', origin.resolve('/second'));
      await authority.refreshing.future;
      cancel.cancel();
      await cancelled;
      authority.release.complete();
      expect((await second).statusCode, 200);
      expect(authority.calls, 1);
      expect(observed, [
        'Bearer fixture-v1',
        'Bearer fixture-v1',
        'Bearer fixture-v2',
      ]);
    },
  );

  for (final withFactory in [true, false]) {
    test(
      withFactory
          ? 'eligible multipart replay sends a fresh readable form'
          : 'multipart auth rejection without a body factory sends only once',
      () async {
        final authority = _Authority()..release.complete();
        final session = VfSessionHttpRefresh(
          owner: _owner(),
          authority: authority,
          audience: origin,
        );
        FormData newForm(String payload) => FormData.fromMap({
          'title': 'fixture',
          'attachment': MultipartFile.fromString(
            payload,
            filename: 'fixture.txt',
          ),
        });

        final initial = newForm('first readable part');
        final forms = <FormData>[initial];
        final bearers = <Object?>[];
        final payloads = <String>[];
        final adapter = _Adapter((options, bytes) async {
          final index = payloads.length;
          final form = forms[index];
          final payload = utf8.decode(
            await bytes!.expand((chunk) => chunk).toList(),
          );
          expect(options.data, same(form));
          expect(
            options.headers['content-type'],
            'multipart/form-data; boundary=${form.boundary}',
          );
          expect(payload, contains('name="title"\r\n\r\nfixture'));
          expect(
            payload,
            contains('name="attachment"; filename="fixture.txt"'),
          );
          expect(payload, endsWith('--${form.boundary}--\r\n'));
          payloads.add(payload);
          bearers.add(options.headers['authorization']);
          return ResponseBody.fromString('fixture', index == 0 ? 401 : 200);
        });
        final client = VfDioHttpClient.withAdapter(
          adapter: adapter,
          session: session,
          authPolicy: policy,
        );
        addTearDown(client.close);

        final result = client.request(
          'POST',
          origin.resolve('/upload'),
          body: initial,
          replayBody: withFactory
              ? () {
                  final replay = newForm('second readable part');
                  forms.add(replay);
                  return replay;
                }
              : null,
        );
        if (withFactory) {
          expect((await result).statusCode, 200);
          expect(bearers, ['Bearer fixture-v1', 'Bearer fixture-v2']);
          expect(payloads, hasLength(2));
          expect(forms, hasLength(2));
          expect(forms.last, isNot(same(initial)));
          expect(
            forms.last.files.single.value,
            isNot(same(initial.files.single.value)),
          );
          expect(payloads.last, contains('second readable part'));
          expect(payloads.last, isNot(contains('first readable part')));
        } else {
          await expectLater(
            result,
            throwsA(
              isA<VfFailure>().having(
                (failure) => failure.code,
                'code',
                VfHttpErrorCode.unauthorized,
              ),
            ),
          );
          expect(forms, hasLength(1));
          expect(bearers, ['Bearer fixture-v1']);
          expect(payloads, hasLength(1));
        }
        expect(payloads.first, contains('first readable part'));
        expect(authority.calls, 1);
      },
    );
  }

  test(
    'denies cross-origin requests and treats redirects as failed attempts',
    () async {
      final authority = _Authority();
      final session = VfSessionHttpRefresh(
        owner: _owner(),
        authority: authority,
        audience: origin,
      );
      var requests = 0;
      final client = VfDioHttpClient.withAdapter(
        adapter: _Adapter((options, _) async {
          requests++;
          expect(options.followRedirects, isFalse);
          return ResponseBody.fromString(
            '',
            307,
            headers: {
              'location': ['https://redirect.example.test/'],
            },
          );
        }),
        session: session,
        authPolicy: policy,
      );
      addTearDown(client.close);
      await expectLater(
        client.request('GET', Uri.parse('https://other.example.test')),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            'http_auth_dispatch_denied',
          ),
        ),
      );
      await expectLater(
        client.request('GET', origin),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.context['deliveryCertainty'],
            'certainty',
            'potentiallyDelivered',
          ),
        ),
      );
      expect(requests, 1);
      expect(authority.calls, 0);
    },
  );

  test(
    'owner retirement fences refresh and suppresses stale responses',
    () async {
      final authority = _Authority();
      final owner = _owner();
      final session = VfSessionHttpRefresh(
        owner: owner,
        authority: authority,
        audience: origin,
      );
      var requests = 0;
      final client = VfDioHttpClient.withAdapter(
        adapter: _Adapter((_, _) async {
          requests++;
          return ResponseBody.fromString('expired fixture', 401);
        }),
        session: session,
        authPolicy: policy,
      );
      addTearDown(client.close);
      final result = client.request('GET', origin);
      final cancelled = expectLater(result, throwsA(isA<VfFailure>()));
      await authority.refreshing.future;
      owner.cancellation.cancel();
      await cancelled;
      authority.release.complete();
      await Future<void>.delayed(Duration.zero);
      expect(authority.revision, 1);
      expect(requests, 1);
    },
  );
}
