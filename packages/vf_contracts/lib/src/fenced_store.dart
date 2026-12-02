/// Stable identity of a single app/environment backing store.
typedef VfSessionStoreId = ({String appId, String environmentId});

/// Exclusive writer authority acquired for one store epoch.
///
/// A writer can span several generations. A replacement claim uses a fresh
/// epoch even if it recovers the same generation.
typedef VfWriterLease = ({VfSessionStoreId store, int epoch});

/// An opaque private namespace viewed under a particular writer epoch.
///
/// Persist the store and [id] as the namespace. A recovery read binds that
/// namespace to the current writer. Normal equality also compares the epoch.
extension type const VfGenerationId._(({VfWriterLease writer, String id}) _id) {
  const VfGenerationId.forWriter(VfWriterLease writer, String id)
    : this._((writer: writer, id: id));

  String get id => _id.id;
  VfWriterLease get writer => _id.writer;
  VfSessionStoreId get store => writer.store;
  int get epoch => writer.epoch;

  /// Compares durable namespace identity. Writes also require epoch equality.
  bool sameNamespace(VfGenerationId other) =>
      store == other.store && id == other.id;
}

/// Stable codes for session failures reported through VfFailure or outcomes.
enum VfSessionErrorCode {
  sessionOwnerConflict('session_owner_conflict'),
  sessionWriterLost('session_writer_lost'),
  sessionGenerationNotRetired('session_generation_not_retired'),
  retirementUnknown('retirement_unknown'),
  retirementIncomplete('retirement_incomplete'),
  cleanupPending('cleanup_pending');

  const VfSessionErrorCode(this.code);
  final String code;
}

enum VfWriterClaimStatus { acquired, conflict, unconfirmed }

/// Result of establishing both liveness ownership and a durable epoch.
extension type const VfWriterClaim._(
  ({VfWriterClaimStatus status, VfWriterLease? lease}) _outcome,
) {
  const VfWriterClaim.acquired(VfWriterLease lease)
    : this._((status: VfWriterClaimStatus.acquired, lease: lease));

  /// A competing owner is known to hold the liveness lock.
  const VfWriterClaim.conflict()
    : this._((status: VfWriterClaimStatus.conflict, lease: null));

  /// The provider could not establish exclusive ownership.
  const VfWriterClaim.unconfirmed()
    : this._((status: VfWriterClaimStatus.unconfirmed, lease: null));

  VfWriterClaimStatus get status => _outcome.status;
  VfWriterLease? get lease => _outcome.lease;

  VfSessionErrorCode? get error => status == VfWriterClaimStatus.conflict
      ? VfSessionErrorCode.sessionOwnerConflict
      : null;
}

enum VfControlPhase { idle, preparing, active, retiredCleanupPending }

/// Durable phase and its associated generation, when present.
extension type const VfControlState._(
  ({VfControlPhase phase, VfGenerationId? generation}) _state,
) {
  const VfControlState.idle()
    : this._((phase: VfControlPhase.idle, generation: null));
  const VfControlState.preparing(VfGenerationId generation)
    : this._((phase: VfControlPhase.preparing, generation: generation));
  const VfControlState.active(VfGenerationId generation)
    : this._((phase: VfControlPhase.active, generation: generation));
  const VfControlState.retiredCleanupPending(VfGenerationId generation)
    : this._((
        phase: VfControlPhase.retiredCleanupPending,
        generation: generation,
      ));

  VfControlPhase get phase => _state.phase;
  VfGenerationId? get generation => _state.generation;
}

/// Durable control metadata is owned by the store and survives generation purge.
extension type const VfControlRecord._(
  ({int revision, String? lastAppliedTransitionId, VfControlState state})
  _record,
) {
  const VfControlRecord({
    required int revision,
    required String? lastAppliedTransitionId,
    required VfControlState state,
  }) : this._((
         revision: revision,
         lastAppliedTransitionId: lastAppliedTransitionId,
         state: state,
       ));

  /// Monotonically advances on each newly committed control transition.
  int get revision => _record.revision;

  /// Null before any control transition has committed.
  String? get lastAppliedTransitionId => _record.lastAppliedTransitionId;

  VfControlState get state => _record.state;
  VfControlPhase get phase => state.phase;
  VfGenerationId? get generation => state.generation;
}

enum VfCommitStatus { committed, rejected, unknown }

/// Why a particular commit was definitively rejected.
enum VfCommitRejection {
  /// The submitted transaction was conclusively aborted and cannot commit later.
  verifiedAbort,
  revisionChanged,
  writerLost,
  generationInactive,
  invalidTransition,
}

