import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

final class _Journal implements VfSyncJournal {
  String? dispatcher;
  final released = Completer<void>();
  Future<void> Function(VfSyncJournalSnapshot next)? beforeCommit;
  bool Function(VfSyncJournalSnapshot next)? loseBeforeCommit;
  bool Function(VfSyncJournalSnapshot next)? loseReply;

  @override
  Future<bool> acquireDispatcher(VfSessionAdmission owner, String id) async {
    if (dispatcher != null && dispatcher != id) return false;
    dispatcher = id;
    return true;
  }

  @override
  Future<void> releaseDispatcher(VfSessionAdmission owner, String id) async {
    if (dispatcher != id) return;
    dispatcher = null;
    if (!released.isCompleted) released.complete();
  }

  VfSyncJournalSnapshot snapshot = (
    revision: 0,
    issuedThrough: 0,
    receiptFrontier: 0,
    base: (revision: 0, data: null),
    records: [],
  );

  @override
  Future<VfSyncJournalSnapshot> read(VfSessionAdmission owner) async =>
      snapshot;

  @override
  Future<VfBatchCommit> commit(
    VfSessionAdmission owner, {
    required int expectedRevision,
    required VfSyncJournalSnapshot next,
  }) async {
    await beforeCommit?.call(next);
    if (!owner.isOpen) {
      return const VfBatchCommit.rejected(VfCommitRejection.generationInactive);
    }
    if (snapshot.revision != expectedRevision) {
      return const VfBatchCommit.rejected(VfCommitRejection.revisionChanged);
    }
    if (loseBeforeCommit?.call(next) ?? false) {
      return const VfBatchCommit.unknown();
    }
    snapshot = next;
    if (loseReply?.call(next) ?? false) return const VfBatchCommit.unknown();
    return const VfBatchCommit.committed();
  }
}

VfSessionAdmission _owner() => VfSessionAdmission(
  const VfGenerationId.forWriter((
    store: (appId: 'fixture', environmentId: 'dev'),
    epoch: 1,
  ), 'fixture-generation'),
  VfCancellationSignal(),
);

