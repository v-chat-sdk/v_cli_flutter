import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';

const _deadline = Duration(seconds: 5);

/// Runs the same real loopback requests against an official or community
/// provider. The factory must return a fresh client using its default portable
/// HTTP behavior and bind it to the supplied owner signal.
Future<void> verifyVfHttpClientConformance({
  required VfHttpClient Function(VfCancellationSignal owner) createClient,
  required FutureOr<void> Function(VfHttpClient client) disposeClient,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final started = {'/caller': Completer<void>(), '/owner': Completer<void>()};
  final release = Completer<void>();
  final origin = Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
  var requests = 0;
  var skippedRequests = 0;
  Future<void> handle(HttpRequest request) async {
    requests++;
    final response = request.response;
    final path = request.uri.path;
    if (started[path] case final barrier?) {
      barrier.complete();
      await release.future;
    }
    switch (path) {
      case '/echo':
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        response.headers.contentType = ContentType.json;
        response.headers.add('x-vf-contract', 'echo');
        response.write(
          jsonEncode({
            'method': request.method,
            'header': request.headers.value('x-vf-input'),
            'body': body,
          }),
        );
      case '/not-dispatched':
        skippedRequests++;
      case '/unauthorized':
        response.statusCode = 401;
      case '/server-error':
        response.statusCode = 500;
        response.headers.contentType = ContentType.json;
        response.write('invalid-json');
      case '/malformed':
        response.headers.contentType = ContentType.json;
        response.write('invalid-json');
      default:
        response.headers.contentType = ContentType(
          'text',
          'plain',
          charset: 'utf-8',
        );
        response.write('VF ✓');
    }
    try {
      await response.close();
    } on HttpException {
      if (!started.containsKey(path)) rethrow;
    } on SocketException {
      if (!started.containsKey(path)) rethrow;
    }
  }

  final subscription = server.listen(handle);
  VfHttpClient? client;
  try {
    final owner = VfCancellationSignal();
    final liveClient = client = createClient(owner);

    final reply = await liveClient
        .request(
          ' post ',
          origin.resolve('/echo'),
          headers: {
            'Content-Type': 'application/json',
            'X-VF-Input': 'portable',
          },
          body: {'message': 'hello'},
        )
        .timeout(_deadline);
    final data = reply.data;
    _require(
      reply.statusCode == 200 &&
          (reply.headers['x-vf-contract']?.contains('echo') ?? false) &&
          data is Map &&
          data['method'] == 'POST' &&
          data['header'] == 'portable' &&
          (data['body'] as Map?)?['message'] == 'hello',
      'JSON request, response, status, and headers',
    );
    final text = await liveClient
        .request('GET', origin.resolve('/'))
        .timeout(_deadline);
    _require(text.data == 'VF ✓', 'UTF-8 text response');
    await _expectFailure(
      liveClient.request('G ET', origin.resolve('/not-dispatched')),
      VfHttpErrorCode.invalidRequest,
    );
    await _expectFailure(
      liveClient.request(
        'GET',
        origin.resolve('/not-dispatched'),
        cancellation: VfCancellationSignal()..cancel(),
      ),
      VfHttpErrorCode.cancelled,
    );
    _require(requests == 2, 'invalid and pre-cancelled requests stay local');

    await _expectFailure(
      liveClient.request('GET', origin.resolve('/unauthorized?value=private')),
      VfHttpErrorCode.unauthorized,
      status: 401,
      origin: origin,
    );
    await _expectFailure(
      liveClient.request('GET', origin.resolve('/server-error')),
      VfHttpErrorCode.serverError,
      status: 500,
      origin: origin,
    );
    await _expectFailure(
      liveClient.request('GET', origin.resolve('/malformed')),
      VfHttpErrorCode.decodeError,
      status: 200,
      origin: origin,
    );

    final signal = VfCancellationSignal();
    final callerResult = _expectFailure(
      liveClient.request(
        'GET',
        origin.resolve('/caller'),
        cancellation: signal,
      ),
      VfHttpErrorCode.cancelled,
    );
    await started['/caller']!.future.timeout(_deadline);
    signal.cancel();
    await callerResult;
    final sibling = await liveClient
        .request('GET', origin.resolve('/'))
        .timeout(_deadline);
    _require(
      sibling.statusCode == 200,
      'caller cancellation preserves sibling work',
    );

    final ownerResult = _expectFailure(
      liveClient.request('GET', origin.resolve('/owner')),
      VfHttpErrorCode.cancelled,
    );
    await started['/owner']!.future.timeout(_deadline);
    owner.cancel();
    await ownerResult;
    await _expectFailure(
      liveClient.request('GET', origin.resolve('/not-dispatched')),
      VfHttpErrorCode.cancelled,
    );
    release.complete();
    _require(skippedRequests == 0, 'retired owner cannot dispatch');
  } finally {
    if (!release.isCompleted) release.complete();
    try {
      if (client != null) await disposeClient(client);
    } finally {
      await server.close(force: true);
      await subscription.cancel();
    }
  }
}

Future<void> _expectFailure(
  Future<VfHttpResponse> result,
  String code, {
  int? status,
  Uri? origin,
}) async {
  try {
    await result.timeout(_deadline);
  } on VfFailure catch (failure) {
    _require(failure.code == code, 'failure ${failure.code} should be $code');
    if (status != null) {
      _require(
        failure.context['statusCode'] == status,
        'safe HTTP status $status',
      );
    }
    if (origin != null) {
      _require(
        failure.context['target'] == vfHttpDiagnosticOrigin(origin),
        'redacted destination',
      );
    }
    return;
  }
  throw AssertionError('VF HTTP conformance expected $code.');
}

void _require(bool condition, String behavior) {
  if (!condition) {
    throw AssertionError('VF HTTP conformance failed: $behavior.');
  }
}
