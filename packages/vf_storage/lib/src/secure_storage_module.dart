import 'package:vf_contracts/vf_contracts.dart' show VfStorage;
import 'package:vf_flutter/vf_flutter.dart'
    show
        VfCapabilityKey,
        VfDiagnosticWriter,
        VfKey,
        VfModule,
        VfRegistration,
        VfTarget;

import 'native_secure_storage_adapter.dart';
import 'secure_storage_backend.dart';
import 'storage_namespace.dart';

/// Canonical declaration for namespace-isolated native secure storage.
abstract final class VfSecureStorageModule {
  static const id = 'storage.native_secure';
  static const key = VfKey<VfStorage>(qualifier: 'native_secure');
  static const capability = VfCapabilityKey<VfStorage>(id);

  /// Declares a runtime-owned secure storage adapter on Android and iOS.
  static VfModule declare({
    required VfStorageNamespace namespace,
    VfDiagnosticWriter? diagnostics,
    VfSecureStorageBackend? backend,
  }) => VfModule(
    id,
    targets: const {VfTarget.android, VfTarget.ios},
    providedCapabilities: {capability: key},
    registrations: [
      VfRegistration<VfStorage>.singleton(
        key,
        (context) => VfNativeSecureStorageAdapter(
          namespace: namespace,
          backend: backend,
          diagnosticWriter: diagnostics,
          scopeId: context.scopeId,
        ),
        bindingId: id,
        dispose: (storage) => (storage as VfNativeSecureStorageAdapter).close(),
      ),
    ],
  );
}
