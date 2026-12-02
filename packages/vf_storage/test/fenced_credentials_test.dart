import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_storage/vf_storage.dart';

const _storeId = (appId: 'vf.example', environmentId: 'testing');
const _writer = (store: _storeId, epoch: 1);
const _generation = VfGenerationId.forWriter(_writer, 'generation-A');
const _credentialParticipant = VfFenceParticipant.credentials;
const _deadline = Duration(seconds: 1);

void main() {
  test('reserves the exact key before backend submission', () async {
    final store = _SessionStore();
    final backend = _CredentialBackend()
      ..onWrite = (key) => expect(store.keys, contains(key));
    final credentials = VfSessionCredentialStore(
      store: store,
      backend: backend,
    );
    final owner = VfSessionAdmission(_generation, VfCancellationSignal());

    await credentials.write(owner, 'refresh', 'synthetic-value');

    expect(store.keys, backend.values.keys.toSet());
    expect(store.keys, hasLength(1));
    expect(store.keys.single.value, isNot(contains('synthetic-value')));
    expect(await credentials.read(owner, 'refresh'), 'synthetic-value');
  });

  test('unqualified storage returns typed credential unavailability', () async {
    final store = _SessionStore();
    final credentials = VfSessionCredentialStore(store: store);
    final owner = VfSessionAdmission(_generation, VfCancellationSignal());
    final unavailable = isA<VfFailure>().having(
      (error) => error.code,
      'code',
      'session_credential_unavailable',
    );

    await expectLater(
      credentials.write(owner, 'refresh', 'value'),
      throwsA(unavailable),
    );
    await expectLater(credentials.read(owner, 'refresh'), throwsA(unavailable));
    expect(store.keys, isEmpty);
  });

  test(
    'a committed reservation reply held through retirement cannot write',
    () async {
      final retained = Completer<void>();
      final store = _SessionStore()..holdReservation = retained;
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      final owner = VfSessionAdmission(_generation, VfCancellationSignal());

      final write = credentials.write(owner, 'refresh', 'late-value');
      final rejected = expectLater(write, throwsA(_closedAdmission));
      await store.reserved.future;
      credentials.closeAdmission(_generation);
      store.retire();
      final proof = await credentials.proveDrainOrFence(_generation, _deadline);
      expect(proof.isConfirmed, isTrue);
      expect(await credentials.purge(_generation, proof), VfPurgeResult.purged);
      retained.complete();
      await rejected;
      expect(backend.writes, 0);
      expect(store.keys, hasLength(1));
    },
  );

  test(
    'drains an already submitted write, then purges with a fresh writer',
    () async {
      final retained = Completer<void>();
      final store = _SessionStore();
      final backend = _CredentialBackend()..holdWrite = retained;
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      final owner = VfSessionAdmission(_generation, VfCancellationSignal());
      final write = credentials.write(owner, 'refresh', 'held-value');
      final rejected = expectLater(write, throwsA(_closedAdmission));
      await backend.submitted.future;
      expect(store.keys, hasLength(1));

      credentials.closeAdmission(_generation);
      store.retire();
      final beforeDrain = await credentials.proveDrainOrFence(
        _generation,
        const Duration(milliseconds: 15),
      );
      expect(beforeDrain.error, VfSessionErrorCode.cleanupPending);
      expect(
        await credentials.purge(_generation, beforeDrain),
        VfPurgeResult.pending,
      );
      expect(backend.deletionAttempts, isEmpty);

      final recovered = store.reopen();
      final reopened = VfSessionCredentialStore(store: store, backend: backend);
      reopened.closeAdmission(recovered);
      expect(
        (await reopened.proveDrainOrFence(recovered, _deadline)).error,
        VfSessionErrorCode.cleanupPending,
      );

      retained.complete();
      await rejected;
      expect(backend.values.keys.toSet(), store.keys);

      final proof = await reopened.proveDrainOrFence(recovered, _deadline);
      expect(proof.status, VfFenceStatus.drained);
      expect(await reopened.purge(recovered, proof), VfPurgeResult.purged);
      expect(backend.values, isEmpty);
      expect(store.keys, hasLength(1));
    },
  );

  test(
    'a physical fence can authorize purge while the write reply is held',
    () async {
      final retained = Completer<void>();
      final store = _SessionStore();
      final backend = _CredentialBackend()
        ..holdWrite = retained
        ..canFenceWrites = true;
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      final write = credentials.write(
        VfSessionAdmission(_generation, VfCancellationSignal()),
        'refresh',
        'held-value',
      );
      final rejected = expectLater(write, throwsA(_closedAdmission));
      await backend.submitted.future;

      credentials.closeAdmission(_generation);
      store.retire();
      try {
        final proof = await credentials.proveDrainOrFence(
          _generation,
          _deadline,
        );
        expect(proof.status, VfFenceStatus.fenced);
        expect(
          await credentials.purge(_generation, proof),
          VfPurgeResult.purged,
        );
        expect(backend.deletionAttempts.toSet(), store.keys);

        // A recovered writer still needs its own proof. The provider now
        // reports an already fenced namespace as drained, while the original
        // Dart acknowledgement is still outstanding.
        final recovered = store.reopen();
        credentials.closeAdmission(recovered);
        credentials.closeAdmission(_generation);
        backend.canFenceWrites = false;
        final retried = await credentials.proveDrainOrFence(
          recovered,
          _deadline,
        );
        expect(retried.status, VfFenceStatus.drained);
        expect(
          await credentials.purge(_generation, proof),
          VfPurgeResult.pending,
        );
        expect(
          await credentials.purge(recovered, retried),
          VfPurgeResult.purged,
        );
      } finally {
        retained.complete();
        await rejected;
      }
      expect(backend.values, isEmpty);
    },
  );

  test(
    'unknown reservation keeps metadata but cannot submit a secret',
    () async {
      final store = _SessionStore()
        ..reservationReply = const VfBatchCommit.unknown();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );

      await expectLater(
        credentials.write(
          VfSessionAdmission(_generation, VfCancellationSignal()),
          'refresh',
          'unconfirmed-value',
        ),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            'session_credential_reservation_unconfirmed',
          ),
        ),
      );
      expect(backend.writes, 0);
      expect(store.keys, hasLength(1));
    },
  );

  test(
    'partial deletion preserves the manifest and retries only its exact keys',
    () async {
      final store = _SessionStore();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      final owner = VfSessionAdmission(_generation, VfCancellationSignal());
      const unrelated = VfCredentialKey('unmanaged-credential');
      backend.values[unrelated] = 'unrelated';

      final preferences = VfPreferencesAdapter(
        namespace: VfStorageNamespace(
          appId: _storeId.appId,
          environment: _storeId.environmentId,
        ),
        backend: _PreferencesBackend(),
      );
      addTearDown(preferences.close);
      await preferences.write('theme', 'dark');

      await credentials.write(owner, 'access', 'access');
      await credentials.write(owner, 'refresh', 'refresh');
      final reserved = Set<VfCredentialKey>.of(store.keys);
      final heldKey = reserved.first;
      backend.failedDeletes.add(heldKey);
      credentials.closeAdmission(_generation);
      store.retire();
      final proof = await credentials.proveDrainOrFence(_generation, _deadline);

      expect(
        await credentials.purge(_generation, proof),
        VfPurgeResult.pending,
      );
      expect(backend.deletionAttempts.toSet(), reserved);
      expect(backend.values.keys, unorderedEquals([unrelated, heldKey]));
      expect(store.keys, reserved);

      backend.failedDeletes.clear();
      backend.deletionAttempts.clear();
      final recovered = store.reopen();
      final reopened = VfSessionCredentialStore(store: store, backend: backend);
      reopened.closeAdmission(recovered);
      final recoveryProof = await reopened.proveDrainOrFence(
        recovered,
        _deadline,
      );
      expect(
        await reopened.purge(recovered, recoveryProof),
        VfPurgeResult.purged,
      );
      expect(backend.deletionAttempts.toSet(), reserved);
      expect(backend.values, {unrelated: 'unrelated'});
      expect(await preferences.read('theme'), 'dark');
    },
  );

  test(
    'stale, foreign, and rewrapped proofs cannot authorize deletion',
    () async {
      final store = _SessionStore();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      await credentials.write(
        VfSessionAdmission(_generation, VfCancellationSignal()),
        'refresh',
        'synthetic',
      );
      credentials.closeAdmission(_generation);
      expect(
        (await credentials.proveDrainOrFence(_generation, _deadline)).status,
        VfFenceStatus.pending,
      );
      store.retire();
      final original = await credentials.proveDrainOrFence(
        _generation,
        _deadline,
      );
      expect(original.status, VfFenceStatus.drained);

      expect(
        await credentials.purge(
          _generation,
          VfFenceProof.fenced(
            _generation,
            _credentialParticipant,
            original.token!,
          ),
        ),
        VfPurgeResult.pending,
      );
      expect(
        await credentials.purge(
          _generation,
          VfFenceProof.drained(
            _generation,
            VfFenceParticipant.store,
            original.token!,
          ),
        ),
        VfPurgeResult.pending,
      );

      final foreign = VfSessionCredentialStore(store: store, backend: backend);
      foreign.closeAdmission(_generation);
      expect(await foreign.purge(_generation, original), VfPurgeResult.pending);

      final recovered = store.reopen();
      credentials.closeAdmission(recovered);
      expect(
        await credentials.purge(_generation, original),
        VfPurgeResult.pending,
      );
      expect(
        await credentials.purge(
          recovered,
          VfFenceProof.drained(
            recovered,
            _credentialParticipant,
            original.token!,
          ),
        ),
        VfPurgeResult.pending,
      );
      expect(backend.deletionAttempts, isEmpty);
    },
  );

  test(
    'recovery without a qualified backend keeps retired keys pending',
    () async {
      final store = _SessionStore();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      await credentials.write(
        VfSessionAdmission(_generation, VfCancellationSignal()),
        'refresh',
        'synthetic',
      );
      store.retire();

      final recovered = store.reopen();
      final reopened = VfSessionCredentialStore(store: store);
      reopened.closeAdmission(recovered);
      final proof = await reopened.proveDrainOrFence(recovered, _deadline);
      expect(proof.error, VfSessionErrorCode.cleanupPending);
      expect(await reopened.purge(recovered, proof), VfPurgeResult.pending);
      expect(store.keys, hasLength(1));
      expect(backend.values.keys.toSet(), store.keys);
    },
  );

  test(
    'a writer lost at delete commit leaves its reserved key pending',
    () async {
      final store = _SessionStore();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      await credentials.write(
        VfSessionAdmission(_generation, VfCancellationSignal()),
        'refresh',
        'synthetic',
      );
      credentials.closeAdmission(_generation);
      store.retire();
      final proof = await credentials.proveDrainOrFence(_generation, _deadline);
      final allowDelete = Completer<void>();
      final deleteStarted = Completer<void>();
      backend.beforeDeleteCommit = (generation) async {
        deleteStarted.complete();
        await allowDelete.future;
        store._requireWriter(generation.writer);
      };

      final purge = credentials.purge(_generation, proof);
      await deleteStarted.future;
      final recovered = store.reopen();
      allowDelete.complete();

      expect(await purge, VfPurgeResult.pending);
      expect(backend.values.keys.toSet(), store.keys);

      backend.beforeDeleteCommit = null;
      credentials.closeAdmission(recovered);
      final fresh = await credentials.proveDrainOrFence(recovered, _deadline);
      expect(await credentials.purge(recovered, fresh), VfPurgeResult.purged);
      expect(backend.values, isEmpty);
    },
  );

  test('recovery rejects a different physical credential channel', () async {
    final store = _SessionStore();
    final original = _CredentialBackend();
    final credentials = VfSessionCredentialStore(
      store: store,
      backend: original,
    );
    await credentials.write(
      VfSessionAdmission(_generation, VfCancellationSignal()),
      'refresh',
      'synthetic',
    );
    store.retire();
    final recovered = store.reopen();
    final different = _CredentialBackend(custodyId: 'different-domain');
    final foreign = VfSessionCredentialStore(store: store, backend: different);
    foreign.closeAdmission(recovered);

    final proof = await foreign.proveDrainOrFence(recovered, _deadline);
    expect(proof.error, VfSessionErrorCode.cleanupPending);
    expect(await foreign.purge(recovered, proof), VfPurgeResult.pending);
    expect(different.deletionAttempts, isEmpty);
    expect(original.values.keys.toSet(), store.keys);

    final correct = VfSessionCredentialStore(store: store, backend: original);
    correct.closeAdmission(recovered);
    final recoveredProof = await correct.proveDrainOrFence(
      recovered,
      _deadline,
    );
    expect(
      await correct.purge(recovered, recoveredProof),
      VfPurgeResult.purged,
    );
    expect(original.values, isEmpty);
  });

  test(
    'a changed reservation manifest cannot expand an existing proof',
    () async {
      final store = _SessionStore();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      await credentials.write(
        VfSessionAdmission(_generation, VfCancellationSignal()),
        'refresh',
        'synthetic',
      );
      credentials.closeAdmission(_generation);
      store.retire();
      final proof = await credentials.proveDrainOrFence(_generation, _deadline);
      expect(proof.isConfirmed, isTrue);

      const unrelated = VfCredentialKey('legacy:unrelated');
      store.keys.add(unrelated);
      backend.values[unrelated] = 'unrelated-value';
      expect(
        await credentials.purge(_generation, proof),
        VfPurgeResult.pending,
      );
      expect(
        (await credentials.proveDrainOrFence(_generation, _deadline)).error,
        VfSessionErrorCode.cleanupPending,
      );
      expect(backend.deletionAttempts, isEmpty);
      expect(backend.values.keys.toSet(), store.keys);
    },
  );

  test(
    'older credential work stays closed across repeated retirements',
    () async {
      final store = _SessionStore();
      final backend = _CredentialBackend();
      final credentials = VfSessionCredentialStore(
        store: store,
        backend: backend,
      );
      final owner = VfSessionAdmission(_generation, VfCancellationSignal());
      await credentials.write(owner, 'refresh', 'old-value');

      final capturedRead = Completer<void>();
      final capturedWrite = Completer<void>();
      final releaseRead = Completer<void>();
      final releaseWrite = Completer<void>();
      var controlReads = 0;
      store.beforeControlReply = () async {
        switch (++controlReads) {
          case 2: // Delivery check after the backend read.
            capturedRead.complete();
            await releaseRead.future;
          case 3: // Dispatch check after the durable key reservation.
            capturedWrite.complete();
            await releaseWrite.future;
        }
      };

      final read = credentials.read(owner, 'refresh');
      final readRejected = expectLater(read, throwsA(_closedAdmission));
      await capturedRead.future;
      final write = credentials.write(owner, 'access', 'late-value');
      final writeRejected = expectLater(write, throwsA(_closedAdmission));
      await capturedWrite.future;
      store.beforeControlReply = null;

      try {
        credentials.closeAdmission(_generation);
        await expectLater(
          credentials.read(owner, 'refresh'),
          throwsA(_closedAdmission),
        );
        store.retire();
        final first = await credentials.proveDrainOrFence(
          _generation,
          _deadline,
        );
        expect(
          await credentials.purge(_generation, first),
          VfPurgeResult.purged,
        );

        for (final id in ['generation-B', 'generation-C', 'generation-D']) {
          final generation = store.activate(id);
          final next = VfSessionAdmission(generation, VfCancellationSignal());
          await credentials.write(next, 'refresh', 'fresh-value');
          expect(await credentials.read(next, 'refresh'), 'fresh-value');

          credentials.closeAdmission(generation);
          store.retire();
          final proof = await credentials.proveDrainOrFence(
            generation,
            _deadline,
          );
          expect(
            await credentials.purge(generation, proof),
            VfPurgeResult.purged,
          );
          // The durable store purge can require retry without another close.
          final retry = await credentials.proveDrainOrFence(
            generation,
            _deadline,
          );
          expect(
            await credentials.purge(generation, retry),
            VfPurgeResult.purged,
          );
        }
      } finally {
        releaseRead.complete();
        releaseWrite.complete();
        await Future.wait([readRejected, writeRejected]);
      }

      expect(owner.isOpen, isTrue);
      expect(backend.writes, 4);
      expect(backend.values, isEmpty);
    },
  );

  test('in-flight reads cannot deliver after cancellation', () async {
    final store = _SessionStore();
    final backend = _CredentialBackend();
    final credentials = VfSessionCredentialStore(
      store: store,
      backend: backend,
    );
    final signal = VfCancellationSignal();
    final owner = VfSessionAdmission(_generation, signal);
    await credentials.write(owner, 'refresh', 'synthetic-value');

    final held = Completer<void>();
    backend.holdRead = held;
    final read = credentials.read(owner, 'refresh');
    final rejected = expectLater(read, throwsA(_closedAdmission));
    await backend.readStarted.future;
    signal.cancel();
    held.complete();
    await rejected;
  });
}

