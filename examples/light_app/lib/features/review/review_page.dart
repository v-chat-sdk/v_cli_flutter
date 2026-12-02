import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import 'review_controller.dart';

class ReviewPage extends StatelessWidget {
  const ReviewPage({super.key, required this.controller});

  final ReviewController controller;

  @override
  Widget build(BuildContext context) {
    final scope = VfScopeBinding.of(context);
    final text = Theme.of(context).textTheme;
    final packed = controller.packed;
    final remaining = controller.remaining;

    return Scaffold(
      appBar: AppBar(title: const Text('Review pack'), centerTitle: true),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              Text(
                remaining.isEmpty
                    ? 'Your pack is ready.'
                    : 'Check what’s left.',
                style: text.headlineMedium,
              ),
              const SizedBox(height: 24),
              _group(
                'Packed',
                packed,
                'No items packed yet.',
                Icons.check_circle_outline,
                const Key('packed-items'),
                text,
              ),
              const SizedBox(height: 12),
              _group(
                'Still to pack',
                remaining,
                'All essentials are packed.',
                Icons.radio_button_unchecked,
                const Key('remaining-items'),
                text,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () async {
                  final router = await scope.findAsync(
                    VfRouterModule.routerKey,
                  );
                  await router.go(const VfRoute<void>(name: 'home'));
                },
                child: const Text('Back to checklist'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _group(
    String heading,
    List<String> items,
    String emptyLabel,
    IconData icon,
    Key key,
    TextTheme text,
  ) => Card.outlined(
    key: key,
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(heading, style: text.titleMedium),
          ),
          if (items.isEmpty)
            ListTile(title: Text(emptyLabel))
          else
            for (final item in items)
              ListTile(leading: Icon(icon), title: Text(item)),
        ],
      ),
    ),
  );
}
