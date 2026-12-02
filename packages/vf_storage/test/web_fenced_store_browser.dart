// Compiled with dart compile js and loaded with the named Playwright browser.
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_storage/src/indexeddb_fenced_store.dart';
import 'package:web/web.dart' as web;

Future<void> main() async {
  final view = web.document.getElementById('result')!;
  final query = Uri.base.queryParameters;
  final phase = query['phase'] ?? 'seed';
  final name = query['case'] ?? 'case1';
  final store = openVfIndexedDbFencedStore(name);
  const identity = (appId: 'fixture', environmentId: 'dev');
  VfWriterLease? writer;
  try {
    writer = (await store.claimWriter(identity)).lease;
    if (writer == null) throw StateError('acquire writer');
    final control = await store.readControl(writer);
    if (phase == 'seed') {
      _check(control.phase == VfControlPhase.idle, 'idle');
      final generation = VfGenerationId.forWriter(writer, 'first');
      _committed(
        await store.commitControl(
          writer,
          0,
          'prepare',
          VfControlState.preparing(generation),
        ),
      );
      _committed(
        await store.commitControl(
          writer,
          1,
          'activate',
          VfControlState.active(generation),
        ),
      );
      final write = await store.transact(
        writer,
        generation,
        VfSessionBatch([
          VfSessionMutation.put('sync', 'head', [1, 2, 3]),
        ]),
      );
      _check(write.status == VfCommitStatus.committed, 'write');
      final competitor = openVfIndexedDbFencedStore(name);
      _check(
        (await competitor.claimWriter(identity)).status ==
            VfWriterClaimStatus.conflict,
        'writer conflict',
      );
    } else {
      _check(
        writer.epoch > 1 && control.phase == VfControlPhase.active,
        'reopen',
      );
      final generation = control.generation!;
      final bytes = await store.readDocument(
        generation,
        collection: 'sync',
        key: 'head',
      );
      _check(bytes?.join(',') == '1,2,3', 'recovered bytes');
      final cas = await store.compareAndTransact(
        generation,
        collection: 'sync',
        key: 'head',
        expected: [4],
        batch: VfSessionBatch([const VfSessionMutation.remove('sync', 'head')]),
      );
      _check(cas.rejection == VfCommitRejection.revisionChanged, 'stale CAS');
      _committed(
        await store.commitControl(
          writer,
          2,
          'retire',
          VfControlState.retiredCleanupPending(generation),
        ),
      );
      _check(
        (await store.transact(
              writer,
              generation,
              VfSessionBatch([]),
            )).rejection ==
            VfCommitRejection.generationInactive,
        'retirement',
      );
      final proof = await store.proveStoreFence(
        writer,
        generation,
        const Duration(seconds: 1),
      );
      _check(
        await store.purgeStore(writer, generation, proof) ==
            VfPurgeResult.purged,
        'purge',
      );
      final next = VfGenerationId.forWriter(writer, 'second');
      _committed(
        await store.commitControl(
          writer,
          3,
          'next',
          VfControlState.preparing(next),
        ),
      );
      _committed(
        await store.commitControl(
          writer,
          4,
          'ready',
          VfControlState.active(next),
        ),
      );
      _check(
        await store.readDocument(next, collection: 'sync', key: 'head') == null,
        'isolation',
      );
    }
    await store.releaseWriter(writer);
    view.textContent = 'PASS $phase';
  } on Object catch (error) {
    if (writer != null) await store.releaseWriter(writer);
    view.textContent =
        'FAIL $phase ${error is StateError ? error.message : error.runtimeType}';
  }
}

void _check(bool condition, String check) {
  if (!condition) throw StateError(check);
}

void _committed(VfControlCommit value) =>
    _check(value.status == VfCommitStatus.committed, 'control transaction');
