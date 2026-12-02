# vf_cache

`vf_cache` provides the bounded, in-memory implementation of the portable
`VfCache` contract from `vf_contracts`. See the [P4.4 implementation card](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

```dart
import 'package:vf_cache/vf_cache.dart';

final cache = VfMemoryCache(namespace: 'my-app/dev', maxEntries: 128);
cache.write('profile', 'Ada', ttl: const Duration(minutes: 5));
final profile = cache.read('profile'); // 'Ada' before expiry.
cache.remove('profile');
cache.close();
```

## Cache behavior

- Supply a nonblank namespace and a positive entry limit. The limit counts
  entries, including stored nulls. Values remain in memory as object references.
- The optional `clock` callback defaults to `DateTime.now`. Supply a
  side-effect-free clock to control time in tests. Positive TTLs run from the
  write and expire exactly when the clock reaches the deadline. Omit the TTL for
  an entry without a deadline. A zero or negative TTL invalidates any prior
  value immediately. A replacement write resets the TTL.
- Successful reads and writes make an entry most recently used. At capacity, a
  new write first reclaims expired entries and then evicts the least recently
  used live entry if needed. Reads reclaim expired entries they encounter.
  Expiration is checked on demand, with no timers.
- A miss returns `null`. Reading a stored `null` also returns `null` and
  counts as a hit. `remove` invalidates one key and `clear` empties the cache.
  Operations run synchronously, so callers interleaving on one isolate observe
  each completed operation in order.

## Ownership and diagnostics

Create a separate cache for each app and environment scope. Use a separate
instance for any session that needs its own data lifetime. The namespace labels
the owner. Even identical namespaces have independent instances and capacity.
The owner calls `close()` on teardown. Closing is idempotent, drops all retained
entries, and makes `read`, `write`, `remove`, and `clear` throw `StateError`.

`diagnosticCounts()` reclaims expired entries and returns an immutable snapshot
with live `entries`, cumulative `hits` and `misses`, and capacity `evictions`.
It stays available after close with zero live entries. The snapshot contains
only those four counts. Expiry and explicit invalidation do not count as
capacity eviction.

## Dependencies and verification

The runtime dependency is `vf_contracts`. Persistence and HTTP cache integration
are Post-MVP. The focused pure Dart tests cover expiry, eviction, the entry
bound, invalidation, nulls, scope isolation, diagnostic privacy, and cleanup.
Run `dart test test/memory_cache_test.dart` from this package. App composition
and target runtime checks are tracked in the MVP integration plan.

## Generation-owned persistence

Keep `VfMemoryCache` for synchronous reads. Opt in to `VfPersistentCache` with an admission, a `VfFencedDocumentStore`, and a bounded `VfStorageCodec`. The asynchronous cache supports stale-while-revalidate and coalesces refreshes. Writes compare the observed document before commit, so invalidation wins over older work. A generation fence blocks late delivery.
