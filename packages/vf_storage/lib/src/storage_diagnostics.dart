import 'package:vf_contracts/vf_contracts.dart';

import 'storage_namespace.dart';

/// Privacy-safe counter and diagnostic event recorder for storage adapters.
///
/// Emits only allowlisted operational metadata and counts. Never records raw
/// keys, stored values, session identifiers, or backend exception messages.
final class VfStorageDiagnostics {
  VfStorageDiagnostics({
    required this.adapterName,
    required this.namespace,
    required Set<VfCapability> capabilities,
    required this._supported,
    this._writer,
    this.scopeId,
  }) : _capabilities = Set<VfCapability>.unmodifiable(capabilities);

  static const String moduleId = 'vf_storage';

  final String adapterName;
  final VfStorageNamespace namespace;
  final String? scopeId;
  final Set<VfCapability> _capabilities;
  final bool _supported;
  final VfDiagnosticWriter? _writer;

  int _reads = 0;
  int _hits = 0;
  int _misses = 0;
  int _writes = 0;
  int _removes = 0;
  int _clears = 0;
  int _failures = 0;

  void recordRead({required bool hit}) {
    _reads++;
    if (hit) {
      _hits++;
    } else {
      _misses++;
    }
    _emit(
      operation: 'storage.read',
      severity: 'info',
      outcome: hit ? 'ok' : 'miss',
    );
  }

  void recordWrite() {
    _writes++;
    _emit(operation: 'storage.write', severity: 'info', outcome: 'ok');
  }

  void recordRemove() {
    _removes++;
    _emit(operation: 'storage.remove', severity: 'info', outcome: 'ok');
  }

  void recordClear({required int clearedCount}) {
    _clears++;
    _emit(
      operation: 'storage.clear',
      severity: 'info',
      outcome: 'ok',
      clearedCount: clearedCount,
    );
  }

  void recordClose() {
    _emit(operation: 'storage.close', severity: 'info', outcome: 'ok');
  }

  void recordFailure({
    required String operation,
    required String errorCode,
    bool unsupported = false,
  }) {
    _failures++;
    _emit(
      operation: operation,
      severity: unsupported ? 'warning' : 'error',
      outcome: unsupported ? 'unsupported' : 'error',
      errorCode: errorCode,
    );
  }

  /// Returns an immutable, privacy-safe snapshot of adapter state and counts.
  Map<String, Object?> snapshot({required bool closed}) =>
      Map<String, Object?>.unmodifiable({
        'adapter': adapterName,
        'namespace': namespace.toSafeMetadata(),
        'supported': _supported,
        'closed': closed,
        'capabilities': List<Map<String, Object?>>.unmodifiable([
          for (final capability in _capabilities)
            Map<String, Object?>.unmodifiable({
              'id': capability.id,
              'targets': List<String>.unmodifiable(
                capability.targets.toList()..sort(),
              ),
            }),
        ]),
        'counts': Map<String, int>.unmodifiable({
          'reads': _reads,
          'hits': _hits,
          'misses': _misses,
          'writes': _writes,
          'removes': _removes,
          'clears': _clears,
          'failures': _failures,
        }),
      });

  void _emit({
    required String operation,
    required String severity,
    required String outcome,
    String? errorCode,
    int? clearedCount,
  }) {
    final writer = _writer;
    if (writer == null) {
      return;
    }
    writer.record(
      category: 'storage',
      severity: severity,
      operation: operation,
      scopeId: scopeId,
      moduleId: moduleId,
      data: Map<String, Object?>.unmodifiable({
        'adapter': adapterName,
        ...namespace.toSafeMetadata(),
        'outcome': outcome,
        'errorCode': ?errorCode,
        'clearedCount': ?clearedCount,
      }),
    );
  }
}
