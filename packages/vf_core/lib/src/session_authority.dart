part of '../vf_core.dart';

/// Checks application entry policy and prepares private resources in the scope.
/// Register any host with [VfSessionGeneration.attach] during this step.
typedef VfSessionPrepare<Account extends Object> = FutureOr<void> Function(
  Account account,
  VfSessionGeneration generation,
);

typedef _Retirement = ({VfGenerationId generation, int revision, String id});

/// Serializes private activation, durable retirement, and physical cleanup for
/// one app/environment store. A runtime can install one authority.
final class VfSessionAuthority<Account extends Object> {
  VfSessionAuthority({
    required VfRuntime runtime,
    required this.storeId,
    required this._store,
    required this._credentials,
    required this._prepare,
    this.cleanupDeadline = const Duration(seconds: 10),
  }) : _root = runtime.root {
    if (cleanupDeadline <= Duration.zero) {
      throw ArgumentError.value(cleanupDeadline, 'cleanupDeadline');
    }
    _root._requireOpen('session.install');
    if (_root._sessionAuthority != null) {
      throw _failure(
        'session_authority_exists',
        'Install one session authority per runtime.',
      );
    }
    _root.own(this, dispose: (_) => _releaseWriter());
    _root._sessionAuthority = this;
  }

  final VfScope _root;
  final VfFencedStore _store;
  final VfSessionCredentials _credentials;
  final VfSessionPrepare<Account> _prepare;
  final VfSessionStoreId storeId;
  final Duration cleanupDeadline;

  VfWriterLease? _writer;
  bool _mustReleaseWriter = false;
  Future<void>? _writerRelease;
  bool _transitioning = false;
  VfSessionGeneration? _local;
  VfGenerationId? _unattachedCandidate;
  _Retirement? _retirement;
  _Retirement? _finish;
  ({VfGenerationId generation, Future<void> done})? _cleanup;

  /// The published and still-admitting generation, if any.
  VfSessionGeneration? get current {
    final generation = _local;
    return generation != null &&
            generation._published &&
            generation.scope.isOpen
        ? generation
        : null;
  }

  /// Retires any previous generation and publishes a fresh one.
  ///
  /// Pass [previousHostConfirmedDead] only with independent evidence that the
  /// previous process is dead or its host has detached. It cannot bypass a
  /// live attachment owned by this authority.
  Future<VfSessionGeneration> switchTo(
    Account account, {
    bool previousHostConfirmedDead = false,
  }) => _exclusive(() async {
    _fenceLocal();
    final writer = await _claimWriter();
    final record = await _retireAndClean(
      writer,
      await _readControl(writer),
      previousHostConfirmedDead,
    );
    _root._requireOpen('session.prepare');
    final generation = _unattachedCandidate = VfGenerationId.forWriter(
      writer,
      _newId(),
    );
    final preparing = await _commit(
      writer,
      record,
      VfControlState.preparing(generation),
      _newId(),
    );
    return _activate(account, writer, preparing, generation, restoring: false);
  });

  /// Retires the previous session and leaves the application at public entry.
  Future<void> signOut({bool previousHostConfirmedDead = false}) =>
      _exclusive(() async {
        _fenceLocal();
        final writer = await _claimWriter();
        await _retireAndClean(
          writer,
          await _readControl(writer),
          previousHostConfirmedDead,
        );
      });

  /// Restores an eligible active generation after applying entry policy anew.
  /// Interrupted preparation or retirement is cleaned up instead. A locally
  /// fenced generation cannot reopen within this authority. Use [revalidate]
  /// when resuming an already published session.
  Future<VfSessionGeneration?> restore(
    Account account, {
    bool previousHostConfirmedDead = false,
  }) => _exclusive(() async {
    if (current != null) {
      throw _failure(
        'session_already_active',
        'Use the current session or switch accounts explicitly.',
      );
    }
    _fenceLocal();
    final writer = await _claimWriter();
    final record = await _readControl(writer);
    if (record.phase == VfControlPhase.active &&
        _local == null &&
        _retirement == null) {
      return _activate(
        account,
        writer,
        record,
        record.generation!,
        restoring: true,
      );
    }
    await _retireAndClean(writer, record, previousHostConfirmedDead);
    return null;
  });

