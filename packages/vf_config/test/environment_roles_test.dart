import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart' show VfFailure;

void main() {
  const validator = VfConfigValidator();

  test('uses explicit typed roles for renamed environments', () {
    final production = validator.validate(
      config('live', VfConfigValidator.parseEnvironmentRole('production')),
    );
    final development = validator.validate(
      config('local', VfConfigValidator.parseEnvironmentRole('development')),
    );

    expect(production.environmentRole, VfEnvironmentRole.production);
    expect(production.effectiveInspectionEnabled, isFalse);
    expect(production.effectiveMcpEnabled, isFalse);
    expect(development.environmentRole, VfEnvironmentRole.development);
    expect(development.effectiveInspectionEnabled, isTrue);
    expect(
      VfConfigValidator.parseEnvironmentRole('staging'),
      VfEnvironmentRole.staging,
    );
    expect(
      () => VfConfigValidator.parseEnvironmentRole('unknown-role'),
      throwsA(configFailure(VfConfigErrorCodes.invalidValue, 'role')),
    );
    expect(
      () => validator.validate(config('custom', null)),
      throwsA(
        configFailure(
          VfConfigErrorCodes.missingRequiredValue,
          'environments.custom.role',
        ),
      ),
    );
  });

  test(
    'roleless built-ins retain local defaults without inspection or MCP',
    () {
      for (final (name, role) in [
        (VfEnvironmentConfig.dev, VfEnvironmentRole.development),
        (VfEnvironmentConfig.staging, VfEnvironmentRole.staging),
        (VfEnvironmentConfig.prod, VfEnvironmentRole.production),
      ]) {
        final base = config(name, null);
        for (final inspectionEnabled in [null, true]) {
          final fixture = base.copyWith(
            environments: {
              name: base.activeEnvironment!.copyWith(
                inspectionEnabled: inspectionEnabled,
                mcpEnabled: role != VfEnvironmentRole.production,
              ),
            },
          );
          final resolved = validator.validate(fixture);
          expect(resolved.activeEnvironment.role, isNull);
          expect(resolved.environmentRole, role);
          expect(resolved.effectiveInspectionEnabled, isFalse, reason: name);
          expect(resolved.effectiveMcpEnabled, isFalse, reason: name);
        }
      }
    },
  );

  test('uses the canonical six-target vocabulary at the config boundary', () {
    final fixture = config('local', VfEnvironmentRole.development);
    expect(VfTarget.values.map((target) => target.id), [
      'android',
      'ios',
      'web',
      'macos',
      'windows',
      'linux',
    ]);
    expect(VfPlatformTarget.values, VfTarget.values);
    for (final target in VfTarget.values) {
      final identity = VfPlatformIdentity(
        target: target,
        applicationId: target == VfTarget.web
            ? null
            : 'com.example.config.local',
        webOrigin: target == VfTarget.web
            ? Uri.parse('https://app.example.test')
            : null,
      );
      final fixture = config(
        'local',
        VfEnvironmentRole.development,
        expectedIdentity: identity,
        actualIdentity: identity,
      );
      final resolved = validator.validate(
        fixture,
        targetId: target.id,
        runtimeTarget: target,
      );
      expect(resolved.target, target);
      expect(resolved.toRedactedSnapshot()['target'], target.id);
    }
    for (final targetId in ['macOS', ' android ', 'fuchsia', '']) {
      expect(
        () => validator.validate(fixture, targetId: targetId),
        throwsA(configFailure(VfConfigErrorCodes.invalidValue, 'targetId')),
      );
    }
    expect(
      () => validator.validate(
        fixture,
        targetId: 'linux',
        runtimeTarget: VfTarget.windows,
      ),
      throwsA(configFailure(VfConfigErrorCodes.identityMismatch, 'targetId')),
    );
  });

  test(
    'compares native and canonical identities before loading a source',
    () async {
      const expected = VfPlatformIdentity(
        target: VfPlatformTarget.android,
        applicationId: 'com.example.config.local',
        flavor: 'local',
      );
      final fixture = config(
        'local',
        VfEnvironmentRole.development,
        expectedIdentity: expected,
        actualIdentity: expected.copyWith(
          applicationId: 'com.example.config.live',
        ),
      );
      var sourceCalls = 0;
      await expectLater(
        validator.validateWithSource(
          fixture,
          targetId: 'android',
          runtimeTarget: VfTarget.android,
          source: (_) {
            sourceCalls++;
            return {};
          },
          allowedSourceValues: const {},
          timeout: const Duration(seconds: 1),
          failurePolicy: VfPublicConfigFailurePolicy.useLocalValues,
        ),
        throwsA(
          configFailure(
            VfConfigErrorCodes.identityMismatch,
            'platformIdentity.applicationId',
          ),
        ),
      );

      expect(sourceCalls, 0);

      final actualOnly = config(
        'local',
        VfEnvironmentRole.development,
        actualIdentity: expected,
      );
      expect(
        () => validator.validate(actualOnly, runtimeTarget: VfTarget.ios),
        throwsA(configFailure(VfConfigErrorCodes.identityMismatch, 'targetId')),
      );
      expect(validator.validate(actualOnly).target, VfTarget.android);

      const desktop = VfPlatformIdentity(
        target: VfTarget.macos,
        applicationId: 'com.example.config.local',
      );
      expect(
        () => validator.validate(
          config(
            'local',
            VfEnvironmentRole.development,
            expectedIdentity: desktop,
            actualIdentity: desktop.copyWith(
              applicationId: 'com.example.config.live',
            ),
          ),
          runtimeTarget: VfTarget.macos,
        ),
        throwsA(
          configFailure(
            VfConfigErrorCodes.identityMismatch,
            'platformIdentity.applicationId',
          ),
        ),
      );
    },
  );

  test('profile and release disable opted-in inspection', () {
    for (final role in VfEnvironmentRole.values) {
      final base = config('custom', role);
      final fixture = base.copyWith(
        environments: {
          'custom': base.activeEnvironment!.copyWith(
            inspectionEnabled: true,
            mcpEnabled: role != VfEnvironmentRole.production,
          ),
        },
      );
      expect(validator.validate(fixture).effectiveInspectionEnabled, isTrue);
      for (final mode in [VfBuildMode.profile, VfBuildMode.release]) {
        final resolved = validator.validate(fixture.copyWith(buildMode: mode));
        expect(resolved.effectiveInspectionEnabled, isFalse);
        expect(resolved.effectiveMcpEnabled, isFalse);
      }
    }
  });

  test('preserves namespace and Web origin isolation across roles', () {
    final local = config('local', VfEnvironmentRole.development);
    final live = config('live', VfEnvironmentRole.production);
    final localResolved = validator.validate(local);
    final liveResolved = validator.validate(live);
    expect(localResolved.effectiveNamespace, 'com.example.config.local');
    expect(liveResolved.effectiveNamespace, 'com.example.config.live');

    final identity = VfPlatformIdentity(
      target: VfPlatformTarget.web,
      webOrigin: Uri.parse('https://public.example.test:443'),
    );
    final collision = local.copyWith(
      environments: {
        'local': local.activeEnvironment!.copyWith(platformIdentity: identity),
        'live': live.activeEnvironment!.copyWith(
          platformIdentity: identity.copyWith(
            webOrigin: Uri.parse('https://public.example.test/path'),
          ),
        ),
      },
    );
    expect(
      () => validator.validate(collision, targetId: 'web'),
      throwsA(
        configFailure(
          VfConfigErrorCodes.duplicatePlatformIdentity,
          'environments.live.platformIdentity',
        ),
      ),
    );
  });

  test('merges typed public values with project overrides last', () async {
    final fixture = config(
      'local',
      VfEnvironmentRole.development,
      defaults: const {'flag': false, 'timeoutMs': 5000, 'retries': 0},
      values: const {'flag': true, 'timeoutMs': 7000, 'retries': 1},
      overrides: const {'timeoutMs': 9000, 'projectNote': 'project-value'},
    );
    final fromSource = <String, Object?>{
      'retries': 2,
      'timeoutMs': 8000,
      'message': 'source-value',
    };
    final resolved = await validator.validateWithSource(
      fixture,
      source: (_) async => fromSource,
      allowedSourceValues: const {
        'retries': VfPublicConfigValueType.integer,
        'timeoutMs': VfPublicConfigValueType.integer,
        'message': VfPublicConfigValueType.string,
      },
      timeout: const Duration(seconds: 1),
      failurePolicy: VfPublicConfigFailurePolicy.failStartup,
    );

    fromSource['message'] = 'mutated later';
    expect(resolved.value<bool>('flag'), isTrue);
    expect(resolved.value<int>('timeoutMs'), 9000);
    expect(resolved.value<int>('retries'), 2);
    expect(resolved.value<String>('message'), 'source-value');
    expect(resolved.value<String>('absent'), isNull);
    expect(() => resolved.effectiveValues.clear(), throwsUnsupportedError);
    expect(
      () => resolved.value<String>('timeoutMs'),
      throwsA(
        configFailure(VfConfigErrorCodes.invalidValue, 'effectiveValues'),
      ),
    );
    final snapshot = resolved.toRedactedSnapshot();
    expect(snapshot['apiOrigin'], 'https://api.example.test');
    expect(snapshot['environmentRole'], 'development');
    for (final hidden in ['source-value', 'project-value', 'fixture-secret']) {
      expect(snapshot.toString(), isNot(contains(hidden)));
    }
  });

  test(
    'rejects unknown, malformed and oversized source values before merging',
    () async {
      final fixture = config(
        'local',
        VfEnvironmentRole.development,
        overrides: const {'flag': true},
      );

      for (final values in [
        {'private-unknown-key': 'private-payload'},
        <Object?, Object?>{42: 'private-payload'}.cast<String, Object?>(),
        {'flag': 'private-payload'},
        {'flag': null},
        {'note': 'x' * 4097},
        {'ratio': double.nan},
        {
          'note': ['nested'],
        },
        {for (var index = 0; index < 65; index++) 'key$index': index},
      ]) {
        await expectLater(
          validator.validateWithSource(
            fixture,
            source: (_) => values,
            allowedSourceValues: const {
              'flag': VfPublicConfigValueType.boolean,
              'note': VfPublicConfigValueType.string,
              'ratio': VfPublicConfigValueType.number,
            },
            timeout: const Duration(seconds: 1),
            failurePolicy: VfPublicConfigFailurePolicy.useLocalValues,
          ),
          throwsA(
            configFailure(
              VfConfigErrorCodes.invalidValue,
              'publicConfigSource',
            ),
          ),
        );
      }
    },
  );

  test('rejects invalid source options before invoking the source', () async {
    final fixture = config('local', VfEnvironmentRole.development);
    var calls = 0;
    for (final (timeout, keys) in [
      (Duration.zero, <String, VfPublicConfigValueType>{}),
      (const Duration(seconds: 1), {'k' * 129: VfPublicConfigValueType.string}),
    ]) {
      await expectLater(
        validator.validateWithSource(
          fixture,
          source: (_) {
            calls++;
            return {};
          },
          allowedSourceValues: keys,
          timeout: timeout,
          failurePolicy: VfPublicConfigFailurePolicy.useLocalValues,
        ),
        throwsA(
          configFailure(VfConfigErrorCodes.invalidValue, 'publicConfigSource'),
        ),
      );
    }
    expect(calls, 0);
  });

  test(
    'concurrent sources retain their own validated runtime configuration',
    () async {
      final localDelivery = Completer<Map<String, Object?>>();
      final liveDelivery = Completer<Map<String, Object?>>();
      final local = validator.validateWithSource(
        config('local', VfEnvironmentRole.development),
        runtimeTarget: VfTarget.linux,
        source: (_) => localDelivery.future,
        allowedSourceValues: const {'label': VfPublicConfigValueType.string},
        timeout: const Duration(seconds: 1),
        failurePolicy: VfPublicConfigFailurePolicy.failStartup,
      );
      final live = validator.validateWithSource(
        config('live', VfEnvironmentRole.production),
        runtimeTarget: VfTarget.macos,
        source: (_) => liveDelivery.future,
        allowedSourceValues: const {'label': VfPublicConfigValueType.string},
        timeout: const Duration(seconds: 1),
        failurePolicy: VfPublicConfigFailurePolicy.failStartup,
      );

      liveDelivery.complete({'label': 'live'});
      final liveValues = await live;
      localDelivery.complete({'label': 'local'});
      final localValues = await local;
      expect(liveValues.value<String>('label'), 'live');
      expect(localValues.value<String>('label'), 'local');
      expect(liveValues.environmentRole, VfEnvironmentRole.production);
      expect(localValues.environmentRole, VfEnvironmentRole.development);
      expect(liveValues.target, VfTarget.macos);
      expect(localValues.target, VfTarget.linux);
    },
  );

  test('source deadline cancels the call and fences its late result', () async {
    final fixture = config(
      'local',
      VfEnvironmentRole.development,
      defaults: const {'flag': false},
    );
    final delivery = Completer<Map<String, Object?>>();
    final cancellation = Completer<void>();
    final resolved = await validator.validateWithSource(
      fixture,
      source: (signal) {
        unawaited(signal.cancelled.then((_) => cancellation.complete()));
        return delivery.future;
      },
      allowedSourceValues: const {'flag': VfPublicConfigValueType.boolean},
      timeout: const Duration(milliseconds: 10),
      failurePolicy: VfPublicConfigFailurePolicy.useLocalValues,
    );

    await cancellation.future;
    delivery.complete({'flag': true});
    expect(resolved.value<bool>('flag'), isFalse);
    await expectLater(
      validator.validateWithSource(
        fixture,
        source: (_) => Completer<Map<String, Object?>>().future,
        allowedSourceValues: const {},
        timeout: const Duration(milliseconds: 10),
        failurePolicy: VfPublicConfigFailurePolicy.failStartup,
      ),
      throwsA(
        configFailure(
          VfConfigValidator.sourceTimeoutCode,
          'publicConfigSource',
        ),
      ),
    );
  });

  test(
    'applies the selected failure policy without leaking source errors',
    () async {
      final fixture = config('local', VfEnvironmentRole.development);
      final fallback = await validator.validateWithSource(
        fixture,
        source: (_) async => throw StateError('private-provider-error'),
        allowedSourceValues: const {},
        timeout: const Duration(seconds: 1),
        failurePolicy: VfPublicConfigFailurePolicy.useLocalValues,
      );
      expect(fallback.environmentRole, VfEnvironmentRole.development);

      await expectLater(
        validator.validateWithSource(
          fixture,
          source: (_) => throw StateError('private-provider-error'),
          allowedSourceValues: const {},
          timeout: const Duration(seconds: 1),
          failurePolicy: VfPublicConfigFailurePolicy.failStartup,
        ),
        throwsA(
          configFailure(
            VfConfigValidator.sourceFailedCode,
            'publicConfigSource',
          ),
        ),
      );
    },
  );
}

VfAppConfig config(
  String name,
  VfEnvironmentRole? role, {
  Map<String, Object?> defaults = const {},
  Map<String, Object?> values = const {},
  Map<String, Object?> overrides = const {},
  VfPlatformIdentity? expectedIdentity,
  VfPlatformIdentity? actualIdentity,
}) => VfAppConfig(
  appId: 'com.example.config',
  selectedEnvironment: name,
  defaults: defaults,
  overrides: overrides,
  environments: {
    name: VfEnvironmentConfig(
      name: name,
      role: role,
      apiBaseUrl: Uri.parse('https://api.example.test/v1?key=fixture-secret'),
      platformIdentity: expectedIdentity,
      values: values,
    ),
  },
  actualPlatformIdentity: actualIdentity,
);

Matcher configFailure(String code, String field) => isA<VfFailure>()
    .having((error) => error.code, 'error code', code)
    .having((error) => error.context['field'], 'field', field)
    .having(
      (error) => '${error.message} ${error.context}',
      'redacted failure',
      isNot(contains('private-')),
    );
