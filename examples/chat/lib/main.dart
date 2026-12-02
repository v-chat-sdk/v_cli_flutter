import 'package:material_ui/material_ui.dart';

import 'framework/vf.dart';

void main() => runApp(createApp());

/// Creates the starter widget with optional application modules.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
  Iterable<VfEventSink> eventSinks = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfApp.prepared(
    start: () => startVf(
      settings: config,
      additionalModules: additionalModules,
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

/// Root widget for the generated Chat application.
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
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff5941a9)),
      ),
      routerConfig: router,
    );
  }
}
