import 'dart:async';
import 'dart:io';

import 'process_runner.dart';

/// Host capabilities and working directory supplied to commands.
final class CommandContext {
  const CommandContext({
    required this.workingDirectory,
    required this.writeOut,
    required this.writeError,
    required this.directoryExists,
    required this.runProcess,
    this.fileExists = _fileExists,
    this._readTerminalLine,
    this._machineOutput = false,
  });

  final String workingDirectory;
  final void Function(String message) writeOut;
  final void Function(String message) writeError;
  final Future<bool> Function(String path) directoryExists;
  final Future<bool> Function(String path) fileExists;
  final ProcessExecutor runProcess;

  final Future<({String? line, bool interrupted})> Function()?
  _readTerminalLine;
  final bool _machineOutput;

  /// Reads an interactive prompt response or reports EOF or interruption.
  Future<({String? line, bool interrupted})> Function()? get readTerminalLine =>
      machineOutput ? null : _readTerminalLine;

  /// Whether this invocation requires machine-readable output.
  bool get machineOutput =>
      _machineOutput || identical(Zone.current[this], this);

  /// Applies machine mode to this command's asynchronous invocation only.
  T inMachineMode<T>(T Function() run) =>
      runZoned(run, zoneValues: {this: this});
}

Future<bool> _fileExists(String path) => File(path).exists();
