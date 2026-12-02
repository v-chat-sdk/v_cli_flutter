import 'package:vf_devtools_app/src/devtools_material.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../inspection_protocol.dart';
import 'bounded_value_view.dart';

/// Displays real, bounded, read-only snapshot namespaces returned by
/// `ext.vf.snapshot`, recognizing canonical VF namespaces alongside additional
/// runtime module sections.
final class NamespacePanel extends StatelessWidget {
  const NamespacePanel({
    super.key,
    required this.snapshot,
    required this.selectedNamespace,
    required this.onSelectNamespace,
  });

  final VfDiagnosticSnapshot? snapshot;
  final String? selectedNamespace;
  final ValueChanged<String> onSelectNamespace;

  @override
  Widget build(BuildContext context) {
    final current = snapshot;
    if (current == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No snapshot loaded for this session yet.'),
        ),
      );
    }
    final allNamespaces = sortSnapshotNamespaces(current.sections.keys);
    if (allNamespaces.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No snapshot namespaces are registered in this runtime.'),
        ),
      );
    }
    final visibleNamespaces = allNamespaces
        .take(vfMaxRenderedNamespaces)
        .toList(growable: false);
    final omittedNamespaces = allNamespaces.length - visibleNamespaces.length;
    final activeKey =
        selectedNamespace != null &&
            visibleNamespaces.contains(selectedNamespace)
        ? selectedNamespace!
        : visibleNamespaces.first;
    final activeLabel = vfCanonicalNamespaceLabels[activeKey];
    final activeSection = current.sections[activeKey];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Snapshot #${current.sequence} · '
                '${current.time.toUtc().toIso8601String()}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (current.partial)
                const Chip(
                  key: Key('vf_partial_snapshot_badge'),
                  label: Text('Partial snapshot (some inspectors unavailable)'),
                ),
              if (omittedNamespaces > 0)
                Text(
                  '+$omittedNamespaces more namespace(s) bounded',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 240,
                child: ListView.builder(
                  itemCount: visibleNamespaces.length,
                  itemBuilder: (context, index) {
                    final key = visibleNamespaces[index];
                    final label = vfCanonicalNamespaceLabels[key];
                    final section = current.sections[key];
                    final unavailable = _isUnavailableSection(section);
                    return ListTile(
                      key: Key('vf_namespace_tile_$key'),
                      selected: key == activeKey,
                      dense: true,
                      title: Text(label ?? key),
                      subtitle: Text(
                        unavailable
                            ? '$key · unavailable (${_unavailableReason(section)})'
                            : (label != null ? key : 'module namespace'),
                      ),
                      onTap: () => onSelectNamespace(key),
                    );
                  },
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activeLabel == null
                            ? activeKey
                            : '$activeLabel ($activeKey)',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      BoundedValueView(value: activeSection),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static bool _isUnavailableSection(Object? section) =>
      section is Map<Object?, Object?> && section['status'] == 'unavailable';

  static String _unavailableReason(Object? section) {
    if (section is Map<Object?, Object?> && section['reason'] is String) {
      return section['reason'] as String;
    }
    return 'unknown';
  }
}
