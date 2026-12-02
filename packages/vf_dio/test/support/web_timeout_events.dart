import 'package:vf_contracts/vf_contracts.dart';

final class WebTimeoutEvents implements VfDiagnosticWriter {
  final operations = <String>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    operations.add(operation);
  }
}
