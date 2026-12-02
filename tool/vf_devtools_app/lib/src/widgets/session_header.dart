import 'package:vf_devtools_app/src/devtools_material.dart';

import '../inspection_state.dart';
import '../session_target.dart';

/// Top bar displaying connection status, verified VF session identity, and
/// credential-free App ID / Environment target controls.
final class SessionHeader extends StatefulWidget {
  const SessionHeader({
    super.key,
    required this.state,
    required this.onAttachTarget,
    required this.onRefresh,
    required this.onToggleDemo,
  });

  final VfInspectionState state;
  final ValueChanged<VfSessionTarget> onAttachTarget;
  final VoidCallback onRefresh;
  final VoidCallback onToggleDemo;

  @override
  State<SessionHeader> createState() => _SessionHeaderState();
}

final class _SessionHeaderState extends State<SessionHeader> {
  late final TextEditingController _appIdController;
  late final TextEditingController _environmentController;

  @override
  void initState() {
    super.initState();
    _appIdController = TextEditingController(
      text: widget.state.target?.appId ?? '',
    );
    _environmentController = TextEditingController(
      text: widget.state.target?.environment ?? 'dev',
    );
  }

  @override
  void didUpdateWidget(SessionHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newTarget = widget.state.target;
    if (newTarget != oldWidget.state.target && newTarget != null) {
      if (_appIdController.text != newTarget.appId) {
        _appIdController.text = newTarget.appId;
      }
      if (_environmentController.text != newTarget.environment) {
        _environmentController.text = newTarget.environment;
      }
    }
  }

  @override
  void dispose() {
    _appIdController.dispose();
    _environmentController.dispose();
    super.dispose();
  }

  void _submitTarget() {
    widget.onAttachTarget(
      VfSessionTarget(
        appId: _appIdController.text.trim(),
        environment: _environmentController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final handshake = state.handshake;
    final protocol = handshake?.protocolVersion;
    final protocolLabel = protocol == null ? '' : ' · Protocol v$protocol';
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'VF Diagnostics (Read-Only$protocolLabel)',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Chip(
                  key: const Key('vf_status_chip'),
                  label: Text(_statusLabel(state.status)),
                ),
                if (state.isBusy)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                OutlinedButton.icon(
                  key: const Key('vf_refresh_button'),
                  onPressed:
                      state.isBusy || state.isDemoMode || !state.isHostConnected
                      ? null
                      : widget.onRefresh,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Refresh'),
                ),
                TextButton(
                  key: const Key('vf_demo_toggle_button'),
                  onPressed: widget.onToggleDemo,
                  child: Text(
                    state.isDemoMode ? 'Exit Demo Fixture' : 'Demo Fixture',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    key: const Key('vf_app_id_field'),
                    controller: _appIdController,
                    decoration: const InputDecoration(
                      labelText: 'App ID',
                      hintText: 'com.example.my_app',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _submitTarget(),
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: TextField(
                    key: const Key('vf_environment_field'),
                    controller: _environmentController,
                    decoration: const InputDecoration(
                      labelText: 'Environment',
                      hintText: 'dev',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _submitTarget(),
                  ),
                ),
                FilledButton(
                  key: const Key('vf_attach_button'),
                  onPressed: state.isBusy || !state.isHostConnected
                      ? null
                      : _submitTarget,
                  child: Text(
                    state.status == VfInspectionStatus.stale
                        ? 'Re-attach Session'
                        : 'Attach Session',
                  ),
                ),
              ],
            ),
            if (handshake != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _metadataChip('App', handshake.identity.appId),
                  _metadataChip('Env', handshake.identity.environment),
                  _metadataChip('Instance', handshake.identity.instanceId),
                  _metadataChip('Session', handshake.identity.sessionId),
                  _metadataChip(
                    'MCP',
                    handshake.mcpAllowed ? 'allowed' : 'denied',
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _metadataChip(String label, String value) => Semantics(
    label: '$label: $value',
    child: Chip(
      visualDensity: VisualDensity.compact,
      label: Text('$label: $value'),
    ),
  );

  String _statusLabel(VfInspectionStatus status) => switch (status) {
    VfInspectionStatus.disconnected => 'Disconnected',
    VfInspectionStatus.unavailable => 'Unavailable',
    VfInspectionStatus.awaitingTarget => 'Select Target',
    VfInspectionStatus.loading => 'Loading',
    VfInspectionStatus.connected => 'Connected',
    VfInspectionStatus.stale => 'Stale Session',
    VfInspectionStatus.error => 'Error',
    VfInspectionStatus.demo => 'Demo Fixture',
  };
}
