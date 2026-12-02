/// Output and exit status from a CLI invocation.
final class CommandResult {
  const CommandResult({required this.exitCode, this.stdout, this.stderr});

  const CommandResult.success([String? stdout])
    : this(exitCode: 0, stdout: stdout);

  const CommandResult.failure(String stderr)
    : this(exitCode: 1, stderr: stderr);

  const CommandResult.usageError(String stderr)
    : this(exitCode: 64, stderr: stderr);

  final int exitCode;
  final String? stdout;
  final String? stderr;
}
