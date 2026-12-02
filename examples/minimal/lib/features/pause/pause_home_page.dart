import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import 'pause_page.dart';

class PauseHomePage extends StatefulWidget {
  const PauseHomePage({super.key, required this.prompt, required this.logger});

  final String prompt;
  final VfLogger logger;

  @override
  State<PauseHomePage> createState() => _PauseHomePageState();
}

class _PauseHomePageState extends State<PauseHomePage> {
  bool _completed = false;
  bool _routeOpen = false;

  Future<void> _takePause() async {
    if (_routeOpen || _completed) return;
    _routeOpen = true;
    final confirmed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => PausePage(prompt: widget.prompt)),
    );
    _routeOpen = false;
    if (!mounted || confirmed != true) return;

    setState(() => _completed = true);
    await widget.logger.log(
      VfLogLevel.info,
      'app.pause',
      'pause_completed',
      operationId: 'pause.complete',
      fields: const {'outcome': 'ok'},
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Minimal')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: SizedBox(
              width: 420,
              child: Card.outlined(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _completed
                            ? Icons.check_circle_outline_rounded
                            : Icons.hourglass_empty_rounded,
                        color: theme.colorScheme.primary,
                        size: 32,
                      ),
                      const SizedBox(height: 20),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _completed ? 'Pause complete' : 'Ready to pause',
                          style: theme.textTheme.headlineMedium,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _completed
                            ? 'Return to your day when you’re ready.'
                            : 'Step away from the screen for a moment.',
                        style: theme.textTheme.bodyLarge,
                      ),
                      if (!_completed) ...[
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _takePause,
                          child: const Text('Take a pause'),
                        ),
                      ],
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
