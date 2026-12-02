import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';

const _storeId = (appId: 'test-app', environmentId: 'test-environment');
const _otherStore = (appId: 'test-app', environmentId: 'other-environment');
const _deadline = Duration(seconds: 1);
const _key = VfCredentialKey('opaque-key');

void main() {
  test(
    'one live writer can retire A and activate B at the same epoch',
    () async {
      final fixture = _ControlledSession();
      final writer = (await fixture.claimWriter(_storeId)).lease!;
      final a = VfGenerationId.forWriter(writer, 'generation-a');
      final b = VfGenerationId.forWriter(writer, 'generation-b');
      await _activate(fixture, writer, a);

      fixture.attach(a);
      final payload = [1, 2, 3];
      final batch = VfSessionBatch([
        VfSessionMutation.put('journal', 'op', payload),
        VfSessionMutation.remove('projection', 'old'),
      ]);
      payload.clear();
      expect(batch.mutations.first.value, [1, 2, 3]);
      expect(
        (await fixture.transact(writer, a, batch)).status,
        VfCommitStatus.committed,
      );
      expect(
        (await fixture.transact(writer, b, batch)).rejection,
        VfCommitRejection.generationInactive,
      );
      fixture.batchOutcome = const VfBatchCommit.unknown();
      expect(
        (await fixture.transact(writer, a, batch)).status,
        VfCommitStatus.unknown,
      );
      fixture.closeAdmission(a);
      fixture.withdraw();
      fixture.detachOutcome = VfDetachResult.detached;
      expect(
        await _retire(fixture, writer, a),
        const VfControlCommit.committed(3),
      );

      final storeProof = await fixture.proveStoreFence(writer, a, _deadline);
      final credentialProof = await fixture.proveDrainOrFence(a, _deadline);
      expect(
        await fixture.finishCleanup(
          VfWriterClaim.acquired(writer),
          a,
          storeProof,
          credentialProof,
        ),
        isTrue,
      );
      await _activate(fixture, writer, b);
      expect(fixture.generation, a);
      final active = await fixture.readControl(writer);
      expect(active.phase, VfControlPhase.active);
      expect(active.generation, b);
      expect(active.revision, 5);
      expect(b.epoch, a.epoch);
      expect(a.sameNamespace(b), isFalse);
      expect(
        (await fixture.transact(writer, a, batch)).rejection,
        VfCommitRejection.generationInactive,
      );
      expect(
        (await fixture.transact(writer, b, batch)).status,
        VfCommitStatus.committed,
      );
    },
  );

  test(
    'lost reply, verified abort and revision conflict are distinct',
    () async {
      final fixture = _ControlledSession();
      final writer = (await fixture.claimWriter(_storeId)).lease!;
      final a = VfGenerationId.forWriter(writer, 'generation-a');
      await _activate(fixture, writer, a);

      const transition = 'retire-a';
      final next = VfControlState.retiredCleanupPending(a);
      fixture.commitFault = _CommitFault.verifiedAbort;
      final aborted = await fixture.commitControl(writer, 2, transition, next);
      expect(aborted.rejection, VfCommitRejection.verifiedAbort);
      expect(aborted.retirementError, VfSessionErrorCode.retirementIncomplete);
      expect((await fixture.readControl(writer)).revision, 2);

      fixture.commitFault = _CommitFault.lostAfterCommit;
      final lost = await fixture.commitControl(writer, 2, transition, next);
      expect(lost.status, VfCommitStatus.unknown);
      expect(lost.retirementError, VfSessionErrorCode.retirementUnknown);
      final stored = await fixture.readControl(writer);
      expect(stored.lastAppliedTransitionId, transition);
      expect(stored.phase, VfControlPhase.retiredCleanupPending);
      expect(stored.revision, 3);
      expect(
        await fixture.commitControl(writer, 2, transition, next),
        const VfControlCommit.committed(3),
      );
      final reused = await fixture.commitControl(
        writer,
        2,
        transition,
        const VfControlState.idle(),
      );
      expect(reused.rejection, VfCommitRejection.invalidTransition);
      final conflict = await fixture.commitControl(writer, 2, 'other', next);
      expect(conflict.rejection, VfCommitRejection.revisionChanged);
    },
  );

  test(
    'a fresh epoch resolves an old revision after an unknown commit',
    () async {
      final fixture = _ControlledSession();
      final oldWriter = (await fixture.claimWriter(_storeId)).lease!;
      final old = VfGenerationId.forWriter(oldWriter, 'generation-a');
      await _activate(fixture, oldWriter, old);
      final suspended = Completer<void>();
      fixture.delayedCommit = suspended.future;
      fixture.commitFault = _CommitFault.lostBeforeCommit;
      expect(
        (await _retire(fixture, oldWriter, old)).status,
        VfCommitStatus.unknown,
      );

      final observed = await fixture.readControl(oldWriter);
      expect(observed.revision, 2);
      expect(observed.lastAppliedTransitionId, 'activate-generation-a');
      expect(
        (await fixture.claimWriter(_storeId)).error,
        VfSessionErrorCode.sessionOwnerConflict,
      );

      await fixture.releaseWriter(oldWriter);
      final freshWriter = (await fixture.claimWriter(_storeId)).lease!;
      final recovered = await fixture.readControl(freshWriter);
      expect(freshWriter.epoch, greaterThan(oldWriter.epoch));
      expect(recovered.revision, observed.revision);
      final rebound = recovered.generation!;
      expect(rebound.sameNamespace(old), isTrue);
      expect(rebound.epoch, freshWriter.epoch);
      expect(rebound, isNot(old));
      await fixture.releaseWriter(oldWriter);
      suspended.complete();
      expect(
        (await fixture.pendingCommit!).rejection,
        VfCommitRejection.writerLost,
      );
      expect(
        (await fixture.readControl(freshWriter)).revision,
        observed.revision,
      );
      expect(
        (await fixture.transact(oldWriter, old, VfSessionBatch([]))).rejection,
        VfCommitRejection.writerLost,
      );
      expect(
        await _retire(fixture, freshWriter, rebound),
        const VfControlCommit.committed(3),
      );
    },
  );

  test(
    'admission and withdrawal are immediate and leave cleanup usable',
    () async {
      final fixture = _ControlledSession();
      final writer = (await fixture.claimWriter(_storeId)).lease!;
      final a = VfGenerationId.forWriter(writer, 'generation-a');
      await _activate(fixture, writer, a);

      fixture.attach(a);
      final other = VfGenerationId.forWriter(writer, 'another-generation');
      final admission = fixture.admissionFor(a);
      final resolution = Completer<String>();
      Future<String> resolve(VfSessionAdmission owner) {
        expect(owner.admits(a), isTrue);
        return resolution.future;
      }

      final held = _resolveWhileAdmitted(resolve, admission);
      fixture.closeAdmission(other);
      expect(admission.admits(other), isFalse);
      expect(admission.admits(a), isTrue);
      expect(await fixture.writeCredential(writer, a, _key), isTrue);

      fixture.closeAdmission(a);
      fixture.withdraw();
      expect(admission.admits(a), isFalse);
      expect(await _resolveWhileAdmitted(resolve, admission), isNull);
      resolution.complete('late private value');
      expect(await held, isNull);
      expect(fixture.visible, isFalse);
      expect(await fixture.writeCredential(writer, a, _key), isFalse);
      expect(
        (await fixture.proveDrainOrFence(a, _deadline)).isConfirmed,
        isFalse,
      );

      expect(
        (await _retire(fixture, writer, a)).status,
        VfCommitStatus.committed,
      );
      expect(await fixture.detach(), VfDetachResult.pending);
      fixture.detachOutcome = VfDetachResult.detached;
      expect(await fixture.detach(), VfDetachResult.detached);
      expect(await fixture.readCredentialKeys(writer, a), {_key});

      final proof = await fixture.proveDrainOrFence(a, _deadline);
      expect(proof.matches(a, VfFenceParticipant.credentials), isTrue);
      expect(proof.matches(a, VfFenceParticipant.store), isFalse);
      expect(await fixture.purge(a, proof), VfPurgeResult.purged);
      expect(fixture.credentialValues, isEmpty);
    },
  );

  test(
    'a held credential reservation cannot reopen admission after await',
    () async {
      final fixture = _ControlledSession();
      final writer = (await fixture.claimWriter(_storeId)).lease!;
      final a = VfGenerationId.forWriter(writer, 'generation-a');
      await _activate(fixture, writer, a);

      fixture.batchOutcome = const VfBatchCommit.unknown();
      expect(await fixture.writeCredential(writer, a, _key), isFalse);
      expect(fixture.credentialValues, isEmpty);

      final held = fixture.writeCredential(writer, a, _key);
      fixture.closeAdmission(a);
      expect(await held, isFalse);
      expect(fixture.credentialValues, isEmpty);
      expect(
        (await _retire(fixture, writer, a)).status,
        VfCommitStatus.committed,
      );
      expect(await fixture.readCredentialKeys(writer, a), {_key});
    },
  );

  test(
    'publication requires ownership, precise proofs, detach and purge',
    () async {
      final fixture = _ControlledSession();
      final writer = (await fixture.claimWriter(_storeId)).lease!;
      final a = VfGenerationId.forWriter(writer, 'generation-a');
      final b = VfGenerationId.forWriter(writer, 'generation-b');
      await _activate(fixture, writer, a);
      fixture.attach(a);
      expect(await fixture.writeCredential(writer, a, _key), isTrue);
      fixture.closeAdmission(a);
      fixture.withdraw();
      await _retire(fixture, writer, a);

      for (final next in [
        VfControlState.preparing(b),
        VfControlState.active(b),
      ]) {
        final blocked = await fixture.commitControl(
          writer,
          3,
          'publish-b',
          next,
        );
        expect(blocked.rejection, VfCommitRejection.invalidTransition);
      }

      final credentials = await fixture.proveDrainOrFence(a, _deadline);
      final store = await fixture.proveStoreFence(writer, a, _deadline);
      final wrongEpoch = VfGenerationId.forWriter((
        store: _storeId,
        epoch: writer.epoch + 1,
      ), a.id);
      final wrongStore = VfGenerationId.forWriter((
        store: _otherStore,
        epoch: writer.epoch,
      ), a.id);
      for (final wrong in [b, wrongEpoch, wrongStore]) {
        expect(
          credentials.matches(wrong, VfFenceParticipant.credentials),
          isFalse,
        );
        expect(await fixture.purge(wrong, credentials), VfPurgeResult.pending);
      }

      final claim = VfWriterClaim.acquired(writer);
      expect(
        await fixture.finishCleanup(claim, a, store, credentials),
        isFalse,
      );
      fixture.detachOutcome = VfDetachResult.failed;
      expect(
        await fixture.finishCleanup(claim, a, store, credentials),
        isFalse,
      );
      fixture.detachOutcome = VfDetachResult.detached;
      expect(
        await fixture.finishCleanup(
          const VfWriterClaim.unconfirmed(),
          a,
          store,
          credentials,
        ),
        isFalse,
      );
      expect(
        await fixture.finishCleanup(
          const VfWriterClaim.conflict(),
          a,
          store,
          credentials,
        ),
        isFalse,
      );
      expect(
        await fixture.finishCleanup(claim, a, credentials, store),
        isFalse,
      );
      expect((await fixture.readControl(writer)).generation, a);

      final forged = VfFenceProof.drained(
        a,
        VfFenceParticipant.credentials,
        Object(),
      );
      expect(forged.matches(a, VfFenceParticipant.credentials), isTrue);
      expect(await fixture.finishCleanup(claim, a, store, forged), isFalse);

      fixture.purgeOutcome = VfPurgeResult.pending;
      expect(fixture.purgeOutcome.error?.code, 'cleanup_pending');
      expect(
        await fixture.finishCleanup(claim, a, store, credentials),
        isFalse,
      );
      expect(await fixture.purgeStore(writer, a, store), VfPurgeResult.pending);
      expect(await fixture.readCredentialKeys(writer, a), {_key});
      fixture.purgeOutcome = VfPurgeResult.purged;
      expect(await fixture.finishCleanup(claim, a, store, credentials), isTrue);
      await _activate(fixture, writer, b);
      expect((await fixture.readControl(writer)).generation, b);
    },
  );
  test(
    'custody reads reject stale authority and retain retired keys',
    () async {
      final fixture = _ControlledSession();
      final oldWriter = (await fixture.claimWriter(_storeId)).lease!;
      final active = VfGenerationId.forWriter(oldWriter, 'generation-a');
      final writerLost = isA<VfFailure>().having(
        (failure) => failure.code,
        'code',
        'session_writer_lost',
      );
      final generationNotRetired = isA<VfFailure>().having(
        (failure) => failure.code,
        'code',
        'session_generation_not_retired',
      );

      await _activate(fixture, oldWriter, active);
      expect(
        (await fixture.reserveCredentialKey(oldWriter, active, _key)).status,
        VfCommitStatus.committed,
      );
      await expectLater(
        fixture.readCredentialKeys(oldWriter, active),
        throwsA(generationNotRetired),
      );
      expect(
        (await _retire(fixture, oldWriter, active)).status,
        VfCommitStatus.committed,
      );

      await fixture.releaseWriter(oldWriter);
      final freshWriter = (await fixture.claimWriter(_storeId)).lease!;
      final control = await fixture.readControl(freshWriter);
      final retired = control.generation!;
      expect(control.phase, VfControlPhase.retiredCleanupPending);
      expect(retired.sameNamespace(active), isTrue);
      expect(retired.epoch, greaterThan(active.epoch));

      final VfWriterLease wrongStore = (
        store: _otherStore,
        epoch: freshWriter.epoch,
      );
      for (final ineligibleWriter in [oldWriter, wrongStore]) {
        await expectLater(
          fixture.readControl(ineligibleWriter),
          throwsA(writerLost),
        );
        await expectLater(
          fixture.readCredentialKeys(ineligibleWriter, retired),
          throwsA(writerLost),
        );
      }

      final wrongGeneration = VfGenerationId.forWriter(
        freshWriter,
        'generation-b',
      );
      for (final ineligibleGeneration in [active, wrongGeneration]) {
        await expectLater(
          fixture.readCredentialKeys(freshWriter, ineligibleGeneration),
          throwsA(generationNotRetired),
        );
      }
      expect(await fixture.readCredentialKeys(freshWriter, retired), {_key});
    },
  );

  test('takeover rejects rewrapped and foreign purge tokens', () async {
    final fixture = _ControlledSession();
    final oldWriter = (await fixture.claimWriter(_storeId)).lease!;
    final original = VfGenerationId.forWriter(oldWriter, 'generation-a');
    await _activate(fixture, oldWriter, original);
    expect(await fixture.writeCredential(oldWriter, original, _key), isTrue);
    fixture.closeAdmission(original);
    expect(
      (await _retire(fixture, oldWriter, original)).status,
      VfCommitStatus.committed,
    );
    final oldCredentials = await fixture.proveDrainOrFence(original, _deadline);
    final oldStore = await fixture.proveStoreFence(
      oldWriter,
      original,
      _deadline,
    );
    expect(oldCredentials.isConfirmed, isTrue);
    expect(oldStore.isConfirmed, isTrue);

    await fixture.releaseWriter(oldWriter);
    final freshWriter = (await fixture.claimWriter(_storeId)).lease!;
    final retired = (await fixture.readControl(freshWriter)).generation!;
    expect(retired.sameNamespace(original), isTrue);
    expect(retired.epoch, greaterThan(original.epoch));
    fixture.closeAdmission(retired);
    final freshCredentials = await fixture.proveDrainOrFence(
      retired,
      _deadline,
    );
    final freshStore = await fixture.proveStoreFence(
      freshWriter,
      retired,
      _deadline,
    );

    final rewrappedCredentials = VfFenceProof.drained(
      retired,
      VfFenceParticipant.credentials,
      oldCredentials.token!,
    );
    final foreignCredentials = VfFenceProof.drained(
      retired,
      VfFenceParticipant.credentials,
      freshStore.token!,
    );
    for (final invalid in [rewrappedCredentials, foreignCredentials]) {
      expect(invalid.matches(retired, VfFenceParticipant.credentials), isTrue);
      expect(await fixture.purge(retired, invalid), VfPurgeResult.pending);
    }
    expect(fixture.credentialValues, {_key});
    expect(
      await fixture.purge(retired, freshCredentials),
      VfPurgeResult.purged,
    );
    expect(fixture.credentialValues, isEmpty);

    final rewrappedStore = VfFenceProof.fenced(
      retired,
      VfFenceParticipant.store,
      oldStore.token!,
    );
    final foreignStore = VfFenceProof.fenced(
      retired,
      VfFenceParticipant.store,
      freshCredentials.token!,
    );
    for (final invalid in [rewrappedStore, foreignStore]) {
      expect(invalid.matches(retired, VfFenceParticipant.store), isTrue);
      expect(
        await fixture.purgeStore(freshWriter, retired, invalid),
        VfPurgeResult.pending,
      );
    }
    expect(await fixture.readCredentialKeys(freshWriter, retired), {_key});
    expect(
      await fixture.purgeStore(freshWriter, retired, freshStore),
      VfPurgeResult.purged,
    );
  });

  test(
    'interrupted preparation is recovered and cleaned before activation',
    () async {
      final fixture = _ControlledSession();
      final oldWriter = (await fixture.claimWriter(_storeId)).lease!;
      final prepared = VfGenerationId.forWriter(oldWriter, 'interrupted');
      expect(
        await fixture.commitControl(
          oldWriter,
          0,
          'prepare-interrupted',
          VfControlState.preparing(prepared),
        ),
        const VfControlCommit.committed(1),
      );
      expect(fixture.visible, isFalse);

      await fixture.releaseWriter(oldWriter);
      final freshWriter = (await fixture.claimWriter(_storeId)).lease!;
      final record = await fixture.readControl(freshWriter);
      final recovered = record.generation!;
      expect(record.phase, VfControlPhase.preparing);
      expect(recovered.sameNamespace(prepared), isTrue);
      expect(recovered.epoch, freshWriter.epoch);
      fixture.closeAdmission(recovered);
      expect(
        await fixture.commitControl(
          freshWriter,
          record.revision,
          'retire-interrupted',
          VfControlState.retiredCleanupPending(recovered),
        ),
        const VfControlCommit.committed(2),
      );

      final credentials = await fixture.proveDrainOrFence(recovered, _deadline);
      expect(await fixture.purge(recovered, credentials), VfPurgeResult.purged);
      final store = await fixture.proveStoreFence(
        freshWriter,
        recovered,
        _deadline,
      );
      expect(
        await fixture.purgeStore(freshWriter, recovered, store),
        VfPurgeResult.purged,
      );
      expect(fixture.visible, isFalse);
      final replacement = VfGenerationId.forWriter(freshWriter, 'replacement');
      await _activate(fixture, freshWriter, replacement);
      expect((await fixture.readControl(freshWriter)).generation, replacement);
    },
  );
}

