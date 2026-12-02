import 'dart:async';
import 'dart:math';

import 'package:vf_contracts/vf_contracts.dart';

import 'sync_retry_policy.dart';

typedef VfSyncHandler = Future<VfSyncDispatchResult> Function(
  VfSessionAdmission owner,
  VfSyncTicket ticket,
  VfSyncCommand command,
  int attempt,
);

/// Owns one ordered foreground dispatcher for a session generation.
final class VfSyncCoordinator {
  VfSyncCoordinator({
    required this.owner,
    required this.journal,
    required Map<String, VfSyncHandler> handlers,
    required this.canDispatch,
    VfSyncRetryPolicy? retry,
    this.maxRecords = 64,
    this.receiptHorizon = const Duration(days: 7),
    this.serverDedupeWindow,
    this.diagnostics,
    DateTime Function()? clock,
  }) : retry = retry ?? VfSyncRetryPolicy(),
       _clock = clock ?? DateTime.now,
       _handlers = Map.unmodifiable(handlers) {
    if (maxRecords < 1 ||
        maxRecords > 256 ||
        receiptHorizon.inMilliseconds < 1 ||
        (serverDedupeWindow != null &&
            serverDedupeWindow!.inMilliseconds < 1)) {
      throw ArgumentError('Invalid sync journal limits.');
    }
    _retirement = owner.cancellation.onCancel(() => unawaited(close()));
  }

  final VfSessionAdmission owner;
  final VfSyncJournal journal;
  final bool Function() canDispatch;
  final VfSyncRetryPolicy retry;
  final int maxRecords;
  final Duration receiptHorizon;
  final Duration? serverDedupeWindow;
  final VfDiagnosticWriter? diagnostics;
  final Map<String, VfSyncHandler> _handlers;
  final DateTime Function() _clock;
  final _changes = StreamController<VfSyncJournalSnapshot>.broadcast();
  final _dispatcherId = _newId();
  late final StreamSubscription<void> _retirement;
  Future<void>? _running;
  Timer? _timer;
  bool _closed = false;
  bool _wakeAgain = false;

  bool get _active => !_closed && owner.isOpen;
  int get _now => _clock().millisecondsSinceEpoch;
  Stream<VfSyncJournalSnapshot> get changes => _changes.stream;

  Future<VfSyncJournalSnapshot> status() async {
    _requireOpen();
    final value = await journal.read(owner);
    _requireOpen();
    return value;
  }

  Future<VfSyncTicket> issue() async {
    final state = await status();
    final records = state.records.toList();
    var frontier = state.receiptFrontier;
    final now = _now;
    if (now < 0) throw _clockInvalid;
    while (records.isNotEmpty) {
      final first = records.first;
      // Issuance can commit even when its reply is lost. A reservation with no
      // submitted command has no effect to preserve after the receipt horizon.
      final unused =
          first.command == null &&
          first.status == VfSyncStatus.pending &&
          first.attempts == 0;
      if ((!_terminal(first.status) && !unused) ||
          now - first.acceptedAtMillis < receiptHorizon.inMilliseconds) {
        break;
      }
      frontier = records.removeAt(0).ticket.ordinal;
    }
    if (records.length >= maxRecords) throw _full;
    final ticket = (id: _newId(), ordinal: state.issuedThrough + 1);
    records.add((
      ticket: ticket,
      command: null,
      status: VfSyncStatus.pending,
      attempts: 0,
      acceptedAtMillis: now,
      firstAttemptMillis: null,
      attemptStartedMillis: null,
      retryAtMillis: null,
      previouslyPossiblyDelivered: false,
    ));
    final result = await _commit(
      state,
      records,
      issued: ticket.ordinal,
      frontier: frontier,
    );
    if (result.status != VfCommitStatus.committed) throw _unconfirmed;
    return ticket;
  }

