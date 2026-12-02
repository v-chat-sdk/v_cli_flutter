import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart' show VfStorage;
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_storage/vf_storage.dart';

void main() {
  final namespace = VfStorageNamespace(
    appId: 'example.app',
    environment: 'test',
    namespace: 'official',
  );

  test(
    'preferences provides its existing key on every canonical target',
    () async {
      final backend = _MemoryStorageBackend();
      final module = VfPreferencesModule.declare(
        namespace: namespace,
        backend: backend,
      );
      final capability = VfPreferencesModule.capability;
      expect(module.id, 'storage.preferences');
      expect(
        capability,
        const VfCapabilityKey<VfStorage>('storage.preferences'),
      );
      expect(module.providedCapabilities, {
        capability: const VfKey<VfStorage>(qualifier: 'preferences'),
      });
      final descriptor = module.projectDescriptor();
      expect(descriptor.providerId, 'storage.preferences');
      expect(descriptor.targets, unorderedEquals(VfTarget.values));
      expect(descriptor.provides, [
        (id: 'storage.preferences', bindingId: 'storage.preferences'),
      ]);

      for (final target in VfTarget.values) {
        final runtime = await VfRuntime.start(
          target: target.id,
          modules: [module],
        );
        addTearDown(runtime.close);
        expect(
          runtime.observeCapability(capability).availability,
          VfCapabilityAvailability.available,
        );
        final preferences =
            await runtime.require(capability) as VfPreferencesAdapter;
        expect(
          preferences,
          same(await runtime.root.resolve(VfPreferencesModule.key)),
        );
        await preferences.write('theme', 'dark');
        expect(await preferences.read('theme'), 'dark');
        await runtime.close();
        expect(preferences.isClosed, isTrue);
      }
      expect(backend.values.keys, [namespace.scopeKey('theme')]);
    },
  );

  test(
    'native secure storage is independent and selects only Android and iOS',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final preferencesBackend = _MemoryStorageBackend();
      final secureBackend = _MemoryStorageBackend();
      final preferencesModule = VfPreferencesModule.declare(
        namespace: namespace,
        backend: preferencesBackend,
      );
      final secureModule = VfSecureStorageModule.declare(
        namespace: namespace,
        backend: secureBackend,
      );
      final capability = VfSecureStorageModule.capability;
      expect(secureModule.id, 'storage.native_secure');
      expect(
        capability,
        const VfCapabilityKey<VfStorage>('storage.native_secure'),
      );
      expect(secureModule.providedCapabilities, {
        capability: const VfKey<VfStorage>(qualifier: 'native_secure'),
      });
      final descriptor = secureModule.projectDescriptor();
      expect(descriptor.providerId, 'storage.native_secure');
      expect(descriptor.targets, [VfTarget.android, VfTarget.ios]);
      expect(descriptor.provides, [
        (id: 'storage.native_secure', bindingId: 'storage.native_secure'),
      ]);

      final nativeRuntime = await VfRuntime.start(
        target: 'ios',
        modules: [preferencesModule, secureModule],
      );
      addTearDown(nativeRuntime.close);
      final secure = await nativeRuntime.require(
        capability,
      ) as VfNativeSecureStorageAdapter;
      final preferences = await nativeRuntime.require(
        VfPreferencesModule.capability,
      );
      expect(
        secure,
        same(await nativeRuntime.root.resolve(VfSecureStorageModule.key)),
      );
      expect(secure.isSupported, isTrue);
      await secure.write('entry', 'secure value');
      await preferences.write('entry', 'preference value');
      expect(await secure.read('entry'), 'secure value');
      expect(await preferences.read('entry'), 'preference value');
      expect(secureBackend.values.keys, [namespace.scopeKey('entry')]);
      await nativeRuntime.close();
      expect(secure.isClosed, isTrue);

      final webRuntime = await VfRuntime.start(
        target: 'web',
        modules: [preferencesModule, secureModule],
      );
      addTearDown(webRuntime.close);
      expect(
        webRuntime.observeCapability(capability).availability,
        VfCapabilityAvailability.unsupported,
      );
      await expectLater(
        webRuntime.require(capability),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            'capability_unsupported',
          ),
        ),
      );
      expect(
        await webRuntime.require(VfPreferencesModule.capability),
        isA<VfPreferencesAdapter>(),
      );

      final preferencesOnly = await VfRuntime.start(
        target: 'ios',
        modules: [preferencesModule, secureModule],
        disabledModules: {'storage.native_secure'},
      );
      addTearDown(preferencesOnly.close);
      expect(
        preferencesOnly.observeCapability(capability).availability,
        VfCapabilityAvailability.disabled,
      );
      expect(
        await preferencesOnly.require(VfPreferencesModule.capability),
        isA<VfPreferencesAdapter>(),
      );
    },
  );
}

final class _MemoryStorageBackend
    implements VfPreferencesBackend, VfSecureStorageBackend {
  final values = <String, String>{};

  @override
  Future<String?> readString(String key) async => values[key];

  @override
  Future<void> writeString(String key, String value) async =>
      values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);

  @override
  Future<Set<String>> getKeys() async => values.keys.toSet();

  @override
  Future<void> clearKeys(Set<String> keys) async => keys.forEach(values.remove);

  @override
  Future<String?> read(String key) => readString(key);

  @override
  Future<void> write(String key, String value) => writeString(key, value);

  @override
  Future<void> delete(String key) => remove(key);

  @override
  Future<Set<String>> readKeys() => getKeys();
}