Future<T?> _resolveWhileAdmitted<T>(
  VfSessionResolver<T> resolve,
  VfSessionAdmission owner,
) async {
  if (!owner.isOpen) return null;
  final value = await resolve(owner);
  return owner.isOpen ? value : null;
}

Future<void> _activate(
  VfFencedStore store,
  VfWriterLease writer,
  VfGenerationId generation,
) async {
  final prior = await store.readControl(writer);
  final prepared = await store.commitControl(
    writer,
    prior.revision,
    'prepare-${generation.id}',
    VfControlState.preparing(generation),
  );
  expect(prepared.status, VfCommitStatus.committed);
  final activated = await store.commitControl(
    writer,
    prepared.revision!,
    'activate-${generation.id}',
    VfControlState.active(generation),
  );
  expect(activated.status, VfCommitStatus.committed);
}

Future<VfControlCommit> _retire(
  VfFencedStore store,
  VfWriterLease writer,
  VfGenerationId generation,
) => store.commitControl(
  writer,
  2,
  'retire-a',
  VfControlState.retiredCleanupPending(generation),
);

enum _CommitFault { verifiedAbort, lostBeforeCommit, lostAfterCommit }

/// Controlled contract consumer. Real persistence and host behavior belong to
/// the downstream storage, runtime and Flutter cards.
final class _ControlledSession
    implements VfFencedStore, VfSessionCredentials, VfOwnerAttachment {
  final _admissions = <VfGenerationId, VfCancellationSignal>{};
  final _keys = <VfCredentialKey>{};
  final credentialValues = <VfCredentialKey>{};
  final _issuedProofs = <(VfGenerationId, VfFenceParticipant), VfFenceProof>{};

  VfWriterLease? _liveWriter;
  int _epoch = 0;
  int _revision = 0;
  int? _lastExpectedRevision;
  String? _lastTransition;
  VfControlState _state = const VfControlState.idle();
  bool _storePurged = false;
  bool _credentialsPurged = false;
  VfGenerationId? _attachedGeneration;
  bool visible = false;
  _CommitFault? commitFault;
  Future<void>? delayedCommit;
  Future<VfControlCommit>? pendingCommit;
  VfBatchCommit? batchOutcome;
  VfDetachResult detachOutcome = VfDetachResult.pending;
  VfPurgeResult purgeOutcome = VfPurgeResult.purged;

  @override
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store) async {
    if (store != _storeId) return const VfWriterClaim.unconfirmed();
    if (_liveWriter != null) return const VfWriterClaim.conflict();
    final writer = (store: store, epoch: ++_epoch);
    final prior = _state.generation;
    if (prior != null) {
      final rebound = VfGenerationId.forWriter(writer, prior.id);
      _state = switch (_state.phase) {
        VfControlPhase.idle => const VfControlState.idle(),
        VfControlPhase.preparing => VfControlState.preparing(rebound),
        VfControlPhase.active => VfControlState.active(rebound),
        VfControlPhase.retiredCleanupPending =>
          VfControlState.retiredCleanupPending(rebound),
      };
    }
    _liveWriter = writer;
    return VfWriterClaim.acquired(writer);
  }

  @override
  Future<void> releaseWriter(VfWriterLease writer) async {
    if (_liveWriter != writer) return;
    _liveWriter = null;
    _issuedProofs.clear();
  }

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) async {
    _requireLiveWriter(writer, 'readControl');
    return VfControlRecord(
      revision: _revision,
      lastAppliedTransitionId: _lastTransition,
      state: _state,
    );
  }

  void _requireLiveWriter(VfWriterLease writer, String operation) {
    if (writer == _liveWriter) return;
    throw VfFailure(
      code: VfSessionErrorCode.sessionWriterLost.code,
      operation: operation,
      message: 'The writer does not hold the current store epoch.',
    );
  }

  @override
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  ) async {
    if (writer != _liveWriter) {
      return const VfControlCommit.rejected(VfCommitRejection.writerLost);
    }
    if (transitionId == _lastTransition) {
      if (expectedRevision == _lastExpectedRevision && next == _state) {
        return VfControlCommit.committed(_revision);
      }
      return const VfControlCommit.rejected(
        VfCommitRejection.invalidTransition,
      );
    }
    if (expectedRevision != _revision) {
      return const VfControlCommit.rejected(VfCommitRejection.revisionChanged);
    }
    final generation = next.generation;
    if ((generation != null && generation.writer != writer) ||
        !_permitsTransition(next)) {
      return const VfControlCommit.rejected(
        VfCommitRejection.invalidTransition,
      );
    }

    final fault = commitFault;
    commitFault = null;
    if (fault == _CommitFault.verifiedAbort) {
      return const VfControlCommit.rejected(VfCommitRejection.verifiedAbort);
    }
    if (fault == _CommitFault.lostBeforeCommit) {
      pendingCommit = delayedCommit!.then(
        (_) => commitControl(writer, expectedRevision, transitionId, next),
      );
      return const VfControlCommit.unknown();
    }

    if (next.phase == VfControlPhase.preparing) {
      _issuedProofs.clear();
      _storePurged = false;
      _credentialsPurged = false;
    }
    _state = next;
    _lastExpectedRevision = expectedRevision;
    _lastTransition = transitionId;
    _revision++;
    if (fault == _CommitFault.lostAfterCommit) {
      return const VfControlCommit.unknown();
    }
    return VfControlCommit.committed(_revision);
  }

  bool _permitsTransition(VfControlState next) {
    final from = _state.phase;
    final retiredAndPurged =
        from == VfControlPhase.retiredCleanupPending && _storePurged;
    final sameGeneration = _state.generation == next.generation;
    return switch (next.phase) {
      VfControlPhase.idle => retiredAndPurged,
      VfControlPhase.preparing =>
        from == VfControlPhase.idle || (retiredAndPurged && !sameGeneration),
      VfControlPhase.active =>
        from == VfControlPhase.preparing && sameGeneration,
      VfControlPhase.retiredCleanupPending =>
        (from == VfControlPhase.active || from == VfControlPhase.preparing) &&
            sameGeneration,
    };
  }

  @override
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) async => _activeWriteOutcome(writer, generation);

  VfBatchCommit _activeWriteOutcome(
    VfWriterLease writer,
    VfGenerationId generation,
  ) {
    if (writer != _liveWriter || generation.writer != writer) {
      return const VfBatchCommit.rejected(VfCommitRejection.writerLost);
    }
    if (_state.phase != VfControlPhase.active ||
        _state.generation != generation) {
      return const VfBatchCommit.rejected(VfCommitRejection.generationInactive);
    }
    final outcome = batchOutcome;
    batchOutcome = null;
    return outcome ?? const VfBatchCommit.committed();
  }

  bool _hasRetired(VfGenerationId generation) =>
      _state.phase == VfControlPhase.retiredCleanupPending &&
      _state.generation == generation &&
      generation.writer == _liveWriter;

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) async {
    final outcome = _activeWriteOutcome(writer, generation);
    if (outcome.status == VfCommitStatus.committed) _keys.add(key);
    return outcome;
  }

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) async {
    _requireLiveWriter(writer, 'readCredentialKeys');
    if (!_hasRetired(generation)) {
      throw VfFailure(
        code: VfSessionErrorCode.sessionGenerationNotRetired.code,
        operation: 'readCredentialKeys',
        message: 'Credential metadata requires the current retired generation.',
      );
    }
    return Set.unmodifiable(_keys);
  }

  VfFenceProof _issueProof(
    VfGenerationId generation,
    VfFenceParticipant participant,
  ) => _issuedProofs.putIfAbsent((generation, participant), () {
    final token = Object();
    return switch (participant) {
      VfFenceParticipant.store => VfFenceProof.fenced(
        generation,
        participant,
        token,
      ),
      VfFenceParticipant.credentials => VfFenceProof.drained(
        generation,
        participant,
        token,
      ),
    };
  });

  bool _matchesIssuedProof(
    VfFenceProof proof,
    VfGenerationId generation,
    VfFenceParticipant participant,
  ) {
    final issued = _issuedProofs[(generation, participant)];
    return issued != null &&
        proof.matches(generation, participant) &&
        proof.status == issued.status &&
        identical(proof.token, issued.token);
  }

  @override
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  ) async => writer == _liveWriter && _hasRetired(generation)
      ? _issueProof(generation, VfFenceParticipant.store)
      : VfFenceProof.pending(generation, VfFenceParticipant.store);

  @override
  Future<VfPurgeResult> purgeStore(
    VfWriterLease writer,
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    if (writer != _liveWriter ||
        !_hasRetired(generation) ||
        !_matchesIssuedProof(proof, generation, VfFenceParticipant.store) ||
        (_keys.isNotEmpty && !_credentialsPurged)) {
      return VfPurgeResult.pending;
    }
    _storePurged = true;
    _keys.clear();
    return VfPurgeResult.purged;
  }

  @override
  void closeAdmission(VfGenerationId generation) {
    if (_state.generation == generation) {
      admissionFor(generation).cancellation.cancel();
    }
  }

  VfSessionAdmission admissionFor(VfGenerationId generation) =>
      VfSessionAdmission(
        generation,
        _admissions.putIfAbsent(generation, VfCancellationSignal.new),
      );

  Future<bool> writeCredential(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) async {
    final owner = admissionFor(generation);
    if (!owner.admits(generation)) return false;
    final reserved = await reserveCredentialKey(writer, generation, key);
    if (!owner.admits(generation) ||
        reserved.status != VfCommitStatus.committed) {
      return false;
    }
    credentialValues.add(key);
    return true;
  }

  @override
  Future<VfFenceProof> proveDrainOrFence(
    VfGenerationId generation,
    Duration deadline,
  ) async => _hasRetired(generation) && !admissionFor(generation).isOpen
      ? _issueProof(generation, VfFenceParticipant.credentials)
      : VfFenceProof.pending(generation, VfFenceParticipant.credentials);

  @override
  Future<VfPurgeResult> purge(
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    if (!_hasRetired(generation) ||
        !_matchesIssuedProof(
          proof,
          generation,
          VfFenceParticipant.credentials,
        )) {
      return VfPurgeResult.pending;
    }
    if (purgeOutcome != VfPurgeResult.purged) return purgeOutcome;
    final keys = await readCredentialKeys(generation.writer, generation);
    if (!_hasRetired(generation)) return VfPurgeResult.pending;
    credentialValues.removeAll(keys);
    _credentialsPurged = true;
    return VfPurgeResult.purged;
  }

  void attach(VfGenerationId generation) {
    if (_state.phase != VfControlPhase.active ||
        _state.generation != generation) {
      throw StateError('Only the active generation can attach');
    }
    _attachedGeneration = generation;
    visible = true;
  }

  @override
  VfGenerationId get generation => _attachedGeneration!;

  @override
  void withdraw() => visible = false;

  @override
  Future<VfDetachResult> detach() async => detachOutcome;

  Future<bool> finishCleanup(
    VfWriterClaim claim,
    VfGenerationId old,
    VfFenceProof store,
    VfFenceProof credentials,
  ) async {
    final writer = claim.lease;
    if (writer == null ||
        writer != _liveWriter ||
        visible ||
        generation != old ||
        await detach() != VfDetachResult.detached ||
        !store.matches(old, VfFenceParticipant.store) ||
        !credentials.matches(old, VfFenceParticipant.credentials)) {
      return false;
    }
    if (await purge(old, credentials) != VfPurgeResult.purged) return false;
    return await purgeStore(writer, old, store) == VfPurgeResult.purged;
  }
}