  Future<VfSyncSubmitResult> submit(
    VfSyncTicket ticket,
    VfSyncCommand command,
  ) async {
    VfSyncSubmitResult reply(
      VfSyncSubmission status, [
      VfSyncStatus? operationStatus,
    ]) => (status: status, ticket: ticket, operationStatus: operationStatus);
    final state = await status();
    if (ticket.ordinal > 0 && ticket.ordinal <= state.receiptFrontier) {
      return reply(VfSyncSubmission.receiptExpired);
    }
    final index = state.records.indexWhere((row) => row.ticket == ticket);
    if (index < 0) return reply(VfSyncSubmission.invalidTicket);
    final row = state.records[index];
    if (row.command != null) {
      return reply(
        row.command!.canonical == command.canonical
            ? VfSyncSubmission.duplicate
            : VfSyncSubmission.payloadMismatch,
        row.status,
      );
    }
    if (row.status == VfSyncStatus.failed) {
      return reply(VfSyncSubmission.invalidTicket);
    }
    final now = _now;
    if (now < row.acceptedAtMillis) throw _clockInvalid;
    final result = await _replace(
      state,
      _edit(row, command: command, accepted: now),
    );
    if (result.status != VfCommitStatus.committed) {
      return reply(VfSyncSubmission.unknown);
    }
    wake();
    return reply(VfSyncSubmission.accepted, VfSyncStatus.pending);
  }

  /// A new base may cover previously dispatched operations. Require an explicit
  /// answer for every unresolved command before replacing the base.
  Future<bool> reconcile({
    required VfSyncBase base,
    required Map<VfSyncTicket, VfSyncCoverage> coverage,
  }) async {
    final state = await status();
    if (base.revision <= state.base.revision ||
        state.records.any((row) => row.status == VfSyncStatus.syncing)) {
      return false;
    }
    final pending = state.records.where(
      (row) => row.command != null && !_terminal(row.status),
    );
    final selected = pending.map((row) => row.ticket).toSet();
    if (coverage.length != selected.length ||
        !selected.every(coverage.containsKey)) {
      return false;
    }
    final next = [
      for (final row in state.records)
        switch (coverage[row.ticket]) {
          VfSyncCoverage.included => _edit(row, status: VfSyncStatus.synced),
          VfSyncCoverage.notIncluded => _edit(
            row,
            status: VfSyncStatus.pending,
            possiblyDelivered: false,
          ),
          null => row,
        },
    ];
    final result = await _commit(state, next, base: base);
    if (result.status == VfCommitStatus.committed) wake();
    return result.status == VfCommitStatus.committed;
  }

  /// Disposes an unused ticket or lets the app explicitly drop an unresolved
  /// projection. A dispatched operation requires reconciliation first.
  Future<bool> discard(VfSyncTicket ticket) async {
    final state = await status();
    for (final row in state.records) {
      if (row.ticket == ticket &&
          (row.status == VfSyncStatus.pending ||
              row.status == VfSyncStatus.failed) &&
          row.attempts == 0) {
        final result = await _replace(
          state,
          _edit(row, status: VfSyncStatus.failed),
        );
        if (result.status == VfCommitStatus.committed) wake();
        return result.status == VfCommitStatus.committed;
      }
    }
    return false;
  }

  void wake() {
    if (!_active) return;
    _wakeAgain = true;
    if (_running != null) return;
    _timer?.cancel();
    _running = Future<void>(() async {
      var claimed = false;
      try {
        if (!_active || !canDispatch()) return;
        claimed = await journal.acquireDispatcher(owner, _dispatcherId);
        if (!claimed) {
          if (_active) _timer = Timer(retry.firstDelay, wake);
          return;
        }
        do {
          _wakeAgain = false;
          await _drain();
        } while (_active && _wakeAgain);
      } on Object {
        _record('journal_unavailable');
      } finally {
        try {
          if (claimed) await journal.releaseDispatcher(owner, _dispatcherId);
        } on Object {
          _record('dispatcher_release_unconfirmed');
        } finally {
          _running = null;
          if (claimed && _wakeAgain && _active) wake();
        }
      }
    });
  }

