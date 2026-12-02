import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vf_cli/vf_cli.dart';

Future<void> main(List<String> arguments) async {
  StreamIterator<String>? lines;
  try {
    final context = CommandContext(
      workingDirectory: Directory.current.path,
      writeOut: stdout.writeln,
      writeError: stderr.writeln,
      directoryExists: (path) => Directory(path).exists(),
      runProcess: runProcess,
      readTerminalLine: _hasPromptTerminal()
          ? () => _readLine(
              lines ??= StreamIterator(
                stdin
                    .transform(systemEncoding.decoder)
                    .transform(const LineSplitter()),
              ),
            )
          : null,
    );
    exitCode = await runVf(arguments, context: context);
  } finally {
    await lines?.cancel();
    await stdout.flush();
    await stderr.flush();
  }
  exit(exitCode);
}

bool _hasPromptTerminal() {
  try {
    return stdin.hasTerminal && stdout.hasTerminal;
  } on FileSystemException {
    return false;
  }
}

Future<({String? line, bool interrupted})> _readLine(
  StreamIterator<String> lines,
) async {
  final interrupted = Completer<({String? line, bool interrupted})>();
  final signals = ProcessSignal.sigint.watch().listen((_) {
    if (!interrupted.isCompleted) {
      interrupted.complete((line: null, interrupted: true));
    }
  });
  try {
    final pending = Future.any([
      interrupted.future,
      lines.moveNext().then(
        (hasLine) => (line: hasLine ? lines.current : null, interrupted: false),
      ),
    ]);
    // The caller writes the prompt synchronously after starting this read.
    final flushed = Future<void>.microtask(stdout.flush);
    await Future.wait<void>([pending, flushed], eagerError: true);
    final response = await pending;
    if (response.interrupted) await lines.cancel();
    return response;
  } finally {
    await signals.cancel();
  }
}