  /// Rechecks durable writer and generation on resume. The host controls any
  /// local unlock needed before presenting its current private session.
  Future<void> revalidate() => _exclusive(() async {
    final generation = current;
    if (generation == null) return;
    try {
      final live = await _readControl(generation.id.writer);
      if (live.phase != VfControlPhase.active ||
          live.generation != generation.id) {
        throw _writerLost();
      }
      generation._requireActive();
    } catch (_) {
      _fenceLocal();
      rethrow;
    }
  });

  bool _holdsClose(VfScope scope) {
    // A failed attempt leaves the participant lifetime held for the next retry.
    final local = _local;
    return local != null &&
        local._retirementStarted &&
        !local._purged &&
        (scope._contains(local.scope) || local.scope._contains(scope));
  }

  Future<T> _exclusive<T>(Future<T> Function() transition) async {
    if (_transitioning) {
      throw _failure(
        'session_transition_in_progress',
        'Wait for the current session transition, then retry.',
      );
    }
    _root._requireOpen('session.transition');
    _transitioning = true;
    try {
      return await transition();
    } finally {
      _transitioning = false;
    }
  }

  void _fenceLocal() {
    final generation = _local;
    if (generation == null || generation._purged) return;
    final attachments = generation._beginRetirement();
    generation.scope.closeAdmission();

    // A failed participant must not prevent the other local fences.
    var fenced = true;
    for (final attachment in attachments) {
      try {
        attachment.zone.run(attachment.withdraw);
      } catch (_) {
        fenced = false;
      }
    }
    try {
      _credentials.closeAdmission(generation.id);
    } catch (_) {
      fenced = false;
    }
    if (!fenced) throw _cleanupPending();
  }

  Future<VfWriterLease> _claimWriter() async {
    if (_mustReleaseWriter) {
      await _closeUncertainWriter();
      if (_mustReleaseWriter) throw _writerLost();
    }
    if (_writer case final writer?) return writer;
    final claim = await _store.claimWriter(storeId);
    if (claim.status == VfWriterClaimStatus.conflict) {
      throw _failure(
        VfSessionErrorCode.sessionOwnerConflict.code,
        'Close the other writer for this app and environment before retrying.',
      );
    }
    final writer = claim.lease;
    if (writer == null || writer.store != storeId) {
      throw _writerLost();
    }
    _writer = writer;
    if (!_root.isOpen) {
      await _releaseWriter();
      _root._requireOpen('session.claim_writer');
    }
    return writer;
  }

  Future<void> _releaseWriter() {
    final writer = _writer;
    if (writer == null) return Future<void>.value();
    _mustReleaseWriter = true;
    return _writerRelease ??= Future<void>.microtask(() async {
      try {
        await _store.releaseWriter(writer);
        _writer = null;
        _mustReleaseWriter = false;
      } finally {
        _writerRelease = null;
      }
    });
  }

  Future<VfControlRecord> _readControl(VfWriterLease writer) async {
    try {
      final record = await _store.readControl(writer).timeout(cleanupDeadline);
      if (record.generation case final generation?
          when generation.writer != writer) {
        throw _writerLost();
      }
      return record;
    } on TimeoutException {
      if (_writer == writer) _mustReleaseWriter = true;
      throw _writerLost();
    } on VfFailure catch (failure) {
      if (failure.code == VfSessionErrorCode.sessionWriterLost.code &&
          _writer == writer) {
        _mustReleaseWriter = true;
      }
      rethrow;
    }
  }

