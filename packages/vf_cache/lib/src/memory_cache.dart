import 'package:vf_contracts/vf_contracts.dart';

import 'cache_entry.dart';

/// An instance-owned cache with least-recently-used eviction.
final class VfMemoryCache implements VfCache {
  VfMemoryCache({
    required this.namespace,
    required this.maxEntries,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (namespace.trim().isEmpty) {
      throw ArgumentError('Cache namespace must be nonblank.');
    }
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'Must be positive');
    }
  }

  final String namespace;
  final int maxEntries;
  final DateTime Function() _clock;
  final _entries = <String, CacheEntry>{};
  int _hits = 0;
  int _misses = 0;
  int _evictions = 0;
  bool _closed = false;

  @override
  Object? read(String key) {
    _requireOpen();
    final entry = _entries[key];
    if (entry == null) {
      _misses++;
      return null;
    }
    if (entry.expiresAt != null && entry.isExpiredAt(_clock())) {
      _entries.remove(key);
      _misses++;
      return null;
    }

    _entries.remove(key);
    _entries[key] = entry;
    _hits++;
    return entry.value;
  }

  @override
  void write(String key, Object? value, {Duration? ttl}) {
    _requireOpen();
    if (ttl != null && ttl <= Duration.zero) {
      _entries.remove(key);
      return;
    }

    final now = _clock();
    final expiresAt = ttl == null ? null : now.add(ttl);
    _entries.remove(key);
    if (_entries.length == maxEntries) {
      _removeExpired(now);
      if (_entries.length == maxEntries) {
        _entries.remove(_entries.keys.first);
        _evictions++;
      }
    }
    _entries[key] = CacheEntry(value, expiresAt);
  }

  @override
  void remove(String key) {
    _requireOpen();
    _entries.remove(key);
  }

  @override
  void clear() {
    _requireOpen();
    _entries.clear();
  }

  /// Returns an immutable snapshot of live entries and lifetime counters.
  Map<String, int> diagnosticCounts() {
    final now = _clock();
    return Map.unmodifiable({
      'entries': _entries.values
          .where((entry) => !entry.isExpiredAt(now))
          .length,
      'hits': _hits,
      'misses': _misses,
      'evictions': _evictions,
    });
  }

  /// Releases retained entries and makes subsequent cache operations invalid.
  void close() {
    _closed = true;
    _entries.clear();
  }

  void _removeExpired(DateTime now) {
    _entries.removeWhere((_, entry) => entry.isExpiredAt(now));
  }

  void _requireOpen() {
    if (_closed) throw StateError('Cache is closed.');
  }
}
