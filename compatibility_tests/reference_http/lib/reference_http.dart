import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'src/package_http_client.dart';

export 'src/package_http_client.dart' show PackageHttpVfClient;

/// A standalone provider selectable in a standard VF custom composition.
VfModule referenceHttpModule({
  VfDiagnosticWriter? diagnostics,
  Uri? baseUri,
  Duration? timeout,
  Map<String, String> replaces = const {},
}) => VfModule(
  'community.reference_http',
  providedCapabilities: {vfHttpCapability: _binding},
  replaces: replaces,
  registrations: [
    VfRegistration<VfHttpClient>.singleton(
      _binding,
      (context) => PackageHttpVfClient(
        ownerCancellation: context.scope.cancellation,
        diagnostics: diagnostics ?? context.scope.diagnosticWriter,
        baseUri: baseUri,
        timeout: timeout,
        moduleId: 'community.reference_http',
      ),
      bindingId: 'community.reference_http.http',
      dispose: (client) => (client as PackageHttpVfClient).close(),
    ),
  ],
);

const _binding = VfKey<VfHttpClient>();
