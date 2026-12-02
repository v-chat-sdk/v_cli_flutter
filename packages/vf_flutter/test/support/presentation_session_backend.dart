import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

/// Supplies control records and fence proofs for a real session authority.
final class PresentationSessionBackend
    implements VfFencedStore, VfSessionCredentials {
  VfControlRecord _record = const VfControlRecord(
    revision: 0,
    lastAppliedTransitionId: null,
    state: VfControlState.idle(),
  );
  VfWriterLease? _writer;
  final purgeCalls = <(VfFenceParticipant, bool)>[];
  bool Function()? attachmentMounted;

  VfSessionAuthority<String> authority(
    VfRuntime runtime, {
    Duration cleanupDeadline = const Duration(seconds: 10),
  }) => VfSessionAuthority(
    runtime: runtime,
    cleanupDeadline: cleanupDeadline,
    storeId: (appId: 'presentation-fixture', environmentId: 'test'),
    store: this,
    credentials: this,
    prepare: (_, _) {},
  );

  @override
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store) async {
    final writer = _writer = (store: store, epoch: 1);
    return VfWriterClaim.acquired(writer);
  }

  @override
  Future<void> releaseWriter(VfWriterLease writer) async {
    expectSync(writer, _writer);
    _writer = null;
  }

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) async {
    expectSync(writer, _writer);
    return _record;
  }

  @override
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  ) async {
    expectSync(writer, _writer);
    expectSync(expectedRevision, _record.revision);
    _record = VfControlRecord(
      revision: expectedRevision + 1,
      lastAppliedTransitionId: transitionId,
      state: next,
    );
    return VfControlCommit.committed(_record.revision);
  }

  @override
  void closeAdmission(VfGenerationId generation) {}

  @override
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  ) async =>
      VfFenceProof.fenced(generation, VfFenceParticipant.store, Object());

  @override
  Future<VfFenceProof> proveDrainOrFence(
    VfGenerationId generation,
    Duration deadline,
  ) async => VfFenceProof.drained(
    generation,
    VfFenceParticipant.credentials,
    Object(),
  );

  @override
  Future<VfPurgeResult> purge(
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    expectSync(
      proof.matches(generation, VfFenceParticipant.credentials),
      isTrue,
    );
    purgeCalls.add((VfFenceParticipant.credentials, attachmentMounted!()));
    return VfPurgeResult.purged;
  }

  @override
  Future<VfPurgeResult> purgeStore(
    VfWriterLease writer,
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    expectSync(proof.matches(generation, VfFenceParticipant.store), isTrue);
    purgeCalls.add((VfFenceParticipant.store, attachmentMounted!()));
    return VfPurgeResult.purged;
  }

  @override
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) => throw UnsupportedError('This fixture has no session writes.');

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) => throw UnsupportedError('This fixture has no credentials.');

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) => throw UnsupportedError('This fixture has no credentials.');
}
