import 'dart:convert';

import 'package:vf_contracts/vf_contracts.dart';

typedef VfPersistentCacheHit = ({Object? value, bool stale});
typedef _Entry = ({int written, int freshUntil, int staleUntil, Object? value});
typedef _Snapshot = ({
  List<int>? bytes,
  int revision,
  Map<String, _Entry> entries,
});

/// Optional asynchronous cache over ordinary, generation-owned storage.
/// Use a distinct namespace for each independently managed cache.
final class VfPersistentCache {
  VfPersistentCache({
    required this.owner,
    required this.store,
    required this.codec,
    required this.namespace,
    this.maxEntries = 64,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _checkKey(namespace);
    RangeError.checkValueInInterval(maxEntries, 1, 128, 'maxEntries');
  }

  static const _collection = 'vf.cache.v1';
  static final _keyPattern = RegExp(r'^[a-zA-Z0-9._-]{1,100}$');

  final VfSessionAdmission owner;
  final VfFencedDocumentStore store;
  final VfStorageCodec codec;
  final String namespace;
  final int maxEntries;
  final DateTime Function() _clock;
  final _refreshes = <String, Future<bool>>{};

  Future<VfPersistentCacheHit?> read(String key) async {
    _checkKey(key);
    return _hit((await _read()).entries[key]);
  }

  /// Returns a stale hit immediately and coalesces its same-key refresh.
  /// A miss waits for a committed refresh. Invalidation wins over old work.
  Future<VfPersistentCacheHit?> readOrRefresh(
    String key, {
    required Future<Object?> Function(VfSessionAdmission) load,
    required Duration ttl,
    Duration staleFor = Duration.zero,
  }) async {
    _checkKey(key);
    _checkLifetime(ttl, staleFor);
    final snapshot = await _read();
    final hit = _hit(snapshot.entries[key]);
    if (hit?.stale == false) return hit;
    final refresh =
        _refreshes[key] ?? _start(key, snapshot, load, ttl, staleFor);
    if (hit != null) return hit;
    if (refresh == null || !await refresh) return null;
    return read(key);
  }

  Future<void> write(
    String key,
    Object? value, {
    required Duration ttl,
    Duration staleFor = Duration.zero,
  }) async {
    _checkKey(key);
    _checkLifetime(ttl, staleFor);
    final snapshot = await _read();
    _put(snapshot.entries, key, value, ttl, staleFor);
    if (!await _commit(snapshot)) throw _changed;
  }

  Future<void> invalidate(String key) async {
    _checkKey(key);
    final snapshot = await _read();
    snapshot.entries.remove(key);
    if (!await _commit(snapshot)) throw _changed;
  }

  Future<void> clear() async {
    final snapshot = await _read();
    snapshot.entries.clear();
    if (!await _commit(snapshot)) throw _changed;
  }

  Future<bool>? _start(
    String key,
    _Snapshot snapshot,
    Future<Object?> Function(VfSessionAdmission) load,
    Duration ttl,
    Duration staleFor,
  ) {
    if (_refreshes.length >= maxEntries) return null;
    final work = Future<bool>(() async {
      try {
        _requireOpen();
        final value = await load(owner);
        _requireOpen();
        _put(snapshot.entries, key, value, ttl, staleFor);
        return await _commit(snapshot);
      } on Object {
        return false;
      } finally {
        // The removed value is this tracked refresh, which is already finishing.
        final _ = _refreshes.remove(key);
      }
    });
    _refreshes[key] = work;
    return work;
  }

  void _put(
    Map<String, _Entry> entries,
    String key,
    Object? value,
    Duration ttl,
    Duration staleFor,
  ) {
    final now = _clock();
    entries.removeWhere((_, entry) => _hit(entry) == null);
    entries.remove(key);
    if (entries.length >= maxEntries) {
      final oldest = entries.entries.reduce(
        (first, next) =>
            first.value.written <= next.value.written ? first : next,
      );
      entries.remove(oldest.key);
    }
    entries[key] = (
      written: now.millisecondsSinceEpoch,
      freshUntil: now.add(ttl).millisecondsSinceEpoch,
      staleUntil: now.add(ttl).add(staleFor).millisecondsSinceEpoch,
      value: value,
    );
  }

  VfPersistentCacheHit? _hit(_Entry? entry) {
    if (entry == null) return null;
    final now = _clock().millisecondsSinceEpoch;
    if (now < entry.written || now >= entry.staleUntil) return null;
    return (value: entry.value, stale: now >= entry.freshUntil);
  }

  Future<_Snapshot> _read() async {
    _requireOpen();
    final bytes = await store.readDocument(
      owner.generation,
      collection: _collection,
      key: namespace,
    );
    _requireOpen();
    if (bytes == null) {
      return (bytes: null, revision: 0, entries: <String, _Entry>{});
    }
    final value = codec.decode(utf8.decode(bytes));
    if (value is! Map<String, Object?> ||
        value['revision'] is! int ||
        value['entries'] is! Map<String, Object?>) {
      throw _malformed;
    }
    final revision = value['revision'] as int;
    final rows = value['entries'] as Map<String, Object?>;
    if (revision < 1 ||
        revision >= 9007199254740991 ||
        rows.length > maxEntries) {
      throw _malformed;
    }
    final entries = <String, _Entry>{};
    for (final MapEntry(key: key, value: row) in rows.entries) {
      if (!_keyPattern.hasMatch(key) ||
          row is! List<Object?> ||
          row.length != 4 ||
          row[0] is! int ||
          row[1] is! int ||
          row[2] is! int) {
        throw _malformed;
      }
      final written = row[0] as int;
      final fresh = row[1] as int;
      final stale = row[2] as int;
      if (fresh <= written || stale < fresh) throw _malformed;
      entries[key] = (
        written: written,
        freshUntil: fresh,
        staleUntil: stale,
        value: row[3],
      );
    }
    return (
      bytes: List<int>.unmodifiable(bytes),
      revision: revision,
      entries: entries,
    );
  }

  Future<bool> _commit(_Snapshot snapshot) async {
    _requireOpen();
    final bytes = utf8.encode(
      codec.encode({
        'revision': snapshot.revision + 1,
        'entries': {
          for (final MapEntry(:key, :value) in snapshot.entries.entries)
            key: [
              value.written,
              value.freshUntil,
              value.staleUntil,
              value.value,
            ],
        },
      }),
    );
    final result = await store.compareAndTransact(
      owner.generation,
      collection: _collection,
      key: namespace,
      expected: snapshot.bytes,
      batch: VfSessionBatch([
        VfSessionMutation.put(_collection, namespace, bytes),
      ]),
    );
    _requireOpen();
    if (result.status == VfCommitStatus.unknown) {
      throw const VfFailure(
        code: 'cache_commit_unknown',
        operation: 'cache.persist',
        message: 'Cache write confirmation is unavailable.',
      );
    }
    return result.status == VfCommitStatus.committed;
  }

  void _requireOpen() {
    if (!owner.isOpen) {
      throw const VfFailure(
        code: 'cache_owner_closed',
        operation: 'cache.persist',
        message: 'Cache owner is closed.',
      );
    }
  }

  static void _checkKey(String value) {
    if (!_keyPattern.hasMatch(value)) {
      throw ArgumentError('Use a bounded cache key.');
    }
  }

  static void _checkLifetime(Duration ttl, Duration stale) {
    if (ttl.inMilliseconds < 1 ||
        ttl > const Duration(days: 365) ||
        stale.isNegative ||
        stale > const Duration(days: 365)) {
      throw ArgumentError('Cache lifetime is out of bounds.');
    }
  }

  static const _changed = VfFailure(
    code: 'cache_changed',
    operation: 'cache.persist',
    message: 'The cache changed during the write.',
  );
  static const _malformed = VfFailure(
    code: 'cache_record_invalid',
    operation: 'cache.persist',
    message: 'The stored cache record is invalid.',
  );
}
