import 'dart:async';
import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'storage_error_codes.dart';

/// Secure, targeted credential channel for a fenced session.
///
/// Bind the channel to the same durable session store on every recovery. Its
/// proof must cover all earlier submissions to this generation's namespace,
/// including an interrupted writer and writes with an unknown outcome. A
/// confirmed proof also rules out new commits by stale writers. Local future
/// completion or process exit alone cannot establish these guarantees.
abstract interface class VfSessionCredentialBackend {
  /// Stable, nonsecret identity of the exact provider and physical key
  /// domain, including any configuration that changes that domain. Preserve
  /// it across reopen and use distinct IDs for separate domains. Use 1–128
  /// ASCII letters, digits, hyphens or underscores.
  String get custodyId;

  Future<String?> read(VfGenerationId generation, VfCredentialKey key);

  /// A successful reply acknowledges the exact write under the supplied
  /// active writer. A failed or ambiguous submission remains the backend's
  /// responsibility when proving retirement.
  Future<void> write(
    VfGenerationId generation,
    VfCredentialKey key,
    String value,
  );

  /// Completes successfully only when the exact key is durably absent.
  /// Repeating the delete for a missing key must succeed. Validate the
  /// live retired writer at the physical delete boundary, or keep its
  /// exclusive authority for the duration of the operation.
  Future<void> delete(VfGenerationId generation, VfCredentialKey key);

  /// Proves durable drain or a physical commit fence using the supplied opaque
  /// reservations. Return pending if proof is unavailable. These operations
  /// must never enumerate global credential values.
  Future<VfFenceStatus> proveDrainOrFence(
    VfGenerationId generation,
    Set<VfCredentialKey> keys,
    Duration deadline,
  );
}

typedef _Drain = ({Set<VfCredentialKey> keys, VfFenceStatus status});
typedef _AdmissionClosure = ({String namespaceId, Object stamp});

/// Session-owned credential access and privileged retirement recovery.
///
/// The [VfFencedStore] persists only opaque key reservations. Use one
/// participant for the session authority, and keep it live through cleanup.
/// Compose it with a backend only after the channel's protection, restart
/// fence and physical deletion are qualified on the target.
final class VfSessionCredentialStore implements VfSessionCredentials {
  VfSessionCredentialStore({
    required this._store,
    VfSessionCredentialBackend? backend,
  }) : _backend = backend,
       _custodyId = backend?.custodyId;

  static const _participant = VfFenceParticipant.credentials;
  static const _operation = 'storage.session_credentials';
  static final _invalidSlotCharacters = RegExp(r'[^A-Za-z0-9_-]');

  final VfFencedStore _store;
  final VfSessionCredentialBackend? _backend;
  final String? _custodyId;
  final _closedAdmission = <VfSessionStoreId, _AdmissionClosure>{};
  final _submitted = <(VfSessionStoreId, String), Set<Future<void>>>{};
  final _proofs = Expando<({VfGenerationId generation, _Drain drain})>();

  /// Reads a credential under a live session admission. [slot] is a nonsecret,
  /// application-defined name of 1–128 ASCII letters, digits, hyphens or
  /// underscores.
  Future<String?> read(VfSessionAdmission owner, String slot) async {
    final closure = _closedAdmission[owner.generation.store];
    _requireAdmission(owner, closure);
    final backend = _requireBackend();
    final generation = owner.generation;
    final key = _key(generation, slot);

    await _requireActive(owner, closure);
    _requireAdmission(owner, closure);
    final String? value;
    try {
      value = await backend.read(generation, key);
    } catch (_) {
      _requireAdmission(owner, closure);
      throw _backendFailure;
    }
    await _requireActive(owner, closure);
    _requireAdmission(owner, closure);
    return value;
  }

  /// Durably reserves the physical key before submitting the credential
  /// value. [slot] follows the same requirements as [read].
  Future<void> write(
    VfSessionAdmission owner,
    String slot,
    String value,
  ) async {
    final closure = _closedAdmission[owner.generation.store];
    _requireAdmission(owner, closure);
    final backend = _requireBackend();
    final generation = owner.generation;
    final key = _key(generation, slot);

    final VfBatchCommit reservation;
    try {
      reservation = await _store.reserveCredentialKey(
        generation.writer,
        generation,
        key,
      );
    } catch (_) {
      _requireAdmission(owner, closure);
      throw _reservationUnconfirmed;
    }
    _requireAdmission(owner, closure);
    if (reservation.status != VfCommitStatus.committed) {
      throw switch (reservation.rejection) {
        VfCommitRejection.writerLost => _writerLost,
        VfCommitRejection.generationInactive => _admissionClosed,
        _ => _reservationUnconfirmed,
      };
    }

    await _requireActive(owner, closure);
    _requireAdmission(owner, closure);

    final namespace = (generation.store, generation.id);
    final writes = _submitted.putIfAbsent(namespace, () => {});
    final settled = Completer<void>();
    writes.add(settled.future);
    try {
      await backend.write(generation, key, value);
    } catch (_) {
      _requireAdmission(owner, closure);
      throw _backendFailure;
    } finally {
      settled.complete();
      writes.remove(settled.future);
      if (writes.isEmpty && identical(_submitted[namespace], writes)) {
        _submitted.remove(namespace);
      }
    }

    await _requireActive(owner, closure);
    _requireAdmission(owner, closure);
  }

