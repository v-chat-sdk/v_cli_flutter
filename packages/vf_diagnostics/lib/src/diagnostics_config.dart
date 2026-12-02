part of 'diagnostic_registry.dart';

/// Positive, bounded configuration for [VfDiagnosticRegistry].
final class VfDiagnosticsConfig {
  VfDiagnosticsConfig({
    this.maxEvents = VfEventBuffer.defaultMaxEvents,
    this.maxBufferBytes = VfEventBuffer.defaultMaxBufferBytes,
    this.maxPayloadBytes = VfRedactionPolicy.defaultMaxBytes,
    this.maxEnvelopeFieldLength = VfEventBuffer.defaultMaxEnvelopeFieldLength,
    this.maxNestingDepth = VfRedactionPolicy.defaultMaxNestingDepth,
    this.maxEntriesPerCollection =
        VfRedactionPolicy.defaultMaxEntriesPerCollection,
    this.maxStringLength = VfRedactionPolicy.defaultMaxStringLength,
    this.maxPageSize = VfEventBuffer.defaultMaxPageSize,
    this.maxInspectors = VfSnapshotRegistry.defaultMaxInspectors,
    this.inspectorTimeout = VfSnapshotRegistry.defaultInspectorTimeout,
    Set<String> allowedEventDataKeys = const <String>{},
    Set<String>? allowedNamespaces,
    Set<String> additionalRedactedKeys = const <String>{},
    Map<String, Set<String>> approvedEvents = const {},
  }) : allowedEventDataKeys = Set<String>.unmodifiable(allowedEventDataKeys),
       allowedNamespaces = allowedNamespaces == null
           ? null
           : Set<String>.unmodifiable(allowedNamespaces),
       approvedEvents = Map.unmodifiable({
         for (final entry in approvedEvents.entries)
           entry.key: Set<String>.unmodifiable(entry.value),
       }),
       additionalRedactedKeys = Set<String>.unmodifiable(
         additionalRedactedKeys,
       ) {
    _requirePositive(maxEvents, 'maxEvents');
    _requirePositive(maxBufferBytes, 'maxBufferBytes');
    _requirePositive(maxPayloadBytes, 'maxPayloadBytes');
    _requirePositive(maxEnvelopeFieldLength, 'maxEnvelopeFieldLength');
    _requirePositive(maxNestingDepth, 'maxNestingDepth');
    _requirePositive(maxEntriesPerCollection, 'maxEntriesPerCollection');
    _requirePositive(maxStringLength, 'maxStringLength');
    _requirePositive(maxPageSize, 'maxPageSize');
    _requirePositive(maxInspectors, 'maxInspectors');
    if (inspectorTimeout <= Duration.zero) {
      throw RangeError.value(
        inspectorTimeout.inMicroseconds,
        'inspectorTimeout',
        'Must be positive.',
      );
    }
  }

  final int maxEvents;
  final int maxBufferBytes;
  final int maxPayloadBytes;
  final int maxEnvelopeFieldLength;
  final int maxNestingDepth;
  final int maxEntriesPerCollection;
  final int maxStringLength;
  final int maxPageSize;
  final int maxInspectors;
  final Duration inspectorTimeout;
  final Set<String> allowedEventDataKeys;
  final Set<String>? allowedNamespaces;
  final Set<String> additionalRedactedKeys;

  /// App-approved `namespace/event` definitions and their allowed field keys.
  final Map<String, Set<String>> approvedEvents;

  VfRedactionPolicy toRedactionPolicy() => VfRedactionPolicy(
    maxBytes: maxPayloadBytes,
    maxNestingDepth: maxNestingDepth,
    maxEntriesPerCollection: maxEntriesPerCollection,
    maxStringLength: maxStringLength,
    additionalRedactedKeys: additionalRedactedKeys,
  );

  static void _requirePositive(int value, String name) {
    if (value <= 0) {
      throw RangeError.value(value, name, 'Must be positive.');
    }
  }
}
