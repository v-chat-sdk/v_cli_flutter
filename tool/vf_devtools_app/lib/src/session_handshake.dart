import 'package:vf_contracts/vf_contracts.dart';

/// Verified handshake payload returned by `ext.vf.session`.
final class VfSessionHandshake {
  const VfSessionHandshake({
    required this.identity,
    required this.mcpAllowed,
    required this.isolateId,
    this.protocolVersion = vfDiagnosticProtocolVersion,
  });

  final VfDiagnosticIdentity identity;
  final bool mcpAllowed;
  final String isolateId;
  final int protocolVersion;
}