  @override
  void closeAdmission(VfGenerationId generation) {
    // The authority retires one namespace at a time and never reopens a
    // locally closed owner. Epoch recovery continues the same cleanup.
    if (_closedAdmission[generation.store]?.namespaceId == generation.id) {
      return;
    }
    _closedAdmission[generation.store] = (
      namespaceId: generation.id,
      stamp: Object(),
    );
  }

  @override
  Future<VfFenceProof> proveDrainOrFence(
    VfGenerationId generation,
    Duration deadline,
  ) async {
    final pending = VfFenceProof.pending(generation, _participant);
    final closure = _closedAdmission[generation.store];
    if (closure?.namespaceId != generation.id || deadline <= Duration.zero) {
      return pending;
    }

    final elapsed = Stopwatch()..start();
    final _Drain? drain;
    try {
      drain = await _prove(generation, deadline, elapsed).timeout(deadline);
    } catch (_) {
      return pending;
    }
    if (drain == null ||
        elapsed.elapsed >= deadline ||
        _closedAdmission[generation.store] != closure) {
      return pending;
    }

    // A nonempty manifest reached the provider and its confirmed fence
    // covers every submitted write in this namespace, even across epochs.
    if (drain.status == VfFenceStatus.fenced && drain.keys.isNotEmpty) {
      _submitted.remove((generation.store, generation.id))?.clear();
    }

    final token = Object();
    _proofs[token] = (generation: generation, drain: drain);
    return switch (drain.status) {
      VfFenceStatus.drained => VfFenceProof.drained(
        generation,
        _participant,
        token,
      ),
      VfFenceStatus.fenced => VfFenceProof.fenced(
        generation,
        _participant,
        token,
      ),
      VfFenceStatus.pending => pending,
    };
  }

  Future<_Drain?> _prove(
    VfGenerationId generation,
    Duration deadline,
    Stopwatch elapsed,
  ) async {
    final keys = await _readRetiredKeys(generation);
    var remaining = deadline - elapsed.elapsed;
    if (remaining <= Duration.zero) return null;

    final backend = _eligibleBackend;
    VfFenceStatus status;
    if (keys.isEmpty) {
      // Retirement freezes the manifest. Without a reservation this
      // participant could never submit a physical write for the generation.
      status = VfFenceStatus.fenced;
    } else if (backend == null ||
        !keys.every((key) => _owns(generation, key))) {
      // Missing or different custody cannot prove absence in the channel
      // that originally received these keys.
      return null;
    } else {
      status = await backend.proveDrainOrFence(generation, keys, remaining);
      final writes = _submitted[(generation.store, generation.id)];
      if (status != VfFenceStatus.fenced && writes != null) {
        await Future.wait(writes);
        remaining = deadline - elapsed.elapsed;
        if (remaining <= Duration.zero) return null;
        if (status == VfFenceStatus.pending) {
          status = await backend.proveDrainOrFence(generation, keys, remaining);
        }
      }
    }
    if (status == VfFenceStatus.pending || elapsed.elapsed >= deadline) {
      return null;
    }
    if (!_sameKeys(keys, await _readRetiredKeys(generation))) return null;
    return (keys: keys, status: status);
  }

  @override
  Future<VfPurgeResult> purge(
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    final token = proof.token;
    if (!proof.matches(generation, _participant) || token == null) {
      return VfPurgeResult.pending;
    }
    final binding = _proofs[token];
    if (binding == null ||
        binding.generation != generation ||
        binding.drain.status != proof.status) {
      return VfPurgeResult.pending;
    }

    try {
      final keys = await _readRetiredKeys(generation);
      if (!_sameKeys(binding.drain.keys, keys)) return VfPurgeResult.pending;
      if (keys.isEmpty) return VfPurgeResult.purged;

      final backend = _eligibleBackend;
      if (backend == null) return VfPurgeResult.pending;
      // Await every exact delete even if another deletion fails. The fenced
      // store retains the manifest until its own purge, so recovery can retry
      // the same keys after either a partial delete or a lost reply.
      final results = await Future.wait([
        for (final key in keys) _delete(backend, generation, key),
      ]);
      if (results.contains(false)) return VfPurgeResult.pending;
      if (!_sameKeys(keys, await _readRetiredKeys(generation))) {
        return VfPurgeResult.pending;
      }
      return VfPurgeResult.purged;
    } catch (_) {
      return VfPurgeResult.pending;
    }
  }