  Future<VfSessionGeneration> _activate(
    Account account,
    VfWriterLease writer,
    VfControlRecord record,
    VfGenerationId id, {
    required bool restoring,
  }) async {
    final generation = _local = VfSessionGeneration._(id, _root.openChild());
    _unattachedCandidate = null;
    try {
      generation.scope._requireOpen('session.prepare');
      await _prepare(account, generation);
      generation.scope._requireOpen('session.activate');
      final active = restoring
          ? record
          : await _commit(writer, record, VfControlState.active(id), _newId());
      generation.scope._requireOpen('session.publish');
      final live = await _readControl(writer);
      if (live.revision != active.revision ||
          live.phase != VfControlPhase.active ||
          live.generation != id) {
        throw _writerLost();
      }
      generation.scope._requireOpen('session.publish');
      generation._published = true;
      _record('session_published');
      generation._requireActive();
      return generation;
    } catch (_) {
      _fenceLocal();
      rethrow;
    }
  }

  Future<VfControlRecord> _retireAndClean(
    VfWriterLease writer,
    VfControlRecord record,
    bool previousHostConfirmedDead,
  ) async {
    final generation = record.generation;
    if (generation == null) {
      // A lost reply can leave successful cleanup recorded only in this
      // authority. A verified idle read resolves that final commit.
      if (_local != null && _finish == null) throw _cleanupPending();
      _forgetRetirement();
      return record;
    }
    if (_local case final local? when !local.id.sameNamespace(generation)) {
      throw _cleanupPending();
    }
    if (record.phase != VfControlPhase.retiredCleanupPending) {
      final retirement = _retirement ??= (
        generation: generation,
        revision: record.revision,
        id: _newId(),
      );
      if (!retirement.generation.sameNamespace(generation) ||
          retirement.revision != record.revision) {
        throw _retirementFailure(unknown: false);
      }
      record = await _commit(
        writer,
        record,
        VfControlState.retiredCleanupPending(generation),
        retirement.id,
      );
      _record('session_retired');
    }
    await _finishRetirement(writer, generation, previousHostConfirmedDead);
    var finish = _finish;
    if (finish == null ||
        !finish.generation.sameNamespace(generation) ||
        finish.revision != record.revision) {
      finish = _finish = (
        generation: generation,
        revision: record.revision,
        id: _newId(),
      );
    }
    final idle = await _commit(
      writer,
      record,
      const VfControlState.idle(),
      finish.id,
    );
    _forgetRetirement();
    return idle;
  }

  void _forgetRetirement() {
    _local = null;
    _unattachedCandidate = null;
    _retirement = null;
    _cleanup = null;
    _finish = null;
  }

  Future<VfControlRecord> _commit(
    VfWriterLease writer,
    VfControlRecord previous,
    VfControlState next,
    String transitionId,
  ) async {
    final retirement = next.phase == VfControlPhase.retiredCleanupPending;
    VfControlCommit reply;
    try {
      reply = await _store
          .commitControl(writer, previous.revision, transitionId, next)
          .timeout(cleanupDeadline);
    } catch (_) {
      reply = const VfControlCommit.unknown();
    }
    if (reply.status == VfCommitStatus.committed &&
        reply.revision == previous.revision + 1) {
      return VfControlRecord(
        revision: reply.revision!,
        lastAppliedTransitionId: transitionId,
        state: next,
      );
    }
    if (reply.status == VfCommitStatus.rejected) {
      if (reply.rejection == VfCommitRejection.writerLost) {
        await _closeUncertainWriter();
      }
      throw retirement
          ? _retirementFailure(unknown: false)
          : _commitFailure(unknown: false);
    }
    // A matching applied record confirms a lost reply. An old record under
    // this same epoch cannot exclude a delayed commit.
    VfControlRecord? observed;
    try {
      observed = await _readControl(writer);
    } catch (_) {
      // Release the ambiguous writer below.
    }
    if (observed != null &&
        observed.revision == previous.revision + 1 &&
        observed.lastAppliedTransitionId == transitionId &&
        observed.phase == next.phase &&
        observed.generation == next.generation) {
      return observed;
    }
    await _closeUncertainWriter();
    throw retirement
        ? _retirementFailure(unknown: true)
        : _commitFailure(unknown: true);
  }

