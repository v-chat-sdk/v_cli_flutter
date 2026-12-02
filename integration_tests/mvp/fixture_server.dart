import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _defaultPort = 8787;
const _markerHeader = 'x-vf-fixture-marker';
const _markerValue = 'p3.4-dio';
const _originHeader = 'origin';
const _environments = {'dev', 'staging', 'prod'};
const _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};
const _usage =
    'Usage: dart run integration_tests/mvp/fixture_server.dart '
    '[--port 8787] [--origin http://127.0.0.1:<web-port>]...';

enum _Route { value, delayed, stats, release }

final _routes = _Route.values.asNameMap();

typedef _Counts = ({int value, int delayed, int marker});
const _emptyCounts = (value: 0, delayed: 0, marker: 0);

Future<void> main(List<String> arguments) async {
  if (arguments.length == 1 && arguments.single == '--help') {
    stdout.writeln(_usage);
    return;
  }

  var port = _defaultPort;
  try {
    final options = _parseOptions(arguments);
    port = options.port;
    final fixture = await FixtureServer.bind(
      port: port,
      origins: options.origins,
    );
    stdout.writeln('VF_FIXTURE_URL=${fixture.baseUrl}');
  } on FormatException catch (error) {
    stderr.writeln('${error.message}\n$_usage');
    exitCode = 64;
  } on SocketException catch (error) {
    stderr.writeln('Cannot listen on 127.0.0.1:$port: ${error.message}');
    exitCode = 1;
  }
}

({int port, List<String> origins}) _parseOptions(List<String> arguments) {
  int? port;
  final origins = <String>[];
  for (var index = 0; index < arguments.length; index += 2) {
    final option = arguments[index];
    if (option != '--port' && option != '--origin') {
      throw const FormatException('Unknown fixture option.');
    }
    if (index + 1 == arguments.length ||
        arguments[index + 1].startsWith('--')) {
      throw FormatException('$option requires a value.');
    }
    final value = arguments[index + 1];
    if (option == '--origin') {
      origins.add(value);
      continue;
    }
    if (port != null) throw const FormatException('Use --port only once.');
    port = RegExp(r'^[0-9]+$').hasMatch(value) ? int.tryParse(value) : null;
    if (port == null) throw const FormatException('Invalid port. Use 0–65535.');
  }
  return (port: port ?? _defaultPort, origins: origins);
}

String _validateOrigin(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      !_loopbackHosts.contains(uri.host) ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.origin != value) {
    throw const FormatException(
      'Expected an exact HTTP(S) loopback origin, such as http://127.0.0.1:9090.',
    );
  }
  return value;
}

/// Host-only HTTP fixture for the P3.4 generated-app acceptance flow.
///
/// Routes are `/fixture/<dev|staging|prod>/<value|delayed|stats|release>`.
/// `value`, `delayed`, and `stats` accept GET. `release` accepts an empty POST.
/// A pending delay occupies its environment's slot until release or server
/// closure, including when the requester disconnects before release.
final class FixtureServer {
  FixtureServer._(this._server, this._origins);

  static Future<FixtureServer> bind({
    int port = _defaultPort,
    Iterable<String> origins = const [],
  }) async {
    if (port < 0 || port > 65535) {
      throw const FormatException('Invalid port. Use 0–65535.');
    }
    final allowedOrigins = origins.map(_validateOrigin).toSet();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final fixture = FixtureServer._(server, allowedOrigins);
    server.listen((request) => unawaited(fixture._handle(request)));
    return fixture;
  }

  final HttpServer _server;
  final Set<String> _origins;
  final _counts = <String, _Counts>{};
  final _pending = <String, Completer<bool>>{};
  Future<void>? _closing;

