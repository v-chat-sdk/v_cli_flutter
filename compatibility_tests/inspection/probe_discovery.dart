import 'dart:async';

import 'package:vf_cli/inspection_launch.dart';

import 'probe_failure.dart';

/// Follows the single app selected by FlutterProcess for this launch.
final class ProbeDiscovery {
  ProbeDiscovery(this.webOrigin, this.writeOut) {
    // A stop can arrive from the child before the first waiter is installed.
    _interrupted.future.ignore();
  }

  final Uri? webOrigin;
  final void Function(String) writeOut;
  final _page = Completer<void>();
  final _ready = Completer<Uri>();
  final _interrupted = Completer<Never>();
  String? _appId;
  Uri? _endpoint;
  bool _started = false;

  Future<void> get page => _page.future;
  Future<Uri> get ready => _ready.future;

  Future<T> guard<T>(Future<T> operation) =>
      Future.any([_interrupted.future, operation]);

  void interrupt(String message) {
    if (!_interrupted.isCompleted) {
      _interrupted.completeError(ProbeFailure(message));
    }
  }

  void onEvent(FlutterMachineEvent event) {
    if (_interrupted.isCompleted) return;
    if (event.kind == FlutterMachineEventKind.start && _appId == null) {
      _appId = event.appId;
      writeOut('Flutter selected the requested device.');
      return;
    }
    if (event.appId != _appId) {
      interrupt('Flutter discovery changed the selected app.');
      return;
    }

    switch (event.kind) {
      case FlutterMachineEventKind.started when !_started:
        _started = true;
      case FlutterMachineEventKind.webLaunchUrl
          when webOrigin != null &&
              event.webUrl == webOrigin &&
              !_page.isCompleted:
        _page.complete();
        writeOut('Web app: $webOrigin');
        writeOut('Open this page in Playwright to enable attachment.');
      case FlutterMachineEventKind.debugPort
          when _endpoint == null &&
              (webOrigin == null || _page.isCompleted) &&
              event.privateDebugEndpoint != null:
        _endpoint = event.privateDebugEndpoint;
      case FlutterMachineEventKind.stop:
        interrupt('Flutter stopped before the attachment probe completed.');
        return;
      default:
        interrupt('Flutter reported an invalid app discovery sequence.');
        return;
    }

    if (_started && _endpoint != null && !_ready.isCompleted) {
      _ready.complete(_endpoint);
    }
  }
}
