// Copy to lib/vf_runtime_probe_main.dart in a generated acceptance consumer
// with a direct vf_flutter dependency. Run with the matching VF env defines.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:vf_flutter/vf_flutter.dart';

Future<void> main() async {
  const environment = String.fromEnvironment('VF_ENV', defaultValue: 'dev');
  const hasInspectionOverride = bool.hasEnvironment('VF_DEBUG_INSPECTION');
  const inspectionEnabled = bool.fromEnvironment('VF_DEBUG_INSPECTION');
  const mcpEnabled = bool.fromEnvironment('VF_MCP_ENABLED');
  final started = await VfFlutterBootstrap.start(
    config: VfAppConfig(
      appId: 'com.example.vf_acceptance',
      selectedEnvironment: environment,
      environments: {
        environment: VfEnvironmentConfig(
          name: environment,
          apiBaseUrl: Uri.parse('https://example.test'),
          inspectionEnabled: hasInspectionOverride ? inspectionEnabled : null,
          mcpEnabled: mcpEnabled,
        ),
      },
    ),
    diagnosticsConfig: VfDiagnosticsConfig(
      allowedEventDataKeys: {'marker', 'message'},
    ),
    registrations: [
      VfRegistration<_UnresolvedProbe>.singleton(
        const VfKey<_UnresolvedProbe>(),
        (_) =>
            throw StateError('The inspection probe must stay uninitialized.'),
      ),
    ],
  );
  final identity = started.diagnostics.identity;

  void emitMarker() {
    started.diagnostics.record(
      category: 'probe',
      severity: 'info',
      operation: 'marker',
      data: {'marker': identity.instanceId},
    );
    unawaited(
      started.logger.log(
        VfLogLevel.info,
        'probe',
        'Inspection marker emitted. token=vf_fixture_sensitive_value',
      ),
    );
  }

  emitMarker();
  runApp(
    VfApp.runtime(
      runtime: started.runtime,
      transferOwnership: true,
      builder: (context) => WidgetsApp(
        title: 'VF runtime inspection probe',
        color: const Color(0xFFFFFFFF),
        textStyle: const TextStyle(color: Color(0xFF000000), fontSize: 16),
        builder: (context, _) => ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Environment: ${identity.environment}'),
                Text('Instance: ${identity.instanceId}'),
                Semantics(
                  button: true,
                  child: GestureDetector(
                    onTap: emitMarker,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('Emit marker'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

final class _UnresolvedProbe {}
