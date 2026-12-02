import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../process_runner.dart' show isWindowsBatchPath;
import 'flutter_launch_plan.dart';
import 'flutter_machine_event.dart';
import 'flutter_machine_output.dart';

typedef FlutterExecutor = Future<int> Function(
  FlutterLaunchPlan plan, {
  required void Function(String) writeOut,
  required void Function(String) writeError,
});

typedef FlutterProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
});

const _defaultShutdownGrace = Duration(seconds: 5);
const _defaultDrainTimeout = Duration(seconds: 2);
const _defaultRestartTimeout = Duration(seconds: 60);

/// Owns one workflow child and the subscriptions for its foreground session.
final class FlutterProcess {
  FlutterProcess._(this._child, this._shutdownGrace, this._restartTimeout);

  final Process _child;
  final Duration _shutdownGrace;
  final Duration _restartTimeout;
  late final FlutterMachineOutput _machine;
  late final Future<int> exitCode;
  Future<void>? _stopping;
  bool _exited = false;
  bool _restartInputClosed = false;
  int _nextRestartId = 0;
  ({String id, String operation, Timer deadline})? _pendingRestart;

  /// Start a foreground child without a shell. The optional host callback is
  /// the only interface that receives authenticated debugger endpoints.
  /// [terminalInput] supplies complete `r` or `R` lines for a machine debug run.
  static Future<FlutterProcess> start(
    FlutterLaunchPlan plan, {
    required void Function(String) writeOut,
    required void Function(String) writeError,
    void Function(FlutterMachineEvent)? onEvent,
    Stream<List<int>>? terminalInput,
    FlutterProcessStarter startProcess = _startNativeChild,
    Duration shutdownGrace = _defaultShutdownGrace,
    Duration drainTimeout = _defaultDrainTimeout,
    Duration restartTimeout = _defaultRestartTimeout,
  }) => _start(
    plan.executable,
    plan.invocationArguments,
    workingDirectory: plan.workingDirectory,
    writeOut: writeOut,
    writeError: writeError,
    machinePlan: plan.usesMachineProtocol ? plan : null,
    onEvent: onEvent,
    terminalInput: _supportsTerminalControls(plan) ? terminalInput : null,
    startProcess: startProcess,
    shutdownGrace: shutdownGrace,
    drainTimeout: drainTimeout,
    restartTimeout: restartTimeout,
  );

