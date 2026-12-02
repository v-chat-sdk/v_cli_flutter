import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';

void main() {
  test('defaults produce deterministic isolated dev/staging/prod shells', () {
    final first = EnvironmentManifest.defaults(
      projectName: 'vf_acceptance',
      organization: 'com.acme',
      minimal: true,
    );
    final second = EnvironmentManifest.defaults(
      projectName: 'vf_acceptance',
      organization: 'com.acme',
      minimal: true,
    );

    expect(first.validate(), isEmpty);
    expect(first.environments.map((env) => env.name), [
      'dev',
      'staging',
      'prod',
    ]);
    expect(first.environments.map((env) => env.androidApplicationId), [
      'com.acme.vf_acceptance.dev',
      'com.acme.vf_acceptance.staging',
      'com.acme.vf_acceptance',
    ]);
    expect(first.environments.map((env) => env.iosBundleId), [
      'com.acme.vfAcceptance.dev',
      'com.acme.vfAcceptance.staging',
      'com.acme.vfAcceptance',
    ]);
    expect(first.environments.map((env) => env.displayName), [
      'Vf Acceptance DEV',
      'Vf Acceptance STG',
      'Vf Acceptance',
    ]);
    expect(first.environments.map((env) => env.storageNamespace), [
      'vf_acceptance_dev',
      'vf_acceptance_staging',
      'vf_acceptance_prod',
    ]);
    expect(first.environmentByName('dev').debugInspectionEnabled, isTrue);
    expect(first.environmentByName('staging').debugInspectionEnabled, isTrue);
    expect(first.environmentByName('prod').debugInspectionEnabled, isFalse);
    expect(first.environmentByName('prod').mcpEnabled, isFalse);

    expect(first.renderVfYaml(), second.renderVfYaml());
    expect(
      first.renderEnvFile(first.environmentByName('dev')),
      second.renderEnvFile(second.environmentByName('dev')),
    );
    expect(first.renderEnvExample(), second.renderEnvExample());
  });

  test('validates package-safe project names and reverse-DNS orgs', () {
    expect(EnvironmentManifest.validateProjectName('vf_acceptance'), isEmpty);
    expect(EnvironmentManifest.validateProjectName('../escape'), isNotEmpty);
    expect(EnvironmentManifest.validateProjectName('Bad-Name'), isNotEmpty);
    expect(EnvironmentManifest.validateProjectName('class'), isNotEmpty);

    expect(EnvironmentManifest.validateOrganization('com.example'), isEmpty);
    expect(EnvironmentManifest.validateOrganization('invalid'), isNotEmpty);
    expect(EnvironmentManifest.validateOrganization('com.Bad'), isNotEmpty);
  });

  test('detects duplicate IDs, origins, namespaces and invalid URLs', () {
    final defaults = EnvironmentManifest.defaults(projectName: 'sample_app');
    final dev = defaults.environmentByName('dev');
    final staging = defaults.environmentByName('staging');
    final broken = EnvironmentManifest(
      projectName: 'sample_app',
      organization: 'com.example',
      displayName: 'Sample App',
      minimal: false,
      environments: [
        dev,
        EnvironmentSpec(
          name: staging.name,
          flavor: staging.flavor,
          iosScheme: staging.iosScheme,
          androidApplicationId: dev.androidApplicationId,
          iosBundleId: dev.iosBundleId,
          displayName: staging.displayName,
          envFile: staging.envFile,
          apiUrl: 'not-a-url',
          webOrigin: dev.webOrigin,
          webPort: dev.webPort,
          storageNamespace: dev.storageNamespace,
          logLevel: staging.logLevel,
          debugInspectionEnabled: staging.debugInspectionEnabled,
          mcpEnabled: staging.mcpEnabled,
        ),
        defaults.environmentByName('prod'),
      ],
    );

    final issues = broken.validate();
    final fields = issues.map((issue) => issue.field).toSet();
    expect(fields, contains('staging.androidApplicationId'));
    expect(fields, contains('staging.iosBundleId'));
    expect(fields, contains('staging.apiUrl'));
    expect(fields, contains('staging.webOrigin'));
    expect(fields, contains('staging.webPort'));
    expect(fields, contains('staging.storageNamespace'));
  });

  test('rejects secret-like keys and mismatched env values in public .env', () {
    final defaults = EnvironmentManifest.defaults(projectName: 'sample_app');
    final dev = defaults.environmentByName('dev');
    final rendered = defaults.renderEnvFile(dev);
    final parsed = EnvironmentManifest.parseEnvContent(rendered);

    expect(
      EnvironmentManifest.validatePublicEnvEntries(parsed, expectedEnv: 'dev'),
      isEmpty,
    );

    final leaky = {
      ...parsed,
      'VF_ENV': 'prod',
      'STRIPE_SECRET': 'sk_live_not_allowed',
      'AUTH_PRIVATE_KEY': 'pem',
    };
    final issues = EnvironmentManifest.validatePublicEnvEntries(
      leaky,
      expectedEnv: 'dev',
    );
    final fields = issues.map((issue) => issue.field).toSet();
    expect(fields, contains('VF_ENV'));
    expect(fields, contains('STRIPE_SECRET'));
    expect(fields, contains('AUTH_PRIVATE_KEY'));
  });
}
