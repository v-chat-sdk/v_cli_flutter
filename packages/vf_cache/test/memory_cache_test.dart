import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_cache/vf_cache.dart';
import 'package:vf_contracts/vf_contracts.dart';

void main() {
  late DateTime now;
  late VfMemoryCache cache;

  setUp(() {
    now = DateTime.utc(2026, 1, 1);
    cache = VfMemoryCache(
      namespace: 'appA/dev',
      maxEntries: 2,
      clock: () => now,
    );
  });

  tearDown(() => cache.close());

  test('expires at the TTL boundary without extending it on reads', () {
    const ttl = Duration(microseconds: 2);
    final VfCache port = cache;
    port.write('key', 'value', ttl: ttl);
    now = now.add(const Duration(microseconds: 1));
    expect(port.read('key'), 'value');

    now = now.add(const Duration(microseconds: 1));
    expect(port.read('key'), isNull);
    expect(cache.diagnosticCounts(), {
      'entries': 0,
      'hits': 1,
      'misses': 1,
      'evictions': 0,
    });
  });

  test('write replaces the value and deadline, including immediate expiry', () {
    cache.write('key', 'first', ttl: const Duration(seconds: 1));
    now = now.add(const Duration(milliseconds: 500));
    cache.write('key', 'second', ttl: const Duration(seconds: 1));
    now = now.add(const Duration(milliseconds: 500));
    expect(cache.read('key'), 'second');

    cache.write('key', 'without a deadline');
    now = now.add(const Duration(days: 1));
    expect(cache.read('key'), 'without a deadline');

    cache.write('key', 'zero', ttl: Duration.zero);
    expect(cache.read('key'), isNull);
    cache.write('key', 'live');
    cache.write('key', 'negative', ttl: const Duration(microseconds: -1));
    expect(cache.read('key'), isNull);
    expect(cache.diagnosticCounts()['evictions'], 0);
  });

  test(
    'successful reads and replacement writes move entries to most recent',
    () {
      cache.write('a', 1);
      cache.write('b', 2);
      expect(cache.read('a'), 1);
      cache.write('c', 3);
      expect(cache.read('b'), isNull);
      expect(cache.read('c'), 3);
      cache.write('a', 10);
      cache.write('d', 4);

      expect(cache.read('c'), isNull);
      expect(cache.read('a'), 10);
      expect(cache.read('d'), 4);
      expect(cache.diagnosticCounts()['evictions'], 2);
    },
  );

  test('reclaims expired entries before evicting the oldest live entry', () {
    cache.write('live', 1);
    cache.write('expires', 2, ttl: const Duration(seconds: 1));
    now = now.add(const Duration(seconds: 1));
    cache.write('new', 3);

    expect(cache.read('live'), 1);
    expect(cache.read('expires'), isNull);
    expect(cache.read('new'), 3);
    expect(cache.diagnosticCounts()['evictions'], 0);
  });

  test('bounds retained entries throughout a series of writes', () {
    for (var index = 0; index < 30; index++) {
      cache.write('$index', index);
      expect(cache.diagnosticCounts()['entries'], lessThanOrEqualTo(2));
    }
    expect(cache.diagnosticCounts()['entries'], 2);
    expect(cache.diagnosticCounts()['evictions'], 28);
    expect(cache.read('27'), isNull);
    expect(cache.read('28'), 28);
    expect(cache.read('29'), 29);
  });

  test('stores null as a hit and omits cache data from diagnostics', () {
    cache.write('private-key', null);
    cache.write('private-object', 'private-value');
    expect(cache.read('private-key'), isNull);
    expect(cache.read('missing'), isNull);
    final counts = cache.diagnosticCounts();
    expect(counts, {'entries': 2, 'hits': 1, 'misses': 1, 'evictions': 0});
    expect(jsonEncode(counts), isNot(matches('private|appA/dev')));
    expect(() => counts['entries'] = 20, throwsUnsupportedError);

    cache.remove('private-object');
    expect(counts['entries'], 2);
    expect(cache.diagnosticCounts()['entries'], 1);
  });

  test(
    'diagnostic counts exclude expired entries without recording misses',
    () {
      cache.write('expires', 1, ttl: const Duration(seconds: 1));
      now = now.add(const Duration(seconds: 1));
      expect(cache.diagnosticCounts(), {
        'entries': 0,
        'hits': 0,
        'misses': 0,
        'evictions': 0,
      });
    },
  );

  test('remove and clear take effect before waiting readers resume', () async {
    final resume = Completer<void>();
    cache.write('removed', 1);
    cache.write('cleared', 2);

    Future<Object?> readWhenResumed(String key) async {
      await resume.future;
      return cache.read(key);
    }

    final removedRead = readWhenResumed('removed');
    final clearedRead = readWhenResumed('cleared');
    cache.remove('removed');
    cache.remove('missing');
    expect(cache.diagnosticCounts()['entries'], 1);
    expect(cache.read('cleared'), 2);
    cache.clear();
    resume.complete();

    expect(await Future.wait([removedRead, clearedRead]), [null, null]);
    expect(cache.diagnosticCounts()['evictions'], 0);
    cache.write('new', 3);
    expect(cache.read('new'), 3);
  });

  test(
    'same keys in different apps, environments and instances are isolated',
    () {
      final otherApp = VfMemoryCache(namespace: 'appB/dev', maxEntries: 2);
      final otherEnv = VfMemoryCache(namespace: 'appA/stage', maxEntries: 2);
      final sameNamespace = VfMemoryCache(namespace: 'appA/dev', maxEntries: 2);
      addTearDown(otherApp.close);
      addTearDown(otherEnv.close);
      addTearDown(sameNamespace.close);

      cache.write('shared', 'default');
      expect(sameNamespace.read('shared'), isNull);
      otherApp.write('shared', 'other app');
      otherEnv.write('shared', 'other environment');
      sameNamespace.write('shared', 'other instance');
      expect(cache.read('shared'), 'default');

      cache.close();
      expect(otherApp.read('shared'), 'other app');
      expect(otherEnv.read('shared'), 'other environment');
      expect(sameNamespace.read('shared'), 'other instance');
    },
  );

  test('close releases entries and fences operations immediately', () {
    cache.write('key', Object());
    cache.read('key');
    cache.close();
    cache.close();

    expect(cache.diagnosticCounts(), {
      'entries': 0,
      'hits': 1,
      'misses': 0,
      'evictions': 0,
    });
    expect(() => cache.read('key'), throwsStateError);
    expect(() => cache.write('key', 1), throwsStateError);
    expect(() => cache.remove('key'), throwsStateError);
    expect(cache.clear, throwsStateError);
  });

  test('requires a nonblank namespace and a positive capacity', () {
    expect(
      () => VfMemoryCache(namespace: ' ', maxEntries: 1),
      throwsArgumentError,
    );
    expect(
      () => VfMemoryCache(namespace: 'test/dev', maxEntries: 0),
      throwsArgumentError,
    );
  });
}
