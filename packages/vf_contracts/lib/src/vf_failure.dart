/// Portable failure with a stable code and context safe for reporting.
final class VfFailure implements Exception {
  const VfFailure({
    required this.code,
    required this.operation,
    required this.message,
    this.context = const {},
  });

  final String code;
  final String operation;
  final String message;
  final Map<String, Object?> context;

  @override
  String toString() => '[$code] $operation: $message';
}