  Uri get baseUrl => Uri(scheme: 'http', host: '127.0.0.1', port: _server.port);

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    final closed = _server.close(force: true);
    for (final gate in _pending.values) {
      gate.complete(false);
    }
    _pending.clear();
    await closed;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      await _route(request);
    } on SocketException {
      // A consumer can disconnect while waiting for a delayed response.
    } on HttpException {
      // The connection can close between release and response delivery.
    }
  }

  Future<void> _route(HttpRequest request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set(HttpHeaders.varyHeader, 'Origin');
    if (!_loopbackHosts.contains(request.headers.host?.toLowerCase())) {
      return _error(response, HttpStatus.forbidden, 'host_not_allowed');
    }

    final origins = request.headers[_originHeader];
    final origin = _singleHeader(request.headers, _originHeader);
    if (origins != null && !_origins.contains(origin)) {
      return _error(response, HttpStatus.forbidden, 'origin_not_allowed');
    }
    if (origin != null) {
      response.headers.set(HttpHeaders.accessControlAllowOriginHeader, origin);
    }

    if (request.contentLength > 0 || request.headers.chunkedTransferEncoding) {
      response.persistentConnection = false;
      return _error(
        response,
        HttpStatus.requestEntityTooLarge,
        'body_not_allowed',
      );
    }
    final uri = request.uri;
    if (uri.path.length + uri.query.length > 128) {
      return _error(response, HttpStatus.requestUriTooLong, 'target_too_long');
    }
    if (uri.hasAuthority || uri.hasQuery || uri.hasFragment) {
      return _error(response, HttpStatus.badRequest, 'invalid_target');
    }
    final segments = uri.pathSegments;
    if (segments.length != 3 ||
        segments[0] != 'fixture' ||
        !_environments.contains(segments[1])) {
      return _error(response, HttpStatus.notFound, 'unknown_route');
    }
    final environment = segments[1];
    final route = _routes[segments[2]];
    if (route == null) {
      return _error(response, HttpStatus.notFound, 'unknown_route');
    }
    final method = route == _Route.release ? 'POST' : 'GET';
    if (request.method == 'OPTIONS') {
      return _preflight(request, origin: origin, method: method);
    }
    if (request.method != method) {
      response.headers.set(HttpHeaders.allowHeader, '$method, OPTIONS');
      return _error(
        response,
        HttpStatus.methodNotAllowed,
        'method_not_allowed',
      );
    }

    final counts = _counts[environment] ?? _emptyCounts;
    switch (route) {
      case _Route.release:
        final gate = _pending.remove(environment);
        if (gate == null) {
          return _error(response, HttpStatus.conflict, 'no_pending_delay');
        }
        gate.complete(true);
        return _json(response, HttpStatus.ok, {'released': true});
      case _Route.stats:
        return _json(response, HttpStatus.ok, {
          'valueRequests': counts.value,
          'delayedRequests': counts.delayed,
          'pendingDelayedRequests': _pending.containsKey(environment) ? 1 : 0,
          'markerRequests': counts.marker,
        });
      case _Route.value:
      case _Route.delayed:
        final delayed = route == _Route.delayed;
        if (delayed && _pending.containsKey(environment)) {
          return _error(response, HttpStatus.conflict, 'delay_already_pending');
        }
        final markerReceived =
            _singleHeader(request.headers, _markerHeader) == _markerValue;
        _counts[environment] = (
          value: counts.value + (delayed ? 0 : 1),
          delayed: counts.delayed + (delayed ? 1 : 0),
          marker: counts.marker + (markerReceived ? 1 : 0),
        );
        if (delayed) {
          final gate = Completer<bool>();
          _pending[environment] = gate;
          if (!await gate.future) return;
        }
        return _json(response, HttpStatus.ok, {
          'environment': environment,
          'value': '$environment-fixture-value',
          'markerReceived': markerReceived,
        });
    }
  }
}

String? _singleHeader(HttpHeaders headers, String name) {
  final values = headers[name];
  return values != null && values.length == 1 ? values.single : null;
}

Future<void> _preflight(
  HttpRequest request, {
  required String? origin,
  required String method,
}) async {
  final response = request.response;
  response.headers.set(
    HttpHeaders.varyHeader,
    'Origin, Access-Control-Request-Method, Access-Control-Request-Headers',
  );
  final requestedMethod = _singleHeader(
    request.headers,
    HttpHeaders.accessControlRequestMethodHeader,
  );
  const headersName = HttpHeaders.accessControlRequestHeadersHeader;
  final requestedHeaders = request.headers[headersName];
  if (origin == null ||
      requestedMethod != method ||
      (requestedHeaders != null &&
          _singleHeader(request.headers, headersName)?.toLowerCase() !=
              _markerHeader)) {
    return _error(response, HttpStatus.forbidden, 'preflight_not_allowed');
  }
  response.headers.set(HttpHeaders.accessControlAllowMethodsHeader, method);
  if (requestedHeaders != null) {
    response.headers.set(
      HttpHeaders.accessControlAllowHeadersHeader,
      _markerHeader,
    );
  }
  response.statusCode = HttpStatus.noContent;
  await response.close();
}

Future<void> _error(HttpResponse response, int status, String code) =>
    _json(response, status, {'error': code});

Future<void> _json(
  HttpResponse response,
  int status,
  Map<String, Object> body,
) async {
  final bytes = utf8.encode(jsonEncode(body));
  response.statusCode = status;
  response.headers.contentType = ContentType.json;
  response.contentLength = bytes.length;
  response.add(bytes);
  await response.close();
}
