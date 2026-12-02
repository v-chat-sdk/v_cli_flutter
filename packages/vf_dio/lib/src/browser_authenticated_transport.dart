import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

HttpClientAdapter createBrowserAuthenticatedTransport() =>
    _BrowserAuthenticatedTransport();

/// Fetch supports redirect:error. XHR would follow redirects even when the
/// Dio request has disabled them.
final class _BrowserAuthenticatedTransport implements HttpClientAdapter {
  final _browser = BrowserClient();
  static const _maxUploadBytes = 16 * 1024 * 1024;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final abort = Completer<void>();
    var cancelled = false;
    void abortRequest() {
      if (!abort.isCompleted) abort.complete();
    }

    unawaited(
      cancelFuture?.then((_) {
        cancelled = true;
        abortRequest();
      }),
    );
    final request = http.AbortableRequest(
      options.method,
      options.uri,
      abortTrigger: abort.future,
    )..followRedirects = false;
    for (final entry in options.headers.entries) {
      final value = entry.value;
      if (value != null) request.headers[entry.key] = value.toString();
    }
    if (requestStream != null) {
      final collected = BytesBuilder(copy: false);
      await for (final chunk in requestStream) {
        if (cancelled) {
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: null,
          );
        }
        if (collected.length + chunk.length > _maxUploadBytes) {
          throw ArgumentError(
            'Authenticated browser request exceeds the upload limit.',
          );
        }
        collected.add(chunk);
      }
      request.bodyBytes = collected.takeBytes();
    }
    if (cancelled) {
      throw DioException.requestCancelled(
        requestOptions: options,
        reason: null,
      );
    }
    // Fetch exposes response headers as the first observable connection phase.
    // Dio owns the receive timeout once it starts consuming the response body.
    final connectTimeout = options.connectTimeout ?? Duration.zero;
    final timeoutIsConnection = connectTimeout > Duration.zero;
    final headerTimeout = timeoutIsConnection
        ? connectTimeout
        : options.receiveTimeout ?? Duration.zero;
    final pending = _browser.send(request);
    final response = headerTimeout == Duration.zero
        ? await pending
        : await pending.timeout(
            headerTimeout,
            onTimeout: () {
              abortRequest();
              throw timeoutIsConnection
                  ? DioException.connectionTimeout(
                      requestOptions: options,
                      timeout: headerTimeout,
                    )
                  : DioException.receiveTimeout(
                      requestOptions: options,
                      timeout: headerTimeout,
                    );
            },
          );
    return ResponseBody(
      response.stream.map(Uint8List.fromList),
      response.statusCode,
      headers: {
        for (final entry in response.headers.entries) entry.key: [entry.value],
      },
      statusMessage: response.reasonPhrase,
    );
  }

  @override
  void close({bool force = false}) => _browser.close();
}
