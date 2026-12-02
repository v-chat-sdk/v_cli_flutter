import 'package:http/http.dart' as http;
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'src/package_http_client.dart';

const _httpKey = VfKey<VfHttpClient>();
const _configKey = VfKey<VfValidatedConfig>();

/// Builds a module that owns every transport produced by createClient.
VfModule buildVfHttpModule(
  Map<String, String> replaces, {
  http.Client Function()? createClient,
  VfHttpTracePolicy? tracePolicy,
}) => VfModule(
  'community.vf_http',
  targets: {VfTarget.android, VfTarget.ios, VfTarget.web},
  replaces: replaces,
  providedCapabilities: {vfHttpCapability: _httpKey},
  registrations: [
    VfRegistration<VfHttpClient>.singleton(
      _httpKey,
      (context) {
        final config = context.scope.isRegistered(_configKey)
            ? context.find(_configKey)
            : null;
        final writer = context.scope.diagnosticWriter;
        final trace =
            config?.environmentRole == VfEnvironmentRole.development &&
                config?.appConfig.buildMode == VfBuildMode.debug
            ? tracePolicy ?? VfHttpTracePolicy.fromEnvironment()
            : null;
        return PackageHttpVfClient(
          baseUri: config?.apiBaseUrl,
          client: createClient?.call(),
          ownsClient: true,
          ownerCancellation: context.scope.cancellation,
          diagnostics: writer,
          moduleId: 'community.vf_http',
          tracePolicy: trace,
          traceEmitter: trace != null && writer is VfEventEmitterFactory
              ? (writer as VfEventEmitterFactory).emitter(
                  VfHttpTracePolicy.namespace,
                  scopeId: context.scope.id,
                )
              : const VfEventEmitter.noop(),
        );
      },
      bindingId: 'community.vf_http.http',
      dispose: (client) => (client as PackageHttpVfClient).close(),
    ),
  ],
);
