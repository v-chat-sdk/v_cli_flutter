part of 'environment_manifest.dart';

/// A field-specific validation issue with a corrective action.
final class EnvironmentValidationIssue {
  const EnvironmentValidationIssue({
    required this.field,
    required this.message,
    required this.correction,
  });

  final String field;
  final String message;
  final String correction;

  @override
  String toString() => '$field: $message $correction';
}
