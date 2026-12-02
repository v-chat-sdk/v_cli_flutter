import 'dart:convert';

import 'flutter_launch_plan.dart';
import 'flutter_machine_event.dart';

/// Reads Flutter machine output for the single app owned by this child.
final class FlutterMachineOutput {
  FlutterMachineOutput(
    this.plan, {
    required this.writeOut,
    required this.writeError,
    this.onEvent,
    this.onRestartResponse,
  });

  final FlutterLaunchPlan plan;
  final void Function(String) writeOut;
  final void Function(String) writeError;
  final void Function(FlutterMachineEvent)? onEvent;
  final void Function(String id, bool succeeded)? onRestartResponse;

  String? _appId;
  String? _debugToken;
  bool _appStarted = false;
  bool _supportsRestart = false;

  bool get appStarted => _appStarted;

  String? get restartAppId => _appStarted && _supportsRestart ? _appId : null;

  void readLine(String raw, {bool isError = false}) {
    final line = _stripTerminalCodes(raw);
    final trimmed = line.trimLeft();
    final looksLikeFrame =
        _machineArrayPrefix.hasMatch(trimmed) ||
        trimmed.startsWith('{') ||
        trimmed.startsWith('[') && trimmed.length == 1;
    if (looksLikeFrame) {
      if (!isError) _readEnvelope(trimmed);
    } else {
      _print(line, isError: isError);
    }
  }

  void _readEnvelope(String line) {
    final Object? envelope;
    try {
      envelope = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (envelope is! List<Object?>) return;
    for (final item in envelope.whereType<Map<String, Object?>>()) {
      final event = item['event'];
      final params = item['params'];
      if (event is String && params is Map<String, Object?>) {
        _readEvent(event, params);
      } else if (!item.containsKey('event') && !item.containsKey('method')) {
        final id = item['id'];
        if (id is! String) continue;
        final result = item['result'];
        final code = result is Map<String, Object?> ? result['code'] : null;
        // Child messages, errors, and traces can contain private data.
        onRestartResponse?.call(
          id,
          !item.containsKey('error') && code is int && code == 0,
        );
      }
    }
  }

  void _readEvent(String event, Map<String, Object?> params) {
    final appId = params['appId'];
    if (event == 'app.start') {
      if (_appId == null &&
          appId is String &&
          _appIdPattern.hasMatch(appId) &&
          params['deviceId'] == plan.deviceId) {
        _appId = appId;
        _supportsRestart =
            params['mode'] == 'debug' && params['supportsRestart'] == true;
        onEvent?.call(
          FlutterMachineEvent.lifecycle(FlutterMachineEventKind.start, appId),
        );
      }
      return;
    }

    if (event == 'daemon.logMessage') {
      _print(params['message'], isError: params['level'] == 'error');
      return;
    }

    final current = _appId;
    if (current == null) return;
    // The pinned Web server emits this event directly from its logger, without
    // an app ID. This child has exactly one app and one allowed Web origin.
    if (event == 'app.webLaunchUrl' && (appId == null || appId == current)) {
      final expected = plan.webOrigin;
      final raw = params['url'];
      final url = raw is String ? Uri.tryParse(raw) : null;
      if (expected != null &&
          url != null &&
          url.scheme == expected.scheme &&
          url.host == expected.host &&
          url.port == expected.port &&
          url.userInfo.isEmpty &&
          params['launched'] == false) {
        writeOut('Web app: $expected');
        onEvent?.call(FlutterMachineEvent.webLaunchUrl(current, expected));
      }
      return;
    }
    if (appId != current) return;

    switch (event) {
      case 'app.started':
        _appStarted = true;
        onEvent?.call(
          FlutterMachineEvent.lifecycle(
            FlutterMachineEventKind.started,
            current,
          ),
        );
      case 'app.debugPort':
        final endpoint = _authenticatedEndpoint(
          params['wsUri'],
          params['port'],
        );
        if (endpoint != null) {
          _debugToken = endpoint.pathSegments.first;
          onEvent?.call(FlutterMachineEvent.debugPort(current, endpoint));
        }
      case 'app.stop':
        _print(params['error'], isError: true);
        _appId = null;
        _appStarted = false;
        _supportsRestart = false;
        onEvent?.call(
          FlutterMachineEvent.lifecycle(FlutterMachineEventKind.stop, current),
        );
      case 'app.log':
        _print(params['log'], isError: params['error'] == true);
      case 'app.progress':
        _print(params['message']);
    }
  }

  void _print(Object? value, {bool isError = false}) {
    if (value is! String || value.isEmpty) return;
    var sanitized = redactFlutterOutput(value);
    if (_debugToken case final token?) {
      sanitized = sanitized
          .replaceAll(token, '[redacted]')
          .replaceAll(Uri.encodeComponent(token), '[redacted]');
    }
    (isError ? writeError : writeOut)(sanitized);
  }
}

final _appIdPattern = RegExp(r'^[A-Za-z0-9-]{1,128}$');
final _machineArrayPrefix = RegExp(r'^\[\s*(?:\{|\]|")');
final _authPathToken = RegExp(r'^[A-Za-z0-9_-]{8,}={0,2}$');
final _ansiEscape = RegExp(
  r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\))',
);
final _transportUrl = RegExp(
  r'''\b(?:https?|wss?|sse)://[^\s<>"']+''',
  caseSensitive: false,
);

Uri? _authenticatedEndpoint(Object? value, Object? port) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      uri.scheme != 'ws' ||
      !isLoopbackHost(uri.host) ||
      !uri.hasPort ||
      uri.port != port ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.isEmpty || !_authPathToken.hasMatch(segments.first)) return null;
  // Direct DWDS uses /<token>. The native VM Service and DDS use /<token>/ws.
  if (segments.length == 1 || (segments.length == 2 && segments.last == 'ws')) {
    return uri;
  }
  return null;
}

String _stripTerminalCodes(String value) => value
    .replaceAll(_ansiEscape, '')
    .replaceAll(RegExp(r'[\x00-\x08\x0b-\x1f\x7f]'), '');

String redactFlutterOutput(String value) =>
    _stripTerminalCodes(value).replaceAllMapped(_transportUrl, (match) {
      final original = match[0]!;
      final uri = Uri.tryParse(original);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          isLoopbackHost(uri.host) ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment) {
        return '[redacted URL]';
      }
      return original;
    });
