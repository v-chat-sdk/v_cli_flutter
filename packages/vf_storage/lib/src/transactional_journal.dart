import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

import 'storage_serializer.dart';

/// Persists command records and the authoritative projection base atomically.
final class VfTransactionalJournal implements VfSyncJournal {
  VfTransactionalJournal({
    required this.store,
    this.key = 'default',
    VfStorageCodec? codec,
  }) : codec = codec ?? VfStorageSerializer(maxPayloadBytes: 2 * 1024 * 1024) {
    if (!RegExp(r'^[a-zA-Z0-9._-]{1,64}$').hasMatch(key)) {
      throw ArgumentError('Use a bounded journal key.');
    }
  }

  static const _collection = 'vf.sync.v1';
  static const _dispatchCollection = 'vf.sync.dispatch.v1';
  static const _empty = (
    revision: 0,
    issuedThrough: 0,
    receiptFrontier: 0,
    base: (revision: 0, data: null),
    records: <VfSyncRecord>[],
  );
  static final _ticketId = RegExp(r'^[a-zA-Z0-9._-]{1,128}$');

  final VfFencedDocumentStore store;
  final VfStorageCodec codec;
  final String key;

  @override
  Future<bool> acquireDispatcher(
    VfSessionAdmission owner,
    String dispatcherId,
  ) async {
    if (!_ticketId.hasMatch(dispatcherId)) throw _invalid;
    _requireOpen(owner);
    final before = await store.readDocument(
      owner.generation,
      collection: _dispatchCollection,
      key: key,
    );
    _requireOpen(owner);
    final epoch = owner.generation.epoch;
    final claim = '$epoch:$dispatcherId';
    final previous = before == null ? null : utf8.decode(before);
    if (previous == claim) return true;
    if (previous?.startsWith('$epoch:') == true) return false;
    final committed = await store.compareAndTransact(
      owner.generation,
      collection: _dispatchCollection,
      key: key,
      expected: before,
      batch: VfSessionBatch([
        VfSessionMutation.put(_dispatchCollection, key, utf8.encode(claim)),
      ]),
    );
    return committed.status == VfCommitStatus.committed && owner.isOpen;
  }

  @override
  Future<void> releaseDispatcher(
    VfSessionAdmission owner,
    String dispatcherId,
  ) async {
    if (!owner.isOpen) return;
    await store.compareAndTransact(
      owner.generation,
      collection: _dispatchCollection,
      key: key,
      expected: utf8.encode('${owner.generation.epoch}:$dispatcherId'),
      batch: VfSessionBatch([
        VfSessionMutation.remove(_dispatchCollection, key),
      ]),
    );
  }

  @override
  Future<VfSyncJournalSnapshot> read(VfSessionAdmission owner) async {
    final bytes = await _read(owner);
    return bytes == null ? _empty : _decode(bytes);
  }

  @override
  Future<VfBatchCommit> commit(
    VfSessionAdmission owner, {
    required int expectedRevision,
    required VfSyncJournalSnapshot next,
  }) async {
    _requireOpen(owner);
    if (next.revision != expectedRevision + 1) {
      return const VfBatchCommit.rejected(VfCommitRejection.invalidTransition);
    }
    final expected = await _read(owner);
    final current = expected == null ? _empty : _decode(expected);
    if (current.revision != expectedRevision) {
      return const VfBatchCommit.rejected(VfCommitRejection.revisionChanged);
    }
    if (next.issuedThrough < current.issuedThrough ||
        next.receiptFrontier < current.receiptFrontier ||
        next.base.revision < current.base.revision) {
      return const VfBatchCommit.rejected(VfCommitRejection.invalidTransition);
    }
    final bytes = utf8.encode(
      codec.encode({
        'v': 1,
        'revision': next.revision,
        'issuedThrough': next.issuedThrough,
        'receiptFrontier': next.receiptFrontier,
        'base': [next.base.revision, next.base.data],
        'records': [
          for (final row in next.records)
            [
              row.ticket.ordinal,
              row.ticket.id,
              row.command?.canonical,
              row.status.name,
              row.attempts,
              row.acceptedAtMillis,
              row.firstAttemptMillis,
              row.attemptStartedMillis,
              row.retryAtMillis,
              row.previouslyPossiblyDelivered,
            ],
        ],
      }),
    );
    _decode(bytes);
    _requireOpen(owner);
    final result = await store.compareAndTransact(
      owner.generation,
      collection: _collection,
      key: key,
      expected: expected,
      batch: VfSessionBatch([VfSessionMutation.put(_collection, key, bytes)]),
    );
    _requireOpen(owner);
    return result;
  }