/// Acknowledgement of a conditional durable transition.
extension type const VfControlCommit._(
  ({VfCommitStatus status, int? revision, VfCommitRejection? rejection})
  _outcome,
) {
  const VfControlCommit.committed(int revision)
    : this._((
        status: VfCommitStatus.committed,
        revision: revision,
        rejection: null,
      ));

  const VfControlCommit.rejected(VfCommitRejection reason)
    : this._((
        status: VfCommitStatus.rejected,
        revision: null,
        rejection: reason,
      ));

  const VfControlCommit.unknown()
    : this._((status: VfCommitStatus.unknown, revision: null, rejection: null));

  VfCommitStatus get status => _outcome.status;
  int? get revision => _outcome.revision;
  VfCommitRejection? get rejection => _outcome.rejection;

  /// The retirement outcome for this reply. A rejection of one call does not
  /// resolve another call's unknown outcome.
  VfSessionErrorCode? get retirementError => switch (status) {
    VfCommitStatus.committed => null,
    VfCommitStatus.rejected => VfSessionErrorCode.retirementIncomplete,
    VfCommitStatus.unknown => VfSessionErrorCode.retirementUnknown,
  };
}

/// Acknowledgement of an atomic generation batch or credential key reservation.
extension type const VfBatchCommit._(
  ({VfCommitStatus status, VfCommitRejection? rejection}) _outcome,
) {
  const VfBatchCommit.committed()
    : this._((status: VfCommitStatus.committed, rejection: null));

  const VfBatchCommit.rejected(VfCommitRejection reason)
    : this._((status: VfCommitStatus.rejected, rejection: reason));

  const VfBatchCommit.unknown()
    : this._((status: VfCommitStatus.unknown, rejection: null));

  VfCommitStatus get status => _outcome.status;
  VfCommitRejection? get rejection => _outcome.rejection;
}

/// An owned collection mutation with an application-encoded value.
/// Null [value] denotes removal. An empty byte list is a stored value.
extension type const VfSessionMutation._(
  ({String collection, String key, List<int>? value}) _mutation,
) {
  VfSessionMutation.put(String collection, String key, List<int> value)
    : this._((
        collection: collection,
        key: key,
        value: List.unmodifiable(value),
      ));

  const VfSessionMutation.remove(String collection, String key)
    : this._((collection: collection, key: key, value: null));

  String get collection => _mutation.collection;
  String get key => _mutation.key;
  List<int>? get value => _mutation.value;
}

/// Ordered, immutable mutations to apply in a single fenced transaction.
extension type VfSessionBatch._(List<VfSessionMutation> _mutations) {
  VfSessionBatch(List<VfSessionMutation> mutations)
    : this._(List.unmodifiable(mutations));

  List<VfSessionMutation> get mutations => _mutations;
}

/// Opaque, generation-owned credential key metadata. Keep it out of
/// diagnostics along with credential values.
extension type const VfCredentialKey(String value) {}

enum VfFenceParticipant { store, credentials }

enum VfFenceStatus { drained, fenced, pending }

/// Bounded result of proving that a retired namespace cannot be repopulated.
///
/// At issuance, bind the opaque [token] to the exact store, generation,
/// live writer epoch and issuing participant. At purge, the issuer validates
/// that original binding and current authority. Wrapping an old or foreign
/// token in current proof metadata cannot authorize purge.
extension type const VfFenceProof._(
  ({
    VfGenerationId generation,
    VfFenceParticipant participant,
    VfFenceStatus status,
    Object? token,
  })
  _proof,
) {
  const VfFenceProof.drained(
    VfGenerationId generation,
    VfFenceParticipant participant,
    Object token,
  ) : this._((
        generation: generation,
        participant: participant,
        status: VfFenceStatus.drained,
        token: token,
      ));

  const VfFenceProof.fenced(
    VfGenerationId generation,
    VfFenceParticipant participant,
    Object token,
  ) : this._((
        generation: generation,
        participant: participant,
        status: VfFenceStatus.fenced,
        token: token,
      ));

  const VfFenceProof.pending(
    VfGenerationId generation,
    VfFenceParticipant participant,
  ) : this._((
        generation: generation,
        participant: participant,
        status: VfFenceStatus.pending,
        token: null,
      ));

  VfGenerationId get generation => _proof.generation;
  VfSessionStoreId get store => generation.store;
  int get epoch => generation.epoch;
  VfFenceParticipant get participant => _proof.participant;
  VfFenceStatus get status => _proof.status;
  Object? get token => _proof.token;

  bool get isConfirmed => status != VfFenceStatus.pending;
  VfSessionErrorCode? get error =>
      isConfirmed ? null : VfSessionErrorCode.cleanupPending;

  /// Checks the portable binding. The issuing participant still validates
  /// provenance and the current epoch before performing deletion.
  bool matches(VfGenerationId generation, VfFenceParticipant participant) =>
      isConfirmed &&
      this.generation == generation &&
      this.participant == participant;
}

