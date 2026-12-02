import 'package:material_ui/material_ui.dart';

import 'features/tally/tally_route.dart';
import 'framework/vf.dart';

class CounterHome extends StatelessWidget {
  const CounterHome({super.key, required this.router});

  final VfRouter router;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Counter')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Card(
                margin: EdgeInsets.zero,
                color: colors.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.exposure_outlined,
                        size: 40,
                        color: colors.onPrimaryContainer,
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Keep a tally',
                        style: theme.textTheme.displaySmall?.copyWith(
                          color: colors.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Each tally starts at zero and lasts until you leave '
                        'the page.',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: () => router.pushTyped(const TallyRoute()),
                        child: const Text('Open tally'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
