import 'package:material_ui/material_ui.dart';
import 'package:playground/features/activity/activity_route.dart';
import 'package:playground/framework/vf.dart';

import 'playground_fixture.dart';
import 'playground_lab.dart';

final class PlaygroundHomePage extends StatelessWidget {
  const PlaygroundHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = VfScopeBinding.of(context);
    final lab = scope.find(PlaygroundLab.key);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('VF Playground')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 36, 24, 36),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Icon(
                          Icons.science_outlined,
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Run a sample batch',
                    style: theme.textTheme.headlineLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Choose a synthetic fixture and inspect the diagnostic event VF records for its outcome.',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 28),
                  Card.outlined(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: VfWatch(
                        builder: (_) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Fixture', style: theme.textTheme.titleMedium),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final fixture in PlaygroundFixture.values)
                                  ChoiceChip(
                                    label: Text(fixture.label),
                                    selected: lab.selected.value == fixture,
                                    onSelected: (_) => lab.select(fixture),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              onPressed: lab.run,
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Run fixture'),
                            ),
                            const SizedBox(height: 16),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                lab.result.value ?? 'No fixture run yet',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => _openActivity(context, scope),
                      icon: const Icon(Icons.timeline_outlined),
                      label: const Text('Inspect activity'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openActivity(BuildContext context, VfScope scope) async {
    final router = await scope.findAsync(VfRouterModule.routerKey);
    if (context.mounted) await router.pushTyped(const ActivityRoute());
  }
}
