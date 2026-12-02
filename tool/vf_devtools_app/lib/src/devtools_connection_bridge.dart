import 'dart:async';

import 'package:devtools_extensions/devtools_extensions.dart';
import 'package:vf_devtools_app/src/devtools_material.dart';

import '../inspection_view.dart';

/// Bridges DevTools' parent-authorized [serviceManager] lifecycle into
/// [VfInspectionController] without exposing or requesting any raw URI.
final class DevToolsConnectionBridge extends StatefulWidget {
  const DevToolsConnectionBridge({super.key, this.initialTarget});

  final VfSessionTarget? initialTarget;

  @override
  State<DevToolsConnectionBridge> createState() =>
      _DevToolsConnectionBridgeState();
}

final class _DevToolsConnectionBridgeState
    extends State<DevToolsConnectionBridge> {
  late final VfInspectionController _controller;

  @override
  void initState() {
    super.initState();
    _controller = VfInspectionController(
      initialTarget:
          widget.initialTarget ?? VfSessionTarget.tryFromUri(Uri.base),
    );
    serviceManager.connectedState.addListener(_handleConnectionChanged);
    serviceManager.isolateManager.mainIsolate.addListener(
      _handleIsolateChanged,
    );
    _handleConnectionChanged();
  }

  void _handleConnectionChanged() {
    final isConnected = serviceManager.connectedState.value.connected;
    final vmService = serviceManager.service;
    if (isConnected && vmService != null) {
      unawaited(
        _controller.onHostConnected(VmServiceInspectionGateway(vmService)),
      );
      return;
    }
    _controller.onHostDisconnected();
  }

  void _handleIsolateChanged() {
    final mainIsolateId = serviceManager.isolateManager.mainIsolate.value?.id;
    _controller.onIsolateChanged(mainIsolateId);
  }

  @override
  void dispose() {
    serviceManager.connectedState.removeListener(_handleConnectionChanged);
    serviceManager.isolateManager.mainIsolate.removeListener(
      _handleIsolateChanged,
    );
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      VfInspectionView(controller: _controller);
}
