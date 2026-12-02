import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appFlavor;
import 'package:vf_flutter/vf_flutter.dart';

export 'package:vf_flutter/vf_flutter.dart' hide vfFlutterPackageName;

part 'starter_config.dart';

/// Starts one independent runtime. Mount it with VfApp or close it explicitly.
Future<VfFlutterBootstrap> startVf({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
  Iterable<VfEventSink> eventSinks = const [],
}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
  return VfFlutterBootstrap.start(
    config: config.toAppConfig(),
    logSinks: config.consoleLogging ? const [VfConsoleLogSink()] : const [],
    eventSinks: config.eventExportEnabled ? eventSinks : const [],
    modules: additionalModules,
  );
}
