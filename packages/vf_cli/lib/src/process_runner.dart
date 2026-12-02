import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Output captured from a child process, including nonzero exits.
typedef ProcessOutput = ({int exitCode, String stdout, String stderr});

/// An injectable process boundary that accepts a literal argument list.
typedef ProcessExecutor = Future<ProcessOutput> Function(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Duration timeout,
});

/// Runs a managed setup child without inherited Git filesystem redirection.
Future<ProcessOutput> runSetupProcess(
  ProcessExecutor executor,
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Duration timeout,
}) => executor == runProcess
    ? _runNativeProcess(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        timeout: timeout,
        environment: _setupEnvironment(),
      )
    : executor(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        timeout: timeout,
      );

Map<String, String> _setupEnvironment() => {
  for (final MapEntry(:key, :value) in Platform.environment.entries)
    if (!_unsafeSetupEnvironment(key.toUpperCase())) key: value,
  'GIT_TRACE2': '0',
  'GIT_TRACE2_EVENT': '0',
  'GIT_TRACE2_PERF': '0',
  'FLUTTER_SUPPRESS_ANALYTICS': 'true',
  'FLUTTER_TOOL_EXTENSIONS': 'false',
};

bool _unsafeSetupEnvironment(String key) =>
    key.startsWith('GIT_') || key == 'FLUTTER_ALREADY_LOCKED';

/// Starts a child directly, closes its stdin, and captures both output streams.
///
/// Throws [ProcessException] if the child cannot start or the executable is a
/// Windows batch file. Throws [TimeoutException] after stopping a timed-out child.
Future<ProcessOutput> runProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Duration timeout,
}) => _runNativeProcess(
  executable,
  arguments,
  workingDirectory: workingDirectory,
  timeout: timeout,
);

Future<ProcessOutput> _runNativeProcess(
  String executable,
  List<String> arguments, {
  required String workingDirectory,
  required Duration timeout,
  Map<String, String>? environment,
}) async {
  // Windows may run batch files through a shell even with runInShell disabled.
  if (Platform.isWindows && isWindowsBatchPath(executable)) {
    throw ProcessException(executable, arguments, 'Use a native executable.');
  }
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    runInShell: false,
    environment: environment,
    includeParentEnvironment: environment == null,
  );
  // A child that already closed stdin may report a pipe error during close.
  unawaited(process.stdin.close().then<void>((_) {}, onError: (Object _) {}));

  const decoder = Utf8Decoder(allowMalformed: true);
  final output = StringBuffer();
  final errors = StringBuffer();
  final stdoutSubscription = process.stdout
      .transform(decoder)
      .listen(output.write);
  final stderrSubscription = process.stderr
      .transform(decoder)
      .listen(errors.write);

  try {
    final (exitCode, _, _) = await (
      process.exitCode,
      stdoutSubscription.asFuture<void>(),
      stderrSubscription.asFuture<void>(),
    ).wait.timeout(timeout);
    return (
      exitCode: exitCode,
      stdout: output.toString(),
      stderr: errors.toString(),
    );
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    rethrow;
  } finally {
    await (stdoutSubscription.cancel(), stderrSubscription.cancel()).wait;
  }
}

/// Resolves a literal filesystem path without interpreting it as a shell token.
String resolveHostPath(
  String path, {
  required String workingDirectory,
  bool? windows,
}) {
  final isWindows = windows ?? Platform.isWindows;
  if (path.trim().isEmpty || RegExp(r'[\x00-\x1f\x7f]').hasMatch(path)) {
    throw const FormatException(
      'Supply a non-empty and valid filesystem path.',
    );
  }

  final native = isWindows ? path.replaceAll('/', r'\') : path;
  final components = native.split(isWindows ? r'\' : '/');
  if (components.contains('..') || components.skip(1).contains('.')) {
    throw const FormatException(
      'Supply a path without embedded dot segments. Use its literal absolute path.',
    );
  }
  if (isWindows) {
    final unc = native.startsWith(r'\\');
    if (native.startsWith(r'\\?\') ||
        native.startsWith(r'\\.\') ||
        (unc &&
            (components.length < 4 ||
                components[2].isEmpty ||
                components[3].isEmpty)) ||
        (!unc && native.startsWith(r'\')) ||
        (RegExp(r'^[a-zA-Z]:').hasMatch(native) &&
            !RegExp(r'^[a-zA-Z]:\\').hasMatch(native)) ||
        components.any(
          (part) =>
              part != '.' &&
              part != '..' &&
              (part.endsWith('.') || part.endsWith(' ')),
        )) {
      throw const FormatException(
        'Use an unambiguous drive, UNC, or relative Windows path.',
      );
    }
  }

  final absolute = isWindows
      ? native.startsWith(r'\\') || RegExp(r'^[a-zA-Z]:\\').hasMatch(native)
      : native.startsWith('/');
  try {
    final value = Uri.file(native, windows: isWindows);
    final result = absolute
        ? value
        : Uri.directory(workingDirectory, windows: isWindows).resolveUri(value);
    return result.normalizePath().toFilePath(windows: isWindows);
  } on ArgumentError {
    throw const FormatException('Supply a valid filesystem path.');
  } on UnsupportedError {
    throw const FormatException('Supply a valid filesystem path.');
  }
}

bool isWindowsBatchPath(String path) =>
    RegExp(r'\.(bat|cmd)[. ]*$', caseSensitive: false).hasMatch(path);
