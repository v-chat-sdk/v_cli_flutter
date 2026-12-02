import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';

/// Compares a witnessed trace across bounded pages from the same runtime.
void main(List<String> args) {
  if (args.length != 5) {
    stderr.writeln(
      'Usage: verify_session_parity.dart <trace-id> <cli> <devtools> <mcp> <logs>',
    );
    exitCode = 64;
    return;
  }
  try {
    final pages = [for (final path in args.skip(1)) _readPage(File(path))];
    stdout.writeln(jsonEncode(verifySessionParity(args.first, pages)));
  } on Object {
    stderr.writeln(
      'BLOCKED: exact same-session trace evidence is incomplete or differs.',
    );
    exitCode = 78;
  }
}

Map<String, Object?> _readPage(File file) {
  if (file.lengthSync() > 1024 * 1024) {
    throw const FormatException('Evidence exceeds the byte bound.');
  }
  final root = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return root['page'] is Map<String, Object?>
      ? root['page'] as Map<String, Object?>
      : root;
}

/// Compare exactly the retained rows of one correlated debug operation.
Map<String, Object?> verifySessionParity(
  String traceId,
  List<Map<String, Object?>> pages,
) {
  const sources = ['cli', 'devtools-gateway', 'mcp', 'logs'];
  if (!isVfDiagnosticId(traceId) || pages.length != sources.length) {
    throw const FormatException('Invalid trace ID or number of sources.');
  }
  VfDiagnosticIdentity? selected;
  Map<int, String>? reference;
  final observations = <String, int>{};
  for (final (index, page) in pages.indexed) {
    if ((page['status'] != null && page['status'] != 'current') ||
        page['gap'] != null ||
        page['oversized'] == true ||
        page['truncated'] == true) {
      throw const FormatException('A source page is incomplete.');
    }
    final identity = VfDiagnosticIdentity.fromJson(
      page['identity'] as Map<String, Object?>,
    );
    selected ??= identity;
    if (identity != selected ||
        !identity.isRoleAware ||
        !identity.hasSafeIdentifiers ||
        identity.buildMode != VfDiagnosticBuildMode.debug ||
        identity.role == VfDiagnosticRole.production) {
      throw const FormatException(
        'Evidence does not share a debug identity authorized for parity.',
      );
    }
    final rows = page['events'] as List<Object?>;
    if (rows.length > vfDiagnosticMaxPageSize) {
      throw const FormatException('Event page exceeded its bound.');
    }
    final matched = <int, String>{};
    var previous = 0;
    for (final row in rows) {
      final event = VfDiagnosticEvent.fromJson(row as Map<String, Object?>);
      if (event.identity != identity || event.sequence <= previous) {
        throw const FormatException(
          'An event has a different owner or sequence.',
        );
      }
      previous = event.sequence;
      if (event.traceId != traceId) continue;
      final safeData = _canonical(sanitizeVfDiagnosticFields(event.data));
      if (!isVfDiagnosticId(event.operation) ||
          !isVfDiagnosticId(event.category) ||
          !isVfDiagnosticId(event.severity) ||
          (event.scopeId != null && !isVfDiagnosticId(event.scopeId!)) ||
          (event.moduleId != null && !isVfDiagnosticId(event.moduleId!)) ||
          jsonEncode(safeData) != jsonEncode(_canonical(event.data))) {
        throw const FormatException('Invalid or unclassified trace fields.');
      }
      matched[event.sequence] = jsonEncode([
        event.time.toUtc().toIso8601String(),
        event.category,
        event.severity,
        event.operation,
        event.scopeId,
        event.moduleId,
        safeData,
      ]);
    }
    if (matched.isEmpty) {
      throw const FormatException('A bounded page lacks this trace.');
    }
    reference ??= matched;
    if (reference.length != matched.length ||
        reference.entries.any((entry) => matched[entry.key] != entry.value)) {
      throw const FormatException('Trace operations do not match.');
    }
    observations[sources[index]] = matched.length;
  }
  return {
    'status': 'pass',
    'identity': selected!.toJson(),
    'observations': observations,
  };
}

Object? _canonical(Object? value) {
  return switch (value) {
    final Map<String, Object?> map => {
      for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
    },
    final List<Object?> values => values.map(_canonical).toList(),
    _ => value,
  };
}
