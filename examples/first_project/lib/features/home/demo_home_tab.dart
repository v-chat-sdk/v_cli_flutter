import 'package:material_ui/material_ui.dart';

import 'package:first_project/models/demo_profile.dart';

final class DemoHomeTab extends StatelessWidget {
  const DemoHomeTab({
    super.key,
    required this.profile,
    required this.checkIns,
    required this.onCheckIn,
  });

  final DemoProfile profile;
  final int checkIns;
  final VoidCallback onCheckIn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Padding(
            padding: const EdgeInsets.all(26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.waving_hand_outlined,
                  color: colors.onPrimaryContainer,
                ),
                const SizedBox(height: 16),
                Text(
                  'Welcome, ${profile.name}',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your demo profile is saved on this device.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Workspace check-ins', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  '$checkIns',
                  style: theme.textTheme.displaySmall,
                  semanticsLabel: '$checkIns workspace check-ins',
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: onCheckIn,
                  icon: const Icon(Icons.add),
                  label: const Text('Add a check-in'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text('Your profile', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.mail_outline),
                title: const Text('Email address'),
                subtitle: Text(profile.email),
              ),
              ListTile(
                leading: const Icon(Icons.location_on_outlined),
                title: const Text('City'),
                subtitle: Text(profile.city),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