  static Future<FlutterProcess> _start(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required void Function(String) writeOut,
    required void Function(String) writeError,
    FlutterLaunchPlan? machinePlan,
    void Function(FlutterMachineEvent)? onEvent,
    Stream<List<int>>? terminalInput,
    FlutterProcessStarter startProcess = _startNativeChild,
    Duration shutdownGrace = _defaultShutdownGrace,
    Duration drainTimeout = _defaultDrainTimeout,
    Duration restartTimeout = _defaultRestartTimeout,
  }) async {
    final child = await startProcess(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );
    final session = FlutterProcess._(child, shutdownGrace, restartTimeout);
    final machine = machinePlan == null
        ? null
        : FlutterMachineOutput(
            machinePlan,
            writeOut: writeOut,
            writeError: writeError,
            onEvent: (event) {
              session._onMachineEvent(
                event,
                interactive: terminalInput != null,
              );
              onEvent?.call(event);
            },
            onRestartResponse: session._onRestartResponse,
          );
    if (machine != null) session._machine = machine;
    session.exitCode = session._finish(
      keepInputOpen: machine != null,
      terminalInput: terminalInput,
      drainTimeout: drainTimeout,
      readLine:
          machine?.readLine ??
          (line, {required isError}) {
            (isError ? writeError : writeOut)(redactFlutterOutput(line));
          },
    );
    return session;
  }

  /// Stop the direct child once. Preserve its eventual exit code, including
  /// termination by a signal. Force termination if it ignores the first signal.
  Future<void> stop([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _stopping ??= _stop(signal);

  Future<void> _stop(ProcessSignal signal) async {
    if (_exited) return;
    _child.kill(signal);
    try {
      await _child.exitCode.timeout(_shutdownGrace);
    } on TimeoutException {
      if (!_exited) _child.kill(ProcessSignal.sigkill);
      await _child.exitCode.timeout(_shutdownGrace);
    }
  }

  void _onMachineEvent(FlutterMachineEvent event, {required bool interactive}) {
    if (event.kind == FlutterMachineEventKind.stop) {
      _completeRestart(failure: 'ended when the app stopped.');
    } else if (interactive &&
        event.kind == FlutterMachineEventKind.started &&
        _machine.restartAppId != null) {
      _machine.writeOut(
        'Flutter controls: r + Enter reloads, R + Enter restarts.',
      );
    }
  }

  StreamSubscription<String>? _listenForControls(Stream<List<int>>? input) {
    if (input == null) return null;
    try {
      return _boundedLines(input, emitPartialLine: false).listen(
        (line) {
          switch (line) {
            case 'r':
              _requestRestart(fullRestart: false);
            case 'R':
              _requestRestart(fullRestart: true);
          }
        },
        onError: (Object _) =>
            _machine.writeError('Flutter terminal controls are unavailable.'),
        cancelOnError: true,
      );
    } on StateError {
      _machine.writeError('Flutter terminal controls are unavailable.');
      return null;
    }
  }

  void _requestRestart({required bool fullRestart}) {
    if (_exited || _stopping != null) return;
    final operation = fullRestart ? 'hot restart' : 'hot reload';
    final appId = _machine.restartAppId;
    if (appId == null) {
      _machine.writeError(
        _machine.appStarted
            ? 'Flutter does not support $operation for this run.'
            : 'Wait for Flutter to start the app before requesting $operation.',
      );
      return;
    }
    if (_pendingRestart != null) {
      _machine.writeError(
        'A Flutter reload or restart request is already in progress.',
      );
      return;
    }
    if (_restartInputClosed) {
      _machine.writeError('Flutter $operation request could not be sent.');
      return;
    }

    final id = 'vf-restart-${++_nextRestartId}';
    _pendingRestart = (
      id: id,
      operation: operation,
      deadline: Timer(
        _restartTimeout,
        () => _completeRestart(failure: 'timed out waiting for Flutter.'),
      ),
    );
    try {
      _child.stdin.writeln(
        jsonEncode([
          {
            'id': id,
            'method': 'app.restart',
            'params': {'appId': appId, 'fullRestart': fullRestart},
          },
        ]),
      );
    } on StateError {
      _restartSinkClosed();
    } on IOException {
      _restartSinkClosed();
    }
  }

  void _onRestartResponse(String id, bool succeeded) {
    if (_pendingRestart?.id != id) return;
    _completeRestart(
      failure: succeeded ? null : 'failed. Check Flutter output for details.',
    );
  }

  void _restartSinkClosed() {
    _restartInputClosed = true;
    _completeRestart(failure: 'could not be sent.');
  }

  void _completeRestart({String? failure}) {
    final pending = _pendingRestart;
    if (pending == null) return;
    _pendingRestart = null;
    pending.deadline.cancel();
    if (failure == null) {
      _machine.writeOut('Flutter completed the ${pending.operation} request.');
    } else {
      _machine.writeError('Flutter ${pending.operation} request $failure');
    }
  }

  Future<int> _finish({
    required bool keepInputOpen,
    required Stream<List<int>>? terminalInput,
    required Duration drainTimeout,
    required void Function(String line, {required bool isError}) readLine,
  }) async {
    // Flutter's machine daemon shuts down when its input pipe reaches EOF.
    // Observe sink failures even when the child closes stdin on its own.
    if (terminalInput != null) {
      _child.stdin.done
          .then<void>(
            (_) => _restartSinkClosed(),
            onError: (Object _, StackTrace _) => _restartSinkClosed(),
          )
          .ignore();
    } else {
      _child.stdin.done.ignore();
    }
    if (!keepInputOpen) _child.stdin.close().ignore();

    final terminal = _listenForControls(terminalInput);
    final out = _boundedLines(_child.stdout)
        .map<void>((line) => readLine(line, isError: false))
        .listen(null);
    final err = _boundedLines(_child.stderr)
        .map<void>((line) => readLine(line, isError: true))
        .listen(null);
    final streamsDone = Future.wait<void>([
      out.asFuture<void>(),
      err.asFuture<void>(),
    ], eagerError: true);
    final childDone = _child.exitCode.then((code) {
      _exited = true;
      return code;
    });

    try {
      final code = await Future.any([
        childDone,
        streamsDone.then((_) => childDone),
      ]);
      // Descendants can inherit the pipes after the direct child exits.
      await streamsDone.timeout(drainTimeout, onTimeout: () => const []);
      return code;
    } catch (_) {
      if (!_exited) await stop(ProcessSignal.sigkill);
      rethrow;
    } finally {
      _completeRestart(failure: 'ended when Flutter exited.');
      _child.stdin.close().ignore();
      await Future.wait([
        out.cancel(),
        err.cancel(),
        if (terminal != null) terminal.cancel(),
      ]);
    }
  }
}

/// CLI bridge. Keep host signal subscriptions scoped to the current invocation.
Future<int> runFlutterProcess(
  FlutterLaunchPlan plan, {
  required void Function(String) writeOut,
  required void Function(String) writeError,
  void Function(FlutterMachineEvent)? onEvent,
  FlutterProcessStarter startProcess = _startNativeChild,
}) => _runForeground(
  () => FlutterProcess.start(
    plan,
    writeOut: writeOut,
    writeError: writeError,
    onEvent: onEvent,
    startProcess: startProcess,
    // Canonical input keeps terminal echo and Ctrl-C signal behavior intact.
    terminalInput: _supportsTerminalControls(plan) && stdin.hasTerminal
        ? stdin
        : null,
  ),
);

/// Runs a foreground Dart or Flutter child with plain, separated output streams.
Future<int> runWorkflowProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required void Function(String) writeOut,
  required void Function(String) writeError,
}) => _runForeground(
  () => FlutterProcess._start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    writeOut: writeOut,
    writeError: writeError,
  ),
);