  Future<void> _drain() async {
    while (_active && canDispatch()) {
      final state = await status();
      final pending = state.records.where(
        (row) => row.command != null && !_terminal(row.status),
      );
      if (pending.isEmpty) return;
      final row = pending.first;
      if (row.status == VfSyncStatus.conflict ||
          row.status == VfSyncStatus.uncertainDelivery) {
        return;
      }

      final now = _now;
      final interrupted = row.status == VfSyncStatus.syncing;
      final clockInvalid =
          now < row.acceptedAtMillis || now < (row.attemptStartedMillis ?? now);
      final possiblyDelivered = interrupted || row.previouslyPossiblyDelivered;
      if (clockInvalid || (possiblyDelivered && !_deduped(row, now))) {
        final result = await _replace(
          state,
          _edit(row, status: VfSyncStatus.uncertainDelivery),
        );
        if (result.status == VfCommitStatus.committed) {
          _record(VfSyncStatus.uncertainDelivery.name, attempt: row.attempts);
        }
        return;
      }
      if (row.attempts >= retry.maxAttempts ||
          now - row.acceptedAtMillis >= retry.maxAge.inMilliseconds) {
        final terminal = possiblyDelivered
            ? VfSyncStatus.uncertainDelivery
            : VfSyncStatus.failed;
        if ((await _replace(state, _edit(row, status: terminal))).status !=
            VfCommitStatus.committed) {
          return;
        }
        _record(terminal.name, attempt: row.attempts);
        continue;
      }
      final due = row.retryAtMillis;
      if (due != null && now < due) {
        _timer?.cancel();
        _timer = Timer(
          Duration(
            milliseconds: (due - now).clamp(1, retry.maxDelay.inMilliseconds),
          ),
          wake,
        );
        return;
      }
      final handler = _handlers[row.command!.type];
      if (handler == null) {
        final status = possiblyDelivered
            ? VfSyncStatus.uncertainDelivery
            : VfSyncStatus.failed;
        if ((await _replace(state, _edit(row, status: status))).status !=
            VfCommitStatus.committed) {
          return;
        }
        _record(status.name, attempt: row.attempts);
        continue;
      }
      final sending = _edit(
        row,
        status: VfSyncStatus.syncing,
        attempts: row.attempts + 1,
        started: row.firstAttemptMillis ?? now,
        last: now,
        possiblyDelivered: possiblyDelivered,
      );
      if ((await _replace(state, sending)).status != VfCommitStatus.committed ||
          !_active) {
        return;
      }
      if (!canDispatch()) {
        final current = await status();
        if (current.revision == state.revision + 1) {
          await _replace(current, row);
        }
        return;
      }
      _record('attempt_started', attempt: sending.attempts);
      VfSyncDispatchResult result;
      try {
        result = await handler(
          owner,
          row.ticket,
          row.command!,
          sending.attempts,
        );
      } on Object {
        result = (
          disposition: VfSyncDisposition.retryable,
          delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
          baseRevision: null,
          authoritativeBase: null,
        );
      }
      if (!_active || !await _settle(sending, result)) return;
    }
  }

  Future<bool> _settle(VfSyncRecord row, VfSyncDispatchResult result) async {
    // Another caller can issue or submit a ticket while the handler is running.
    // Retry a definitive revision rejection with fresh state, never the send.
    for (var attempt = 0; attempt < 3 && _active; attempt++) {
      final current = await status();
      final index = current.records.indexWhere(
        (candidate) =>
            candidate.ticket == row.ticket &&
            candidate.status == VfSyncStatus.syncing &&
            candidate.attempts == row.attempts,
      );
      if (index < 0) return false;
      final now = _now;
      final possiblyDelivered =
          row.previouslyPossiblyDelivered ||
          result.delivery == VfHttpDeliveryCertainty.potentiallyDelivered;
      final safe = !possiblyDelivered;
      final withinDedupe = _deduped(row, now);
      final baseRevision = result.baseRevision;
      final acknowledged =
          result.disposition == VfSyncDisposition.acknowledged &&
          baseRevision != null &&
          baseRevision > current.base.revision;
      final nextStatus = switch (result.disposition) {
        VfSyncDisposition.acknowledged =>
          acknowledged ? VfSyncStatus.synced : VfSyncStatus.uncertainDelivery,
        VfSyncDisposition.conflict => VfSyncStatus.conflict,
        VfSyncDisposition.failed =>
          safe ? VfSyncStatus.failed : VfSyncStatus.uncertainDelivery,
        VfSyncDisposition.retryable || VfSyncDisposition.authRequired =>
          !safe && !withinDedupe
              ? VfSyncStatus.uncertainDelivery
              : VfSyncStatus.pending,
      };
      final recoverable = nextStatus == VfSyncStatus.pending;
      final delay = recoverable
          ? retry.after(row.attempts).inMilliseconds
          : null;
      final done = _edit(
        row,
        status: nextStatus,
        retryAt: delay == null ? null : now + delay,
        possiblyDelivered: !acknowledged && possiblyDelivered,
      );
      final outcome = await _replace(
        current,
        done,
        base: acknowledged
            ? (revision: baseRevision, data: result.authoritativeBase)
            : null,
      );
      if (outcome.rejection == VfCommitRejection.revisionChanged) continue;
      if (outcome.status != VfCommitStatus.committed) return false;
      _record(nextStatus.name, attempt: row.attempts);
      return result.disposition != VfSyncDisposition.authRequired;
    }
    return false;
  }

