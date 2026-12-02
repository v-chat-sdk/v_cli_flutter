import 'package:material_ui/material_ui.dart';

import 'features/day_pack/pack_draft.dart';
import 'framework/vf.dart';

void main() => runApp(createApp());

/// Mounts one Day Pack runtime with optional application modules.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
  Iterable<VfEventSink> eventSinks = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfApp.prepared(
    start: () => startVf(
      settings: config,
      additionalModules: [PackDraft.module(), ...additionalModules],
      eventSinks: eventSinks,
    ),
    prepare: (app) async {
      final mount = await app.runtime.require(
        VfFlutterCapabilities.routerMount,
      );
      return (_) => MyApp(config: config, router: mount.routerConfig);
    },
  );
}

/// Mounts the configured VF navigator and Day Pack theme.
class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.config, required this.router});

  final VfStarterConfig config;
  final RouterConfig<Object> router;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: config.appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff3f6645)),
        scaffoldBackgroundColor: const Color(0xfffaf9f3),
      ),
      routerConfig: router,
    );
  }
}
