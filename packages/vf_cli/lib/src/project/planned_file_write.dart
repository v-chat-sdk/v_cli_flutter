part of 'generated_file_transaction.dart';

/// A single planned file write inside a generated project root.
final class PlannedFileWrite {
  const PlannedFileWrite({
    required this.relativePath,
    required this.content,
    this.allowOverwrite = false,
  });

  final String relativePath;
  final String content;
  final bool allowOverwrite;
}
