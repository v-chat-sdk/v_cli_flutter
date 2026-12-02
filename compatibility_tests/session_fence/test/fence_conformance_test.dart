import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:vf1_session_probe/main.dart';
import 'package:vf1_session_probe/native_fence_probe.dart';

void main() {
  late Directory directory;
  late FenceProbe store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('vf-fence-host-');
    store = FenceProbe(applyFenceOperation, directory: directory.path);
  });

  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  test('same fault oracle fences generation and epoch in SQLite', () async {
    expect(await store.command('takeover'), containsPair('epoch', 1));
    expect(await runFenceOracle(store.command), oracleEvidence);
  });

  test('writer conflict, rollback, reopen and metadata-only purge', () async {
    await store.command('takeover');
    await store.command('seed');
    final competitor = FenceProbe(
      applyFenceOperation,
      directory: directory.path,
    );
    try {
      expect(
        await competitor.command('takeover'),
        containsPair('result', 'session_owner_conflict'),
      );
    } finally {
      competitor.close();
    }
    expect(
      () => store.transact(
        'write',
        generation: 1,
        epoch: 1,
        value: 'uncommitted',
        afterSubmit: () => throw StateError('fault'),
      ),
      throwsStateError,
    );
    await store.command('retire', generation: 1, epoch: 1);
    store.close();
    store = FenceProbe(applyFenceOperation, directory: directory.path);
    expect(await store.command('takeover'), containsPair('epoch', 2));
    expect(await store.command('snapshot'), containsPair('journal', 'initial'));
    expect(
      await store.command('keys', generation: 1, epoch: 2),
      containsPair('keys', ['opaque-1']),
    );
    expect(
      await store.command('purge', generation: 1, epoch: 2),
      containsPair('retiredRows', 0),
    );
    expect(
      await store.command('snapshot'),
      containsPair('public', 'preserved'),
    );
  });

  test(
    'wrong issuer and early replacement leave durable control closed',
    () async {
      await store.command('takeover');
      await store.command('seed');
      await store.command('retire', generation: 1, epoch: 1);
      expect(
        await store.command('activate', generation: 2, epoch: 1),
        containsPair('result', 'cleanup_pending'),
      );
      expect(
        await store.command('keys', generation: 1, epoch: 99),
        containsPair('result', 'stale_epoch'),
      );
      expect(
        await store.command('snapshot'),
        containsPair('reconnectFence', true),
      );
    },
  );

  test('malformed metadata fails closed and preserves public data', () async {
    await store.command('takeover');
    await store.command('seed');
    store.corruptRecordForTest('control:epoch');
    expect(await store.command('snapshot'), containsPair('result', 'corrupt'));
    expect(
      await store.command('write', generation: 1, epoch: 1),
      containsPair('result', 'corrupt'),
    );
    expect(store.physicalPublicValue(), 'preserved');
  });
}