enum VfPurgeResult {
  /// The provider verified physical removal of all scoped data.
  purged,

  /// Deletion or its confirmation remains outstanding and can be retried.
  pending;

  VfSessionErrorCode? get error =>
      this == purged ? null : VfSessionErrorCode.cleanupPending;
}

/// Portable persistence boundary for the session control record, private data
/// and opaque credential reservations.
///
/// The provider owns liveness and commit-time epoch checks. The coordinator
/// owns local admission, host detachment, participant ordering and publication.
abstract interface class VfFencedStore {
  /// Acquire exclusive liveness ownership and establish a fresh durable epoch.
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store);

  /// Close the writer and release its liveness claim. A stale release must
  /// leave the current owner intact. Only a successful fresh claim reestablishes
  /// ownership for recovery.
  Future<void> releaseWriter(VfWriterLease writer);

  /// Read under a verified live writer. Returned generations carry its epoch.
  /// A stale or wrong writer throws a `VfFailure` with code
  /// `session_writer_lost` and receives no control record.
  ///
  /// After an unknown commit, a matching applied transition can confirm it.
  /// An old revision is conclusive only after verified abort or a fresh epoch.
  Future<VfControlRecord> readControl(VfWriterLease writer);

  /// Atomically compare the writer and revision, validate the phase change and
  /// write the next state and transition ID.
  ///
  /// An identical retry preserves the original ID, expected revision, phase
  /// and namespace, rebinding the generation if the writer has changed.
  /// Recognize an already applied retry before rejecting its old revision.
  /// Reject reuse of the recorded ID for a different request. A revision or
  /// writer mismatch is separate from verified abort of an ambiguous write.
  ///
  /// Legal durable phase changes are:
  ///
  /// - Idle to preparing a new generation.
  /// - Preparing to active or retired cleanup pending for the same generation.
  /// - Active to retired cleanup pending for the same generation.
  /// - Retired cleanup pending to idle or to preparing a fresh generation,
  ///   only after confirmed physical purge.
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  );

  /// Atomically apply the batch only if its generation is active and its
  /// writer epoch is live at commit. Unknown gives no acceptance guarantee.
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  );

  /// Record a key in the durable manifest under the same active-generation
  /// commit fence. Successful repeat reservations of the same key are safe.
  /// Require a committed result and still-open local admission before the
  /// nontransactional credential write.
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  );

  /// Enumerate only opaque key metadata for a durably retired namespace, using
  /// its current writer. Reservations survive epoch changes and partial purge.
  ///
  /// A stale or wrong writer throws a `VfFailure` with code
  /// `session_writer_lost`. With a live writer, a wrong or non-retired
  /// generation throws a `VfFailure` with code
  /// `session_generation_not_retired`. An empty set means the eligible
  /// retired generation has no reserved keys.
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  );

  /// Obtain a bounded proof for retired-generation storage after retirement
  /// commits. Bind its token to this store participant, generation and live
  /// writer epoch. This path stays usable when ordinary writes are fenced.
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  );

  /// Idempotently purge retired data after verifying the token's original
  /// store, generation, writer epoch and issuing participant. Reject old or
  /// foreign tokens before deletion, including when rewrapped in current
  /// metadata. The coordinator first confirms credential deletion so the
  /// manifest remains available for retries. Preserve the control record and
  /// app-owned data.
  Future<VfPurgeResult> purgeStore(
    VfWriterLease writer,
    VfGenerationId generation,
    VfFenceProof proof,
  );
}

/// A fenced read and conditional document update within the ordinary-data
/// transaction channel. Null denotes an absent document, including in a CAS.
abstract interface class VfFencedDocumentStore implements VfFencedStore {
  Future<List<int>?> readDocument(
    VfGenerationId generation, {
    required String collection,
    required String key,
  });

  /// Compares the exact current bytes and applies [batch] in one transaction
  /// while rechecking the writer and active generation at commit.
  Future<VfBatchCommit> compareAndTransact(
    VfGenerationId generation, {
    required String collection,
    required String key,
    required List<int>? expected,
    required VfSessionBatch batch,
  });
}
