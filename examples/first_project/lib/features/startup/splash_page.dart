import 'package:material_ui/material_ui.dart';

import 'package:first_project/framework/vf.dart';

import 'splash_controller.dart';

final class SplashPage extends StatelessWidget {
  const SplashPage({super.key, required this.controller});

  final SplashController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: colors.primaryContainer,
                foregroundColor: colors.onPrimaryContainer,
                child: const Icon(Icons.grid_view_rounded, size: 28),
              ),
              const SizedBox(height: 20),
              Text('First Project', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 36),
              VfWatch(
                builder: (_) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (controller.canRetry.value)
                      TextButton(
                        onPressed: controller.openLogin,
                        child: const Text('Try again'),
                      )
                    else
                      const SizedBox.square(
                        dimension: 30,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          semanticsLabel: 'Opening the demo',
                        ),
                      ),
                    const SizedBox(height: 14),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        controller.message.value,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
