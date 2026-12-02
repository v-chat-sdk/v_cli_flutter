part of 'generated_file_transaction.dart';

/// Result of a validated or applied [GeneratedFileTransaction].
final class TransactionResult {
  const TransactionResult({
    required this.writtenPaths,
    required this.dryRun,
    this.discardedEmptyStage = false,
    this.removedPaths = const [],
  });

  final List<String> writtenPaths;
  final List<String> removedPaths;
  final bool dryRun;

  /// Whether recovery only removed an empty stage without a prepared record.
  final bool discardedEmptyStage;
}
