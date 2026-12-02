import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_storage/vf_storage.dart';

void main() {
  test('SQLite fences old writers and reopens the journal and base', () async {
    final directory = await Directory.systemTemp.createTemp(
      'vf-durable-journal-',
    );
    addTearDown(() => directory.delete(recursive: true));
    const identity = (appId: 'com.example.fixture', environmentId: 'dev');
    final store = openVfSqliteFencedStore(directory.path);
    final writer = (await store.claimWriter(identity)).lease!;
    addTearDown(() => store.releaseWriter(writer));
    final generation = VfGenerationId.forWriter(writer, 'fixture-generation');
    expect(
      (await store.commitControl(
        writer,
        0,
        'begin',
        VfControlState.preparing(generation),
      )).status,
      VfCommitStatus.committed,
    );
    expect(
      (await store.commitControl(
        writer,
        1,
        'accept',
        VfControlState.active(generation),
      )).status,
      VfCommitStatus.committed,
    );

    final competitor = openVfSqliteFencedStore(directory.path);
    expect(
      (await competitor.claimWriter(identity)).status,
      VfWriterClaimStatus.conflict,
    );
    final owner = VfSessionAdmission(generation, VfCancellationSignal());
    final journal = VfTransactionalJournal(store: store);
    expect(await journal.acquireDispatcher(owner, 'first-dispatcher'), isTrue);
    expect(await journal.acquireDispatcher(owner, 'overlap'), isFalse);
    await journal.releaseDispatcher(owner, 'overlap');
    expect(await journal.acquireDispatcher(owner, 'overlap'), isFalse);
    final empty = await journal.read(owner);
    expect(empty.revision, 0);
    final command = VfSyncCommand(
      type: 'cart.add',
      payload: {'id': 'sku', 'count': 1},
    );
    final row = (
      ticket: (id: 'fixture-ticket', ordinal: 1),
      command: command,
      status: VfSyncStatus.pending,
      attempts: 0,
      acceptedAtMillis: 120,
      firstAttemptMillis: null,
      attemptStartedMillis: null,
      retryAtMillis: null,
      previouslyPossiblyDelivered: false,
    );
    final state = (
      revision: 1,
      issuedThrough: 1,
      receiptFrontier: 0,
      base: (revision: 4, data: {'cart': 1}),
      records: <VfSyncRecord>[row],
    );
    expect(
      (await journal.commit(owner, expectedRevision: 0, next: state)).status,
      VfCommitStatus.committed,
    );
    expect(
      (await journal.commit(owner, expectedRevision: 0, next: state)).rejection,
      VfCommitRejection.revisionChanged,
    );
    await store.releaseWriter(writer);
    await expectLater(journal.read(owner), throwsA(isA<VfFailure>()));

    final recovered = (await competitor.claimWriter(identity)).lease!;
    addTearDown(() => competitor.releaseWriter(recovered));
    expect(recovered.epoch, greaterThan(writer.epoch));
    final rebound = (await competitor.readControl(recovered)).generation!;
    expect(rebound.sameNamespace(generation), isTrue);
    final recoveredOwner = VfSessionAdmission(rebound, VfCancellationSignal());
    expect(
      await VfTransactionalJournal(store: competitor)
          .acquireDispatcher(recoveredOwner, 'new-dispatcher'),
      isTrue,
    );
    final reloaded = await VfTransactionalJournal(store: competitor)
        .read(VfSessionAdmission(rebound, VfCancellationSignal()));
    expect(reloaded.base.data, {'cart': 1});
    expect(reloaded.records.single.command!.canonical, command.canonical);
    expect(
      (await competitor.transact(
        recovered,
        generation,
        VfSessionBatch([]),
      )).rejection,
      VfCommitRejection.writerLost,
    );

    expect(
      (await competitor.commitControl(
        recovered,
        2,
        'retire',
        VfControlState.retiredCleanupPending(rebound),
      )).status,
      VfCommitStatus.committed,
    );
    expect(
      (await competitor.transact(
        recovered,
        rebound,
        VfSessionBatch([]),
      )).rejection,
      VfCommitRejection.generationInactive,
    );
    final proof = await competitor.proveStoreFence(
      recovered,
      rebound,
      const Duration(seconds: 1),
    );
    final foreign = VfFenceProof.fenced(
      rebound,
      VfFenceParticipant.store,
      Object(),
    );
    expect(
      await competitor.purgeStore(recovered, rebound, foreign),
      VfPurgeResult.pending,
    );
    expect(
      await competitor.purgeStore(recovered, rebound, proof),
      VfPurgeResult.purged,
    );
    expect(
      (await competitor.commitControl(
        recovered,
        3,
        'finish',
        const VfControlState.idle(),
      )).status,
      VfCommitStatus.committed,
    );
  });

  test(
    'committed ordinary data reopens after the writer process is killed',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'vf-sqlite-process-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final flutter = Platform.environment['FLUTTER_ROOT'];
      expect(flutter, isNotNull);
      final dart = '$flutter/bin/cache/dart-sdk/bin/dart';
      final child = await Process.start(dart, [
        'run',
        'test/sqlite_restart_worker.dart',
        directory.path,
      ]);
      addTearDown(() async {
        child.kill();
        await child.exitCode;
      });
      final errors = child.stderr.drain<void>();
      final mark = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 15));
      expect(mark, 'committed');
      final store = openVfSqliteFencedStore(directory.path);
      const id = (appId: 'fixture', environmentId: 'dev');
      expect(
        (await store.claimWriter(id)).status,
        VfWriterClaimStatus.conflict,
      );
      expect(child.kill(ProcessSignal.sigkill), isTrue);
      expect(await child.exitCode, isNot(0));
      await errors;
      final writer = (await store.claimWriter(id)).lease!;
      addTearDown(() => store.releaseWriter(writer));
      expect(writer.epoch, greaterThan(1));
      final active = await store.readControl(writer);
      expect(active.phase, VfControlPhase.active);
      expect(
        await store.readDocument(
          active.generation!,
          collection: 'journal',
          key: 'entry',
        ),
        [42],
      );
    },
    skip: !Platform.isMacOS
        ? 'Native process fixture currently qualified on macOS'
        : null,
  );

  test(
    'storage codec refuses cycles, malformed bytes and configured limit',
    () {
      final codec = VfStorageSerializer(maxPayloadBytes: 64);
      final cycle = <Object?>[];
      cycle.add(cycle);
      expect(() => codec.encode(cycle), throwsA(isA<VfFailure>()));
      expect(() => codec.decode('{'), throwsA(isA<VfFailure>()));
      expect(() => codec.encode('é' * 40), throwsA(isA<VfFailure>()));
    },
  );
}
