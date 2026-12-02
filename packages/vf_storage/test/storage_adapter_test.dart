import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_storage/vf_storage.dart';

final class _FakePreferencesBackend implements VfPreferencesBackend {
  final Map<String, String> store = <String, String>{};
  final List<Set<String>> clearedKeyBatches = <Set<String>>[];
  Object? nextWriteError;
  Object? nextReadError;

  @override
  Future<String?> readString(String key) async {
    if (nextReadError != null) {
      throw nextReadError!;
    }
    return store[key];
  }

  @override
  Future<void> writeString(String key, String value) async {
    if (nextWriteError != null) {
      throw nextWriteError!;
    }
    store[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    store.remove(key);
  }

  @override
  Future<Set<String>> getKeys() async => store.keys.toSet();

  @override
  Future<void> clearKeys(Set<String> keys) async {
    clearedKeyBatches.add(Set<String>.from(keys));
    for (final key in keys) {
      store.remove(key);
    }
  }
}

final class _FakeSecureStorageBackend implements VfSecureStorageBackend {
  final Map<String, String> store = <String, String>{};
  int callCount = 0;
  Object? nextWriteError;
  Object? nextReadError;

  @override
  Future<String?> read(String key) async {
    callCount++;
    if (nextReadError != null) {
      throw nextReadError!;
    }
    return store[key];
  }

  @override
  Future<void> write(String key, String value) async {
    callCount++;
    if (nextWriteError != null) {
      throw nextWriteError!;
    }
    store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    callCount++;
    store.remove(key);
  }