Future<int> _runForeground(Future<FlutterProcess> Function() start) async {
  final stopFailed = Completer<int>();
  final subscriptions = <StreamSubscription<ProcessSignal>>[];
  FlutterProcess? process;
  ProcessSignal? firstSignal;

  void stopChild(FlutterProcess child, ProcessSignal signal) {
    unawaited(
      child.stop(signal).then<void>((_) {}, onError: stopFailed.completeError),
    );
  }

  try {
    for (final signal in [
      ProcessSignal.sigint,
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ]) {
      subscriptions.add(
        signal.watch().listen((_) {
          if (firstSignal != null) return;
          firstSignal = signal;
          if (process case final child?) stopChild(child, signal);
        }),
      );
    }

    final FlutterProcess child;
    try {
      child = await start();
    } on ProcessException {
      if (firstSignal == ProcessSignal.sigint) return 130;
      rethrow;
    }
    process = child;
    // Start can complete after the signal arrives. Relay it to the owned child.
    if (firstSignal case final signal?) stopChild(child, signal);
    final code = await Future.any([child.exitCode, stopFailed.future]);
    return firstSignal == ProcessSignal.sigint ? 130 : code;
  } finally {
    await Future.wait(
      subscriptions.map((subscription) => subscription.cancel()),
    );
  }
}

bool _supportsTerminalControls(FlutterLaunchPlan plan) =>
    plan.usesMachineProtocol && plan.mode == FlutterBuildMode.debug;

Future<Process> _startNativeChild(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
}) {
  // Windows may run batch files through a shell even with runInShell disabled.
  if (Platform.isWindows && isWindowsBatchPath(executable)) {
    throw ProcessException(executable, arguments, 'Use a native executable.');
  }
  return Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    runInShell: false,
  );
}

Stream<String> _boundedLines(
  Stream<List<int>> bytes, {
  bool emitPartialLine = true,
}) {
  const maxLineLength = 64 * 1024;
  const overflow = '[Flutter output line exceeded 64 KiB]';
  var fragment = '';
  var dropLine = false;

  void emit(EventSink<String> sink) {
    final line = fragment.endsWith('\r')
        ? fragment.substring(0, fragment.length - 1)
        : fragment;
    sink.add(dropLine ? overflow : line);
    fragment = '';
    dropLine = false;
  }

  return bytes
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(
        StreamTransformer<String, String>.fromHandlers(
          handleData: (chunk, sink) {
            var start = 0;
            while (start < chunk.length) {
              final newline = chunk.indexOf('\n', start);
              final end = newline < 0 ? chunk.length : newline;
              if (!dropLine) {
                if (fragment.length + end - start > maxLineLength) {
                  fragment = '';
                  dropLine = true;
                } else {
                  fragment += chunk.substring(start, end);
                }
              }
              if (newline < 0) break;
              emit(sink);
              start = newline + 1;
            }
          },
          handleDone: (sink) {
            if (emitPartialLine && (dropLine || fragment.isNotEmpty)) {
              emit(sink);
            }
            sink.close();
          },
        ),
      );
}