  bool _deduped(VfSyncRecord row, int now) {
    final start = row.firstAttemptMillis;
    final window = serverDedupeWindow;
    return start != null &&
        window != null &&
        now >= (row.attemptStartedMillis ?? start) &&
        now - start < window.inMilliseconds;
  }

  Future<VfBatchCommit> _replace(
    VfSyncJournalSnapshot state,
    VfSyncRecord row, {
    VfSyncBase? base,
  }) => _commit(state, [
    for (final candidate in state.records)
      if (candidate.ticket == row.ticket) row else candidate,
  ], base: base);

  Future<VfBatchCommit> _commit(
    VfSyncJournalSnapshot state,
    List<VfSyncRecord> records, {
    int? issued,
    int? frontier,
    VfSyncBase? base,
  }) async {
    _requireOpen();
    final next = (
      revision: state.revision + 1,
      issuedThrough: issued ?? state.issuedThrough,
      receiptFrontier: frontier ?? state.receiptFrontier,
      base: base ?? state.base,
      records: List<VfSyncRecord>.unmodifiable(records),
    );
    final result = await journal.commit(
      owner,
      expectedRevision: state.revision,
      next: next,
    );
    _requireOpen();
    if (result.status == VfCommitStatus.committed) _changes.add(next);
    return result;
  }

  static VfSyncRecord _edit(
    VfSyncRecord row, {
    VfSyncCommand? command,
    VfSyncStatus? status,
    int? attempts,
    int? accepted,
    int? started,
    int? last,
    int? retryAt,
    bool? possiblyDelivered,
  }) => (
    ticket: row.ticket,
    command: command ?? row.command,
    status: status ?? row.status,
    attempts: attempts ?? row.attempts,
    acceptedAtMillis: accepted ?? row.acceptedAtMillis,
    firstAttemptMillis: started ?? row.firstAttemptMillis,
    attemptStartedMillis: last ?? row.attemptStartedMillis,
    retryAtMillis: retryAt,
    previouslyPossiblyDelivered:
        possiblyDelivered ?? row.previouslyPossiblyDelivered,
  );

  static bool _terminal(VfSyncStatus status) =>
      status == VfSyncStatus.synced || status == VfSyncStatus.failed;

  static String _newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  void _record(String outcome, {int? attempt}) {
    if (!_active || diagnostics == null) return;
    try {
      diagnostics!.record(
        category: 'sync',
        severity: 'info',
        operation: 'journal_progress',
        data: {'state': outcome, 'attemptCount': ?attempt},
      );
    } on Object {
      // Diagnostics do not participate in journal commits.
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    await _retirement.cancel();
    await _changes.close();
  }

  void _requireOpen() {
    if (!_active) throw _ownerClosed;
  }

  static const _full = VfFailure(
    code: 'sync_queue_full',
    operation: 'sync.issue',
    message: 'The bounded sync queue is full.',
  );
  static const _clockInvalid = VfFailure(
    code: 'sync_clock_invalid',
    operation: 'sync.journal',
    message: 'The sync clock changed before admission.',
  );
  static const _unconfirmed = VfFailure(
    code: 'sync_commit_unconfirmed',
    operation: 'sync.issue',
    message: 'The journal did not confirm issuance.',
  );
  static const _ownerClosed = VfFailure(
    code: 'sync_owner_closed',
    operation: 'sync.journal',
    message: 'The sync generation no longer admits work.',
  );
}
