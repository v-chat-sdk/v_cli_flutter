import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'memory_cache.dart';

/// Declares the official in-memory provider of the portable cache capability.
abstract final class VfCacheModule {
  static const id = 'cache';
  static const cacheCapability = VfCapabilityKey<VfCache>(id);
  static const cacheKey = VfKey<VfCache>();

  /// Each runtime owns and closes its own bounded cache instance.
  static VfModule declare({
    String namespace = 'default',
    int maxEntries = 128,
    VfDiagnosticWriter? diagnostics,
  }) => VfModule(
    id,
    providedCapabilities: {cacheCapability: cacheKey},
    registrations: [
      VfRegistration<VfCache>.singleton(
        cacheKey,
        (context) {
          final cache = VfMemoryCache(
            namespace: namespace,
            maxEntries: maxEntries,
          );
          if (diagnostics != null) {
            runZonedGuarded(
              () => diagnostics.record(
                category: id,
                severity: 'info',
                operation: 'cache_ready',
                scopeId: context.scopeId,
                moduleId: id,
                data: cache.diagnosticCounts(),
              ),
              (_, _) {},
            );
          }
          return cache;
        },
        dispose: (cache) => (cache as VfMemoryCache).close(),
        bindingId: 'cache.memory',
      ),
    ],
  );
}
