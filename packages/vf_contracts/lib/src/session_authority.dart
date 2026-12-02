import 'dart:async';

import 'cancellation_signal.dart';
import 'fenced_store.dart';

/// Coordinator-issued local admission for exactly one writer and generation.
///
/// Cancellation closes admission synchronously and permanently for this owner.
/// Check it before starting and after awaiting work. Persistence separately
/// checks durable generation and writer authority at commit.
extension type const VfSessionAdmission._(
  ({VfGenerationId generation, VfCancellationSignal cancellation}) _owner,
) {
  const VfSessionAdmission(
    VfGenerationId generation,
    VfCancellationSignal cancellation,
  ) : this._((generation: generation, cancellation: cancellation));

  VfGenerationId get generation => _owner.generation;
  VfCancellationSignal get cancellation => _owner.cancellation;
  bool get isOpen => !cancellation.isCancelled;

  bool admits(VfGenerationId generation) =>
      isOpen && this.generation == generation;
}

/// A resolver receives the same local owner used by other session work.
/// The coordinating caller checks admission before resolution and before delivery.
typedef VfSessionResolver<T> = FutureOr<T> Function(VfSessionAdmission owner);

/// Privileged lifetime of an eligible credential participant.
///
/// Public credential access uses the session admission separately. Keep the
/// participant alive until physical proof and deletion are confirmed.
abstract interface class VfSessionCredentials {
  /// Immediately and idempotently close the generation to new credential work.
  /// Recheck after any await, including a key reservation, before submitting a
  /// physical write. Track already submitted writes for the proof below.
  void closeAdmission(VfGenerationId generation);

  /// Bounded proof that existing physical writes drained or are fenced,
  /// including across process loss when restart recovery is supported.
  /// Bind its token to this credential participant, store, generation and
  /// live writer epoch. Report pending when proof is unavailable by [deadline].
  Future<VfFenceProof> proveDrainOrFence(
    VfGenerationId generation,
    Duration deadline,
  );

  /// Idempotently delete credentials after verifying the token's original
  /// store, generation, writer epoch and issuing participant. Reject old or
  /// foreign tokens before deletion, including when rewrapped in current
  /// metadata. Report pending while any owned deletion remains unconfirmed.
  Future<VfPurgeResult> purge(VfGenerationId generation, VfFenceProof proof);
}
