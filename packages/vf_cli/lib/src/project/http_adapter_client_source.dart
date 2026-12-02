// The scaffold embeds the tested compatibility_tests/reference_http client.
// Keep this literal in sync with that reference source.
const packageHttpAdapterClientSource = r'''
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:vf_contracts/vf_contracts.dart';

/// A portable VF client built on Dart's package:http.
final class PackageHttpVfClient implements VfHttpClient {
  PackageHttpVfClient({
    http.Client? client,
    bool ownsClient = false,
    this._baseUri,
    this._ownerCancellation,
    this._diagnostics,
    this._moduleId,
    this._timeout,
    this._tracePolicy,
    this._traceEmitter = const VfEventEmitter.noop(),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null || ownsClient;

  final http.Client _client;
  final bool _ownsClient;
  final Uri? _baseUri;
  final VfCancellationSignal? _ownerCancellation;
  final VfDiagnosticWriter? _diagnostics;
  final String? _moduleId;
  final Duration? _timeout;
  final VfHttpTracePolicy? _tracePolicy;
  final VfEventEmitter _traceEmitter;
  final _active = <Completer<void>>{};
  final _activePreviews = <Future<void> Function()>{};
  bool _closed = false;
  int _nextRequest = 0;

  @override
  Future<VfHttpResponse> request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    VfCancellationSignal? cancellation,
  }) async {
    final normalized = vfNormalizeHttpMethod(method);
    final destination = _baseUri?.resolveUri(uri) ?? uri;
    final target = vfHttpDiagnosticOrigin(destination);
    VfFailure failure(String code, String message, {int? status}) => VfFailure(
      code: code,
      operation: 'http.request',
      message: message,
      context: {
        'method': normalized ?? '[invalid]',
        'target': target,
        'statusCode': ?status,
      },
    );
    if (normalized == null ||
        (destination.scheme != 'http' && destination.scheme != 'https') ||
        destination.host.isEmpty) {
      throw failure(
        VfHttpErrorCode.invalidRequest,
        'Invalid HTTP method or URI.',
      );
    }
    if (_closed) {
      throw failure(VfHttpErrorCode.scopeClosed, 'The HTTP client is closed.');
    }
    bool isCancelled() =>
        _closed ||
        _ownerCancellation?.isCancelled == true ||
        cancellation?.isCancelled == true;
    VfFailure cancelled() =>
        failure(VfHttpErrorCode.cancelled, 'HTTP request was cancelled.');
    if (isCancelled()) throw cancelled();

    final abort = Completer<void>();
    void cancel() {
      if (!abort.isCompleted) abort.complete();
    }

    final signals = {?_ownerCancellation, ?cancellation};
    final listeners = signals.map((signal) => signal.onCancel(cancel)).toList();
    _active.add(abort);
    final start = Stopwatch()..start();
    final event = {
      'requestId': '${++_nextRequest}',
      'method': normalized,
      'target': target,
    };
    _record('http_request_started', 'debug', event);
    try {
      final wire = http.AbortableRequest(
        normalized,
        destination,
        abortTrigger: abort.future,
      )..headers.addAll(headers);
      try {
        _writeBody(wire, body);
      } on JsonUnsupportedObjectError {
        throw failure(
          VfHttpErrorCode.invalidRequest,
          'Invalid JSON request body.',
        );
      } on ArgumentError {
        throw failure(
          VfHttpErrorCode.invalidRequest,
          'Unsupported HTTP request body.',
        );
      }
      final traceFields =
          _tracePolicy == null ||
              !(_requestTraceEnabled || _responseTraceEnabled)
          ? null
          : <String, Object?>{
              'adapter': ?_moduleId,
              'requestId': event['requestId'],
              'method': normalized,
            };
      if (traceFields != null) _traceRequest(wire, traceFields);
      final delivery = Future.any([
        _send(wire, failure, traceFields, () => abort.isCompleted),
        abort.future.then<VfHttpResponse>((_) => throw cancelled()),
      ]);
      final timeout = _timeout;
      final result = timeout == null
          ? await delivery
          : await delivery.timeout(
              timeout,
              onTimeout: () {
                cancel();
                throw TimeoutException('HTTP request timed out.');
              },
            );
      if (isCancelled()) throw cancelled();
      _record('http_request_completed', 'debug', {
        ...event,
        'statusCode': result.statusCode,
        'durationMs': start.elapsedMilliseconds,
      });
      return result;
    } catch (error) {
      final mapped = isCancelled() || error is http.RequestAbortedException
          ? cancelled()
          : switch (error) {
              VfFailure() => error,
              TimeoutException() => failure(
                VfHttpErrorCode.timeout,
                'HTTP request timed out.',
              ),
              http.ClientException() => failure(
                VfHttpErrorCode.connectionError,
                'HTTP network connection failed.',
              ),
              _ => failure(
                VfHttpErrorCode.transportError,
                'HTTP transport failed.',
              ),
            };
      final wasCancelled = mapped.code == VfHttpErrorCode.cancelled;
      _record(
        wasCancelled ? 'http_request_cancelled' : 'http_request_failed',
        wasCancelled ? 'debug' : 'warning',
        {
          ...event,
          'errorCode': mapped.code,
          'statusCode': ?mapped.context['statusCode'],
          'durationMs': start.elapsedMilliseconds,
        },
      );
      throw mapped;
    } finally {
      _active.remove(abort);
      for (final listener in listeners) {
        unawaited(listener.cancel());
      }
    }
  }

  Future<VfHttpResponse> _send(
    http.AbortableRequest request,
    VfFailure Function(String code, String message, {int? status}) failure,
    Map<String, Object?>? traceFields,
    bool Function() isAborted,
  ) async {
    final response = await _client.send(request);
    final status = response.statusCode;
    if (status < 200 || status >= 300) {
      final trace =
          traceFields != null &&
          !_closed &&
          !isAborted() &&
          _ownerCancellation?.isCancelled != true &&
          _responseTraceEnabled;
      if (trace &&
          _tracePolicy!.canPreviewBody(
            response.contentLength,
            response.headers['content-type'],
          ) &&
          _activePreviews.length < VfHttpTracePolicy.maxFields) {
        _captureRejectedResponse(response, traceFields);
      } else {
        if (trace) _traceResponse(response, traceFields, null);
        // Release the unread error body without waiting for it.
        unawaited(
          response.stream.listen(null).cancel().catchError((Object _) {}),
        );
      }
      throw failure(
        VfHttpErrorCode.forStatus(status),
        'HTTP request failed with status $status.',
        status: status,
      );
    }
    final bytes = await response.stream.toBytes();
    if (traceFields != null && !isAborted()) {
      _traceResponse(response, traceFields, bytes);
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    Object? data = text;
    if (_isJson(response.headers['content-type'])) {
      try {
        data = text.isEmpty ? null : jsonDecode(text);
      } on FormatException {
        throw failure(
          VfHttpErrorCode.decodeError,
          'HTTP response body could not be decoded.',
          status: status,
        );
      }
    }
    return (
      statusCode: status,
      data: data,
      headers: Map<String, List<String>>.unmodifiable({
        for (final entry in response.headersSplitValues.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      }),
    );
  }

  bool get _requestTraceEnabled => _traceEmitter.isEnabledFor(
    'http',
    VfHttpTracePolicy.requestEvent,
    VfLogLevel.debug,
  );

  bool get _responseTraceEnabled => _traceEmitter.isEnabledFor(
    'http',
    VfHttpTracePolicy.responseEvent,
    VfLogLevel.debug,
  );

  void _traceRequest(http.AbortableRequest request, Map<String, Object?> data) {
    _traceEmitter.emit(
      category: 'http',
      event: VfHttpTracePolicy.requestEvent,
      level: VfLogLevel.debug,
      data: () {
        final policy = _tracePolicy!;
        final bytes = request.bodyBytes;
        final contentType = request.headers['content-type'];
        return {
          ...data,
          'pathSegments': policy.pathPreview(request.url),
          'parameters': policy.parameterPreview(request.url),
          'requestType': VfHttpTracePolicy.mediaType(contentType),
          'requestBytes': bytes.length,
          'requestFields': policy.bodyPreview(bytes, contentType),
          'truncated':
              bytes.length > VfHttpTracePolicy.maxBodyBytes ||
              request.url.path.length > 2048 ||
              request.url.query.length > 2048,
        };
      },
    );
  }

  void _traceResponse(
    http.StreamedResponse response,
    Map<String, Object?> data,
    List<int>? bytes,
  ) {
    if (_closed || _ownerCancellation?.isCancelled == true) return;
    _traceEmitter.emit(
      category: 'http',
      event: VfHttpTracePolicy.responseEvent,
      level: VfLogLevel.debug,
      data: () {
        final contentType = response.headers['content-type'];
        return {
          ...data,
          'statusCode': response.statusCode,
          'responseType': VfHttpTracePolicy.mediaType(contentType),
          'responseBytes': ?(bytes?.length ?? response.contentLength),
          'responseFields': bytes == null
              ? const []
              : _tracePolicy!.bodyPreview(bytes, contentType),
          'truncated':
              bytes == null || bytes.length > VfHttpTracePolicy.maxBodyBytes,
        };
      },
    );
  }

  void _captureRejectedResponse(
    http.StreamedResponse response,
    Map<String, Object?> data,
  ) {
    final stream = StreamIterator(response.stream);
    Future<void> stop() async {
      try {
        await stream.cancel();
      } on Object {
        // Preview cleanup cannot replace the known HTTP failure.
      }
    }

    _activePreviews.add(stop);
    unawaited(() async {
      try {
        final bytes = await _readPreview(stream)
            .timeout(const Duration(milliseconds: 100));
        _traceResponse(response, data, bytes);
      } on Object {
        _traceResponse(response, data, null);
      } finally {
        _activePreviews.remove(stop);
        unawaited(stop());
      }
    }());
  }

  static void _writeBody(http.AbortableRequest request, Object? body) {
    switch (body) {
      case null:
        return;
      case String():
        request.bodyBytes = utf8.encode(body);
      case Uint8List():
        request.bodyBytes = body;
      default:
        if (!_isJson(request.headers['content-type'])) {
          throw ArgumentError('Use a JSON Content-Type for a structured body.');
        }
        request.bodyBytes = utf8.encode(jsonEncode(body));
    }
  }

  static bool _isJson(String? contentType) {
    final mime = contentType?.split(';').first.trim().toLowerCase();
    return mime == 'application/json' ||
        mime == 'text/json' ||
        (mime != null && mime.contains('/') && mime.endsWith('+json'));
  }

  void _record(String operation, String severity, Map<String, Object?> data) {
    try {
      _diagnostics?.record(
        category: 'http',
        severity: severity,
        operation: operation,
        moduleId: _moduleId,
        data: data,
      );
    } catch (_) {
      // Diagnostics must not affect delivery or cancellation.
    }
  }

  /// Settles pending calls and closes a transport created by this adapter.
  /// An injected transport is borrowed unless explicitly transferred.
  void close() {
    if (_closed) return;
    _closed = true;
    for (final abort in _active) {
      if (!abort.isCompleted) abort.complete();
    }
    for (final stop in _activePreviews) {
      unawaited(stop());
    }
    if (_ownsClient) _client.close();
  }
}

Future<List<int>?> _readPreview(StreamIterator<List<int>> stream) async {
  final bytes = BytesBuilder();
  for (var chunks = 0; chunks < 64; chunks++) {
    if (!await stream.moveNext()) return bytes.takeBytes();
    final chunk = stream.current;
    if (bytes.length + chunk.length > VfHttpTracePolicy.maxBodyBytes) break;
    bytes.add(chunk);
  }
  return null;
}
''';
