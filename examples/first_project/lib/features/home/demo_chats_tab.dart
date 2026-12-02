import 'package:material_ui/material_ui.dart';

/// Local sample threads that expand in place.
final class DemoChatsTab extends StatelessWidget {
  const DemoChatsTab({super.key});

  static const _threads = [
    (
      name: 'Maya',
      initial: 'M',
      preview: 'Workspace introductions',
      message: 'Welcome to the demo workspace!',
    ),
    (
      name: 'Omar',
      initial: 'O',
      preview: 'First check-in',
      message: 'Try adding a check-in on the Home tab.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Sample conversations', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 8),
        const Text('Open a sample thread to read its message.'),
        const SizedBox(height: 16),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final thread in _threads)
                ExpansionTile(
                  leading: CircleAvatar(child: Text(thread.initial)),
                  title: Text(thread.name),
                  subtitle: Text(thread.preview),
                  expandedAlignment: AlignmentDirectional.centerStart,
                  childrenPadding: const EdgeInsetsDirectional.fromSTEB(
                    72,
                    0,
                    20,
                    16,
                  ),
                  children: [Text(thread.message)],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
