import 'package:material_ui/material_ui.dart';

class PausePage extends StatelessWidget {
  const PausePage({super.key, required this.prompt});

  final String prompt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Pause')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: SizedBox(
              width: 420,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(prompt, style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Mark complete'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
