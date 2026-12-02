import 'fenced_store.dart';

enum VfDetachResult {
  /// The host confirmed that the exact private attachment has detached.
  detached,

  /// The host has yet to confirm detach within the applicable deadline.
  pending,

  /// The host reported a failure during the detach attempt.
  failed,
}

/// Host attachment for one private generation, independent of the UI engine.
abstract interface class VfOwnerAttachment {
  /// The fixed owner of this attachment.
  VfGenerationId get generation;

  /// Immediately and idempotently withdraw private visibility and interaction.
  void withdraw();

  /// Obtain a bounded detach acknowledgement for this attachment. A pending
  /// or failed result blocks replacement publication. Independently verified
  /// prior-process death can establish that there is no live host attachment
  /// during recovery. Persistence proof and purge are still required.
  Future<VfDetachResult> detach();
}
