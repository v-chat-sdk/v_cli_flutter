import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'main.dart' show FenceCommand, FenceOperation, FenceResult, requireProbe;

class FenceProbe {
  FenceProbe(this._operation, {String? directory})
    : directory = directory == null
          ? _simulatorDirectory()
          : Directory(directory);

  final Directory directory;
  final FenceOperation _operation;
  Database? _guard;
  Database? _database;

  Future<FenceResult> command(
    String operation, {
    int? generation,
    int? epoch,
    String? value,
  }) async {
    switch (operation) {
      case 'takeover':
        if (!_acquire()) return {'result': 'session_owner_conflict'};
        final result = await transact(operation);
        if (result['result'] != 'applied') close();
        return result;
      case 'contend':
        final competitor = FenceProbe(_operation, directory: directory.path);
        try {
          return await competitor.command('takeover');
        } finally {
          competitor.close();
        }
      case 'release':
        close();
        return {'result': 'applied'};
      default:
        return transact(
          operation,
          generation: generation,
          epoch: epoch,
          value: value,
        );
    }
  }

  bool _acquire() {
    if (_guard != null) throw StateError('Writer already acquired');
    directory.createSync(recursive: true);
    final guard = sqlite3.open('${directory.path}/writer.sqlite');
    try {
      guard.execute('PRAGMA busy_timeout = 0');
      guard.execute(
        'CREATE TABLE IF NOT EXISTS writer_guard (id INTEGER PRIMARY KEY)',
      );
      guard.execute('BEGIN EXCLUSIVE');
      guard.execute('INSERT OR REPLACE INTO writer_guard (id) VALUES (1)');
    } on SqliteException catch (error) {
      guard.close();
      if (error.resultCode == 5 || error.resultCode == 6) return false;
      rethrow;
    }
    _guard = guard;
    try {
      final database = sqlite3.open('${directory.path}/store.sqlite');
      _database = database;
      database.execute('PRAGMA journal_mode = DELETE');
      database.execute('PRAGMA synchronous = FULL');
      database.execute('PRAGMA secure_delete = ON');
      database.execute(
        'CREATE TABLE IF NOT EXISTS records (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      return true;
    } catch (_) {
      close();
      rethrow;
    }
  }

  Future<FenceResult> transact(
    String operation, {
    int? generation,
    int? epoch,
    String? value,
    FutureOr<void> Function()? afterSubmit,
  }) async {
    final database = _database;
    if (database == null) return {'result': 'session_owner_conflict'};
    database.execute('BEGIN IMMEDIATE');
    try {
      final metadataOnly = operation == 'keys' || operation == 'purge';
      final query = metadataOnly
          ? "SELECT key, CASE WHEN key GLOB 'control:*' OR key GLOB 'generation:*:manifest' "
                "THEN value ELSE '' END AS value FROM records"
          : 'SELECT key, value FROM records';
      final before = {
        for (final row in database.select(query))
          row['key'] as String: row['value'] as String,
      };
      final after = Map.of(before);
      final result = _operation(after, operation, generation, epoch, value);
      for (final key in before.keys.where((key) => !after.containsKey(key))) {
        database.execute('DELETE FROM records WHERE key = ?', [key]);
      }
      for (final entry in after.entries.where(
        (entry) => before[entry.key] != entry.value,
      )) {
        database.execute(
          'INSERT INTO records (key, value) VALUES (?, ?) '
          'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
          [entry.key, entry.value],
        );
      }
      if (afterSubmit != null) await afterSubmit();
      database.execute('COMMIT');
      return result;
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
  }

  void corruptRecordForTest(String key) => _database!.execute(
    'UPDATE records SET value = ? WHERE key = ?',
    ['bad', key],
  );

  String physicalPublicValue() =>
      _database!
              .select("SELECT value FROM records WHERE key = 'public:sentinel'")
              .single['value']
          as String;

  void close() {
    _database?.close();
    _database = null;
    _guard?.close();
    _guard = null;
  }

  Future<void> start(
    Future<FenceResult> Function(FenceCommand) oracle,
    void Function(String) show,
  ) async {
    final barrier = File('${directory.path}/barrier.json');
    final previous = barrier.existsSync()
        ? jsonDecode(barrier.readAsStringSync()) as Map<String, Object?>
        : const <String, Object?>{};
    final acquired = await command('takeover');
    final epoch = acquired['epoch'] as int;
    switch (previous['stage']) {
      case null:
        await command('seed');
        await transact(
          'write',
          generation: 1,
          epoch: epoch,
          value: 'uncommitted',
          afterSubmit: () {
            _publish(barrier, 'write_submitted', epoch);
            show('VF native write submitted');
            return Completer<void>().future;
          },
        );
      case 'write_submitted':
        final snapshot = await command('snapshot');
        requireProbe(
          epoch == (previous['epoch'] as int) + 1,
          'process takeover epoch',
        );
        requireProbe(
          snapshot['journal'] == 'initial' &&
              snapshot['projection'] == 'initial',
          'crash rolled back both records',
        );
        final stale = await command(
          'write',
          generation: 1,
          epoch: epoch - 1,
          value: 'stale',
        );
        requireProbe(
          stale['result'] == 'stale_epoch',
          'same-generation old epoch',
        );
        await command('retire', generation: 1, epoch: epoch);
        _publish(barrier, 'retirement_committed', epoch);
        show('VF native retirement committed');
      case 'retirement_committed':
        final snapshot = await command('snapshot');
        requireProbe(
          epoch == (previous['epoch'] as int) + 1,
          'second takeover epoch',
        );
        requireProbe(
          snapshot['retired'] == 1 && snapshot['reconnectFence'] == true,
          'retirement recovered',
        );
        final keys = await command('keys', generation: 1, epoch: epoch);
        final keyList = keys['keys'] as List;
        requireProbe(
          keyList.length == 1 && keyList.single == 'opaque-1',
          'metadata-only purge keys',
        );
        await command('purge', generation: 1, epoch: epoch);
        final retiredRows = _database!
            .select(
              "SELECT count(*) AS n FROM records WHERE key LIKE 'generation:1:%'",
            )
            .single['n'];
        requireProbe(retiredRows == 0, 'physical retired rows absent');
        await command('activate', generation: 2, epoch: epoch);
        await command(
          'credential',
          generation: 2,
          epoch: epoch,
          value: 'active-receipt',
        );
        final late = await command(
          'credential',
          generation: 1,
          epoch: epoch,
          value: 'late-receipt',
        );
        requireProbe(late['result'] == 'stale_generation', 'late credential');
        final finalState = await command('snapshot');
        requireProbe(
          finalState['credentialUnchanged'] == true &&
              finalState['public'] == 'preserved',
          'replacement and public state',
        );
        final comparison = FenceProbe(
          _operation,
          directory: '${directory.path}/oracle',
        );
        try {
          await comparison.command('takeover');
          _publish(barrier, 'passed', epoch, {
            'retiredRows': retiredRows,
            'keys': keyList,
            'sqliteVersion': _database!
                .select('SELECT sqlite_version() AS version')
                .single['version'],
            'oracle': await oracle(comparison.command),
          });
        } finally {
          comparison.close();
        }
        show('VF native session fence passed');
      default:
        show('VF native session fence complete');
    }
  }
}

void _publish(
  File barrier,
  String stage,
  int epoch, [
  FenceResult evidence = const {},
]) {
  final temporary = File('${barrier.path}.tmp');
  temporary.writeAsStringSync(
    jsonEncode({'stage': stage, 'pid': pid, 'epoch': epoch, ...evidence}),
    flush: true,
  );
  temporary.renameSync(barrier.path);
}

Directory _simulatorDirectory() {
  final documents = Directory('${Directory.systemTemp.parent.path}/Documents');
  final request = File('${documents.path}/vf1-2.03-request.txt');
  final component = request.existsSync()
      ? request.readAsStringSync().trim()
      : 'vf1-2.03-manual';
  if (!RegExp(r'^vf1-2[.]03-(manual|[0-9]+)$').hasMatch(component)) {
    throw StateError('Invalid native fixture run identifier');
  }
  return Directory('${documents.path}/$component');
}
