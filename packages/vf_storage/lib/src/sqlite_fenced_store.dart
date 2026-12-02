import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';
import 'package:vf_contracts/vf_contracts.dart';

/// Opens a store in an application-owned directory dedicated to one app and
/// environment. Claims, control and ordinary data live outside credential APIs.
VfFencedDocumentStore openVfSqliteFencedStore(String directory) =>
    _SqliteFencedStore(directory);

final class _SqliteFencedStore implements VfFencedDocumentStore {
  _SqliteFencedStore(this._directory);

  final String _directory;
  Database? _guard;
  Database? _db;
  VfWriterLease? _lease;
  VfGenerationId? _proven;
  Object? _proof;

  @override
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store) async {
    if (_lease != null) return const VfWriterClaim.conflict();
    if (!_validName(store.appId) || !_validName(store.environmentId)) {
      return const VfWriterClaim.unconfirmed();
    }
    Database? guard;
    Database? db;
    try {
      final home = Directory(_directory)..createSync(recursive: true);
      final root = home.resolveSymbolicLinksSync();
      guard = sqlite3.open('$root/vf-writer.sqlite');
      try {
        guard.execute('BEGIN IMMEDIATE');
      } on SqliteException catch (error) {
        if (error.resultCode == SqlError.SQLITE_BUSY ||
            error.resultCode == SqlError.SQLITE_LOCKED) {
          return const VfWriterClaim.conflict();
        }
        rethrow;
      }
      db = sqlite3.open('$root/vf-data.sqlite');
      final journalMode = db.select('PRAGMA journal_mode = WAL').single;
      if (journalMode['journal_mode'] != 'wal') {
        return const VfWriterClaim.unconfirmed();
      }
      db.execute('PRAGMA synchronous = FULL');
      db.execute('PRAGMA secure_delete = ON');
      db.execute('''
        CREATE TABLE IF NOT EXISTS control (
          singleton INTEGER PRIMARY KEY CHECK (singleton=1),
          app TEXT NOT NULL, environment TEXT NOT NULL, epoch INTEGER NOT NULL,
          revision INTEGER NOT NULL, transition_id TEXT, phase TEXT NOT NULL,
          generation TEXT
        );
        CREATE TABLE IF NOT EXISTS generations (
          id TEXT PRIMARY KEY, purged INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS documents (
          generation TEXT NOT NULL, collection TEXT NOT NULL, key TEXT NOT NULL,
          bytes BLOB NOT NULL, PRIMARY KEY (generation, collection, key)
        );
        CREATE TABLE IF NOT EXISTS reservations (
          generation TEXT NOT NULL, key TEXT NOT NULL,
          PRIMARY KEY (generation, key)
        );
      ''');
      final epoch = _transaction(db, () {
        db!.execute(
          "INSERT OR IGNORE INTO control VALUES (1, ?, ?, 0, 0, NULL, 'idle', NULL)",
          [store.appId, store.environmentId],
        );
        final row = _row(db);
        if (row['app'] != store.appId ||
            row['environment'] != store.environmentId) {
          return null;
        }
        final previous = row['epoch'] as int;
        if (previous >= 9007199254740991) return null;
        db.execute('UPDATE control SET epoch = epoch + 1 WHERE singleton=1');
        return previous + 1;
      });
      if (epoch == null) return const VfWriterClaim.unconfirmed();
      _guard = guard;
      _db = db;
      _lease = (store: store, epoch: epoch);
      return VfWriterClaim.acquired(_lease!);
    } on Object {
      return const VfWriterClaim.unconfirmed();
    } finally {
      if (_lease == null) {
        db?.close();
        guard?.close();
      }
    }
  }

  @override
  Future<void> releaseWriter(VfWriterLease writer) async {
    if (_lease != writer) return;
    _lease = null;
    _proof = null;
    _proven = null;
    final db = _db;
    final guard = _guard;
    _db = null;
    _guard = null;
    try {
      db?.close();
    } finally {
      guard?.close();
    }
  }

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) async {
    final db = _live(writer);
    return _control(_row(db), writer);
  }

  @override
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  ) async {
    if (_lease != writer) {
      return const VfControlCommit.rejected(VfCommitRejection.writerLost);
    }
    if (!_validName(transitionId) ||
        (next.generation != null &&
            (next.generation!.writer != writer ||
                !_validName(next.generation!.id)))) {
      return const VfControlCommit.rejected(
        VfCommitRejection.invalidTransition,
      );
    }
    try {
      final db = _live(writer);
      return _transaction<VfControlCommit>(db, () {
        final current = _control(_row(db), writer);
        if (current.lastAppliedTransitionId == transitionId) {
          return current.revision == expectedRevision + 1 &&
                  current.state == next
              ? VfControlCommit.committed(current.revision)
              : const VfControlCommit.rejected(
                  VfCommitRejection.invalidTransition,
                );
        }
        if (current.revision != expectedRevision) {
          return const VfControlCommit.rejected(
            VfCommitRejection.revisionChanged,
          );
        }
        if (!_transitionAllowed(db, current.state, next)) {
          return const VfControlCommit.rejected(
            VfCommitRejection.invalidTransition,
          );
        }
        if (next.phase == VfControlPhase.preparing) {
          db.execute('INSERT INTO generations(id) VALUES (?)', [
            next.generation!.id,
          ]);
        }
        db.execute(
          'UPDATE control SET revision=revision+1, transition_id=?, phase=?, generation=? WHERE singleton=1',
          [transitionId, next.phase.name, next.generation?.id],
        );
        return VfControlCommit.committed(current.revision + 1);
      });
    } on VfFailure {
      return const VfControlCommit.rejected(VfCommitRejection.writerLost);
    } on SqliteException {
      return const VfControlCommit.unknown();
    }
  }

  bool _transitionAllowed(
    Database db,
    VfControlState current,
    VfControlState next,
  ) {
    final id = current.generation?.id;
    final nextId = next.generation?.id;
    bool fresh() =>
        nextId != null &&
        db.select('SELECT id FROM generations WHERE id=?', [nextId]).isEmpty;
    return switch (current.phase) {
      VfControlPhase.idle => next.phase == VfControlPhase.preparing && fresh(),
      VfControlPhase.preparing =>
        id == nextId &&
            (next.phase == VfControlPhase.active ||
                next.phase == VfControlPhase.retiredCleanupPending),
      VfControlPhase.active =>
        id == nextId && next.phase == VfControlPhase.retiredCleanupPending,
      VfControlPhase.retiredCleanupPending =>
        db.select('SELECT purged FROM generations WHERE id=?', [
                  id,
                ]).single['purged'] ==
                1 &&
            (next.phase == VfControlPhase.idle ||
                (next.phase == VfControlPhase.preparing && fresh())),
    };
  }

  @override
  Future<List<int>?> readDocument(
    VfGenerationId generation, {
    required String collection,
    required String key,
  }) async {
    _checkKey(collection, key);
    final db = _live(generation.writer);
    if (!_active(db, generation)) throw _inactive;
    return _value(db, generation, collection, key);
  }

  @override
  Future<VfBatchCommit> compareAndTransact(
    VfGenerationId generation, {
    required String collection,
    required String key,
    required List<int>? expected,
    required VfSessionBatch batch,
  }) async {
    _checkKey(collection, key);
    return _edit(generation.writer, generation, (db) {
      if (!_sameBytes(_value(db, generation, collection, key), expected)) {
        return const VfBatchCommit.rejected(VfCommitRejection.revisionChanged);
      }
      return _apply(db, generation, batch);
    });
  }

  @override
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) async => _edit(writer, generation, (db) => _apply(db, generation, batch));

  VfBatchCommit _apply(
    Database db,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) {
    if (batch.mutations.length > 256) {
      return const VfBatchCommit.rejected(VfCommitRejection.invalidTransition);
    }
    var bytes = 0;
    for (final change in batch.mutations) {
      final data = change.value;
      bytes += data?.length ?? 0;
      if (!_validName(change.collection) ||
          !_validName(change.key) ||
          bytes > 2 * 1024 * 1024 ||
          (data != null && data.any((byte) => byte < 0 || byte > 255))) {
        return const VfBatchCommit.rejected(
          VfCommitRejection.invalidTransition,
        );
      }
    }
    for (final change in batch.mutations) {
      final params = [generation.id, change.collection, change.key];
      final value = change.value;
      if (value == null) {
        db.execute(
          'DELETE FROM documents WHERE generation=? AND collection=? AND key=?',
          params,
        );
      } else {
        db.execute(
          'INSERT OR REPLACE INTO documents(generation, collection, key, bytes) VALUES (?,?,?,?)',
          [...params, Uint8List.fromList(value)],
        );
      }
    }
    return const VfBatchCommit.committed();
  }

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) async => _edit(writer, generation, (db) {
    if (key.value.isEmpty || key.value.length > 1024) {
      return const VfBatchCommit.rejected(VfCommitRejection.invalidTransition);
    }
    db.execute('INSERT OR IGNORE INTO reservations VALUES (?,?)', [
      generation.id,
      key.value,
    ]);
    return const VfBatchCommit.committed();
  });

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) async {
    final db = _live(writer);
    if (!_retired(db, writer, generation)) throw _notRetired;
    return Set.unmodifiable({
      for (final row in db.select(
        'SELECT key FROM reservations WHERE generation=?',
        [generation.id],
      ))
        VfCredentialKey(row['key'] as String),
    });
  }

  @override
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  ) async {
    if (deadline <= Duration.zero) {
      return VfFenceProof.pending(generation, VfFenceParticipant.store);
    }
    try {
      final db = _live(writer);
      if (_retired(db, writer, generation)) {
        if (_proven != generation) {
          _proven = generation;
          _proof = Object();
        }
        return VfFenceProof.fenced(
          generation,
          VfFenceParticipant.store,
          _proof!,
        );
      }
    } on Object {
      // Unavailable proof must leave the namespace in retired cleanup.
    }
    return VfFenceProof.pending(generation, VfFenceParticipant.store);
  }

  @override
  Future<VfPurgeResult> purgeStore(
    VfWriterLease writer,
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    if (_proven != generation ||
        _proof == null ||
        proof.generation != generation ||
        proof.participant != VfFenceParticipant.store ||
        proof.status != VfFenceStatus.fenced ||
        !identical(proof.token, _proof)) {
      return VfPurgeResult.pending;
    }
    try {
      final db = _live(writer);
      if (!_retired(db, writer, generation)) return VfPurgeResult.pending;
      _transaction<void>(db, () {
        for (final table in ['documents', 'reservations']) {
          db.execute('DELETE FROM $table WHERE generation=?', [generation.id]);
        }
      });
      final checkpoint = db.select('PRAGMA wal_checkpoint(TRUNCATE)').single;
      if (checkpoint['busy'] != 0) return VfPurgeResult.pending;
      return _transaction<VfPurgeResult>(db, () {
        if (!_retired(db, writer, generation)) return VfPurgeResult.pending;
        db.execute('UPDATE generations SET purged=1 WHERE id=?', [
          generation.id,
        ]);
        return VfPurgeResult.purged;
      });
    } on Object {
      return VfPurgeResult.pending;
    }
  }

  VfBatchCommit _edit(
    VfWriterLease writer,
    VfGenerationId generation,
    VfBatchCommit Function(Database) change,
  ) {
    if (generation.writer != writer || writer != _lease) {
      return const VfBatchCommit.rejected(VfCommitRejection.writerLost);
    }
    try {
      final db = _live(writer);
      return _transaction(
        db,
        () => _active(db, generation)
            ? change(db)
            : const VfBatchCommit.rejected(
                VfCommitRejection.generationInactive,
              ),
      );
    } on VfFailure {
      return const VfBatchCommit.rejected(VfCommitRejection.writerLost);
    } on SqliteException {
      return const VfBatchCommit.unknown();
    }
  }

  Database _live(VfWriterLease writer) {
    final db = _db;
    if (_guard == null ||
        db == null ||
        _lease != writer ||
        _row(db)['epoch'] != writer.epoch) {
      throw _lost;
    }
    return db;
  }

  static bool _active(Database db, VfGenerationId generation) {
    final control = _control(_row(db), generation.writer);
    return control.phase == VfControlPhase.active &&
        control.generation == generation;
  }

  static bool _retired(
    Database db,
    VfWriterLease writer,
    VfGenerationId generation,
  ) {
    final control = _control(_row(db), writer);
    return control.phase == VfControlPhase.retiredCleanupPending &&
        control.generation == generation;
  }

  static Row _row(Database db) =>
      db.select('SELECT * FROM control WHERE singleton=1').single;

  static VfControlRecord _control(Row row, VfWriterLease writer) {
    final phase = VfControlPhase.values.byName(row['phase'] as String);
    final id = row['generation'] as String?;
    final generation = id == null ? null : VfGenerationId.forWriter(writer, id);
    return VfControlRecord(
      revision: row['revision'] as int,
      lastAppliedTransitionId: row['transition_id'] as String?,
      state: switch (phase) {
        VfControlPhase.idle => const VfControlState.idle(),
        VfControlPhase.preparing => VfControlState.preparing(generation!),
        VfControlPhase.active => VfControlState.active(generation!),
        VfControlPhase.retiredCleanupPending =>
          VfControlState.retiredCleanupPending(generation!),
      },
    );
  }

  static List<int>? _value(
    Database db,
    VfGenerationId generation,
    String collection,
    String key,
  ) {
    final rows = db.select(
      'SELECT bytes FROM documents WHERE generation=? AND collection=? AND key=?',
      [generation.id, collection, key],
    );
    return rows.isEmpty
        ? null
        : List<int>.unmodifiable(rows.single['bytes'] as Uint8List);
  }

  static T _transaction<T>(Database db, T Function() work) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final value = work();
      db.execute('COMMIT');
      return value;
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } on SqliteException {
        // Preserve the original transaction error.
      }
      rethrow;
    }
  }

  static bool _sameBytes(List<int>? first, List<int>? second) {
    if (first == null || second == null) return first == second;
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }

  static final _name = RegExp(r'^[A-Za-z0-9._-]{1,160}$');
  static bool _validName(String value) => _name.hasMatch(value);
  static void _checkKey(String collection, String key) {
    if (!_validName(collection) || !_validName(key)) {
      throw ArgumentError('Use a bounded storage document name.');
    }
  }

  static const _lost = VfFailure(
    code: 'session_writer_lost',
    operation: 'storage.sqlite',
    message: 'The store writer is no longer current.',
  );
  static const _inactive = VfFailure(
    code: 'session_generation_inactive',
    operation: 'storage.sqlite',
    message: 'The storage generation no longer accepts access.',
  );
  static const _notRetired = VfFailure(
    code: 'session_generation_not_retired',
    operation: 'storage.sqlite',
    message: 'The storage generation is not eligible for cleanup.',
  );
}
