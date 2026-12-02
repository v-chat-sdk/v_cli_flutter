import 'package:test/test.dart';
import 'package:vf_cache/vf_cache.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

void main() {
  test('projects the existing cache DI key as a portable capability', () {
    final module = VfCacheModule.declare();
    final descriptor = VfProviderDescriptor(
      providerId: 'cache',
      targets: VfTarget.values,
      provides: const [(id: 'cache', bindingId: 'cache.memory')],
      bindingIds: const ['cache.memory'],
    );

    expect(module.projectDescriptor().toJson(), descriptor.toJson());
    expect(module.providedCapabilities, {
      VfCacheModule.cacheCapability: const VfKey<VfCache>(),
    });
    expect(VfCacheModule.cacheKey, const VfKey<VfCache>());
  });

  test('uses the configured cache and closes it with its runtime', () async {
    final writer = _RecordingWriter();
    final runtime = await VfRuntime.start(
      modules: [
        VfCacheModule.declare(
          namespace: 'example/dev',
          maxEntries: 1,
          diagnostics: writer,
        ),
      ],
      target: 'linux',
      requiredCapabilities: {VfCacheModule.cacheCapability},
    );
    addTearDown(runtime.close);

    expect(writer.records, isEmpty);
    final cache = await runtime.require(VfCacheModule.cacheCapability);
    final memory = cache as VfMemoryCache;
    expect(await runtime.root.resolve(const VfKey<VfCache>()), same(cache));
    expect(memory.namespace, 'example/dev');
    cache.write('first', 'value');
    cache.write('second', 'replacement');
    expect(cache.read('first'), isNull);
    expect(cache.read('second'), 'replacement');

    expect(writer.records.single, {
      'category': 'cache',
      'severity': 'info',
      'operation': 'cache_ready',
      'scopeId': runtime.root.id,
      'moduleId': 'cache',
      'data': {'entries': 0, 'hits': 0, 'misses': 0, 'evictions': 0},
    });

    await runtime.close();
    expect(memory.diagnosticCounts()['entries'], 0);
    expect(() => cache.read('second'), throwsStateError);
  });

  test(
    'a reused declaration creates independent caches with defaults',
    () async {
      final module = VfCacheModule.declare();
      final first = await VfRuntime.start(modules: [module], target: 'web');
      addTearDown(first.close);
      final second = await VfRuntime.start(modules: [module], target: 'web');
      addTearDown(second.close);

      final firstCache =
          await first.require(VfCacheModule.cacheCapability) as VfMemoryCache;
      final secondCache =
          await second.require(VfCacheModule.cacheCapability) as VfMemoryCache;
      expect(firstCache, isNot(same(secondCache)));
      expect(firstCache.namespace, 'default');
      expect(firstCache.maxEntries, 128);

      firstCache.write('item', 1);
      secondCache.write('item', 2);
      await first.close();
      expect(() => firstCache.read('item'), throwsStateError);
      expect(secondCache.read('item'), 2);
    },
  );
}

final class _RecordingWriter implements VfDiagnosticWriter {
  final records = <Map<String, Object?>>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    records.add({
      'category': category,
      'severity': severity,
      'operation': operation,
      'scopeId': scopeId,
      'moduleId': moduleId,
      'data': data,
    });
  }
}
