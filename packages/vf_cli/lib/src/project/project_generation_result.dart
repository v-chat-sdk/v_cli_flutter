part of 'project_generator.dart';

/// Summary returned after planning or completing a project creation run.
final class ProjectGenerationResult {
  const ProjectGenerationResult({
    required this.projectName,
    required this.projectDirectory,
    required this.minimal,
    required this.dryRun,
    required this.flutterArguments,
    required this.generatedFiles,
    required this.environments,
  });

  final String projectName;
  final String projectDirectory;
  final bool minimal;
  final bool dryRun;
  final List<String> flutterArguments;
  final List<String> generatedFiles;
  final List<String> environments;
}