  Future<void> _closeUncertainWriter() async {
    try {
      await _releaseWriter().timeout(cleanupDeadline);
    } catch (_) {
      // A subsequent operation must retry release before using this store.
      _record('session_writer_release_pending', error: true);
    }
  }

  Future<void> _finishRetirement(
    VfWriterLease writer,
    VfGenerationId generation,
    bool previousHostConfirmedDead,
  ) async {
    try {
      var cleanup = _cleanup;
      if (cleanup == null || cleanup.generation != generation) {
        final done = _purgeAndDispose(
          writer,
          generation,
          previousHostConfirmedDead,
        );
        cleanup = _cleanup = (generation: generation, done: done);
        // Keep timed-out work joined, but allow a definitive failure to retry.
        unawaited(
          done.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {
              if (_cleanup?.done == done) _cleanup = null;
            },
          ),
        );
      }
      await cleanup.done.timeout(cleanupDeadline);
      _record('session_cleanup_complete');
    } catch (_) {
      throw _cleanupPending();
    }
  }

  Future<void> _purgeAndDispose(
    VfWriterLease writer,
    VfGenerationId generation,
    bool previousHostConfirmedDead,
  ) async {
    final local = _local;
    if (local != null && local._purged) {
      await local.scope.close();
      return;
    }
    if (local?.id != generation) _credentials.closeAdmission(generation);
    final (detached, storeProof, credentialProof) = await (
      Future<VfDetachResult>.sync(
        () =>
            local?._detachRetirementAttachments(cleanupDeadline) ??
            ((_unattachedCandidate?.sameNamespace(generation) ?? false) ||
                    previousHostConfirmedDead
                ? VfDetachResult.detached
                : VfDetachResult.pending),
      ),
      Future<VfFenceProof>.sync(
        () => _store.proveStoreFence(writer, generation, cleanupDeadline),
      ),
      Future<VfFenceProof>.sync(
        () => _credentials.proveDrainOrFence(generation, cleanupDeadline),
      ),
    ).wait;
    if (detached != VfDetachResult.detached ||
        !storeProof.matches(generation, VfFenceParticipant.store) ||
        !credentialProof.matches(generation, VfFenceParticipant.credentials)) {
      throw _cleanupPending();
    }
    if (await _credentials.purge(generation, credentialProof) !=
        VfPurgeResult.purged) {
      throw _cleanupPending();
    }
    if (await _store.purgeStore(writer, generation, storeProof) !=
        VfPurgeResult.purged) {
      throw _cleanupPending();
    }
    if (local != null) {
      local._markPurged();
      await local.scope.close();
    }
  }

  VfFailure _writerLost() => _failure(
    VfSessionErrorCode.sessionWriterLost.code,
    'Exclusive writer ownership could not be confirmed for this store.',
  );

  VfFailure _retirementFailure({required bool unknown}) => _failure(
    (unknown
            ? VfSessionErrorCode.retirementUnknown
            : VfSessionErrorCode.retirementIncomplete)
        .code,
    'Private admission is closed. Retry to confirm durable retirement.',
  );

  VfFailure _commitFailure({required bool unknown}) => _failure(
    unknown ? 'session_control_unknown' : 'session_control_rejected',
    'The control transition could not be confirmed. Recover the durable state before publishing.',
  );

  VfFailure _cleanupPending() {
    _record('session_cleanup_pending', error: true);
    return _failure(
      VfSessionErrorCode.cleanupPending.code,
      'Private entry stays closed until detachment, writer proof, purge and disposal finish.',
    );
  }

  VfFailure _failure(String code, String message) => _root._runtime._failure(
    code,
    'session.transition',
    message,
    {'scopeId': _local?.scope.id ?? _root.id},
  );

  void _record(String operation, {bool error = false}) => _root._runtime
      ._record(operation, scope: _local?.scope ?? _root, error: error);

  static String _newId() {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(18, (_) => random.nextInt(256)));
  }
}