  Future<List<int>?> _read(VfSessionAdmission owner) async {
    _requireOpen(owner);
    final bytes = await store.readDocument(
      owner.generation,
      collection: _collection,
      key: key,
    );
    _requireOpen(owner);
    return bytes == null ? null : List.unmodifiable(bytes);
  }

  VfSyncJournalSnapshot _decode(List<int> bytes) {
    final value = codec.decode(utf8.decode(bytes));
    if (value is! Map<String, Object?> ||
        value['v'] != 1 ||
        value['base'] is! List<Object?> ||
        value['records'] is! List<Object?>) {
      throw _invalid;
    }
    final revision = _number(value['revision']);
    final issued = _number(value['issuedThrough']);
    final frontier = _number(value['receiptFrontier']);
    final base = value['base'] as List<Object?>;
    final encoded = value['records'] as List<Object?>;
    if (base.length != 2 ||
        frontier > issued ||
        encoded.length > 256 ||
        issued - frontier != encoded.length) {
      throw _invalid;
    }
    final rows = <VfSyncRecord>[];
    var predecessor = frontier;
    final ids = <String>{};
    for (final row in encoded) {
      if (row is! List<Object?> ||
          row.length != 10 ||
          row[1] is! String ||
          row[3] is! String ||
          row[9] is! bool) {
        throw _invalid;
      }
      final ordinal = _number(row[0]);
      final id = row[1] as String;
      final status = VfSyncStatus.values.asNameMap()[row[3]];
      final attempts = _number(row[4]);
      final accepted = _number(row[5]);
      final started = _maybeNumber(row[6]);
      final last = _maybeNumber(row[7]);
      final retryAt = _maybeNumber(row[8]);
      final previouslyPossiblyDelivered = row[9] as bool;
      final body = row[2];
      if (ordinal != ++predecessor ||
          !_ticketId.hasMatch(id) ||
          !ids.add(id) ||
          status == null ||
          (body != null && body is! String) ||
          (body == null &&
              ((status != VfSyncStatus.pending &&
                      status != VfSyncStatus.failed) ||
                  attempts > 0)) ||
          (attempts == 0) != (started == null && last == null) ||
          (started == null) != (last == null) ||
          (previouslyPossiblyDelivered && attempts == 0) ||
          (started != null && (last == null || last < started))) {
        throw _invalid;
      }
      rows.add((
        ticket: (id: id, ordinal: ordinal),
        command: body is String ? VfSyncCommand.fromCanonical(body) : null,
        status: status,
        attempts: attempts,
        acceptedAtMillis: accepted,
        firstAttemptMillis: started,
        attemptStartedMillis: last,
        retryAtMillis: retryAt,
        previouslyPossiblyDelivered: previouslyPossiblyDelivered,
      ));
    }
    return (
      revision: revision,
      issuedThrough: issued,
      receiptFrontier: frontier,
      base: (revision: _number(base.first), data: base.last),
      records: List.unmodifiable(rows),
    );
  }

  static int _number(Object? value) {
    if (value is! int || value < 0 || value > 9007199254740991) throw _invalid;
    return value;
  }

  static int? _maybeNumber(Object? value) =>
      value == null ? null : _number(value);

  static void _requireOpen(VfSessionAdmission owner) {
    if (!owner.isOpen) {
      throw const VfFailure(
        code: 'sync_owner_closed',
        operation: 'sync.journal',
        message: 'The sync generation no longer admits access.',
      );
    }
  }

  static const _invalid = FormatException('Invalid durable sync journal.');
}
