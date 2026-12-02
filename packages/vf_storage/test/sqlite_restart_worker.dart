import 'dart:async';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_storage/src/sqlite_fenced_store.dart';

Future<void> main(List<String> args) async {
  final store = openVfSqliteFencedStore(args.single);
  final writer = (await store.claimWriter((
    appId: 'fixture',
    environmentId: 'dev',
  ))).lease!;
  final generation = VfGenerationId.forWriter(writer, 'crash-fixture');
  final prep = await store.commitControl(
    writer,
    0,
    'prepare',
    VfControlState.preparing(generation),
  );
  final active = await store.commitControl(
    writer,
    1,
    'activate',
    VfControlState.active(generation),
  );
  final write = await store.transact(
    writer,
    generation,
    VfSessionBatch([
      VfSessionMutation.put('journal', 'entry', [42]),
    ]),
  );
  if ([
    prep.status,
    active.status,
    write.status,
  ].any((value) => value != VfCommitStatus.committed)) {
    exitCode = 1;
    return;
  }
  stdout.writeln('committed');
  await stdout.flush();
  await stdin.drain<void>();
}