void main() {
  test(
    'a lost local acceptance reply never creates a second operation',
    () async {
      final journal = _Journal();
      final owner = _owner();
      final first = VfSyncCoordinator(
        owner: owner,
        journal: journal,
        handlers: const {},
        canDispatch: () => false,
      );
      addTearDown(first.close);
      final ticket = await first.issue();
      expect(journal.snapshot.records.single.command, isNull);
      final command = VfSyncCommand(type: 'cart.add', payload: null);
      journal.loseBeforeCommit = (next) => next.records.single.command != null;
      expect(
        (await first.submit(ticket, command)).status,
        VfSyncSubmission.unknown,
      );
      expect(journal.snapshot.records.single.command, isNull);
      journal.loseBeforeCommit = null;
      journal.loseReply = (next) => next.records.single.command != null;
      expect(
        (await first.submit(ticket, command)).status,
        VfSyncSubmission.unknown,
      );
      expect(
        journal.snapshot.records.single.command?.canonical,
        command.canonical,
      );
      await first.close();

      final sends = <VfSyncTicket>[];
      journal.loseReply = null;
      final recovered = VfSyncCoordinator(
        owner: owner,
        journal: journal,
        handlers: {
          'cart.add': (_, ticket, _, _) async {
            sends.add(ticket);
            return (
              disposition: VfSyncDisposition.acknowledged,
              delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
              baseRevision: 1,
              authoritativeBase: {'quantity': 1},
            );
          },
        },
        canDispatch: () => true,
      );
      addTearDown(recovered.close);
      expect(
        (await recovered.submit(ticket, command)).status,
        VfSyncSubmission.duplicate,
      );
      final done = recovered.changes.firstWhere(
        (snapshot) => snapshot.base.revision == 1,
      );
      recovered.wake();
      expect((await done).records.single.ticket, ticket);
      expect(sends, [ticket]);
    },
  );

  test(
    'a lost issuance reply cannot occupy the queue past its horizon',
    () async {
      final journal = _Journal();
      final owner = _owner();
      var now = DateTime.utc(2026);
      VfSyncCoordinator open() => VfSyncCoordinator(
        owner: owner,
        journal: journal,
        handlers: const {},
        canDispatch: () => false,
        maxRecords: 1,
        clock: () => now,
        receiptHorizon: const Duration(seconds: 1),
      );
      final first = open();
      addTearDown(first.close);
      journal.loseBeforeCommit = (_) => true;
      await expectLater(first.issue(), throwsA(isA<VfFailure>()));
      expect(journal.snapshot.records, isEmpty);
      journal.loseBeforeCommit = null;
      journal.loseReply = (_) => true;
      await expectLater(first.issue(), throwsA(isA<VfFailure>()));
      final lost = journal.snapshot.records.single.ticket;
      expect(journal.snapshot.records.single.command, isNull);
      await first.close();

      journal.loseReply = null;
      final recovered = open();
      addTearDown(recovered.close);
      await expectLater(
        recovered.issue(),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            'sync_queue_full',
          ),
        ),
      );
      now = now.add(const Duration(seconds: 1));
      final replacement = await recovered.issue();
      expect(replacement.ordinal, lost.ordinal + 1);
      expect(
        (await recovered.submit(
          lost,
          VfSyncCommand(type: 'cart.add', payload: null),
        )).status,
        VfSyncSubmission.receiptExpired,
      );
    },
  );

  test(
    'a recovered send past the server dedupe window stays uncertain',
    () async {
      final journal = _Journal();
      final command = VfSyncCommand(type: 'cart.add', payload: null);
      const time = 10000;
      journal.snapshot = (
        revision: 3,
        issuedThrough: 1,
        receiptFrontier: 0,
        base: (revision: 0, data: null),
        records: [
          (
            ticket: (id: 'interrupted', ordinal: 1),
            command: command,
            status: VfSyncStatus.syncing,
            attempts: 1,
            acceptedAtMillis: time,
            firstAttemptMillis: time,
            attemptStartedMillis: time,
            retryAtMillis: null,
            previouslyPossiblyDelivered: false,
          ),
        ],
      );
      var sends = 0;
      final recovered = VfSyncCoordinator(
        owner: _owner(),
        journal: journal,
        canDispatch: () => true,
        clock: () =>
            DateTime.fromMillisecondsSinceEpoch(time + 1000, isUtc: true),
        serverDedupeWindow: const Duration(seconds: 1),
        handlers: {
          'cart.add': (_, _, _, _) async {
            sends++;
            throw StateError('An expired send should never be repeated.');
          },
        },
      );
      addTearDown(recovered.close);
      final uncertain = recovered.changes.first;
      recovered.wake();
      expect(
        (await uncertain).records.single.status,
        VfSyncStatus.uncertainDelivery,
      );
      expect(sends, 0);
    },
  );

  test(
    'quota, failure, conflict and stale base preserve serial progress',
    () async {
      final journal = _Journal();
      final dispatched = <int>[];
      var online = false;
      final sync = VfSyncCoordinator(
        owner: _owner(),
        journal: journal,
        maxRecords: 3,
        canDispatch: () => online,
        handlers: {
          'cart.add': (_, ticket, _, _) async {
            dispatched.add(ticket.ordinal);
            return switch (ticket.ordinal) {
              1 => (
                disposition: VfSyncDisposition.failed,
                delivery: VfHttpDeliveryCertainty.definitelyNotSent,
                baseRevision: null,
                authoritativeBase: null,
              ),
              2 => (
                disposition: VfSyncDisposition.conflict,
                delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
                baseRevision: null,
                authoritativeBase: null,
              ),
              _ => (
                disposition: VfSyncDisposition.acknowledged,
                delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
                baseRevision: 2,
                authoritativeBase: {'quantity': 2},
              ),
            };
          },
        },
      );
      addTearDown(sync.close);
      final command = VfSyncCommand(type: 'cart.add', payload: null);
      final tickets = <VfSyncTicket>[];
      for (var i = 0; i < 3; i++) {
        final ticket = await sync.issue();
        tickets.add(ticket);
        expect(
          (await sync.submit(ticket, command)).status,
          VfSyncSubmission.accepted,
        );
      }
      await expectLater(
        sync.issue(),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.code,
            'code',
            'sync_queue_full',
          ),
        ),
      );
      final conflict = sync.changes.firstWhere(
        (state) => state.records[1].status == VfSyncStatus.conflict,
      );
      online = true;
      sync.wake();
      expect((await conflict).records.first.status, VfSyncStatus.failed);
      expect(dispatched, [1, 2]);
      final coverage = {
        tickets[1]: VfSyncCoverage.included,
        tickets[2]: VfSyncCoverage.notIncluded,
      };
      expect(
        await sync.reconcile(
          base: (revision: 0, data: null),
          coverage: coverage,
        ),
        isFalse,
      );
      final settled = sync.changes.firstWhere(
        (state) => state.base.revision == 2,
      );
      expect(
        await sync.reconcile(
          base: (revision: 1, data: {'quantity': 1}),
          coverage: coverage,
        ),
        isTrue,
      );
      expect((await settled).records.last.status, VfSyncStatus.synced);
      expect(dispatched, [1, 2, 3]);
    },
  );

  test(
    'settles a known acknowledgement after a competing journal write',
    () async {
      final journal = _Journal();
      final settling = Completer<void>();
      final proceed = Completer<void>();
      journal.beforeCommit = (next) async {
        if (next.base.revision == 1 && !settling.isCompleted) {
          settling.complete();
          await proceed.future;
        }
      };
      var sends = 0;
      final sync = VfSyncCoordinator(
        owner: _owner(),
        journal: journal,
        handlers: {
          'cart.add': (_, _, _, _) async {
            sends++;
            return (
              disposition: VfSyncDisposition.acknowledged,
              delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
              baseRevision: 1,
              authoritativeBase: {'quantity': 1},
            );
          },
        },
        canDispatch: () => true,
      );
      addTearDown(sync.close);
      final ticket = await sync.issue();
      await sync.submit(ticket, VfSyncCommand(type: 'cart.add', payload: null));
      await settling.future;
      final second = await sync.issue();
      proceed.complete();
      await journal.released.future;
      final snapshot = await sync.status();
      expect(snapshot.base.revision, 1);
      expect(snapshot.records.first.status, VfSyncStatus.synced);
      expect(snapshot.records.last.ticket, second);
      expect(sends, 1);
    },
  );

  for (final boundary in [VfSyncStatus.syncing, VfSyncStatus.synced]) {
    for (final committed in [false, true]) {
      test(
        'recovers an interruption at $boundary (committed: $committed)',
        () async {
          final journal = _Journal();
          final owner = _owner();
          var sends = 0;
          var online = false;
          bool atBoundary(VfSyncJournalSnapshot next) =>
              next.records.single.status == boundary;
          if (committed) {
            journal.loseReply = atBoundary;
          } else {
            journal.loseBeforeCommit = atBoundary;
          }
          final handlers = <String, VfSyncHandler>{
            'cart.add': (_, _, _, _) async {
              sends++;
              return (
                disposition: VfSyncDisposition.acknowledged,
                delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
                baseRevision: 1,
                authoritativeBase: {'quantity': 1},
              );
            },
          };
          final first = VfSyncCoordinator(
            owner: owner,
            journal: journal,
            handlers: handlers,
            canDispatch: () => online,
          );
          addTearDown(first.close);
          final ticket = await first.issue();
          final command = VfSyncCommand(type: 'cart.add', payload: null);
          expect(
            (await first.submit(ticket, command)).status,
            VfSyncSubmission.accepted,
          );
          online = true;
          first.wake();
          await journal.released.future;
          await first.close();

          final statusBefore = switch (boundary) {
            VfSyncStatus.syncing when !committed => VfSyncStatus.pending,
            VfSyncStatus.synced when committed => VfSyncStatus.synced,
            _ => VfSyncStatus.syncing,
          };
          expect(journal.snapshot.records.single.status, statusBefore);
          expect(sends, boundary == VfSyncStatus.synced ? 1 : 0);
          expect(
            journal.snapshot.base.revision,
            statusBefore == VfSyncStatus.synced ? 1 : 0,
          );
          journal.loseBeforeCommit = null;
          journal.loseReply = null;

          final recovered = VfSyncCoordinator(
            owner: owner,
            journal: journal,
            handlers: handlers,
            canDispatch: () => true,
          );
          addTearDown(recovered.close);
          expect(
            (await recovered.submit(ticket, command)).status,
            VfSyncSubmission.duplicate,
          );
          final expected = statusBefore == VfSyncStatus.syncing
              ? VfSyncStatus.uncertainDelivery
              : VfSyncStatus.synced;
          if (statusBefore != expected) {
            final recoveredState = recovered.changes.firstWhere(
              (next) => next.records.single.status == expected,
            );
            recovered.wake();
            await recoveredState;
          }
          final snapshot = await recovered.status();
          expect(snapshot.records.single.status, expected);
          expect(snapshot.records.single.ticket, ticket);
          expect(
            snapshot.base.data,
            expected == VfSyncStatus.synced ? {'quantity': 1} : null,
          );
          expect(sends, boundary == VfSyncStatus.syncing && committed ? 0 : 1);
        },
      );
    }
  }

  test(
    'keeps canonical receipts and expires a pruned ticket explicitly',
    () async {
      final owner = _owner();
      final journal = _Journal();
      var now = DateTime.utc(2026);
      final coordinator = VfSyncCoordinator(
        owner: owner,
        journal: journal,
        handlers: {
          'cart.add': (_, ticket, command, attempt) async {
            expect(
              journal.snapshot.records.single.status,
              VfSyncStatus.syncing,
            );
            expect(attempt, 1);
            return (
              disposition: VfSyncDisposition.acknowledged,
              delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
              baseRevision: 1,
              authoritativeBase: {'quantity': 1},
            );
          },
        },
        canDispatch: () => true,
        receiptHorizon: const Duration(seconds: 1),
        clock: () => now,
      );
      addTearDown(coordinator.close);
      final ticket = await coordinator.issue();
      final command = VfSyncCommand(type: 'cart.add', payload: {'qty': 1});
      final synced = coordinator.changes.firstWhere(
        (state) => state.records.single.status == VfSyncStatus.synced,
      );
      expect(
        (await coordinator.submit(ticket, command)).status,
        VfSyncSubmission.accepted,
      );
      expect((await synced).base.data, {'quantity': 1});
      expect(
        (await coordinator.submit(ticket, command)).status,
        VfSyncSubmission.duplicate,
      );
      expect(
        (await coordinator.submit(
          ticket,
          VfSyncCommand(type: 'cart.add', payload: {'qty': 2}),
        )).status,
        VfSyncSubmission.payloadMismatch,
      );
      now = now.add(const Duration(seconds: 2));
      await coordinator.issue();
      expect(
        (await coordinator.submit(ticket, command)).status,
        VfSyncSubmission.receiptExpired,
      );
    },
  );

  test(
    'interrupted dispatch requires coverage before any uncertain replay',
    () async {
      final owner = _owner();
      final journal = _Journal();
      final entered = Completer<void>();
      final outcome = Completer<VfSyncDispatchResult>();
      final first = VfSyncCoordinator(
        owner: owner,
        journal: journal,
        handlers: {
          'cart.add': (_, _, _, _) {
            entered.complete();
            return outcome.future;
          },
        },
        canDispatch: () => true,
      );
      addTearDown(first.close);
      final ticket = await first.issue();
      await first.submit(
        ticket,
        VfSyncCommand(type: 'cart.add', payload: null),
      );
      await entered.future;
      await first.close();
      var unexpectedReplays = 0;
      final recovered = VfSyncCoordinator(
        owner: owner,
        journal: journal,
        handlers: {
          'cart.add': (_, _, _, _) async {
            unexpectedReplays++;
            return outcome.future;
          },
        },
        canDispatch: () => true,
      );
      addTearDown(recovered.close);
      final uncertain = recovered.changes.firstWhere(
        (state) =>
            state.records.single.status == VfSyncStatus.uncertainDelivery,
      );
      recovered.wake();
      await Future<void>.delayed(Duration.zero);
      expect(journal.snapshot.records.single.status, VfSyncStatus.syncing);
      expect(unexpectedReplays, 0);
      outcome.complete((
        disposition: VfSyncDisposition.retryable,
        delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
        baseRevision: null,
        authoritativeBase: null,
      ));
      await journal.released.future;
      await Future<void>.delayed(Duration.zero);
      recovered.wake();
      await uncertain;
      expect(unexpectedReplays, 0);
      expect(
        await recovered.reconcile(
          base: (revision: 2, data: null),
          coverage: {},
        ),
        isFalse,
      );
      expect(
        await recovered.reconcile(
          base: (revision: 2, data: {'quantity': 1}),
          coverage: {ticket: VfSyncCoverage.included},
        ),
        isTrue,
      );
      expect(
        (await recovered.status()).records.single.status,
        VfSyncStatus.synced,
      );
    },
  );
}
