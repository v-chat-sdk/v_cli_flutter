import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';

const officialHttp = <String, Object?>{
  'schemaVersion': 1,
  'providerId': 'vf.http',
  'targets': ['android', 'ios', 'linux', 'macos', 'web', 'windows'],
  'provides': [
    {'id': 'http', 'bindingId': 'http.client'},
  ],
  'requiresCapabilities': <String>[],
  'moduleDependencies': <String>[],
  'routeIds': <String>[],
  'bindingIds': ['http.client'],
};

const independentNavigation = <String, Object?>{
  'schemaVersion': 1,
  'providerId': 'example.navigation',
  'targets': ['android', 'web'],
  'provides': [
    {'id': 'example.mount', 'bindingId': 'example.router'},
    {'id': 'navigation', 'bindingId': 'example.router'},
  ],
  'requiresCapabilities': ['http'],
  'moduleDependencies': ['example.foundation'],
  'routeIds': ['orderDetails', 'orders'],
  'bindingIds': ['example.router'],
};

final invalidDescriptor = isA<VfFailure>().having(
  (failure) => failure.code,
  'code',
  'provider_descriptor_invalid',
);

void main() {
  test('round-trips official HTTP and independent navigation projections', () {
    for (final json in [officialHttp, independentNavigation]) {
      final descriptor = VfProviderDescriptor.fromJson(
        jsonDecode(jsonEncode(json)),
      );
      expect(descriptor.toJson(), json);
    }
  });

  test('rejects malformed and ambiguous v1 declarations', () {
    final callback = expectAsync0(() {}, count: 0);
    final malformed = [
      null,
      [],
      {...officialHttp, 'schemaVersion': 2},
      {...officialHttp, 'schemaVersion': 1.0},
      {...officialHttp, 'providerId': 'vf.http '},
      {...officialHttp, 'providerId': 'vf.\x85http'},
      {...officialHttp, 'targets': []},
      {
        ...officialHttp,
        'targets': ['Web'],
      },
      {
        ...officialHttp,
        'targets': ['fuchsia'],
      },
      {
        ...officialHttp,
        'targets': ['web', 'web'],
      },
      {
        ...officialHttp,
        'requiresCapabilities': ['cache', 'cache'],
      },
      {
        ...officialHttp,
        'moduleDependencies': ['a', 'a'],
      },
      {
        ...officialHttp,
        'routeIds': ['orders', 'orders'],
      },
      {
        ...officialHttp,
        'bindingIds': ['http.client', 'http.client'],
      },
      {...officialHttp, 'bindingIds': <String>[]},
      {
        ...officialHttp,
        'bindingIds': [17],
      },
      {...officialHttp, 'routeIds': 'orders'},
      {
        ...officialHttp,
        'provides': ['http'],
      },
      {
        ...officialHttp,
        'provides': [
          {'id': 'http', 'bindingId': 'http.client'},
          {'id': 'http', 'bindingId': 'http.client'},
        ],
      },
      {
        ...officialHttp,
        'provides': [
          {'id': 'http', 'bindingId': 'http.client', 'activate': callback},
        ],
      },
      {...officialHttp, 'activate': callback},
      {...officialHttp}..remove('routeIds'),
    ];

    for (final input in malformed) {
      expect(
        () => VfProviderDescriptor.fromJson(input),
        throwsA(invalidDescriptor),
      );
    }
  });

  test('snapshots declaration inputs and serializes in canonical order', () {
    final targets = [VfTarget.web, VfTarget.android];
    final provides = [
      (id: 'navigation', bindingId: 'example.router'),
      (id: 'example.mount', bindingId: 'example.router'),
    ];
    final routes = ['orders', 'orderDetails'];
    final descriptor = VfProviderDescriptor(
      providerId: 'example.navigation',
      targets: targets,
      provides: provides,
      requiresCapabilities: ['http'],
      moduleDependencies: ['example.foundation'],
      routeIds: routes,
      bindingIds: ['example.router'],
    );
    targets.clear();
    provides.clear();
    routes.clear();

    expect(descriptor.schemaVersion, 1);
    expect(descriptor.toJson(), independentNavigation);
    expect(descriptor.supports(VfTarget.android), isTrue);
    expect(descriptor.supports(VfTarget.ios), isFalse);
    expect(descriptor.targets.clear, throwsUnsupportedError);
    expect(descriptor.provides.clear, throwsUnsupportedError);
    expect(descriptor.requiresCapabilities.clear, throwsUnsupportedError);
    expect(descriptor.moduleDependencies.clear, throwsUnsupportedError);
    expect(descriptor.routeIds.clear, throwsUnsupportedError);
    expect(descriptor.bindingIds.clear, throwsUnsupportedError);
    (descriptor.toJson()['routeIds'] as List<String>).clear();
    expect(descriptor.toJson(), independentNavigation);
  });

  test('validates in-process declarations the same way as decoded input', () {
    expect(
      () => VfProviderDescriptor(
        providerId: 'example.invalid',
        targets: VfTarget.values,
        provides: [(id: 'navigation', bindingId: 'missing')],
      ),
      throwsA(invalidDescriptor),
    );
  });

  test('canonical target parsing leaves MVP string matching unchanged', () {
    for (final target in VfTarget.values) {
      expect(VfTarget.tryParse(target.id), target);
    }
    expect(VfTarget.tryParse('macOS'), isNull);
    expect(VfTarget.tryParse('test'), isNull);
    expect(const VfCapability('http').supports('test'), isTrue);
    expect(
      const VfCapability('http', targets: {'test'}).supports('test'),
      isTrue,
    );
  });

  test(
    'typed capability equality includes both service type and stable ID',
    () {
      const key = VfCapabilityKey<String>('example.client');
      const same = VfCapabilityKey<String>('example.client');
      const differentId = VfCapabilityKey<String>('example.secondary');
      const differentType = VfCapabilityKey<int>('example.client');
      const supertype = VfCapabilityKey<Object>('example.client');

      expect(key, same);
      expect(key.hashCode, same.hashCode);
      expect(key.type, String);
      expect(key == differentId, isFalse);
      expect(key, isNot(equals(differentType)));
      expect(differentType, isNot(equals(key)));
      expect(key == supertype, isFalse);
      expect(supertype == key, isFalse);
      final values = {key: 1, differentId: 2, differentType: 3, supertype: 4};
      expect(values, hasLength(4));
      expect(values[same], 1);
    },
  );

  test(
    'capability observation distinguishes absent, disabled and unsupported',
    () {
      final supported = (
        key: const VfCapabilityKey<VfHttpClient>('http'),
        target: VfTarget.web,
        availability: VfCapabilityAvailability.available,
        providerId: 'vf.http',
      );
      final VfCapabilityObservation<VfHttpClient> observation = supported;
      expect(observation.availability.errorCode, isNull);
      expect(
        VfCapabilityAvailability.unsupported.errorCode!.code,
        'capability_unsupported',
      );
      expect(
        VfCapabilityAvailability.missing.errorCode!.code,
        'capability_missing',
      );
      expect(
        VfCapabilityAvailability.disabled.errorCode!.code,
        'capability_missing',
      );
      expect(
        VfProviderErrorCode.capabilityConflict.code,
        'capability_conflict',
      );
      expect(
        VfProviderErrorCode.providerReplacementIncomplete.code,
        'provider_replacement_incomplete',
      );
      expect(VfActivationKind.values, [
        VfActivationKind.value,
        VfActivationKind.lazy,
        VfActivationKind.lazyAsync,
      ]);
    },
  );

  test(
    'observations express unknown totals, attempts and present-null entries',
    () {
      const VfTransferProgress progress = (
        direction: VfTransferDirection.download,
        transferredBytes: 24,
        totalBytes: null,
        attempt: 2,
      );
      const VfHttpAttemptMetadata outcome = (
        attempt: 2,
        deliveryCertainty: VfHttpDeliveryCertainty.potentiallyDelivered,
      );
      expect(progress.totalBytes, isNull);
      expect(progress.attempt, outcome.attempt);

      const VfCacheObservation<String> stale = (
        status: VfCacheEntryStatus.stale,
        value: null,
      );
      const VfCacheObservation<String> miss = (
        status: VfCacheEntryStatus.miss,
        value: null,
      );
      expect(stale, isNot(miss));

      const VfStorageObservation<String> presentNull = (
        found: true,
        value: null,
      );
      const VfStorageObservation<String> absent = (found: false, value: null);
      expect(presentNull, isNot(absent));
    },
  );
}
