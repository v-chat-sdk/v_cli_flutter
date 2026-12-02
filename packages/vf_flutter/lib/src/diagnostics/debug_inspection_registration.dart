import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

import 'inspection_dispatcher.dart';

final _sdkRegistration = DebugInspectionRegistration(
  (method, handler) =>
      Zone.root.run(() => developer.registerExtension(method, handler)),
);

/// Attaches eligible diagnostics to the isolate's debug service extension.
void registerDebugInspection({
  required VfValidatedConfig config,
  required VfScope root,
  required VfDiagnostics diagnostics,
}) {
  if (kDebugMode) {
    _sdkRegistration.register(
      config: config,
      root: root,
      diagnostics: diagnostics,
    );
  }
}

/// Routes the isolate's fixed SDK extension handlers to live VF runtimes.
final class DebugInspectionRegistration {
  DebugInspectionRegistration(this._registerExtension);

  final void Function(String, developer.ServiceExtensionHandler)
  _registerExtension;
  final _installedMethods = <String>{};
  final _live = <String, InspectionDispatcher>{};

  void register({
    required VfValidatedConfig config,
    required VfScope root,
    required VfDiagnostics diagnostics,
  }) {
    if (!kDebugMode ||
        !config.effectiveInspectionEnabled ||
        !root.isOpen ||
        !diagnostics.isEnabled) {
      return;
    }
    final dispatcher = InspectionDispatcher(
      root: root,
      diagnostics: diagnostics,
      mcpAllowed:
          config.effectiveMcpEnabled &&
          config.environmentRole != VfEnvironmentRole.production,
      productionDebugAllowed:
          config.environmentRole == VfEnvironmentRole.production &&
          config.activeEnvironment.inspectionEnabled == true,
    );
    final identity = dispatcher.identity;
    final instanceId = identity.instanceId;
    if (_live.containsKey(instanceId)) {
      throw StateError('VF inspection instance already attached.');
    }

    // Service extensions cannot be unregistered. Install methods once in
    // this isolate, with no individual runtime captured by their handlers.
    for (final method in [
      inspectionSessionMethod,
      inspectionSnapshotMethod,
      inspectionEventsMethod,
    ]) {
      if (!_installedMethods.contains(method)) {
        _registerExtension(method, _handle);
        _installedMethods.add(method);
      }
    }
    root.own(
      dispatcher,
      dispose: (_) {
        _live.remove(instanceId);
      },
    );
    _live[instanceId] = dispatcher;
  }

  Future<developer.ServiceExtensionResponse> _handle(
    String method,
    Map<String, String> parameters,
  ) async {
    try {
      return await _dispatch(method, parameters);
    } on Object {
      // Avoid sending untrusted callback errors, stack traces or input.
      return _error('inspection_failed');
    }
  }

  Future<developer.ServiceExtensionResponse> _dispatch(
    String method,
    Map<String, String> parameters,
  ) async {
    final projectId = parameters['projectId'];
    final roleAware = projectId != null;
    final clientName = parameters['client'] ?? (roleAware ? '' : 'cli');
    final client = VfDiagnosticClient.values.asNameMap()[clientName];
    final appId = parameters['appId'] ?? '';
    final environment = parameters['environment'] ?? '';
    final instanceId = parameters['instanceId'];
    final sessionId = parameters['sessionId'];
    if (client == null ||
        (!roleAware &&
            client != VfDiagnosticClient.cli &&
            client != VfDiagnosticClient.mcp) ||
        !isVfDiagnosticId(appId) ||
        !isVfDiagnosticId(environment) ||
        (roleAware && !isVfDiagnosticId(projectId)) ||
        (instanceId == null) != (sessionId == null) ||
        (instanceId != null && !isVfDiagnosticId(instanceId)) ||
        (sessionId != null && !isVfDiagnosticId(sessionId)) ||
        (method != inspectionSessionMethod && instanceId == null)) {
      return _error('invalid_params');
    }

    bool matches(InspectionDispatcher runtime) {
      final identity = runtime.identity;
      return runtime.isOpen &&
          identity.appId == appId &&
          identity.environment == environment &&
          (!roleAware || identity.appId == projectId) &&
          (parameters['role'] == null ||
              parameters['role'] == identity.role?.name) &&
          (parameters['buildMode'] == null ||
              parameters['buildMode'] == identity.buildMode?.name) &&
          (instanceId == null || identity.instanceId == instanceId) &&
          (sessionId == null || identity.sessionId == sessionId);
    }

    final InspectionDispatcher? selected;
    if (instanceId == null) {
      InspectionDispatcher? match;
      for (final runtime in _live.values) {
        if (matches(runtime)) {
          if (match != null) return _error('ambiguous_session');
          match = runtime;
        }
      }
      selected = match;
    } else {
      selected = _live[instanceId];
    }

    if (selected == null || !matches(selected)) {
      return _error('session_not_found');
    }
    final result = roleAware
        ? await selected.readRoleAware(method, parameters, client: client)
        : await selected.read(
            method,
            parameters,
            isMcp: client == VfDiagnosticClient.mcp,
          );
    if (!selected.isOpen) return _error('session_not_found');
    return developer.ServiceExtensionResponse.result(jsonEncode(result));
  }

  static developer.ServiceExtensionResponse _error(String code) =>
      developer.ServiceExtensionResponse.result(
        jsonEncode(inspectionError(code)),
      );
}
