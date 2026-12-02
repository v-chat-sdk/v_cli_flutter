import 'package:vf_contracts/vf_contracts.dart';

/// In-process collector for one test case, with explicit coverage accounting.
final class VfTestEventCollector {
  VfTestEventCollector({
    required this.runId,
    required this.caseId,
    this.maxEvents = 200,
  }) {
    RangeError.checkValueInInterval(maxEvents, 1, 4096, 'maxEvents');
    if (!isVfDiagnosticId(runId) || !isVfDiagnosticId(caseId)) {
      throw ArgumentError('Use opaque test run and case IDs.');
    }
  }

  final String runId;
  final String caseId;
  final int maxEvents;
  final _events = <VfDiagnosticEvent>[];
  int _dropped = 0;
  int get dropped => _dropped;

  VfOperationContext begin() =>
      VfOperationContext.start(testRunId: runId, testCaseId: caseId);

  void record(VfDiagnosticEvent event) {
    if (event.data['testRunId'] != runId ||
        event.data['testCaseId'] != caseId) {
      return;
    }
    if (_events.length >= maxEvents) {
      _dropped++;
      return;
    }
    _events.add(event);
  }

  List<VfDiagnosticEvent> trace(String traceId) =>
      List.unmodifiable(_events.where((event) => event.traceId == traceId));

  /// Match an expected failure by exact operation and safe failure code.
  Map<String, Object?> report({
    Iterable<String> requiredOperations = const [],
    Map<(String, String), int> expectedFailures = const {},
    int deliveryLoss = 0,
    bool interrupted = false,
  }) {
    RangeError.checkNotNegative(deliveryLoss, 'deliveryLoss');
    final seen = _events.map((event) => event.operation).toSet();
    final missing = requiredOperations
        .where((operation) => !seen.contains(operation))
        .toList();
    final remaining = Map.of(expectedFailures);
    if (remaining.values.any((count) => count <= 0)) {
      throw ArgumentError('Expected failure counts must be positive.');
    }
    final unexpected = <String>[];
    for (final event in _events.where((event) => event.severity == 'error')) {
      final code = event.data['errorCode'] ?? event.data['code'];
      final key = (event.operation, code is String ? code : '');
      final count = remaining[key];
      if (count == null) {
        unexpected.add(event.eventId);
      } else if (count == 1) {
        remaining.remove(key);
      } else {
        remaining[key] = count - 1;
      }
    }
    final complete =
        !interrupted && _dropped == 0 && deliveryLoss == 0 && missing.isEmpty;
    return {
      'schemaVersion': 1,
      'runId': runId,
      'caseId': caseId,
      'complete': complete,
      'passed': complete && unexpected.isEmpty && remaining.isEmpty,
      'dropped': _dropped + deliveryLoss,
      'interrupted': interrupted,
      'missingOperations': missing,
      'unexpectedFailureIds': unexpected,
      'missingFailures': [
        for (final entry in remaining.entries)
          {
            'operation': entry.key.$1,
            'code': entry.key.$2,
            'count': entry.value,
          },
      ],
      'events': [
        for (final event in _events)
          {...event.toJson(), 'data': sanitizeVfDiagnosticFields(event.data)},
      ],
    };
  }
}
