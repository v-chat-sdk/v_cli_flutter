part of 'generated_file_transaction.dart';

/// Failure raised when a transaction rejects conflicts or rolls back a write.
final class TransactionException implements Exception {
  const TransactionException(
    this.message, {
    this.conflicts = const [],
    this.rolledBack = false,
  });

  final String message;
  final List<FileConflict> conflicts;
  final bool rolledBack;

  @override
  String toString() => message;
}
