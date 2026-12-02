import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_cli/src/project/managed_environment_manifest.dart';
import 'package:vf_contracts/vf_contracts.dart';

final _legacy = EnvironmentManifest.defaults(projectName: 'sample_app');

String get _legacyYaml => _legacy.renderVfYaml();

String get _webOnlyYaml => _legacyYaml
    .replaceFirst('    - android\n    - ios\n', '')
    .replaceAll(
      RegExp(
        r'^    (flavor|ios_scheme|android_application_id|ios_bundle_id): .*\n',
        multiLine: true,
      ),
      '',
    );

ManagedEnvironmentManifest _parseWeb() =>
    ManagedEnvironmentManifest.parse(_webOnlyYaml);

Matcher _invalid(String field) => isA<FormatException>().having(
  (error) => error.message,
  'message',
  contains(field),
);

void main() {
  test('preserves generated v1 YAML and infers legacy roles and default', () {
    final project = ManagedEnvironmentManifest.parse(_legacyYaml);

    expect(project.manifest.defaultEnvironment, 'dev');
    expect(project.manifest.platforms, ['android', 'ios', 'web']);
    expect(
      project.manifest.environments.map((entry) => entry.resolvedRole),
      EnvironmentRole.values,
    );
    expect(project.manifest.renderVfYaml(), _legacyYaml);
    expect(_legacyYaml, isNot(contains('default_environment')));
    expect(_legacyYaml, isNot(contains('role:')));
    expect(project.manifest.renderEnvExample(), _legacy.renderEnvExample());
    expect(
      project.manifest.renderEnvFile(project.manifest.environmentByName('dev')),
      _legacy.renderEnvFile(_legacy.environmentByName('dev')),
    );

    final range = project.sourceRange('dev', 'web_port')!;
    expect(_legacyYaml.substring(range.start, range.end), '5171');
    final keyRange = project.sourceKeyRange('dev', 'web_port')!;
    expect(_legacyYaml.substring(keyRange.start, keyRange.end), 'web_port');
    expect(project.sourceRange(null, 'default_environment'), isNull);
  });

  test('clones public values and derives distinct target-aware identity', () {
    final project = _parseWeb();
    final added = project.add('qa-west', from: 'staging');
    final qa = added.manifest.environmentByName('qa-west');

    expect(qa.resolvedRole, EnvironmentRole.development);
    expect(qa.apiUrl, _legacy.environmentByName('staging').apiUrl);
    expect(qa.logLevel, 'info');
    expect(qa.envFile, 'config/.env.qa-west');
    expect(qa.displayName, 'Sample App QA-WEST');
    expect(qa.storageNamespace, 'sample_app_qa-west');
    expect(qa.webOrigin, 'https://qa-west.example.com');
    expect(qa.webLoopbackHost, '::ffff:127.0.0.1');
    expect(qa.webPort, 5174);
    expect(project.manifest.environments, hasLength(3));
    expect(added.manifest.environments, hasLength(4));
    expect(added.verificationFor('qa-west').targets.keys, [VfTarget.web]);
    expect(added.verificationFor('qa-west').targets[VfTarget.web], {
      'web_origin': 'https://qa-west.example.com',
      'web_hostname': '::ffff:127.0.0.1',
      'web_port': 5174,
    });
    expect(
      added.manifest.renderEnvironmentsYaml(),
      contains('    role: development\n'),
    );
    expect(added.manifest.renderEnvironmentsYaml(), isNot(contains('flavor:')));
    expect(
      ManagedEnvironmentManifest.parse(added.manifest.renderVfYaml()).manifest
          .environmentByName('qa-west')
          .toPublicEnvMap(),
      qa.toPublicEnvMap(),
    );
  });

  test('roles are canonical and independent of custom names', () {
    final added = _parseWeb().add('production', from: 'dev');
    expect(
      added.manifest.environmentByName('production').resolvedRole,
      EnvironmentRole.development,
    );

    final release = _parseWeb().add(
      'canary',
      from: 'dev',
      role: EnvironmentRole.production,
    );
    final env = release.manifest.environmentByName('canary');
    expect(env.resolvedRole, EnvironmentRole.production);
    expect(env.mcpEnabled, isFalse);
    expect(env.debugInspectionEnabled, isFalse);
    expect(
      () => release.set('canary', 'mcp_enabled', true),
      throwsA(_invalid('environments.canary.mcp_enabled')),
    );
    expect(
      () => _parseWeb().set('dev', 'role', 'staging'),
      throwsA(_invalid('environments.dev.role')),
    );
  });

  test('validates native source facts when targets are declared', () {
    final added = ManagedEnvironmentManifest.parse(_legacyYaml).add(
      'qa-west',
      values: {'display_name': 'QA West', 'ios_scheme': 'qa-west'},
    );
    final qa = added.manifest.environmentByName('qa-west');

    expect(qa.flavor, 'qa_west');
    expect(qa.iosScheme, 'qa-west');
    expect(qa.androidApplicationId, 'com.example.sample_app.qa_west');
    expect(qa.iosBundleId, 'com.example.sampleApp.qa-west');
    expect(
      added.verificationFor('qa-west').targets.keys,
      VfTarget.values.take(3),
    );
    expect(added.verificationFor('qa-west').targets[VfTarget.android], {
      'flavor': 'qa_west',
      'android_application_id': 'com.example.sample_app.qa_west',
    });
  });

  test('round-trips native icon overrides as target-specific facts', () {
    const androidIcon = '@mipmap/qa_launcher';
    const iosIcon = 'QaAppIcon-Blue';
    final project = ManagedEnvironmentManifest.parse(_legacyYaml);
    final baseline = project.add('qa');
    final configured = project.add(
      'qa',
      values: {'android_icon': androidIcon, 'ios_icon': iosIcon},
    );
    final manifest = configured.manifest;
    final qa = manifest.environmentByName('qa');
    final yaml = manifest.renderVfYaml();
    final reparsed = ManagedEnvironmentManifest.parse(yaml);
    final facts = reparsed.verificationFor('qa').targets;
    final reparsedQa = reparsed.manifest.environmentByName('qa');
    expect(reparsedQa.androidIcon, androidIcon);
    expect(reparsedQa.iosIcon, iosIcon);

    expect(qa.toManifestFields(), containsPair('android_icon', androidIcon));
    expect(qa.toManifestFields(), containsPair('ios_icon', iosIcon));
    expect(yaml, contains('    android_icon: "@mipmap/qa_launcher"\n'));
    expect(yaml, contains('    ios_icon: QaAppIcon-Blue\n'));
    expect(
      manifest.renderEnvironmentFieldValueYaml('qa', 'android_icon'),
      '"@mipmap/qa_launcher"',
    );
    expect(manifest.renderEnvironmentFieldValueYaml('qa', 'ios_icon'), iosIcon);
    expect(facts[VfTarget.android], {
      ...baseline.verificationFor('qa').targets[VfTarget.android]!,
      'android_icon': androidIcon,
    });
    expect(facts[VfTarget.ios], {
      ...baseline.verificationFor('qa').targets[VfTarget.ios]!,
      'ios_icon': iosIcon,
    });
    expect(
      facts[VfTarget.web],
      baseline.verificationFor('qa').targets[VfTarget.web],
    );
    expect(
      qa.toPublicEnvMap(),
      baseline.manifest.environmentByName('qa').toPublicEnvMap(),
    );
    expect(
      manifest.renderEnvFile(qa),
      baseline.manifest.renderEnvFile(
        baseline.manifest.environmentByName('qa'),
      ),
    );
  });

  test('sets bounded native icons without inheriting them from the source', () {
    final project = ManagedEnvironmentManifest.parse(_legacyYaml);
    final androidIcon = '@drawable/a${'b' * 62}';
    final iosIcon = 'X${'y' * 62}';
    final withIcons = project
        .set('staging', 'android_icon', androidIcon)
        .set('staging', 'ios_icon', iosIcon);
    final cloned = withIcons.add('qa', from: 'staging');
    final overridden = withIcons.add(
      'qa',
      from: 'staging',
      values: {'android_icon': '@mipmap/qa_launcher'},
    );
    final removed = overridden.remove('qa');
    final clonedQa = cloned.manifest.environmentByName('qa');
    expect(clonedQa.androidIcon, isNull);
    expect(clonedQa.iosIcon, isNull);

    expect(
      withIcons.manifest.environmentByName('staging').toManifestFields(),
      allOf(
        containsPair('android_icon', androidIcon),
        containsPair('ios_icon', iosIcon),
      ),
    );
    expect(
      project.verificationFor('staging').targets[VfTarget.android],
      isNot(contains('android_icon')),
    );
    expect(
      project.verificationFor('staging').targets[VfTarget.ios],
      isNot(contains('ios_icon')),
    );
    expect(
      cloned.verificationFor('qa').targets[VfTarget.android],
      isNot(contains('android_icon')),
    );
    expect(
      cloned.verificationFor('qa').targets[VfTarget.ios],
      isNot(contains('ios_icon')),
    );
    expect(
      overridden.verificationFor('qa').targets[VfTarget.android],
      containsPair('android_icon', '@mipmap/qa_launcher'),
    );
    expect(
      overridden.verificationFor('qa').targets[VfTarget.ios],
      isNot(contains('ios_icon')),
    );
    expect(removed.manifest.renderVfYaml(), withIcons.manifest.renderVfYaml());
  });

  test('rejects malformed or untyped icon overrides across inputs', () {
    final project = ManagedEnvironmentManifest.parse(_legacyYaml);
    final invalidValues = <String, List<Object?>>{
      'android_icon': [
        null,
        true,
        3,
        '',
        ' @mipmap/launcher',
        '@mipmap/launcher\n',
        '@android:mipmap/launcher',
        '@string/launcher',
        '@mipmap/Launcher',
        '@drawable/../launcher',
        '@mipmap/launcher.png',
        '@mipmap/a${'b' * 63}',
      ],
      'ios_icon': [
        null,
        false,
        3,
        '',
        ' AppIcon',
        'AppIcon\n',
        'AppIcon.appiconset',
        '../AppIcon',
        r'Icons\AppIcon',
        'CaféIcon',
        'App Icon',
        'A${'b' * 63}',
      ],
    };
    for (final MapEntry(:key, :value) in invalidValues.entries) {
      for (final invalid in value) {
        final field = _invalid('environments.dev.$key');
        expect(() => project.set('dev', key, invalid), throwsA(field));
        expect(
          () => ManagedEnvironmentManifest.parse(
            _legacyYaml.replaceFirst(
              '  dev:\n',
              '  dev:\n    $key: ${jsonEncode(invalid)}\n',
            ),
          ),
          throwsA(field),
        );
        expect(
          () => project.add('qa', values: {key: invalid}),
          throwsA(_invalid('environments.qa.$key')),
        );
      }
    }
  });

  test('requires the matching declared target for each icon override', () {
    for (final (target, otherTarget, key, value) in [
      ('android', 'ios', 'android_icon', '@mipmap/qa_launcher'),
      ('ios', 'android', 'ios_icon', 'QaAppIcon'),
    ]) {
      final otherTargetYaml = _legacyYaml.replaceFirst('    - $target\n', '');
      final project = ManagedEnvironmentManifest.parse(otherTargetYaml);
      expect(project.manifest.platforms, contains(otherTarget));
      expect(
        () => project.set('dev', key, value),
        throwsA(_invalid('Declare the $target target')),
      );
      expect(
        () => project.add('qa', values: {key: value}),
        throwsA(_invalid('Declare the $target target')),
      );
      expect(
        () => ManagedEnvironmentManifest.parse(
          otherTargetYaml.replaceFirst(
            '  dev:\n',
            '  dev:\n    $key: ${jsonEncode(value)}\n',
          ),
        ),
        throwsA(
          allOf(
            _invalid('environments.dev.$key'),
            _invalid('Declare the $target target'),
          ),
        ),
      );
    }
  });

  test('normalizes typed edits and requires explicit default replacement', () {
    final current = _parseWeb().add('qa');
    final edited = current.set('qa', 'web_port', 6111);
    expect(current.manifest.environmentByName('qa').webPort, 5174);
    expect(edited.manifest.environmentByName('qa').webPort, 6111);
    expect(
      () => edited.set('qa', 'web_port', '6111'),
      throwsA(_invalid('environments.qa.web_port')),
    );
    expect(
      () => edited.remove('dev'),
      throwsA(_invalid('default_environment')),
    );
    expect(
      () => edited.remove('dev', replacementDefault: 'dev'),
      throwsA(_invalid('default_environment')),
    );
    expect(
      () => edited.remove('dev', replacementDefault: 'missing'),
      throwsA(_invalid('default_environment')),
    );
    expect(
      () => edited.remove('staging', replacementDefault: 'qa'),
      throwsA(_invalid('default_environment')),
    );

    final removed = edited.remove('dev', replacementDefault: 'qa');
    expect(removed.manifest.defaultEnvironment, 'qa');
    expect(
      removed.manifest.renderDefaultEnvironmentYaml(),
      'default_environment: qa\n',
    );
    expect(removed.manifest.renderEnvExample(), contains('VF_ENV=qa\n'));
    expect(
      ManagedEnvironmentManifest.parse(removed.manifest.renderVfYaml())
          .manifest
          .defaultEnvironment,
      'qa',
    );
    expect(
      () => removed.remove('staging').remove('prod').remove('qa'),
      throwsA(_invalid('environments')),
    );
  });

  test(
    'rejects invalid role, default, duplicate entries and unsafe identity',
    () {
      final invalid = [
        (
          _legacyYaml.replaceFirst(
            'environments:',
            'default_environment: missing\nenvironments:',
          ),
          'default_environment',
        ),
        (
          _legacyYaml.replaceFirst('  dev:', '  dev:\n    role: production'),
          'environments.dev.role',
        ),
        (
          _legacyYaml.replaceFirst('  dev:', '  dev:\n    role: debug'),
          'environments.dev.role',
        ),
        (
          _legacyYaml.replaceFirst('  dev:', '  dev: {}\n  dev:'),
          'Invalid YAML',
        ),
        (
          _legacyYaml.replaceFirst('config/.env.dev', 'config/../private'),
          'environments.dev.env_file',
        ),
        (
          _legacyYaml.replaceFirst(
            'https://dev.example.com',
            'https://DEV.EXAMPLE.com:443/fragment',
          ),
          'environments.dev.web_origin',
        ),
        (
          _legacyYaml.replaceFirst(
            'https://dev.example.com',
            'https://STAGING.EXAMPLE.com:443/',
          ),
          'web_origin',
        ),
        (
          _legacyYaml.replaceFirst('sample_app_staging', 'SAMPLE_APP_DEV'),
          'storage_namespace',
        ),
      ];
      for (final (source, field) in invalid) {
        expect(
          () => ManagedEnvironmentManifest.parse(source),
          throwsA(_invalid(field)),
        );
      }
    },
  );

  test(
    'refuses unsupported mappings and keeps private inputs out of errors',
    () {
      final web = _parseWeb().add('qa');
      for (final field in [
        'android_application_id',
        'icon',
        'PRIVATE_TOKEN',
        'env_file',
      ]) {
        expect(
          () => web.set('qa', field, 'private-value'),
          throwsA(
            allOf(
              _invalid('environments.qa'),
              isA<FormatException>().having(
                (error) => error.message,
                'safe message',
                isNot(contains('private-value')),
              ),
            ),
          ),
        );
      }
      expect(() => web.add('preview'), throwsA(_invalid('web_hostname')));
      expect(
        () => web.add('preview', values: {'web_hostname': '127.0.0.1'}),
        throwsA(_invalid('web_hostname')),
      );
      expect(
        () => web.add('preview', values: {'web_hostname': '10.0.0.1'}),
        throwsA(_invalid('web_hostname')),
      );
      final desktop = ManagedEnvironmentManifest.parse(
        _legacyYaml.replaceFirst('    - web', '    - web\n    - macos'),
      );
      expect(desktop.verificationFor('dev').unsupportedTargets, [
        VfTarget.macos,
      ]);
      expect(() => desktop.add('qa'), throwsA(_invalid('app.platforms')));
    },
  );

  test('reports unsupported environment fields rather than dropping them', () {
    final source = _legacyYaml.replaceFirst(
      '  dev:',
      '  dev:\n    icon: private/icon.png',
    );
    expect(
      () => ManagedEnvironmentManifest.parse(source),
      throwsA(_invalid('environments.dev.icon')),
    );
  });
  test('keeps legacy organization and YAML keyword template IDs readable', () {
    final legacy = EnvironmentManifest.defaults(
      projectName: 'sample_app',
      organization: 'com.my_org',
    ).renderVfYaml();
    expect(
      ManagedEnvironmentManifest.parse(legacy).manifest.renderVfYaml(),
      legacy,
    );

    final quoted = legacy.replaceFirst('template: modular', 'template: "true"');
    final parsed = ManagedEnvironmentManifest.parse(quoted);
    expect(parsed.manifest.template, 'true');
    expect(parsed.manifest.renderVfYaml(), quoted);
  });

  test('rejects reserved env paths and credential-bearing endpoints', () {
    final current = _parseWeb();
    expect(
      () => current.add('example'),
      throwsA(_invalid('environments.example.env_file')),
    );
    expect(
      () => ManagedEnvironmentManifest.parse(
        _webOnlyYaml.replaceFirst('config/.env.dev', 'config/.env.EXAMPLE'),
      ),
      throwsA(_invalid('environments.dev.env_file')),
    );
    for (final suffix in [
      '?authToken=private',
      '?access-token=private',
      '?signature=private',
      '#private',
    ]) {
      expect(
        () => current.set('dev', 'api_url', 'https://example.com/$suffix'),
        throwsA(
          allOf(
            _invalid('environments.dev.api_url'),
            isA<FormatException>().having(
              (error) => error.message,
              'safe message',
              isNot(contains('private')),
            ),
          ),
        ),
      );
    }
    final withQuery = current.set(
      'dev',
      'api_url',
      'https://example.com/?locale=ar',
    );
    expect(
      () => withQuery.add('qa', from: 'dev'),
      throwsA(_invalid('environments.qa.api_url')),
    );
    expect(
      withQuery
          .add(
            'qa',
            from: 'dev',
            values: {'api_url': 'https://api.example.com'},
          )
          .manifest
          .environmentByName('qa')
          .apiUrl,
      'https://api.example.com',
    );
  });

  test('renders narrow scalar and block edits without losing other source', () {
    final source = _webOnlyYaml.replaceFirst(
      'web_port: 5171',
      'web_port: 5171 # local',
    );
    final current = ManagedEnvironmentManifest.parse(source);
    final edited = current.set('dev', 'web_port', 6111);
    final range = current.sourceRange('dev', 'web_port')!;
    final newValue = edited.manifest.renderEnvironmentFieldValueYaml(
      'dev',
      'web_port',
    )!;
    final patched = source.replaceRange(range.start, range.end, newValue);

    expect(patched, source.replaceFirst('5171 # local', '6111 # local'));
    expect(
      ManagedEnvironmentManifest.parse(patched).manifest
          .environmentByName('dev')
          .webPort,
      6111,
    );
    expect(
      edited.manifest.renderEnvironmentYaml('dev'),
      contains('    web_port: 6111\n'),
    );

    final named = edited.set('dev', 'display_name', 'QA#Blue').manifest;
    final env = named.environmentByName('dev');
    final dotenv = named.renderEnvFile(env);
    expect(dotenv, contains('VF_APP_NAME="QA#Blue"\n'));
    expect(
      EnvironmentManifest.parseEnvContent(dotenv)['VF_APP_NAME'],
      'QA#Blue',
    );
  });

  test('does not expose a key alias span outside its registry', () {
    final source = _webOnlyYaml
        .replaceFirst(
          'environments:',
          'unrelated: &env_name dev\nenvironments:',
        )
        .replaceFirst('  dev:', '  ? *env_name\n  :');
    final parsed = ManagedEnvironmentManifest.parse(source);
    expect(parsed.manifest.environmentByName('dev').name, 'dev');
    expect(parsed.sourceKeyRange('dev'), isNull);
    expect(parsed.sourceRange('dev'), isNull);
  });

  group('aggregate comment ownership', () {
    test('ends a row at its last field and preserves the next row comment', () {
      const inline = '    mcp_enabled: true  # dev field\n';
      const following =
          '\n  # Staging credentials stay outside this file.\n\n  staging:';
      final source = _webOnlyYaml.replaceFirst(
        '    mcp_enabled: true\n  staging:',
        '$inline$following',
      );
      final parsed = ManagedEnvironmentManifest.parse(source);
      final dev = parsed.sourceRange('dev')!;
      final devKey = parsed.sourceKeyRange('dev')!;
      final updated = parsed.set('dev', 'web_port', 6111).manifest;
      final patched = source.replaceRange(
        devKey.start - 2,
        dev.end,
        updated.renderEnvironmentYaml('dev'),
      );

      expect(source.substring(dev.start, dev.end), endsWith(inline));
      expect(source.substring(dev.end), startsWith(following));
      expect(
        patched,
        source
            .replaceFirst('web_port: 5171', 'web_port: 6111')
            .replaceFirst(inline, '    mcp_enabled: true\n'),
      );
      expect(
        ManagedEnvironmentManifest.parse(patched).manifest
            .environmentByName('staging')
            .webPort,
        5172,
      );
    });

    test('preserves top-level comments after the last row and registry', () {
      for (final following in [
        '\n# Extension setting.\n\nextension: enabled\n',
        '\n# End of developer configuration.\n\n',
      ]) {
        final source = '$_webOnlyYaml$following';
        final parsed = ManagedEnvironmentManifest.parse(source);
        final prod = parsed.sourceRange('prod')!;
        final registry = parsed.sourceRange(null, 'environments')!;
        final registryKey = parsed.sourceKeyRange(null, 'environments')!;
        final updated = parsed.set('prod', 'web_port', 6113).manifest;
        final patched = source.replaceRange(
          registryKey.start,
          registry.end,
          updated.renderEnvironmentsYaml(),
        );

        expect(source.substring(prod.end), following);
        expect(source.substring(registry.end), following);
        expect(
          patched,
          source.replaceFirst('web_port: 5173', 'web_port: 6113'),
        );
      }
    });

    test(
      'includes a full CRLF and preserves subsequent lines byte for byte',
      () {
        final source = _webOnlyYaml
            .replaceFirst('  staging:', '\n  # Staging row.\n\n  staging:')
            .replaceAll('\n', '\r\n');
        final parsed = ManagedEnvironmentManifest.parse(source);
        final dev = parsed.sourceRange('dev')!;
        final devKey = parsed.sourceKeyRange('dev')!;
        final updated = parsed.set('dev', 'web_port', 6111).manifest;
        final patched = source.replaceRange(
          devKey.start - 2,
          dev.end,
          updated.renderEnvironmentYaml('dev').replaceAll('\n', '\r\n'),
        );

        expect(
          source.substring(dev.start, dev.end),
          endsWith('mcp_enabled: true\r\n'),
        );
        expect(
          source.substring(dev.end),
          startsWith('\r\n  # Staging row.\r\n\r\n'),
        );
        expect(
          patched,
          source.replaceFirst('web_port: 5171', 'web_port: 6111'),
        );
      },
    );

    test('bounds a block sequence recursively at its last flow leaf', () {
      const following = '\n# Another key.\n\nnext: enabled\n';
      final source =
          '${_webOnlyYaml}extension:\n  - [one, two] # list\n$following';
      final parsed = ManagedEnvironmentManifest.parse(source);
      final extension = parsed.sourceRange(null, 'extension')!;

      expect(
        source.substring(extension.start, extension.end),
        endsWith('- [one, two] # list\n'),
      );
      expect(source.substring(extension.end), following);
    });

    test('withholds aggregate ranges for an ambiguous multiline tail', () {
      final source =
          '${_webOnlyYaml}extension:\n  - |-\n    developer text\n\n# Adjacent comment.\nnext: enabled\n';
      final parsed = ManagedEnvironmentManifest.parse(source);

      expect(parsed.sourceRange(null, 'extension'), isNull);
      expect(parsed.sourceKeyRange(null, 'extension'), isNull);
    });

    test('bounds a registry ending at EOF without adding a newline', () {
      final source = _webOnlyYaml.substring(0, _webOnlyYaml.length - 1);
      final parsed = ManagedEnvironmentManifest.parse(source);

      expect(parsed.sourceRange('prod')!.end, source.length);
      expect(parsed.sourceRange(null, 'environments')!.end, source.length);
    });
  });

  group('owned source ranges', () {
    test('refuses the exact same-row key alias from review', () {
      final source = _webOnlyYaml
          .replaceFirst(
            'display_name: "Sample App DEV"',
            'display_name: &port_key web_port',
          )
          .replaceFirst('web_port: 5171', '? *port_key\n    : 5171');
      final parsed = ManagedEnvironmentManifest.parse(source);
      final dev = parsed.manifest.environmentByName('dev');

      expect(dev.displayName, 'web_port');
      expect(dev.webPort, 5171);
      expect(parsed.sourceKeyRange('dev', 'web_port'), isNull);
      expect(parsed.sourceRange('dev', 'web_port'), isNull);
      expect(parsed.sourceRange('dev', 'display_name'), isNull);
      expect(parsed.sourceRange('dev'), isNull);
      expect(parsed.sourceRange(null, 'environments'), isNull);
      expect(parsed.sourceRange('dev', 'storage_namespace'), isNotNull);
    });

    test('withholds value aliases, their anchors, and aggregate spans', () {
      final source = _webOnlyYaml
          .replaceFirst(
            'api_url: "https://dev-api.example.com"',
            'api_url: &endpoint "https://dev-api.example.com"',
          )
          .replaceFirst(
            'web_origin: "https://dev.example.com"',
            'web_origin: *endpoint',
          )
          .replaceFirst('web_port: 5171', 'web_port: &dev_port 5171');
      final parsed = ManagedEnvironmentManifest.parse(
        '${source}extension: {dev_port: *dev_port}\n',
      );
      final dev = parsed.manifest.environmentByName('dev');

      expect(dev.webOrigin, dev.apiUrl);
      expect(parsed.sourceRange('dev', 'web_origin'), isNull);
      expect(parsed.sourceRange('dev', 'api_url'), isNull);
      expect(parsed.sourceRange('dev', 'web_port'), isNull);
      expect(parsed.sourceKeyRange('dev'), isNull);
      expect(parsed.sourceRange('dev'), isNull);
      expect(parsed.sourceRange('staging', 'web_port'), isNotNull);
    });

    test('reads explicit keys without offering managed edit ranges', () {
      final source = _webOnlyYaml.replaceFirst(
        'web_port: 5171',
        '? web_port\n    : 5171',
      );
      final parsed = ManagedEnvironmentManifest.parse(source);

      expect(parsed.manifest.environmentByName('dev').webPort, 5171);
      expect(parsed.sourceKeyRange('dev', 'web_port'), isNull);
      expect(parsed.sourceRange('dev', 'web_port'), isNull);
      expect(parsed.sourceRange('dev'), isNull);
      expect(parsed.sourceRange('dev', 'storage_namespace'), isNotNull);
    });

    test('reads flow mappings without offering their managed edit ranges', () {
      final original = _parseWeb().manifest;
      final start = _webOnlyYaml.indexOf('  dev:');
      final end = _webOnlyYaml.indexOf('  staging:');
      final fields = jsonEncode(
        original.environmentByName('dev').toManifestFields(),
      );
      final source = _webOnlyYaml.replaceRange(start, end, '  dev: $fields\n');
      final parsed = ManagedEnvironmentManifest.parse(source);

      expect(parsed.manifest.environmentByName('dev').webPort, 5171);
      expect(parsed.sourceKeyRange('dev'), isNull);
      expect(parsed.sourceRange('dev'), isNull);
      expect(parsed.sourceRange('dev', 'web_port'), isNull);
      expect(parsed.sourceRange(null, 'environments'), isNull);
      expect(parsed.sourceRange('staging', 'web_port'), isNotNull);

      final flowRows = jsonEncode({
        for (final env in original.environments)
          env.name: env.toManifestFields(),
      });
      final top = _webOnlyYaml.substring(
        0,
        _webOnlyYaml.indexOf('environments:'),
      );
      final flow = ManagedEnvironmentManifest.parse(
        '${top}environments: $flowRows\n',
      );
      expect(flow.manifest.environments, hasLength(3));
      expect(flow.sourceKeyRange(null, 'environments'), isNull);
      expect(flow.sourceRange('dev', 'web_port'), isNull);
    });

    test('edits a directly quoted key and leaves the next row indentation', () {
      final source = _webOnlyYaml.replaceFirst(
        'web_port: 5171',
        "'web_port': 5171",
      );
      final parsed = ManagedEnvironmentManifest.parse(source);
      final dev = parsed.sourceRange('dev')!;
      final key = parsed.sourceKeyRange('dev', 'web_port')!;
      final value = parsed.sourceRange('dev', 'web_port')!;

      expect(source.substring(key.start, key.end), "'web_port'");
      expect(source.substring(dev.end), startsWith('  staging:'));
      final changed = source.replaceRange(value.start, value.end, '6111');
      final registry = ManagedEnvironmentManifest.parse(changed).manifest;
      expect(registry.environmentByName('dev').webPort, 6111);
      expect(registry.environmentByName('staging').webPort, 5172);
    });

    test('preserves owned ranges when aliases occur elsewhere', () {
      final source =
          '${_webOnlyYaml}extension:\n  original: &extension setting\n  copy: *extension\n';
      final parsed = ManagedEnvironmentManifest.parse(source);
      final block = parsed.sourceRange(null, 'environments')!;
      final field = parsed.sourceRange('dev', 'web_port')!;

      expect(source.substring(block.start, block.end), contains('  staging:'));
      expect(source.substring(field.start, field.end), '5171');
    });
  });
}
