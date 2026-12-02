part of 'generated_file_transaction.dart';

/// A preflight conflict preventing a file transaction from modifying disk.
final class FileConflict {
  const FileConflict({required this.relativePath, required this.reason});

  final String relativePath;
  final String reason;

  @override
  String toString() => '$relativePath: $reason';
}
