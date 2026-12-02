/// Result of a single portable conformance check.
typedef VfConformanceCheckResult = ({
  String name,
  bool passed,
  String? message,
  Object? error,
});

/// Aggregate outcome of running a portable conformance suite.
final class VfNavigationConformanceReport {
  VfNavigationConformanceReport(Iterable<VfConformanceCheckResult> results)
    : results = List<VfConformanceCheckResult>.unmodifiable(results);

  final List<VfConformanceCheckResult> results;

  bool get passed => results.every((result) => result.passed);

  List<VfConformanceCheckResult> get failures =>
      List<VfConformanceCheckResult>.unmodifiable(
        results.where((result) => !result.passed),
      );

  /// Throws an [AssertionError] summarizing every failed check if [!passed].
  void throwIfFailed() {
    if (passed) return;
    final summary = failures
        .map(
          (failure) =>
              '- ${failure.name}: ${failure.message ?? failure.error ?? 'failed'}',
        )
        .join('\n');
    throw AssertionError(
      'Navigation conformance failed (${failures.length}/${results.length}):\n$summary',
    );
  }
}
