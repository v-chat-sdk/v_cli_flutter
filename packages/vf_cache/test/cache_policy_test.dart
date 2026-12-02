import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_cache/vf_cache.dart';
import 'package:vf_contracts/vf_contracts.dart';

final class _JsonCodec implements VfStorageCodec {
  @override
  String encode(Object? value) => jsonEncode(value);
  @override
  Object? decode(String source) => jsonDecode(source);
}

final class _Documents implements VfFencedDocumentStore {
  final documents = <(VfGenerationId, String, String), List<int>>{};

  @override
  Future<List<int>?> readDocument(
    VfGenerationId generation, {
    required String collection,
    required String key,
  }) async => documents[(generation, collection, key)];

  @override
  Future<VfBatchCommit> compareAndTransact(
    VfGenerationId generation, {
    required String collection,
    required String key,
    required List<int>? expected,
    required VfSessionBatch batch,
  }) async {
    final present = documents[(generation, collection, key)];
    if (present?.join(',') != expected?.join(',')) {
      return const VfBatchCommit.rejected(VfCommitRejection.revisionChanged);
    }
    for (final change in batch.mutations) {
      documents[(generation, change.collection, change.key)] = change.value!;
    }
    return const VfBatchCommit.committed();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'reopens by exact generation and invalidation wins over stale refresh',
    () async {
      final store = _Documents();
      const writer = (
        store: (appId: 'fixture', environmentId: 'dev'),
        epoch: 1,
      );
      final signout = VfCancellationSignal();
      final owner = VfSessionAdmission(
        const VfGenerationId.forWriter(writer, 'alice'),
        signout,
      );
      var now = DateTime.utc(2026);
      VfPersistentCache cache(VfSessionAdmission selected) => VfPersistentCache(
        owner: selected,
        store: store,
        codec: _JsonCodec(),
        namespace: 'products',
        clock: () => now,
      );
      await cache(owner).write(
        'catalog',
        ['item'],
        ttl: const Duration(seconds: 1),
        staleFor: const Duration(minutes: 1),
      );
      final reopened = cache(owner);
      expect((await reopened.read('catalog'))!.stale, isFalse);
      expect(
        await cache(
          VfSessionAdmission(
            const VfGenerationId.forWriter(writer, 'bob'),
            VfCancellationSignal(),
          ),
        ).read('catalog'),
        isNull,
      );
      now = now.add(const Duration(seconds: 2));
      final entered = Completer<void>();
      final fresh = Completer<Object?>();
      var calls = 0;
      Future<Object?> load(VfSessionAdmission _) {
        calls++;
        entered.complete();
        return fresh.future;
      }

      final hits = await Future.wait(
        List.generate(
          2,
          (_) => reopened.readOrRefresh(
            'catalog',
            load: load,
            ttl: const Duration(minutes: 1),
          ),
        ),
      );
      expect(hits.every((hit) => hit?.stale == true), isTrue);
      await entered.future;
      expect(calls, 1);
      await cache(owner).invalidate('catalog');
      fresh.complete(['old work']);
      await Future<void>.delayed(Duration.zero);
      expect(await reopened.read('catalog'), isNull);
      signout.cancel();
      await expectLater(reopened.read('catalog'), throwsA(isA<VfFailure>()));
    },
  );
}
