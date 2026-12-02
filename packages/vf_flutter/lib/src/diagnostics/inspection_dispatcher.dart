import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

const inspectionSessionMethod = 'ext.vf.session';
const inspectionSnapshotMethod = 'ext.vf.snapshot';
const inspectionEventsMethod = 'ext.vf.events';

Map<String, Object?> inspectionError(String code) => {
  'version': vfDiagnosticProtocolVersion,
  'error': code,
};

/// Reads the public diagnostics surfaces of one open runtime.
final class InspectionDispatcher {
  InspectionDispatcher({
    required this._root,
    required this._diagnostics,
    required this._mcpAllowed,
    required this._productionDebugAllowed,
  });

  static const _maxAfter = 9007199254740991; // Maximum exact JS integer.
  static final _nonDecimal = RegExp(r'[^0-9]');

  final VfScope _root;
  final VfDiagnostics _diagnostics;
  final bool _mcpAllowed;
  final bool _productionDebugAllowed;

  VfDiagnosticIdentity get identity => _diagnostics.identity;
  bool get isOpen => _root.isOpen && _diagnostics.isEnabled;

  Future<Map<String, Object?>> readRoleAware(
    String method,
    Map<String, String> parameters, {
    required VfDiagnosticClient client,
  }) async {
    final diagnostics = _diagnostics;
    if (!isOpen ||
        !identity.isRoleAware ||
        diagnostics is! VfDiagnosticRegistry) {
      return inspectionError('session_not_found');
    }
    final production = identity.role == VfDiagnosticRole.production;
    final handshake = VfDiagnosticHandshake(
      projectId: identity.appId,
      identity: identity,
      inspectionEnabled: true,
      mcpEnabled: _mcpAllowed,
      automaticCaptureEnabled: !production,
    );
    // The developer service owns its connection authentication. The host
    // reader separately verifies the actual VM connection before every read.
    final denial = handshake.denialFor(
      client: client,
      authenticatedLocalConnection: true,
      expectedProjectId: parameters['projectId']!,
      expectedIdentity: identity,
      allowedClients: VfDiagnosticClient.values.toSet(),
      allowProductionDebug: _productionDebugAllowed,
    );
    if (denial != null) {
      return inspectionError(switch (denial) {
        VfDiagnosticDenial.productionDenied => 'production_denied',
        VfDiagnosticDenial.clientDisabled => 'client_disabled',
        _ => 'unauthorized',
      });
    }
    if (method == inspectionSessionMethod) return handshake.toJson();

    final limit = _parseDecimal(
      parameters['limit'] ?? '$vfDiagnosticDefaultPageSize',
      max: vfDiagnosticMaxPageSize,
    );
    final maxBytes = _parseDecimal(
      parameters['maxBytes'] ?? '$vfDiagnosticMaxPageBytes',
      max: vfDiagnosticMaxPageBytes,
    );
    if (limit == null || limit == 0 || maxBytes == null || maxBytes == 0) {
      return inspectionError('invalid_params');
    }
    try {
      final filterJson = _parseMap(parameters['filter'] ?? '{}');
      final rawCursor = parameters['cursor'];
      final cursorJson = rawCursor == null ? null : _parseMap(rawCursor);
      switch (method) {
        case inspectionEventsMethod:
          final filter = VfDiagnosticEventFilter.fromJson(filterJson);
          final after = parameters['after'];
          if (after != null && cursorJson != null) {
            return inspectionError('invalid_params');
          }
          final sequence = _parseDecimal(after ?? '0', max: _maxAfter);
          if (sequence == null) return inspectionError('invalid_params');
          final cursor = cursorJson != null
              ? vfDiagnosticEventCursorFromJson(cursorJson)
              : after == null
              ? null
              : (identity: identity, filter: filter, after: sequence);
          return vfDiagnosticEventPageToJson(
            diagnostics.readEventPage(
              identity: identity,
              filter: filter,
              cursor: cursor,
              limit: limit,
              maxBytes: maxBytes,
              cancellation: _root.cancellation,
            ),
          );
        case inspectionSnapshotMethod:
          if (parameters.containsKey('after')) {
            return inspectionError('invalid_params');
          }
          return vfDiagnosticSnapshotPageToJson(
            await diagnostics.readSnapshotPage(
              identity: identity,
              filter: vfDiagnosticSnapshotFilterFromJson(filterJson),
              cursor: cursorJson == null
                  ? null
                  : vfDiagnosticSnapshotCursorFromJson(cursorJson),
              limit: limit,
              maxBytes: maxBytes,
              cancellation: _root.cancellation,
            ),
          );
        default:
          return inspectionError('invalid_params');
      }
    } on FormatException {
      return inspectionError('invalid_params');
    } on ArgumentError {
      return inspectionError('invalid_params');
    }
  }

  static Map<String, Object?> _parseMap(String value) {
    if (value.length <= 4096) {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, Object?>) return decoded;
    }
    throw const FormatException('Invalid diagnostic selector.');
  }

  Future<Map<String, Object?>> read(
    String method,
    Map<String, String> parameters, {
    required bool isMcp,
  }) async {
    if (!isOpen) return inspectionError('session_not_found');
    if (isMcp && !_mcpAllowed) return inspectionError('unauthorized');

    switch (method) {
      case inspectionSessionMethod:
        return {
          'version': vfDiagnosticProtocolVersion,
          'identity': identity.toJson(),
          'mcpAllowed': _mcpAllowed,
        };
      case inspectionSnapshotMethod:
        final snapshot = await _diagnostics.snapshot();
        return snapshot.toJson();
      case inspectionEventsMethod:
        final after = _parseDecimal(parameters['after'] ?? '0', max: _maxAfter);
        final limit = _parseDecimal(parameters['limit'] ?? '50', max: 100);
        if (after == null || limit == null || limit == 0) {
          return inspectionError('invalid_params');
        }
        final page = await _diagnostics.readEvents(
          sessionId: identity.sessionId,
          after: after,
          limit: limit,
        );
        return {
          'version': vfDiagnosticProtocolVersion,
          'identity': identity.toJson(),
          'status': page.status.name,
          'nextSequence': page.nextSequence,
          'events': [for (final event in page.events) event.toJson()],
        };
      default:
        return inspectionError('invalid_params');
    }
  }

  static int? _parseDecimal(String value, {required int max}) {
    if (value.isEmpty || value.length > 16 || _nonDecimal.hasMatch(value)) {
      return null;
    }
    final number = int.tryParse(value, radix: 10);
    return number != null && number <= max ? number : null;
  }
}
