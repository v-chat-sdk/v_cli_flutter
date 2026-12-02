import 'package:vf_devtools_app/src/devtools_material.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../inspection_state.dart';
import 'bounded_value_view.dart';

/// Displays bounded, redacted diagnostic events with cursor-gap visibility,
/// client-side read-only filters, and bounded pagination.
final class EventsPanel extends StatelessWidget {
  const EventsPanel({
    super.key,
    required this.state,
    required this.onLoadMore,
    required this.onCategoryChanged,
    required this.onSeverityChanged,
    required this.onSearchChanged,
  });

  final VfInspectionState state;
  final VoidCallback onLoadMore;
  final ValueChanged<String?> onCategoryChanged;
  final ValueChanged<String?> onSeverityChanged;
  final ValueChanged<String> onSearchChanged;

  @override
  Widget build(BuildContext context) {
    final events = state.filteredEvents;
    final gap = state.retentionGap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (state.cursorStatus == VfCursorStatus.retentionGap ||
            state.retentionGap != null)
          Container(
            key: const Key('vf_retention_gap_banner'),
            width: double.infinity,
            color: Theme.of(context).colorScheme.tertiaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              gap != null
                  ? 'Retention gap: sequences ${gap.first}–${gap.last} were evicted.'
                  : 'Retention gap detected: older events were evicted before this cursor.',
            ),
          ),
        if (state.eventOversized)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('The next event exceeds the page size limit.'),
          ),
        if (state.eventsDroppedLocally > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(
              'View buffer bounded: ${state.eventsDroppedLocally} oldest '
              'event(s) trimmed locally.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: TextField(
                  key: const Key('vf_event_search_field'),
                  decoration: const InputDecoration(
                    labelText: 'Filter events',
                    hintText: 'operation, category, scope',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: onSearchChanged,
                ),
              ),
              DropdownButton<String?>(
                key: const Key('vf_category_filter'),
                value:
                    state.availableEventCategories.contains(
                      state.eventCategoryFilter,
                    )
                    ? state.eventCategoryFilter
                    : null,
                hint: const Text('All categories'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All categories'),
                  ),
                  for (final category in state.availableEventCategories)
                    DropdownMenuItem<String?>(
                      value: category,
                      child: Text(category),
                    ),
                ],
                onChanged: onCategoryChanged,
              ),
              DropdownButton<String?>(
                key: const Key('vf_severity_filter'),
                value:
                    state.availableEventSeverities.contains(
                      state.eventSeverityFilter,
                    )
                    ? state.eventSeverityFilter
                    : null,
                hint: const Text('All severities'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All severities'),
                  ),
                  for (final severity in state.availableEventSeverities)
                    DropdownMenuItem<String?>(
                      value: severity,
                      child: Text(severity),
                    ),
                ],
                onChanged: onSeverityChanged,
              ),
              OutlinedButton(
                key: const Key('vf_load_more_events_button'),
                onPressed:
                    state.isBusy || state.isDemoMode || state.handshake == null
                    ? null
                    : onLoadMore,
                child: const Text('Load Newer Events'),
              ),
              Text(
                'Showing ${events.length} of ${state.events.length} '
                '(cursor: ${state.nextSequence ?? '-'})',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: events.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No diagnostic events match the current view.'),
                  ),
                )
              : ListView.separated(
                  itemCount: events.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) =>
                      _buildEventTile(context, events[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildEventTile(BuildContext context, VfDiagnosticEvent event) =>
      ExpansionTile(
        key: Key('vf_event_tile_${event.sequence}'),
        dense: true,
        title: Text(
          '#${event.sequence} [${event.severity}] '
          '${event.category}.${event.operation}',
        ),
        subtitle: Text(
          [
            event.time.toUtc().toIso8601String(),
            if (event.scopeId != null) 'scope=${event.scopeId}',
            if (event.moduleId != null) 'module=${event.moduleId}',
            if (event.traceId != null) 'trace=${event.traceId}',
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: BoundedValueView(value: event.data),
          ),
        ],
      );
}