final _closedAdmission = isA<VfFailure>().having(
  (error) => error.code,
  'code',
  'session_credential_admission_closed',
);

/// Models the frozen durable store contract. Reopen changes the lease while
/// preserving the retired control phase and reservations.
final class _SessionStore implements VfFencedStore {
  VfGenerationId generation = _generation;
  bool retired = false;
  final keys = <VfCredentialKey>{};
  final reserved = Completer<void>();
  Completer<void>? holdReservation;
  Future<void> Function()? beforeControlReply;
  VfBatchCommit reservationReply = const VfBatchCommit.committed();

  void retire() => retired = true;

  VfGenerationId activate(String id) {
    if (!retired) throw StateError('Current generation must retire first.');
    retired = false;
    keys.clear();
    return generation = VfGenerationId.forWriter(generation.writer, id);
  }

  VfGenerationId reopen() {
    final previous = generation;
    return generation = VfGenerationId.forWriter((
      store: previous.store,
      epoch: previous.epoch + 1,
    ), previous.id);
  }

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) async {
    _requireWriter(writer);
    if (retired || generation != this.generation) {
      return const VfBatchCommit.rejected(VfCommitRejection.generationInactive);
    }
    keys.add(key);
    if (!reserved.isCompleted) reserved.complete();
    await holdReservation?.future;
    return reservationReply;
  }

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) async {
    _requireWriter(writer);
    final record = VfControlRecord(
      revision: retired ? 2 : 1,
      lastAppliedTransitionId: null,
      state: retired
          ? VfControlState.retiredCleanupPending(generation)
          : VfControlState.active(generation),
    );
    await beforeControlReply?.call();
    return record;
  }

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) async {
    _requireWriter(writer);
    if (!retired || generation != this.generation) {
      throw VfFailure(
        code: VfSessionErrorCode.sessionGenerationNotRetired.code,
        operation: 'test.read_keys',
        message: 'Generation is not retired.',
      );
    }
    return Set.of(keys);
  }

  void _requireWriter(VfWriterLease writer) {
    if (writer != generation.writer) {
      throw VfFailure(
        code: VfSessionErrorCode.sessionWriterLost.code,
        operation: 'test.writer',
        message: 'Writer is no longer live.',
      );
    }
  }

  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'Unexpected test store operation: ${invocation.memberName}',
  );
}