  Future<bool> _delete(
    VfSessionCredentialBackend backend,
    VfGenerationId generation,
    VfCredentialKey key,
  ) async {
    try {
      await backend.delete(generation, key);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Set<VfCredentialKey>> _readRetiredKeys(
    VfGenerationId generation,
  ) async => Set<VfCredentialKey>.unmodifiable(
    await _store.readCredentialKeys(generation.writer, generation),
  );

  static bool _sameKeys(Set<VfCredentialKey> a, Set<VfCredentialKey> b) =>
      a.length == b.length && a.containsAll(b);

  Future<void> _requireActive(
    VfSessionAdmission owner,
    _AdmissionClosure? closure,
  ) async {
    _requireAdmission(owner, closure);
    final generation = owner.generation;
    final VfControlRecord control;
    try {
      control = await _store.readControl(generation.writer);
    } catch (_) {
      _requireAdmission(owner, closure);
      throw _writerLost;
    }
    _requireAdmission(owner, closure);
    if (control.phase != VfControlPhase.active ||
        control.generation != generation) {
      throw _admissionClosed;
    }
  }

  void _requireAdmission(VfSessionAdmission owner, _AdmissionClosure? closure) {
    final current = _closedAdmission[owner.generation.store];
    // A held authority reply may describe the state before retirement.
    // A changed marker invalidates work started before that local fence.
    if (!owner.isOpen ||
        current?.namespaceId == owner.generation.id ||
        current != closure) {
      throw _admissionClosed;
    }
  }

  VfSessionCredentialBackend? get _eligibleBackend {
    final custodyId = _custodyId;
    return custodyId != null && _isSlot(custodyId) ? _backend : null;
  }

  VfSessionCredentialBackend _requireBackend() =>
      _eligibleBackend ?? (throw _unavailable);

  VfCredentialKey _key(VfGenerationId generation, String slot) {
    if (!_isSlot(slot)) {
      throw const VfFailure(
        code: VfStorageErrorCodes.invalidKey,
        operation: _operation,
        message:
            'Provide a nonsecret credential slot using 1–128 ASCII '
            'letters, digits, hyphens or underscores.',
      );
    }
    return VfCredentialKey('${_prefix(generation)}$slot');
  }

  bool _owns(VfGenerationId generation, VfCredentialKey key) {
    final prefix = _prefix(generation);
    return key.value.startsWith(prefix) &&
        _isSlot(key.value.substring(prefix.length));
  }

  static bool _isSlot(String slot) =>
      slot.isNotEmpty &&
      slot.length <= 128 &&
      !_invalidSlotCharacters.hasMatch(slot);

  String _prefix(VfGenerationId generation) {
    // Exclude the writer epoch so recovery discovers the original namespace.
    // Bind the physical channel and keep raw VfStorageNamespace keys
    // disjoint from reserved credential keys.
    final namespace = base64Url.encode(
      utf8.encode(
        jsonEncode([
          generation.store.appId,
          generation.store.environmentId,
          generation.id,
        ]),
      ),
    );
    return 'vf.session.credentials.v1.$namespace.$_custodyId:';
  }

  static const _unavailable = VfFailure(
    code: 'session_credential_unavailable',
    operation: _operation,
    message: 'Restart-safe session credential persistence is unavailable.',
  );

  static const _admissionClosed = VfFailure(
    code: 'session_credential_admission_closed',
    operation: _operation,
    message: 'The credential session is no longer admitting work.',
  );

  static const _reservationUnconfirmed = VfFailure(
    code: 'session_credential_reservation_unconfirmed',
    operation: _operation,
    message: 'The credential key reservation could not be confirmed.',
  );

  static final _writerLost = VfFailure(
    code: VfSessionErrorCode.sessionWriterLost.code,
    operation: _operation,
    message: 'The credential session does not have a confirmed writer.',
  );

  static const _backendFailure = VfFailure(
    code: VfStorageErrorCodes.backendError,
    operation: _operation,
    message: 'The credential backend operation failed.',
  );
}
