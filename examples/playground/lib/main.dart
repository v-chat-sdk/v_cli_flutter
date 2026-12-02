import 'package:material_ui/material_ui.dart';

import 'features/home/playground_batch_runner.dart';
import 'framework/vf.dart';

void main() => runApp(createApp());

Widget createApp({VfStarterConfig? settings}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfApp.prepared(
    start: () => startVf(settings: config),
    loading: const MaterialApp(
      home: Scaffold(body: Center(child: CircularProgressIndicator())),
    ),
    errorBuilder: (_, _, _) => const MaterialApp(
      home: Scaffold(
        body: Center(child: Text('Could not start VF Playground.')),
      ),
    ),
    prepare: (app) async {
      await app.runtime.require(PlaygroundBatchRunner.capability);
      final mount = await app.runtime.require(
        VfFlutterCapabilities.routerMount,
      );
      final colors = ColorScheme.fromSeed(seedColor: const Color(0xFF246354));
      return (_) => MaterialApp.router(
        title: config.appName,
        theme: ThemeData(colorScheme: colors),
        routerConfig: mount.routerConfig,
      );
    },
  );
}
