import 'package:test/test.dart';
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart';

void main() {
  const validator = VfConfigValidator();

  VfAppConfig validConfig({
    int schemaVersion = vfConfigSchemaVersion,
    String appId = 'com.example.demo',
    String selectedEnvironment = VfEnvironmentConfig.dev,
    VfBuildMode buildMode = VfBuildMode.debug,
    VfPlatformIdentity? actualPlatformIdentity,
    Map<String, Object?> defaults = const {
      'featureFlag': false,
      'timeoutMs': 5000,
    },
    Map<String, Object?> overrides = const {},
    Map<String, VfEnvironmentConfig>? environments,
  }) {
    return VfAppConfig(
      schemaVersion: schemaVersion,
      appId: appId,
      selectedEnvironment: selectedEnvironment,
      buildMode: buildMode,
      actualPlatformIdentity: actualPlatformIdentity,
      defaults: defaults,
      overrides: overrides,
      environments:
          environments ??
          {
            VfEnvironmentConfig.dev: VfEnvironmentConfig(
              name: VfEnvironmentConfig.dev,
              role: VfEnvironmentRole.development,
              apiBaseUrl: Uri.parse('https://dev-api.example.com'),
              storageNamespace: 'com.example.demo.dev',
              mcpEnabled: true,
              platformIdentity: const VfPlatformIdentity(
                target: VfPlatformTarget.android,
                applicationId: 'com.example.demo.dev',
                displayName: 'Demo DEV',
                flavor: 'dev',
              ),
              values: const {'featureFlag': true, 'logLevel': 'debug'},
            ),
            VfEnvironmentConfig.staging: VfEnvironmentConfig(
              name: VfEnvironmentConfig.staging,
              role: VfEnvironmentRole.staging,
              apiBaseUrl: Uri.parse('https://staging-api.example.com'),
              storageNamespace: 'com.example.demo.staging',
              mcpEnabled: true,
              platformIdentity: const VfPlatformIdentity(
                target: VfPlatformTarget.android,
                applicationId: 'com.example.demo.staging',
                displayName: 'Demo STG',
                flavor: 'staging',
              ),
              values: const {'logLevel': 'info'},
            ),
            VfEnvironmentConfig.prod: VfEnvironmentConfig(
              name: VfEnvironmentConfig.prod,
              role: VfEnvironmentRole.production,
              apiBaseUrl: Uri.parse('https://api.example.com'),
              storageNamespace: 'com.example.demo.prod',
              platformIdentity: const VfPlatformIdentity(
                target: VfPlatformTarget.android,
                applicationId: 'com.example.demo',
                displayName: 'Demo',
                flavor: 'prod',
              ),
              values: const {'logLevel': 'warning'},
            ),
          },
    );
  }

  group('safeUriOrigin', () {
    test('formats IPv6 hosts as lowercase bracketed addresses', () {
      for (final (source, origin) in [
        (
          'http://[0:0:0:0:0:FFFF:127.0.0.1]:54916/',
          'http://[::ffff:7f00:1]:54916',
        ),
        (
          'https://[2001:0DB8:0:0:0001:0:0:1]:443/path',
          'https://[2001:db8::1:0:0:1]',
        ),
        ('http://[2001:db8:0:0:1:0:0:0]:80', 'http://[2001:db8:0:0:1::]'),
        (
          'https://[2001:DB8:0:1:2:3:4:5]:8443',
          'https://[2001:db8:0:1:2:3:4:5]:8443',
        ),
        ('http://[0:0:0:0:0:0:0:1]', 'http://[::1]'),
        ('http://[0:0:0:0:0:0:0:0]', 'http://[::]'),
      ]) {
        expect(safeUriOrigin(Uri.parse(source)), origin, reason: source);
      }
    });

    test('keeps DNS and IPv4 origin and default port behavior', () {
      expect(
        safeUriOrigin(Uri.parse('HTTPS://EXAMPLE.COM:443/path?key=value')),
        'https://example.com',
      );
      expect(
        safeUriOrigin(Uri.parse('http://127.0.0.1:80')),
        'http://127.0.0.1',
      );
      expect(
        safeUriOrigin(Uri.parse('http://127.0.0.1:5174')),
        'http://127.0.0.1:5174',
      );
    });

    test('rejects unsupported origins and scoped IPv6 literals', () {
      for (final source in [
        'ftp://[::1]/',
        'http:/missing-host',
        'http://[fe80::1%25en0]:5174',
        'http://[v1.addr]:5174',
      ]) {
        expect(safeUriOrigin(Uri.parse(source)), isNull, reason: source);
      }
    });

    test(
      'diagnostics only expose the canonical origin of a credential URI',
      () {
        final identity = VfPlatformIdentity(
          target: VfTarget.web,
          webOrigin: Uri.parse(
            'https://fixture-user:fixture-password@[0:0:0:0:0:ffff:127.0.0.1]:8443'
            '/private-path?private-query=yes#private-fragment',
          ),
        );
        expect(identity.toSafeMap(), {
          'target': 'web',
          'webOrigin': 'https://[::ffff:7f00:1]:8443',
        });
        expect(
          identity.toString(),
          allOf(
            contains('https://[::ffff:7f00:1]:8443'),
            isNot(contains('fixture-user')),
            isNot(contains('fixture-password')),
            isNot(contains('private-')),
          ),
        );
      },
    );
  });

  group('VfConfigValidator', () {
    const configuredMappedOrigin = 'http://[::ffff:127.0.0.1]:54916';
    const browserMappedOrigin = 'http://[::ffff:7f00:1]:54916';

    VfAppConfig webConfig(String observedOrigin) => validConfig(
      environments: {
        VfEnvironmentConfig.dev: VfEnvironmentConfig(
          name: VfEnvironmentConfig.dev,
          role: VfEnvironmentRole.development,
          apiBaseUrl: Uri.parse('https://dev-api.example.com'),
          platformIdentity: VfPlatformIdentity(
            target: VfTarget.web,
            webOrigin: Uri.parse(configuredMappedOrigin),
          ),
        ),
      },
      actualPlatformIdentity: VfPlatformIdentity(
        target: VfTarget.web,
        webOrigin: Uri.parse(observedOrigin),
      ),
    );

    test('accepts the Chrome spelling of a configured mapped IPv6 origin', () {
      final validated = validator.validate(
        webConfig(browserMappedOrigin),
        runtimeTarget: VfTarget.web,
      );
      expect(validated.target, VfTarget.web);
      expect(
        validated.activeEnvironment.platformIdentity?.canonicalId,
        browserMappedOrigin,
      );
    });

    test('rejects Web origin differences in address, scheme, or port', () {
      for (final observedOrigin in [
        'http://[::ffff:7f00:2]:54916',
        'http://127.0.0.1:54916',
        'https://[::ffff:7f00:1]:54916',
        'http://[::ffff:7f00:1]:54917',
      ]) {
        expect(
          () => validator.validate(
            webConfig(observedOrigin),
            runtimeTarget: VfTarget.web,
          ),
          throwsA(
            isA<VfFailure>()
                .having(
                  (error) => error.code,
                  'code',
                  VfConfigErrorCodes.identityMismatch,
                )
                .having(
                  (error) => error.context['field'],
                  'field',
                  'platformIdentity.webOrigin',
                )
                .having(
                  (error) => error.context['expected'],
                  'expected',
                  browserMappedOrigin,
                )
                .having(
                  (error) => error.context['actual'],
                  'actual',
                  observedOrigin,
                ),
          ),
          reason: observedOrigin,
        );
      }
    });

    test(
      'detects equivalent IPv6 origins declared for separate environments',
      () {
        final mapped = webConfig(browserMappedOrigin);
        final dev = mapped.environments[VfEnvironmentConfig.dev]!;
        final duplicate = validConfig(
          environments: {
            VfEnvironmentConfig.dev: dev,
            VfEnvironmentConfig.staging: dev.copyWith(
              name: VfEnvironmentConfig.staging,
              role: VfEnvironmentRole.staging,
              platformIdentity: mapped.actualPlatformIdentity,
            ),
          },
        );

        expect(
          () => validator.validate(duplicate),
          throwsA(
            isA<VfFailure>().having(
              (error) => error.code,
              'code',
              VfConfigErrorCodes.duplicatePlatformIdentity,
            ),
          ),
        );
      },
    );

    test('built-in production cannot be reclassified to enable MCP', () {
      final config = validConfig(
        selectedEnvironment: 'prod',
        environments: {
          'prod': VfEnvironmentConfig(
            name: 'prod',
            role: VfEnvironmentRole.development,
            mcpEnabled: true,
            apiBaseUrl: Uri.parse('https://api.example.com'),
          ),
        },
      );

      expect(
        () => validator.validate(config),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            VfConfigErrorCodes.policyViolation,
          ),
        ),
      );
    });

    test('validated public values are a deep immutable snapshot', () {
      final features = <Object?>[
        <String, Object?>{'enabled': true},
      ];
      final config = validConfig(overrides: {'features': features});
      final effective = validator.validate(config).effectiveValues;

      (features.first as Map<String, Object?>)['enabled'] = false;
      features.add('new');
      expect(effective['features'], [
        {'enabled': true},
      ]);
      expect(
        () => (effective['features']! as List<Object?>).clear(),
        throwsUnsupportedError,
      );
    });
    test('validates typed config and applies defaults < environment < overrides precedence', () {
      final config = validConfig(
        actualPlatformIdentity: const VfPlatformIdentity(
          target: VfPlatformTarget.android,
          applicationId: 'com.example.demo.dev',
          displayName: 'Demo DEV',
          flavor: 'dev',
        ),
        defaults: const {
          'timeoutMs': 5000,
          'featureFlag': false,
          'logLevel': 'error',
        },
        overrides: const {'timeoutMs': 1500, 'overrideOnly': 'active'},
      );

      final validated = validator.validate(config);

      expect(validated.activeEnvironment.name, VfEnvironmentConfig.dev);
      expect(validated.environmentRole, VfEnvironmentRole.development);
      expect(validated.apiBaseUrl, Uri.parse('https://dev-api.example.com'));
      expect(validated.effectiveNamespace, 'com.example.demo.dev');
      expect(validated.effectiveInspectionEnabled, isTrue);
      expect(validated.effectiveMcpEnabled, isTrue);
      expect(validated.effectiveValues, {
        'timeoutMs': 1500,
        'featureFlag': true,
        'logLevel': 'debug',
        'overrideOnly': 'active',
      });
    });

    test('normalizes selectedEnvironment consistently for lookup, precedence, and isolation', () {
      final config = validConfig(
        selectedEnvironment: '  dev  ',
        defaults: const {'timeoutMs': 5000},
        overrides: const {'overrideKey': 'ok'},
      );

      final validated = validator.validate(config);

      expect(config.normalizedSelectedEnvironment, 'dev');
      expect(validated.activeEnvironment.name, 'dev');
      expect(validated.effectiveNamespace, 'com.example.demo.dev');
      expect(validated.effectiveValues['featureFlag'], isTrue);
      expect(validated.effectiveValues['overrideKey'], 'ok');
      expect(validated.toRedactedSnapshot()['selectedEnvironment'], 'dev');
    });

    test('rejects unsupported schema version with VfFailure', () {
      final config = validConfig(schemaVersion: 99);

      expect(
        () => validator.validate(config),
        throwsA(
          isA<VfFailure>()
              .having(
                (f) => f.code,
                'code',
                VfConfigErrorCodes.unsupportedSchemaVersion,
              )
              .having((f) => f.context['field'], 'field', 'schemaVersion'),
        ),
      );
    });

    test('rejects missing appId and unknown selectedEnvironment', () {
      expect(
        () => validator.validate(validConfig(appId: '   ')),
        throwsA(
          isA<VfFailure>()
              .having(
                (f) => f.code,
                'code',
                VfConfigErrorCodes.missingRequiredValue,
              )
              .having((f) => f.context['field'], 'field', 'appId'),
        ),
      );

      expect(
        () => validator.validate(validConfig(selectedEnvironment: 'qa')),
        throwsA(
          isA<VfFailure>()
              .having(
                (f) => f.code,
                'code',
                VfConfigErrorCodes.unknownEnvironment,
              )
              .having(
                (f) => f.context['field'],
                'field',
                'selectedEnvironment',
              ),
        ),
      );
    });

    test('fails closed for custom environment name without explicit role', () {
      final customNoRole = validConfig(
        selectedEnvironment: 'live',
        environments: {
          'live': VfEnvironmentConfig(
            name: 'live',
            apiBaseUrl: Uri.parse('https://live.example.com'),
            storageNamespace: 'com.example.demo.live',
          ),
        },
      );

      expect(
        () => validator.validate(customNoRole),
        throwsA(
          isA<VfFailure>()
              .having(
                (f) => f.code,
                'code',
                VfConfigErrorCodes.missingRequiredValue,
              )
              .having(
                (f) => f.context['field'],
                'field',
                'environments.live.role',
              ),
        ),
      );
    });

    test('rejects mismatched environment map key and env.name', () {
      final mismatched = validConfig(
        selectedEnvironment: 'dev',
        environments: {
          'dev': VfEnvironmentConfig(
            name: 'staging',
            apiBaseUrl: Uri.parse('https://dev-api.example.com'),
            storageNamespace: 'com.example.demo.dev',
          ),
        },
      );

      expect(
        () => validator.validate(mismatched),
        throwsA(
          isA<VfFailure>()
              .having((f) => f.code, 'code', VfConfigErrorCodes.invalidValue)
              .having(
                (f) => f.context['field'],
                'field',
                'environments.dev.name',
              ),
        ),
      );
    });

    test('enforces production role policy for renamed production and staging environments across build modes', () {
      // Renamed production ('live') with MCP enabled must fail validation.
      final renamedProdMcp = validConfig(
        selectedEnvironment: 'live',
        environments: {
          'live': VfEnvironmentConfig(
            name: 'live',
            role: VfEnvironmentRole.production,
            apiBaseUrl: Uri.parse('https://live-api.example.com'),
            storageNamespace: 'com.example.demo.live',
            mcpEnabled: true,
          ),
        },
      );
      expect(
        () => validator.validate(renamedProdMcp),
        throwsA(
          isA<VfFailure>().having(
            (f) => f.code,
            'code',
            VfConfigErrorCodes.policyViolation,
          ),
        ),
      );

      // Renamed production ('live') defaults debug inspection to false,
      // but preserves explicit debug opt-in while keeping MCP disabled.
      final renamedProdDefault = validator.validate(
        validConfig(
          selectedEnvironment: 'live',
          buildMode: VfBuildMode.debug,
          environments: {
            'live': VfEnvironmentConfig(
              name: 'live',
              role: VfEnvironmentRole.production,
              apiBaseUrl: Uri.parse('https://live-api.example.com'),
              storageNamespace: 'com.example.demo.live',
            ),
          },
        ),
      );
      expect(renamedProdDefault.environmentRole, VfEnvironmentRole.production);
      expect(renamedProdDefault.effectiveInspectionEnabled, isFalse);
      expect(renamedProdDefault.effectiveMcpEnabled, isFalse);

      final renamedProdOptInDebug = validator.validate(
        validConfig(
          selectedEnvironment: 'live',
          buildMode: VfBuildMode.debug,
          environments: {
            'live': VfEnvironmentConfig(
              name: 'live',
              role: VfEnvironmentRole.production,
              apiBaseUrl: Uri.parse('https://live-api.example.com'),
              storageNamespace: 'com.example.demo.live',
              inspectionEnabled: true,
            ),
          },
        ),
      );
      expect(renamedProdOptInDebug.effectiveInspectionEnabled, isTrue);
      expect(renamedProdOptInDebug.effectiveMcpEnabled, isFalse);

      // Profile and release modes disable inspection and MCP even for renamed staging.
      for (final mode in [VfBuildMode.profile, VfBuildMode.release]) {
        final renamedStaging = validator.validate(
          validConfig(
            selectedEnvironment: 'preprod',
            buildMode: mode,
            environments: {
              'preprod': VfEnvironmentConfig(
                name: 'preprod',
                role: VfEnvironmentRole.staging,
                apiBaseUrl: Uri.parse('https://preprod-api.example.com'),
                storageNamespace: 'com.example.demo.preprod',
                inspectionEnabled: true,
                mcpEnabled: true,
              ),
            },
          ),
        );
        expect(renamedStaging.environmentRole, VfEnvironmentRole.staging);
        expect(renamedStaging.effectiveInspectionEnabled, isFalse);
        expect(renamedStaging.effectiveMcpEnabled, isFalse);
      }
    });

    test(
      'rejects missing or invalid apiBaseUrl including embedded credentials',
      () {
        final missingUrl = validConfig(
          environments: {
            VfEnvironmentConfig.dev: const VfEnvironmentConfig(
              name: VfEnvironmentConfig.dev,
              storageNamespace: 'com.example.demo.dev',
            ),
          },
        );

        expect(
          () => validator.validate(missingUrl),
          throwsA(
            isA<VfFailure>()
                .having(
                  (f) => f.code,
                  'code',
                  VfConfigErrorCodes.missingRequiredValue,
                )
                .having(
                  (f) => f.context['field'],
                  'field',
                  'environments.dev.apiBaseUrl',
                ),
          ),
        );

        final credentialUrl = validConfig(
          environments: {
            VfEnvironmentConfig.dev: VfEnvironmentConfig(
              name: VfEnvironmentConfig.dev,
              apiBaseUrl: Uri.parse('https://user:supersecret@dev.example.com'),
              storageNamespace: 'com.example.demo.dev',
            ),
          },
        );

        expect(
          () => validator.validate(credentialUrl),
          throwsA(
            isA<VfFailure>()
                .having((f) => f.code, 'code', VfConfigErrorCodes.invalidValue)
                .having(
                  (f) => f.message.contains('supersecret'),
                  'no secret leak',
                  isFalse,
                ),
          ),
        );
      },
    );

    test('detects app/environment namespace conflicts', () {
      final colliding = validConfig(
        environments: {
          VfEnvironmentConfig.dev: VfEnvironmentConfig(
            name: VfEnvironmentConfig.dev,
            apiBaseUrl: Uri.parse('https://dev-api.example.com'),
            storageNamespace: 'shared.namespace',
          ),
          VfEnvironmentConfig.staging: VfEnvironmentConfig(
            name: VfEnvironmentConfig.staging,
            apiBaseUrl: Uri.parse('https://staging-api.example.com'),
            storageNamespace: 'shared.namespace',
          ),
        },
      );

      expect(
        () => validator.validate(colliding),
        throwsA(
          isA<VfFailure>()
              .having(
                (f) => f.code,
                'code',
                VfConfigErrorCodes.namespaceConflict,
              )
              .having(
                (f) => f.context['namespace'],
                'namespace',
                'shared.namespace',
              ),
        ),
      );
    });

    test('detects duplicate native applicationId and Web origin across environments', () {
      final duplicateMobile = validConfig(
        environments: {
          VfEnvironmentConfig.dev: VfEnvironmentConfig(
            name: VfEnvironmentConfig.dev,
            apiBaseUrl: Uri.parse('https://dev-api.example.com'),
            storageNamespace: 'com.example.demo.dev',
            platformIdentity: const VfPlatformIdentity(
              target: VfPlatformTarget.ios,
              applicationId: 'com.example.demo',
              flavor: 'dev',
            ),
          ),
          VfEnvironmentConfig.prod: VfEnvironmentConfig(
            name: VfEnvironmentConfig.prod,
            apiBaseUrl: Uri.parse('https://api.example.com'),
            storageNamespace: 'com.example.demo.prod',
            platformIdentity: const VfPlatformIdentity(
              target: VfPlatformTarget.ios,
              applicationId: 'com.example.demo',
              flavor: 'prod',
            ),
          ),
        },
      );

      expect(
        () => validator.validate(duplicateMobile),
        throwsA(
          isA<VfFailure>().having(
            (f) => f.code,
            'code',
            VfConfigErrorCodes.duplicatePlatformIdentity,
          ),
        ),
      );

      final duplicateWeb = validConfig(
        environments: {
          VfEnvironmentConfig.dev: VfEnvironmentConfig(
            name: VfEnvironmentConfig.dev,
            apiBaseUrl: Uri.parse('https://dev-api.example.com'),
            storageNamespace: 'com.example.demo.dev',
            platformIdentity: VfPlatformIdentity(
              target: VfPlatformTarget.web,
              webOrigin: Uri.parse('https://app.example.com'),
            ),
          ),
          VfEnvironmentConfig.prod: VfEnvironmentConfig(
            name: VfEnvironmentConfig.prod,
            apiBaseUrl: Uri.parse('https://api.example.com'),
            storageNamespace: 'com.example.demo.prod',
            platformIdentity: VfPlatformIdentity(
              target: VfPlatformTarget.web,
              webOrigin: Uri.parse('https://app.example.com'),
            ),
          ),
        },
      );

      expect(
        () => validator.validate(duplicateWeb),
        throwsA(
          isA<VfFailure>().having(
            (f) => f.code,
            'code',
            VfConfigErrorCodes.duplicatePlatformIdentity,
          ),
        ),
      );
    });

    test(
      'detects selected versus actual native flavor and applicationId mismatch',
      () {
        final mismatchedFlavor = validConfig(
          selectedEnvironment: VfEnvironmentConfig.dev,
          actualPlatformIdentity: const VfPlatformIdentity(
            target: VfPlatformTarget.android,
            applicationId: 'com.example.demo.dev',
            flavor: 'prod',
          ),
        );

        expect(
          () => validator.validate(mismatchedFlavor),
          throwsA(
            isA<VfFailure>()
                .having(
                  (f) => f.code,
                  'code',
                  VfConfigErrorCodes.identityMismatch,
                )
                .having(
                  (f) => f.context['field'],
                  'field',
                  'platformIdentity.flavor',
                ),
          ),
        );

        final mismatchedAppId = validConfig(
          selectedEnvironment: VfEnvironmentConfig.dev,
          actualPlatformIdentity: const VfPlatformIdentity(
            target: VfPlatformTarget.android,
            applicationId: 'com.example.demo',
            flavor: 'dev',
          ),
        );

        expect(
          () => validator.validate(mismatchedAppId),
          throwsA(
            isA<VfFailure>()
                .having(
                  (f) => f.code,
                  'code',
                  VfConfigErrorCodes.identityMismatch,
                )
                .having(
                  (f) => f.context['field'],
                  'field',
                  'platformIdentity.applicationId',
                ),
          ),
        );
      },
    );

    test('exposes known safe metadata only in diagnostic snapshots, omitting arbitrary values and URL secrets', () {
      final config = validConfig(
        environments: {
          VfEnvironmentConfig.dev: VfEnvironmentConfig(
            name: VfEnvironmentConfig.dev,
            apiBaseUrl: Uri.parse(
              'https://dev-api.example.com:8443/v1/secret-path?api_key=abc#frag',
            ),
            storageNamespace: 'com.example.demo.dev',
            platformIdentity: const VfPlatformIdentity(
              target: VfPlatformTarget.android,
              applicationId: 'com.example.demo.dev',
              displayName: 'Demo DEV',
              flavor: 'dev',
            ),
          ),
        },
        defaults: const {'apiKey': 'top-secret-default'},
        overrides: const {'authToken': 'bearer-xyz-123'},
      );

      final validated = validator.validate(config);
      final snapshot = validated.toRedactedSnapshot();

      expect(snapshot['apiOrigin'], 'https://dev-api.example.com:8443');
      expect(snapshot.containsKey('effectiveValues'), isFalse);
      expect(snapshot.containsKey('apiBaseUrl'), isFalse);
      expect(snapshot.toString().contains('secret-path'), isFalse);
      expect(snapshot.toString().contains('api_key=abc'), isFalse);
      expect(snapshot.toString().contains('frag'), isFalse);
      expect(snapshot.toString().contains('top-secret-default'), isFalse);
      expect(snapshot.toString().contains('bearer-xyz-123'), isFalse);
      expect(() => snapshot['injected'] = true, throwsUnsupportedError);
    });
  });
}
