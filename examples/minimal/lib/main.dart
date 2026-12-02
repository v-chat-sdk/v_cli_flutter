import 'package:material_ui/material_ui.dart';

import 'features/pause/pause_home_page.dart';
import 'framework/vf.dart';

const _promptKey = VfKey<String>(qualifier: 'pause.prompt');

void main() => runApp(createApp());

Widget createApp({VfStarterConfig? settings}) => VfApp(
  start: () => startVf(
    settings: settings,
    additionalModules: [
      VfModule(
        'example.minimal.pause',
        registrations: const [
          VfRegistration<String>.value(
            _promptKey,
            'Look away and take one slow breath.',
          ),
        ],
      ),
    ],
  ),
  builder: (context) {
    final scope = VfScopeBinding.of(context);
    final config = scope.find(const VfKey<VfValidatedConfig>());
    return MaterialApp(
      title: config.value<String>('appName') ?? 'Minimal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF22654A)),
        scaffoldBackgroundColor: const Color(0xFFF3F7F4),
      ),
      home: PauseHomePage(
        prompt: scope.find(_promptKey),
        logger: scope.find(const VfKey<VfLogger>()),
      ),
    );
  },
  errorBuilder: (_, _, _) => const Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: Text('Check the selected VF environment and reload.')),
  ),
);
