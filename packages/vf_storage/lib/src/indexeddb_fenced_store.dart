import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:web/web.dart' as web;

/// Uses a strict-durability IndexedDB record and an exclusive Web Lock.
/// The database name is fixed for one app environment on this origin.
VfFencedDocumentStore openVfIndexedDbFencedStore(String name) {
  if (!_IndexedDbFencedStore.namePattern.hasMatch(name)) {
    throw ArgumentError('Use a fixed private database name.');
  }
  return _IndexedDbFencedStore(name);
}

final class _IndexedDbFencedStore implements VfFencedDocumentStore {
  _IndexedDbFencedStore(this._name);

  static final namePattern = RegExp(r'^[a-zA-Z0-9._-]{1,160}$');
  static const _store = 'ledger';
  static const _root = 'state';
  static const _cap = 16 * 1024 * 1024;
  final String _name;
  VfWriterLease? _lease;
  web.IDBDatabase? _database;
  Completer<void>? _release;
  Future<JSAny?>? _held;
  bool _claiming = false;
  final _operations = <web.IDBTransaction>{};
  VfGenerationId? _proven;
  Object? _proof;

  @override
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store) async {
    if (_claiming || _release != null) return const VfWriterClaim.conflict();
    if (!namePattern.hasMatch(store.appId) ||
        !namePattern.hasMatch(store.environmentId) ||
        !web.window.isSecureContext ||
        !web.window.navigator.hasProperty('locks'.toJS).toDart) {
      return const VfWriterClaim.unconfirmed();
    }
    _claiming = true;
    final acquired = Completer<bool>();
    final release = Completer<void>();
    try {
      final holding = web.window.navigator.locks
          .request(
            'vf-session-v1.$_name',
            web.LockOptions(mode: 'exclusive', ifAvailable: true),
            ((web.Lock? lock) {
              acquired.complete(lock != null);
              return lock == null
                  ? null
                  : release.future.then<JSAny?>((_) => null).toJS;
            }).toJS,
          )
          .toDart;
      _held = holding.then<JSAny?>(
        (value) => value,
        onError: (Object _) {
          if (!acquired.isCompleted) acquired.completeError(_unavailable);
          return null;
        },
      );
      if (!await acquired.future.timeout(const Duration(seconds: 5))) {
        return const VfWriterClaim.conflict();
      }
      _release = release;
      _database = await _open();
      final epoch = await _transact<int?>((data) {
        if (data['app'] != null &&
            (data['app'] != store.appId ||
                data['environment'] != store.environmentId)) {
          return null;
        }
        final prior = data['epoch'] as int? ?? 0;
        if (prior >= 9007199254740991) return null;
        data['app'] = store.appId;
        data['environment'] = store.environmentId;
        data['epoch'] = prior + 1;
        return prior + 1;
      });
      if (epoch == null) return const VfWriterClaim.unconfirmed();
      _lease = (store: store, epoch: epoch);
      return VfWriterClaim.acquired(_lease!);
    } on Object {
      return const VfWriterClaim.unconfirmed();
    } finally {
      if (_lease == null) {
        if (!release.isCompleted) release.complete();
        _database?.close();
        _database = null;
        _release = null;
        _held = null;
      }
      _claiming = false;
    }
  }

  Future<web.IDBDatabase> _open() {
    final result = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open('vf.session.v1.$_name', 1);
    final timer = Timer(const Duration(seconds: 5), () {
      if (!result.isCompleted) result.completeError(_unavailable);
    });
    request.onupgradeneeded = ((web.Event _) {
      (request.result as web.IDBDatabase).createObjectStore(_store);
    }).toJS;
    request.onsuccess = ((web.Event _) {
      timer.cancel();
      final database = request.result as web.IDBDatabase;
      if (result.isCompleted) {
        database.close();
      } else {
        result.complete(database);
      }
    }).toJS;
    request.onerror = ((web.Event _) {
      timer.cancel();
      if (!result.isCompleted) result.completeError(_unavailable);
    }).toJS;
    return result.future;
  }

  @override
  Future<void> releaseWriter(VfWriterLease writer) async {
    if (_lease != writer) return;
    _lease = null;
    _proven = null;
    _proof = null;
    for (final tx in _operations.toList()) {
      try {
        tx.abort();
      } on Object {
        // A committed transaction is already terminal.
      }
    }
    _database?.close();
    _database = null;
    final release = _release;
    release?.complete();
    try {
      await _held;
    } finally {
      _release = null;
      _held = null;
    }
  }

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) =>
      _read(writer, (data) => _control(data, writer));

  @override
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  ) async {
    try {
      return await _write<VfControlCommit>(writer, (data) {
        final current = _control(data, writer);
        final id = next.generation?.id;
        if (!namePattern.hasMatch(transitionId) ||
            (id != null &&
                (!namePattern.hasMatch(id) ||
                    next.generation!.writer != writer))) {
          return const VfControlCommit.rejected(
            VfCommitRejection.invalidTransition,
          );
        }
        if (current.lastAppliedTransitionId == transitionId) {
          return current.state == next &&
                  current.revision == expectedRevision + 1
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
        final retired = current.generation?.id;
        final generations = _table(data, 'generations');
        final fresh =
            next.phase == VfControlPhase.preparing &&
            id != null &&
            !generations.containsKey(id);
        final allowed = switch (current.phase) {
          VfControlPhase.idle => fresh,
          VfControlPhase.preparing =>
            retired == id &&
                (next.phase == VfControlPhase.active ||
                    next.phase == VfControlPhase.retiredCleanupPending),
          VfControlPhase.active =>
            retired == id && next.phase == VfControlPhase.retiredCleanupPending,
          VfControlPhase.retiredCleanupPending =>
            generations[retired] == true &&
                (fresh || next.phase == VfControlPhase.idle),
        };
        if (!allowed) {
          return const VfControlCommit.rejected(
            VfCommitRejection.invalidTransition,
          );
        }
        if (fresh) generations[id] = false;
        data['phase'] = next.phase.name;
        data['generation'] = id;
        data['revision'] = current.revision + 1;
        data['transitionId'] = transitionId;
        return VfControlCommit.committed(current.revision + 1);
      });
    } on VfFailure catch (error) {
      return error == _lost
          ? const VfControlCommit.rejected(VfCommitRejection.writerLost)
          : const VfControlCommit.unknown();
    }
  }

  @override
  Future<List<int>?> readDocument(
    VfGenerationId generation, {
    required String collection,
    required String key,
  }) {
    final path = _path(generation, collection, key);
    return _read(generation.writer, (data) {
      if (!_at(data, generation, VfControlPhase.active)) throw _inactive;
      final value = _table(data, 'documents')[path] as String?;
      return value == null ? null : List<int>.unmodifiable(base64Decode(value));
    });
  }

  @override
  Future<VfBatchCommit> compareAndTransact(
    VfGenerationId generation, {
    required String collection,
    required String key,
    required List<int>? expected,
    required VfSessionBatch batch,
  }) {
    final path = _path(generation, collection, key);
    final expectedBytes = expected == null ? null : base64Encode(expected);
    return _batch(generation.writer, generation, (data) {
      if (_table(data, 'documents')[path] != expectedBytes) {
        return const VfBatchCommit.rejected(VfCommitRejection.revisionChanged);
      }
      return _apply(data, generation, batch);
    });
  }

  @override
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) => _batch(writer, generation, (data) => _apply(data, generation, batch));

  static VfBatchCommit _apply(
    Map<String, Object?> data,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) {
    if (batch.mutations.length > 256) {
      return const VfBatchCommit.rejected(VfCommitRejection.invalidTransition);
    }
    final edits = <String, String?>{};
    var bytes = 0;
    for (final change in batch.mutations) {
      final value = change.value;
      bytes += value?.length ?? 0;
      if (!namePattern.hasMatch(change.collection) ||
          !namePattern.hasMatch(change.key) ||
          bytes > 2 * 1024 * 1024 ||
          (value != null && value.any((byte) => byte < 0 || byte > 255))) {
        return const VfBatchCommit.rejected(
          VfCommitRejection.invalidTransition,
        );
      }
      edits[_path(generation, change.collection, change.key)] = value == null
          ? null
          : base64Encode(value);
    }
    final documents = _table(data, 'documents');
    for (final MapEntry(:key, :value) in edits.entries) {
      if (value == null) {
        documents.remove(key);
      } else {
        documents[key] = value;
      }
    }
    return const VfBatchCommit.committed();
  }

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) => _batch(writer, generation, (data) {
    if (key.value.isEmpty || key.value.length > 1024) {
      return const VfBatchCommit.rejected(VfCommitRejection.invalidTransition);
    }
    final reservations = _table(data, 'reservations');
    final keys = reservations.putIfAbsent(
      generation.id,
      () => <Object?>[],
    ) as List<Object?>;
    if (!keys.contains(key.value)) keys.add(key.value);
    return const VfBatchCommit.committed();
  });

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) => _read(writer, (data) {
    if (generation.writer != writer ||
        !_at(data, generation, VfControlPhase.retiredCleanupPending)) {
      throw _retirement;
    }
    final keys = _table(data, 'reservations')[generation.id] as List<Object?>?;
    return Set.unmodifiable(
      (keys ?? []).map((key) => VfCredentialKey(key as String)),
    );
  });

  @override
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  ) async {
    try {
      if (deadline > Duration.zero &&
          generation.writer == writer &&
          await _read(
            writer,
            (data) =>
                _at(data, generation, VfControlPhase.retiredCleanupPending),
          ).timeout(deadline) &&
          _lease == writer) {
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
      // An unconfirmed observation leaves retirement pending.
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
      return await _write<VfPurgeResult>(writer, (data) {
        if (generation.writer != writer ||
            !_at(data, generation, VfControlPhase.retiredCleanupPending)) {
          return VfPurgeResult.pending;
        }
        _table(
          data,
          'documents',
        ).removeWhere((key, _) => key.startsWith('${generation.id}/'));
        _table(data, 'reservations').remove(generation.id);
        _table(data, 'generations')[generation.id] = true;
        return VfPurgeResult.purged;
      });
    } on Object {
      return VfPurgeResult.pending;
    }
  }

  Future<VfBatchCommit> _batch(
    VfWriterLease writer,
    VfGenerationId generation,
    VfBatchCommit Function(Map<String, Object?>) work,
  ) async {
    if (generation.writer != writer) {
      return const VfBatchCommit.rejected(VfCommitRejection.writerLost);
    }
    try {
      return await _write<VfBatchCommit>(
        writer,
        (data) => _at(data, generation, VfControlPhase.active)
            ? work(data)
            : const VfBatchCommit.rejected(
                VfCommitRejection.generationInactive,
              ),
      );
    } on VfFailure catch (error) {
      return error == _lost
          ? const VfBatchCommit.rejected(VfCommitRejection.writerLost)
          : const VfBatchCommit.unknown();
    }
  }

  Future<T> _write<T>(
    VfWriterLease writer,
    T Function(Map<String, Object?>) work,
  ) => _fenced(writer, work, write: true);

  Future<T> _read<T>(
    VfWriterLease writer,
    T Function(Map<String, Object?>) work,
  ) => _fenced(writer, work, write: false);

  Future<T> _fenced<T>(
    VfWriterLease writer,
    T Function(Map<String, Object?>) work, {
    required bool write,
  }) async {
    if (_lease != writer) throw _lost;
    final value = await _transact<T>((data) {
      if (_lease != writer ||
          data['epoch'] != writer.epoch ||
          data['app'] != writer.store.appId ||
          data['environment'] != writer.store.environmentId) {
        throw _lost;
      }
      return work(data);
    }, write: write);
    if (_lease != writer) throw _unavailable;
    return value;
  }

  Future<T> _transact<T>(
    T Function(Map<String, Object?>) work, {
    bool write = true,
  }) async {
    final database = _database;
    if (database == null) throw _unavailable;
    final done = Completer<T>();
    try {
      final tx = database.transaction(
        _store.toJS,
        write ? 'readwrite' : 'readonly',
        web.IDBTransactionOptions(durability: 'strict'),
      );
      if (write && tx.durability != 'strict') {
        tx.abort();
        throw _unavailable;
      }
      _operations.add(tx);
      final store = tx.objectStore(_store);
      Object? error;
      late T value;
      tx.oncomplete = ((web.Event _) {
        _operations.remove(tx);
        done.complete(value);
      }).toJS;
      tx.onabort = ((web.Event _) {
        _operations.remove(tx);
        done.completeError(error ?? _unavailable);
      }).toJS;
      final request = store.get(_root.toJS);
      request.onsuccess = ((web.Event _) {
        try {
          final raw = request.result;
          final previous = raw.isUndefinedOrNull
              ? null
              : (raw as JSString).toDart;
          if (previous != null && previous.length > _cap) throw _unavailable;
          final data = previous == null
              ? <String, Object?>{}
              : jsonDecode(previous) as Map<String, Object?>;
          value = work(data);
          if (write) {
            final next = jsonEncode(data);
            if (next.length > _cap) throw _unavailable;
            if (next != previous) store.put(next.toJS, _root.toJS);
          }
        } on Object catch (failure) {
          error =
              failure == _lost || failure == _inactive || failure == _retirement
              ? failure
              : _unavailable;
          tx.abort();
        }
      }).toJS;
      return await done.future;
    } on VfFailure {
      rethrow;
    } on Object {
      throw _unavailable;
    }
  }

  static bool _at(
    Map<String, Object?> data,
    VfGenerationId id,
    VfControlPhase phase,
  ) => data['phase'] == phase.name && data['generation'] == id.id;

  static VfControlRecord _control(
    Map<String, Object?> data,
    VfWriterLease writer,
  ) {
    final value = data['generation'] as String?;
    final generation = value == null
        ? null
        : VfGenerationId.forWriter(writer, value);
    return VfControlRecord(
      revision: data['revision'] as int? ?? 0,
      lastAppliedTransitionId: data['transitionId'] as String?,
      state: switch (data['phase']) {
        null || 'idle' => const VfControlState.idle(),
        'preparing' => VfControlState.preparing(generation!),
        'active' => VfControlState.active(generation!),
        'retiredCleanupPending' => VfControlState.retiredCleanupPending(
          generation!,
        ),
        _ => throw _unavailable,
      },
    );
  }

  static Map<String, Object?> _table(Map<String, Object?> data, String key) =>
      data.putIfAbsent(key, () => <String, Object?>{}) as Map<String, Object?>;

  static String _path(
    VfGenerationId generation,
    String collection,
    String key,
  ) {
    if (!namePattern.hasMatch(collection) || !namePattern.hasMatch(key)) {
      throw ArgumentError('Use a bounded storage document name.');
    }
    return '${generation.id}/$collection/$key';
  }

  static const _lost = VfFailure(
    code: 'session_writer_lost',
    operation: 'storage.indexeddb',
    message: 'The browser store writer is no longer current.',
  );
  static const _inactive = VfFailure(
    code: 'session_generation_inactive',
    operation: 'storage.indexeddb',
    message: 'The storage generation no longer admits access.',
  );
  static const _retirement = VfFailure(
    code: 'session_generation_not_retired',
    operation: 'storage.indexeddb',
    message: 'The storage generation is not eligible for cleanup.',
  );
  static const _unavailable = VfFailure(
    code: 'session_store_unavailable',
    operation: 'storage.indexeddb',
    message: 'The browser store could not confirm the transaction.',
  );
}
