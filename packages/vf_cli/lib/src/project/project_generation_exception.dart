part of 'project_generator.dart';

/// Error raised when validation, conflict checks, or generation fails.
final class ProjectGenerationException implements Exception {
  const ProjectGenerationException(
    this.message, {
    this.exitCode = 1,
    this.conflicts = const [],
  });

  final String message;
  final int exitCode;
  final List<FileConflict> conflicts;

  @override
  String toString() => message;
}
