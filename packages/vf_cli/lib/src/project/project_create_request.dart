part of 'project_generator.dart';

/// Input parameters for creating a VF Flutter project.
final class ProjectCreateRequest {
  const ProjectCreateRequest({
    required this.projectName,
    required this.targetDirectory,
    this.organization = EnvironmentManifest.defaultOrganization,
    this.minimal = false,
    this.dryRun = false,
  });

  final String projectName;
  final String targetDirectory;
  final String organization;
  final bool minimal;
  final bool dryRun;
}
