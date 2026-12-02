import 'dart:convert';

import 'package:vf_core/vf_core.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

/// Scalar update accepted from an explicitly observed controller.
typedef VfControllerInspectionUpdate = ({
  String lifecycle,
  int signalCount,
  int computedCount,
  int writeCount,
});

typedef _ObservedController = ({
  WeakReference<VfScope> owner,
  String scopeId,
  VfControllerInspectionUpdate metadata,
});

/// Metadata providers for one runtime. Optional engines opt in through
/// [observeController]; inspection never resolves an application dependency.
final class VfScopeInspection {
  VfScopeInspection._(this._root, this._policy);

  static const _rowLimit = 16;
  static const _phases = {'created', 'initializing', 'ready', 'disposing'};
  final VfScope _root;
  final VfDiagnosticsConfig _policy;
  final _controllers = <String, _ObservedController>{};
  final _controllerInspectors = <VfInspectorRegistration>[];
  int _nextController = 0;
  int _omitted = 0;

  bool get _observationEnabled =>
      _controllerInspectors.any((registration) => !registration.isDisposed);

  /// Installs the enabled namespaces within the configured inspector budget.
  static VfScopeInspection register({
    required VfScope root,
    required VfDiagnostics diagnostics,
    required VfDiagnosticsConfig policy,
  }) {
    if (root.parent != null) {
      throw ArgumentError('Scope inspection requires a runtime root.');
    }
    final inspection = VfScopeInspection._(root, policy);
    if (!diagnostics.isEnabled) return inspection;
    var used = diagnostics is VfDiagnosticRegistry
        ? diagnostics.inspectorCount
        : 0;
    final inspectors = <String, VfSnapshotInspector>{
      'vf.scopes': inspection._scopes,
      'vf.dependencies': inspection._dependencies,
      'vf.controllers': () => inspection._observed(state: false),
      'vf.state': () => inspection._observed(state: true),
    };
    for (final entry in inspectors.entries) {
      if (used >= policy.maxInspectors) break;
      if (policy.allowedNamespaces?.contains(entry.key) == false) continue;
      final registration = diagnostics.registerInspector(
        namespace: entry.key,
        ownerId: root.id,
        allowedKeys: const {'truncated', 'items'},
        inspector: entry.value,
      );
      used++;
      if (entry.key == 'vf.controllers' || entry.key == 'vf.state') {
        inspection._controllerInspectors.add(registration);
      }
    }
    return inspection;
  }

  /// Pass this tear-off as the scoped controller's optional observer.
  ///
  /// The returned sink accepts only fixed phases and nonnegative counts.
  /// The adapter must publish 'disposed' once at teardown, including when
  /// its owner closes. Once all 16 observation slots are occupied, additional
  /// observations contribute only to the truncation indicator until disposed.
  /// Only scope IDs, weak owners and scalar metadata are retained. Controller
  /// IDs are local to this runtime/session.
  void Function(VfControllerInspectionUpdate)? observeController(
    VfScope owner,
  ) {
    if (!_observationEnabled ||
        !identical(owner.root, _root) ||
        !owner.isOpen) {
      return null;
    }
    _pruneOwners();
    if (_controllers.length == _rowLimit) {
      _omitted++;
      var active = true;
      return (metadata) {
        if (active && metadata.lifecycle == 'disposed') {
          active = false;
          _omitted--;
        }
      };
    }
    final id = 'controller-${++_nextController}';
    final scopeId = owner.id;
    final reference = WeakReference(owner);
    _controllers[id] = (
      owner: reference,
      scopeId: scopeId,
      metadata: (
        lifecycle: 'created',
        signalCount: 0,
        computedCount: 0,
        writeCount: 0,
      ),
    );
    return (metadata) {
      if (!_observationEnabled) {
        _controllers.clear();
      } else if (metadata.lifecycle == 'disposed') {
        _controllers.remove(id);
      } else if (_controllers.containsKey(id) &&
          _phases.contains(metadata.lifecycle) &&
          metadata.signalCount >= 0 &&
          metadata.computedCount >= 0 &&
          metadata.writeCount >= 0) {
        _controllers[id] = (
          owner: reference,
          scopeId: scopeId,
          metadata: metadata,
        );
      }
    };
  }

  void _pruneOwners() => _controllers.removeWhere(
    (_, controller) =>
        controller.owner.target?.cancellation.isCancelled != false,
  );

  Map<String, Object?> _scopes() {
    final tree = _root.snapshotTree(maxScopes: _rowLimit, maxRegistrations: 0);
    return _section(tree.scopes, truncated: tree.scopesTruncated);
  }

  Map<String, Object?> _dependencies() {
    final tree = _root.snapshotTree(
      maxScopes: _rowLimit,
      maxRegistrations: _rowLimit,
    );
    final items = tree.registrations.map((binding) {
      final type = binding['type'] as String;
      return {
        'bindingId': binding['bindingId'],
        'ownerScopeId': binding['ownerScopeId'],
        'kind': binding['kind'],
        'ownership': binding['ownership'],
        'state': binding['state'],
        'type': type.length <= 64 ? type : '[TRUNCATED]',
        'qualified': binding['qualified'],
        if (binding.containsKey('overridesBindingId'))
          'overridesBindingId': binding['overridesBindingId'],
      };
    });
    return _section(items, truncated: tree.registrationsTruncated);
  }

  Map<String, Object?> _observed({required bool state}) {
    _pruneOwners();
    final items = _controllers.entries.map((entry) {
      final controller = entry.value;
      return {
        'controllerId': entry.key,
        'scopeId': controller.scopeId,
        if (!state) 'lifecycle': controller.metadata.lifecycle,
        if (state) ...{
          'signalCount': controller.metadata.signalCount,
          'computedCount': controller.metadata.computedCount,
          'writeCount': controller.metadata.writeCount,
        },
      };
    });
    return _section(items, truncated: _omitted > 0);
  }

  // Fit complete rows before the registry's retention and export passes. An
  // oversized list would otherwise be removed as one top-level value.
  Map<String, Object?> _section(
    Iterable<Map<String, Object?>> source, {
    required bool truncated,
  }) {
    final items = <Map<String, Object?>>[];
    var bytes = '{"truncated":false,"items":[]}'.length;
    for (final row in source) {
      final cost =
          utf8.encode(jsonEncode(row)).length + (items.isEmpty ? 0 : 1);
      if (items.length >= _policy.maxEntriesPerCollection ||
          row.length > _policy.maxEntriesPerCollection ||
          row.keys.any((key) => key.length > _policy.maxStringLength) ||
          row.values.whereType<String>().any(
            (value) => value.length > _policy.maxStringLength,
          ) ||
          _policy.maxNestingDepth < 2 ||
          bytes + cost > _policy.maxPayloadBytes) {
        truncated = true;
        break;
      }
      bytes += cost;
      items.add(row);
    }
    return {'truncated': truncated, 'items': items};
  }
}
