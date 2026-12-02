part of 'diagnostic_registry.dart';

/// Common diagnostics facade implemented by active and no-op diagnostics.
abstract interface class VfDiagnostics
    implements VfDiagnosticReader, VfDiagnosticWriter {
  VfDiagnosticIdentity get identity;

  bool get isEnabled;

  VfInspectorRegistration registerInspector({
    required String namespace,
    required String ownerId,
    required VfSnapshotInspector inspector,
    Set<String> allowedKeys = const <String>{},
  });

  int unregisterOwner(String ownerId);

  void dispose();
}
