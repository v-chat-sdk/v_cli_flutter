part of 'generate_command.dart';

Future<CommandResult> _runLegacyFeature(
  Directory root,
  String name, {
  required String invocation,
  required bool dryRun,
  required bool json,
}) async {
  if (!FeatureScaffold.isValidName(name)) {
    return CommandResult.usageError(
      'Use a lowercase snake_case feature name starting with a letter, '
      'such as scope_probe.\nUsage: $invocation',
    );
  }

  final project = root.absolute;
  try {
    final result = await FeatureScaffold(project: project)
        .generate(name, dryRun: dryRun);
    return CommandResult.success(
      json
          ? jsonEncode({
              'schemaVersion': 1,
              'status': 'ok',
              'featureName': name,
              'projectDirectory': project.path,
              'dryRun': result.dryRun,
              'generatedFiles': result.writtenPaths,
            })
          : '${dryRun ? 'Planned' : 'Generated'} feature $name.\n'
                '${result.writtenPaths.join('\n')}',
    );
  } on FormatException catch (error) {
    return CommandResult.failure(error.message);
  } on TransactionException catch (error) {
    return CommandResult.failure(error.message);
  } on FileSystemException catch (error) {
    return CommandResult.failure(
      'Could not access the feature files in "${project.path}". '
      'Check project permissions and retry. ${error.message}',
    );
  }
}
