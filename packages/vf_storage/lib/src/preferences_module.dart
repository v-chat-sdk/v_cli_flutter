import 'package:vf_contracts/vf_contracts.dart' show VfStorage;
import 'package:vf_flutter/vf_flutter.dart'
    show
        VfCapabilityKey,
        VfDiagnosticWriter,
        VfKey,
        VfModule,
        VfRegistration,
        VfTarget;

import 'preferences_adapter.dart';
import 'preferences_backend.dart';
import 'storage_namespace.dart';

/// Canonical declaration for namespace-isolated preferences.
abstract final class VfPreferencesModule {
  static const id = 'storage.preferences';
  static const key = VfKey<VfStorage>(qualifier: 'preferences');
  static const capability = VfCapabilityKey<VfStorage>(id);

  /// Declares a runtime-owned preferences adapter on all six app targets.
  static VfModule declare({
    required VfStorageNamespace namespace,
    VfDiagnosticWriter? diagnostics,
    VfPreferencesBackend? backend,
  }) => VfModule(
    id,
    targets: const {...VfTarget.values},
    providedCapabilities: {capability: key},
    registrations: [
      VfRegistration<VfStorage>.singleton(
        key,
        (context) => VfPreferencesAdapter(
          namespace: namespace,
          backend: backend,
          diagnosticWriter: diagnostics,
          scopeId: context.scopeId,
        ),
        bindingId: id,
        dispose: (storage) => (storage as VfPreferencesAdapter).close(),
      ),
    ],
  );
}