/// Controlled model of a credential channel whose outstanding writes are
/// visible to the recovery proof even when the participant is reconstructed.
final class _CredentialBackend implements VfSessionCredentialBackend {
  _CredentialBackend({this.custodyId = 'test-domain'});

  @override
  final String custodyId;
  final values = <VfCredentialKey, String>{};
  final failedDeletes = <VfCredentialKey>{};
  final deletionAttempts = <VfCredentialKey>[];
  final submitted = Completer<void>();
  final readStarted = Completer<void>();
  Completer<void>? holdWrite;
  Completer<void>? holdRead;
  void Function(VfCredentialKey)? onWrite;
  Future<void> Function(VfGenerationId)? beforeDeleteCommit;
  int writes = 0;
  bool canFenceWrites = false;
  final _fencedNamespaces = <(VfSessionStoreId, String)>{};

  @override
  Future<void> write(
    VfGenerationId generation,
    VfCredentialKey key,
    String value,
  ) async {
    onWrite?.call(key);
    writes++;
    if (!submitted.isCompleted) submitted.complete();
    await holdWrite?.future;
    if (!_fencedNamespaces.contains((generation.store, generation.id))) {
      values[key] = value;
    }
  }

  @override
  Future<String?> read(VfGenerationId generation, VfCredentialKey key) async {
    if (!readStarted.isCompleted) readStarted.complete();
    await holdRead?.future;
    return values[key];
  }

  @override
  Future<void> delete(VfGenerationId generation, VfCredentialKey key) async {
    deletionAttempts.add(key);
    await beforeDeleteCommit?.call(generation);
    if (failedDeletes.contains(key)) throw StateError('delete failed');
    values.remove(key);
  }

  @override
  Future<VfFenceStatus> proveDrainOrFence(
    VfGenerationId generation,
    Set<VfCredentialKey> keys,
    Duration deadline,
  ) async {
    if (canFenceWrites) {
      _fencedNamespaces.add((generation.store, generation.id));
      return VfFenceStatus.fenced;
    }
    if (_fencedNamespaces.contains((generation.store, generation.id))) {
      return VfFenceStatus.drained;
    }
    return holdWrite?.isCompleted == false
        ? VfFenceStatus.pending
        : VfFenceStatus.drained;
  }
}

final class _PreferencesBackend implements VfPreferencesBackend {
  final _values = <String, String>{};

  @override
  Future<void> writeString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<String?> readString(String key) async => _values[key];

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<Set<String>> getKeys() async => _values.keys.toSet();

  @override
  Future<void> clearKeys(Set<String> keys) async {
    keys.forEach(_values.remove);
  }
}
