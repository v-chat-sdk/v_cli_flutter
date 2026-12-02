import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import '../review/review_route.dart';
import 'pack_draft.dart';

class DayPackHome extends StatelessWidget {
  const DayPackHome({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = VfScopeBinding.of(context);
    final draft = scope.find(PackDraft.key);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Day Pack'), centerTitle: true),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: VfWatch(
            builder: (context) {
              final packed = draft.packed;
              final progress =
                  '${packed.length} of ${PackDraft.items.length} packed';
              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.hiking, color: colors.onPrimaryContainer),
                          const SizedBox(height: 14),
                          Text(
                            'Ready for the trail?',
                            style: text.headlineMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Check off each essential as you pack it.',
                            style: text.bodyLarge?.copyWith(
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            progress,
                            style: text.titleSmall?.copyWith(
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: packed.length / PackDraft.items.length,
                            semanticsLabel: 'Packing progress',
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('Trail essentials', style: text.titleMedium),
                  const SizedBox(height: 8),
                  Card.outlined(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final item in PackDraft.items)
                          CheckboxListTile(
                            title: Text(item),
                            value: packed.contains(item),
                            onChanged: (checked) =>
                                draft.setPacked(item, checked ?? false),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: () async {
                      final router = await scope.findAsync(
                        VfRouterModule.routerKey,
                      );
                      await router.go(const ReviewRoute());
                    },
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Review pack'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