  @override
  Future<Set<String>> readKeys() async {
    callCount++;
    return store.keys.toSet();
  }
}

void main() {
  group('VfStorageNamespace', () {
    test(
      'isolates by appId and environment even with identical custom namespace',
      () {
        final appADev = VfStorageNamespace(
          appId: 'com.example.alpha',
          environment: 'dev',
          namespace: 'shared',
        );
        final appAProd = VfStorageNamespace(
          appId: 'com.example.alpha',
          environment: 'prod',
          namespace: 'shared',
        );
        final appBDev = VfStorageNamespace(
          appId: 'com.example.beta',
          environment: 'dev',
          namespace: 'shared',
        );
        expect(appADev.prefix, isNot(appAProd.prefix));
        expect(appADev.prefix, isNot(appBDev.prefix));
        expect(appAProd.prefix, isNot(appBDev.prefix));
        expect(appADev.ownsKey(appAProd.scopeKey('theme')), isFalse);
        expect(appADev.ownsKey(appBDev.scopeKey('theme')), isFalse);
      },
    );

    test('prevents delimiter collisions across segments and sessions', () {
      final left = VfStorageNamespace(
        appId: 'a.b',
        environment: 'c',
        namespace: 'd',
      );
      final right = VfStorageNamespace(
        appId: 'a',
        environment: 'b.c',
        namespace: 'd',
      );
      final session = left.forSession('sess-1');
      expect(left.prefix, isNot(right.prefix));
      expect(left.ownsKey(session.scopeKey('token')), isFalse);
      expect(session.ownsKey(left.scopeKey('token')), isFalse);
    });

    test('derives namespace from VfValidatedConfig', () {
      final validated = VfConfigValidator().validate(
        VfAppConfig(
          appId: 'com.example.shop',
          selectedEnvironment: 'staging',
          buildMode: VfBuildMode.debug,
          environments: {
            'dev': VfEnvironmentConfig(
              name: 'dev',
              apiBaseUrl: Uri.parse('https://dev.example.com'),
              storageNamespace: 'shop_dev',
            ),
            'staging': VfEnvironmentConfig(
              name: 'staging',
              apiBaseUrl: Uri.parse('https://staging.example.com'),
              storageNamespace: 'shop_stg',
            ),
          },
        ),
      );
      final ns = VfStorageNamespace.fromConfig(validated);
      expect(ns.appId, 'com.example.shop');
      expect(ns.environment, 'staging');
      expect(ns.namespace, 'shop_stg');
    });

    test('rejects invalid namespace segments and keys with typed failures', () {
      expect(
        () => VfStorageNamespace(appId: '   ', environment: 'dev'),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.invalidNamespace,
          ),
        ),
      );
      final ns = VfStorageNamespace(appId: 'app', environment: 'dev');
      expect(
        () => ns.scopeKey(''),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.invalidKey,
          ),
        ),
      );
      expect(
        () => ns.scopeKey('bad\nkey'),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.invalidKey,
          ),
        ),
      );
      expect(
        () => ns.scopeKey('k' * (VfStorageNamespace.maxKeyLength + 1)),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.invalidKey,
          ),
        ),
      );
    });
  });

  group('VfStorageSerializer', () {
    test('round-trips supported primitive and nested values accurately', () {
      final serializer = VfStorageSerializer();
      expect(serializer.decode(serializer.encode(null)), isNull);
      expect(serializer.decode(serializer.encode(true)), isTrue);
      expect(serializer.decode(serializer.encode(42)), 42);
      final decodedDouble = serializer.decode(serializer.encode(1.0));
      expect(decodedDouble, isA<double>());
      expect(decodedDouble, 1.0);
      expect(serializer.decode(serializer.encode('hello')), 'hello');
      expect(
        serializer.decode(
          serializer.encode([
            1,
            'two',
            true,
            null,
            {'nested': 3.5},
          ]),
        ),
        [
          1,
          'two',
          true,
          null,
          {'nested': 3.5},
        ],
      );
    });

    test(
      'rejects unsupported types, non-finite doubles, cycles, and limits',
      () {
        final serializer = VfStorageSerializer(
          maxPayloadBytes: 128,
          maxNestingDepth: 2,
          maxCollectionEntries: 3,
        );
        expect(
          () => serializer.encode(DateTime.utc(2026)),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.serializationFailed,
            ),
          ),
        );
        expect(
          () => serializer.encode(double.nan),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.serializationFailed,
            ),
          ),
        );
        expect(
          () => serializer.encode({1: 'non-string-key'}),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.serializationFailed,
            ),
          ),
        );
        final cyclic = <Object?>[];
        cyclic.add(cyclic);
        expect(
          () => serializer.encode(cyclic),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.serializationFailed,
            ),
          ),
        );
        expect(
          () => serializer.encode([
            [
              ['too-deep'],
            ],
          ]),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.serializationFailed,
            ),
          ),
        );
        expect(
          () => serializer.encode([1, 2, 3, 4]),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.serializationFailed,
            ),
          ),
        );
        expect(
          () => serializer.encode('x' * 200),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.valueTooLarge,
            ),
          ),
        );
      },
    );

    test('fails with typed errors on corrupt or incompatible envelopes', () {
      final serializer = VfStorageSerializer();
      for (final raw in [
        'not-json',
        '[]',
        '{"v":99,"t":"string","d":"x"}',
        '{"v":1,"t":"unknown","d":"x"}',
        '{"v":1,"t":"int","d":"wrong"}',
      ]) {
        expect(
          () => serializer.decode(raw),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.deserializationFailed,
            ),
          ),
        );
      }
    });
  });

  group('VfPreferencesAdapter', () {
    test(
      'supports read/write/remove/clear isolated from unrelated keys',
      () async {
        final backend = _FakePreferencesBackend()
          ..store['unrelated_native_key'] = 'keep-me';
        final devPrefs = VfPreferencesAdapter(
          namespace: VfStorageNamespace(
            appId: 'app',
            environment: 'dev',
            namespace: 'prefs',
          ),
          backend: backend,
        );
        final prodPrefs = VfPreferencesAdapter(
          namespace: VfStorageNamespace(
            appId: 'app',
            environment: 'prod',
            namespace: 'prefs',
          ),
          backend: backend,
        );
        expect(devPrefs, isA<VfStorage>());
        await devPrefs.write('theme', 'dark');
        await devPrefs.write('count', 7);
        await prodPrefs.write('theme', 'light');
        expect(await devPrefs.read('theme'), 'dark');
        expect(await devPrefs.read('count'), 7);
        expect(await prodPrefs.read('theme'), 'light');
        expect(await devPrefs.containsKey('theme'), isTrue);
        expect(await devPrefs.keys(), {'theme', 'count'});
        await devPrefs.write('count', null);
        expect(await devPrefs.read('count'), isNull);
        await devPrefs.clear();
        expect(await devPrefs.read('theme'), isNull);
        expect(await prodPrefs.read('theme'), 'light');
        expect(backend.store['unrelated_native_key'], 'keep-me');
        expect(backend.clearedKeyBatches.single, {
          devPrefs.namespace.scopeKey('theme'),
        });
      },
    );

    test('does not invoke clearKeys when namespace is empty', () async {
      final backend = _FakePreferencesBackend()
        ..store['other_package_key'] = 'untouched';
      final adapter = VfPreferencesAdapter(
        namespace: VfStorageNamespace(appId: 'app', environment: 'dev'),
        backend: backend,
      );
      await adapter.clear();
      expect(backend.clearedKeyBatches, isEmpty);
      expect(backend.store['other_package_key'], 'untouched');
    });

    test('wraps backend write failures and enforces close semantics', () async {
      final backend = _FakePreferencesBackend()
        ..nextWriteError = StateError('disk full');
      final adapter = VfPreferencesAdapter(
        namespace: VfStorageNamespace(appId: 'app', environment: 'dev'),
        backend: backend,
      );
      await expectLater(
        adapter.write('k', 'v'),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.backendError,
          ),
        ),
      );
      adapter.close();
      adapter.close();
      expect(adapter.isClosed, isTrue);
      await expectLater(
        adapter.read('k'),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.closed,
          ),
        ),
      );
    });
  });

  group('VfNativeSecureStorageAdapter', () {
    test(
      'supports native read/write/remove/clear without clearing unrelated keys',
      () async {
        final backend = _FakeSecureStorageBackend()
          ..store['external_keychain_entry'] = 'preserve';
        final devSecure = VfNativeSecureStorageAdapter(
          namespace: VfStorageNamespace(
            appId: 'app',
            environment: 'dev',
            namespace: 'auth',
          ),
          backend: backend,
          isWeb: false,
          targetPlatform: TargetPlatform.iOS,
        );
        final prodSecure = VfNativeSecureStorageAdapter(
          namespace: VfStorageNamespace(
            appId: 'app',
            environment: 'prod',
            namespace: 'auth',
          ),
          backend: backend,
          isWeb: false,
          targetPlatform: TargetPlatform.iOS,
        );
        expect(devSecure, isA<VfStorage>());
        expect(devSecure.isSupported, isTrue);
        expect(devSecure.capabilities.single.supports('ios'), isTrue);
        expect(devSecure.capabilities.single.supports('android'), isTrue);
        expect(devSecure.capabilities.single.supports('web'), isFalse);
        await devSecure.write('refresh_token', 'dev-secret');
        await prodSecure.write('refresh_token', 'prod-secret');
        expect(await devSecure.read('refresh_token'), 'dev-secret');
        expect(await prodSecure.read('refresh_token'), 'prod-secret');
        await devSecure.clear();
        expect(await devSecure.read('refresh_token'), isNull);
        expect(await prodSecure.read('refresh_token'), 'prod-secret');
        expect(backend.store['external_keychain_entry'], 'preserve');
      },
    );

    test('reports Web unavailable and never touches backend or substitutes preferences', () async {
      final backend = _FakeSecureStorageBackend();
      final webSecure = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(appId: 'app', environment: 'dev'),
        backend: backend,
        isWeb: true,
        targetPlatform: TargetPlatform.android,
      );
      expect(webSecure.isSupported, isFalse);
      expect(webSecure.nativeClient, isNull);
      for (final action in [
        () => webSecure.read('token'),
        () => webSecure.write('token', 'secret'),
        () => webSecure.remove('token'),
        () => webSecure.clear(),
        () => webSecure.containsKey('token'),
        () => webSecure.keys(),
      ]) {
        await expectLater(
          action(),
          throwsA(
            isA<VfFailure>().having(
              (e) => e.code,
              'code',
              VfStorageErrorCodes.unsupportedPlatform,
            ),
          ),
        );
      }
      expect(backend.callCount, 0);
    });

    test('default FlutterSecureStorage client avoids Keychain sharing and exposes escape hatch on native only', () {
      final defaultClient = VfFlutterSecureStorageBackend.createDefaultClient();
      expect(defaultClient.iOptions.groupId, isNull);
      expect(defaultClient.iOptions.synchronizable, isFalse);
      expect(defaultClient.mOptions.groupId, isNull);
      expect(defaultClient.mOptions.synchronizable, isFalse);
      final customClient = const FlutterSecureStorage();
      final nativeAdapter = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(appId: 'app', environment: 'dev'),
        secureStorage: customClient,
        isWeb: false,
        targetPlatform: TargetPlatform.android,
      );
      final webAdapter = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(appId: 'app', environment: 'dev'),
        secureStorage: customClient,
        isWeb: true,
        targetPlatform: TargetPlatform.android,
      );
      expect(nativeAdapter.nativeClient, same(customClient));
      expect(webAdapter.nativeClient, isNull);
    });

    test('wraps backend write failures into typed VfFailure', () async {
      final backend = _FakeSecureStorageBackend()
        ..nextWriteError = StateError('keystore locked');
      final adapter = VfNativeSecureStorageAdapter(
        namespace: VfStorageNamespace(appId: 'app', environment: 'dev'),
        backend: backend,
        isWeb: false,
        targetPlatform: TargetPlatform.android,
      );
      await expectLater(
        adapter.write('token', 'value'),
        throwsA(
          isA<VfFailure>().having(
            (e) => e.code,
            'code',
            VfStorageErrorCodes.backendError,
          ),
        ),
      );
    });
  });
}
