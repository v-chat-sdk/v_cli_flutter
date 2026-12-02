import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:first_project/models/demo_profile.dart';
import 'package:first_project/utils/app_preferences.dart';

final class DemoSettingsTab extends StatelessWidget {
  const DemoSettingsTab({
    super.key,
    required this.profile,
    required this.onEdit,
  });

  final DemoProfile profile;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preferences = AppPreferences.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Saved profile', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('Full name'),
                subtitle: Text(profile.name),
              ),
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
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit demo profile'),
          ),
        ),
        const SizedBox(height: 24),
        Text('Appearance', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Card(
          child: ListenableBuilder(
            listenable: preferences,
            builder: (_, _) => SwitchListTile(
              secondary: const Icon(Icons.dark_mode_outlined),
              title: const Text('Dark appearance'),
              subtitle: const Text(
                'Use a darker color scheme for the workspace.',
              ),
              value: preferences.themeMode == ThemeMode.dark,
              onChanged: (enabled) =>
                  unawaited(_setAppearance(context, preferences, enabled)),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _setAppearance(
    BuildContext context,
    AppPreferences preferences,
    bool enabled,
  ) async {
    try {
      await preferences.setThemeMode(
        enabled ? ThemeMode.dark : ThemeMode.light,
      );
    } on Object {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save appearance. Try again.')),
      );
    }
  }
}
