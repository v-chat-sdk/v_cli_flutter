import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_devtools_app/src/devtools_material.dart';

import 'src/inspection_controller.dart';
import 'src/inspection_state.dart';
import 'src/widgets/events_panel.dart';
import 'src/widgets/namespace_panel.dart';
import 'src/widgets/session_header.dart';

export 'src/demo_fixture.dart';
export 'src/events_page.dart';
export 'src/inspection_controller.dart';
export 'src/inspection_error.dart';
export 'src/inspection_gateway.dart';
export 'src/inspection_protocol.dart';
export 'src/inspection_state.dart';
export 'src/session_handshake.dart';
export 'src/session_target.dart';
export 'src/vm_service_inspection_gateway.dart';

/// Read-only VF DevTools inspection view for bounded namespaces and events.
final class VfInspectionView extends StatelessWidget {
  const VfInspectionView({super.key, required this.controller});

  final VfInspectionController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final state = controller.state;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SessionHeader(
            state: state,
            onAttachTarget: (target) =>
                unawaited(controller.attachTarget(target)),
            onRefresh: () => unawaited(controller.refresh()),
            onToggleDemo: state.isDemoMode
                ? controller.exitDemoFixture
                : controller.loadDemoFixture,
          ),
          if (state.isDemoMode) _buildDemoBanner(context),
          if (state.errorMessage != null && !state.isDemoMode)
            _buildStatusBanner(context, state),
          Expanded(child: _buildBody(context, state)),
        ],
      );
    },
  );

  Widget _buildDemoBanner(BuildContext context) => Container(
    key: const Key('vf_demo_banner'),
    width: double.infinity,
    color: Theme.of(context).colorScheme.secondaryContainer,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: const Text(
      'DEMO FIXTURE — NOT LIVE DATA. Select a connected VF session to inspect '
      'real runtime diagnostics.',
    ),
  );

  Widget _buildStatusBanner(BuildContext context, VfInspectionState state) {
    final colorScheme = Theme.of(context).colorScheme;
    final background = state.status == VfInspectionStatus.stale
        ? colorScheme.tertiaryContainer
        : colorScheme.errorContainer;
    return Container(
      key: const Key('vf_error_banner'),
      width: double.infinity,
      color: background,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(state.errorMessage!),
    );
  }

  Widget _buildBody(BuildContext context, VfInspectionState state) {
    if (!state.isDemoMode &&
        state.snapshot == null &&
        state.events.isEmpty &&
        state.status != VfInspectionStatus.connected) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _emptyStateMessage(state),
            key: const Key('vf_empty_state_text'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(key: const Key('vf_tab_namespaces'), text: 'Overview'),
              const Tab(key: Key('vf_tab_ownership'), text: 'Ownership'),
              Tab(
                key: const Key('vf_tab_events'),
                text: 'Operations (${state.events.length})',
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                NamespacePanel(
                  snapshot: state.snapshot,
                  selectedNamespace: state.selectedNamespace,
                  onSelectNamespace: controller.selectNamespace,
                ),
                NamespacePanel(
                  snapshot: _ownership(state.snapshot),
                  selectedNamespace: state.selectedNamespace,
                  onSelectNamespace: controller.selectNamespace,
                ),
                EventsPanel(
                  state: state,
                  onLoadMore: () => unawaited(controller.loadMoreEvents()),
                  onCategoryChanged: (value) => controller.setEventFilters(
                    category: value,
                    clearCategory: value == null,
                  ),
                  onSeverityChanged: (value) => controller.setEventFilters(
                    severity: value,
                    clearSeverity: value == null,
                  ),
                  onSearchChanged: (query) =>
                      controller.setEventFilters(searchQuery: query),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static VfDiagnosticSnapshot? _ownership(VfDiagnosticSnapshot? snapshot) {
    if (snapshot == null) return null;
    const namespaces = {
      'vf.scopes',
      'vf.dependencies',
      'vf.controllers',
      'vf.state',
    };
    return VfDiagnosticSnapshot(
      identity: snapshot.identity,
      time: snapshot.time,
      sequence: snapshot.sequence,
      partial: snapshot.partial,
      sections: {
        for (final entry in snapshot.sections.entries)
          if (namespaces.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  String _emptyStateMessage(VfInspectionState state) => switch (state.status) {
    VfInspectionStatus.disconnected =>
      'Waiting for Flutter DevTools to attach to an authorized debug app. '
          'VF DevTools uses the parent DevTools connection and never asks for '
          'a raw VM Service URI.',
    VfInspectionStatus.unavailable =>
      'VF debug inspection is unavailable on the connected app.',
    VfInspectionStatus.awaitingTarget =>
      'Connected to an authorized Flutter app with VF inspection enabled. '
          'Enter App ID and Environment above to attach to the live session.',
    VfInspectionStatus.loading => 'Loading VF diagnostics...',
    VfInspectionStatus.stale => 'The previous VF session is stale. Re-attach to inspect the live runtime.',
    VfInspectionStatus.error =>
      'Unable to read VF diagnostics from the connected session.',
    VfInspectionStatus.connected || VfInspectionStatus.demo => '',
  };
}
