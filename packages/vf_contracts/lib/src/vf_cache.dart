/// Availability of an entry at the time of a cache lookup.
enum VfCacheEntryStatus { fresh, stale, expired, miss }

/// Typed cache lookup result. A fresh or stale entry may store a null value.
/// Expired and missing entries carry a null value.
typedef VfCacheObservation<T> = ({VfCacheEntryStatus status, T? value});

abstract interface class VfCache {
  Object? read(String key);
  void write(String key, Object? value, {Duration? ttl});
  void remove(String key);
  void clear();
}
