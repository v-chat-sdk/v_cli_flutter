import 'package:material_ui/material_ui.dart';
import 'package:playground/features/home/playground_fixture.dart';
import 'package:playground/features/home/playground_lab.dart';
import 'package:playground/framework/vf.dart';

import 'activity_controller.dart';

final class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key, required this.controller});

  final ActivityController controller;

  @override
  Widget build(BuildContext context) {
    final lab = VfScopeBinding.of(context).find(PlaygroundLab.key);
    return Scaffold(
      appBar: AppBar(title: const Text('Activity timeline')),
      body: !lab.hasTimeline
          ? const Center(
              child: Text('Diagnostics are disabled in this environment.'),
            )
          : FutureBuilder<List<VfDiagnosticEvent>>(
              future: lab.readTimeline(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('Could not read activity.'));
                }
                final entries = snapshot.data;
                if (entries == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return VfWatch(builder: (_) => _buildTimeline(entries));
              },
            ),
    );
  }

  Widget _buildTimeline(List<VfDiagnosticEvent> entries) {
    final onlyWarnings = controller.warningsOnly.value;
    final shown = entries.where(
      (entry) => !onlyWarnings || entry.severity == 'warning',
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 36),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('All events')),
                      ButtonSegment(value: true, label: Text('Warnings')),
                    ],
                    selected: {onlyWarnings},
                    onSelectionChanged: (selection) =>
                        controller.filterWarnings(selection.single),
                  ),
                ),
                const SizedBox(height: 20),
                if (shown.isEmpty)
                  Text(
                    onlyWarnings
                        ? 'No warning events.'
                        : 'Run a fixture to see its activity here.',
                  ),
                for (final entry in shown)
                  Card.outlined(child: _buildEvent(entry)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEvent(VfDiagnosticEvent entry) {
    final warning = entry.severity == 'warning';
    final (fixture, summary) = switch (entry.data) {
      {
        'code': String code,
        'completedCount': int accepted,
        'failedCount': int rejected,
      } =>
        (_fixtureLabel(code), batchSummary(accepted, rejected)),
      _ => ('Fixture', 'Details unavailable'),
    };
    return ListTile(
      leading: Icon(
        warning ? Icons.warning_amber_outlined : Icons.check_circle_outline,
      ),
      title: Text(fixture),
      subtitle: Text(summary),
      trailing: Text(warning ? 'Warning' : 'Info'),
    );
  }
}

String _fixtureLabel(String code) => switch (code) {
  'cleanBatch' => PlaygroundFixture.cleanBatch.label,
  'mixedBatch' => PlaygroundFixture.mixedBatch.label,
  _ => 'Fixture',
};
