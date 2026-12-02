import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'browser_authenticated_transport_unavailable.dart'
    if (dart.library.js_interop) 'browser_authenticated_transport.dart';
import 'session_http_refresh.dart';

/// Checks authentication again after the client's interceptors have run.
final class VfAudienceAdapter implements HttpClientAdapter {
  VfAudienceAdapter(this._original, this._session);

  static const revisionMarker = 'vf.authenticated.revision';
  final HttpClientAdapter _original;
  final VfSessionHttpRefresh _session;
  final _browser = createBrowserAuthenticatedTransport();

  bool get observesUpload => _browser == null;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final revision = options.extra[revisionMarker];
    final authenticated =
        revision != null ||
        options.headers.keys.any((key) => key.toLowerCase() == 'authorization');
    if (!authenticated) {
      return _original.fetch(options, requestStream, cancelFuture);
    }
    final current = revision is int && _session.allows(options.uri)
        ? await _session.read()
        : null;
    if (current == null ||
        current.revision != revision ||
        options.cancelToken?.isCancelled == true ||
        !_session.owner.isOpen ||
        !_session.allows(options.uri)) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.cancel,
        message: 'Authenticated dispatch denied.',
      );
    }
    options.headers.removeWhere(
      (key, _) => key.toLowerCase() == 'authorization',
    );
    options.headers['authorization'] = 'Bearer ${current.bearer}';
    options.followRedirects = false;
    options.maxRedirects = 0;
    try {
      return await (_browser ?? _original).fetch(
        options,
        requestStream,
        cancelFuture,
      );
    } finally {
      options.headers.remove('authorization');
    }
  }

  @override
  void close({bool force = false}) {
    _browser?.close(force: force);
    _original.close(force: force);
  }
}
