import 'package:vf_contracts/vf_contracts.dart';

enum VfHttpAuthRejection { none, rejected, rejectedBeforeExecution }

/// An app-owned authentication classification for this client. Only a 401
/// response is considered. Ordinary 401 responses do not refresh by default.
final class VfHttpAuthPolicy {
  const VfHttpAuthPolicy({
    required this.classify,
    this.serverSupportsIdempotency = false,
  });

  final VfHttpAuthRejection Function(VfHttpResponse response) classify;
  final bool serverSupportsIdempotency;
}
