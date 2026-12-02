import 'dart:convert';
import 'dart:io';

import 'package:vf_contracts/vf_contracts.dart';

part 'environment_spec.dart';
part 'environment_validation_issue.dart';

/// Built-in local Web environments have separate host-scoped cookie stores.
String defaultWebLoopbackHost(String environment) => switch (environment) {
  'staging' => 'localhost',
  'prod' => '::1',
  _ => '127.0.0.1',
};

/// Validated `vf.yaml` and public `config/.env.*` specification.
final class EnvironmentManifest {
  const EnvironmentManifest({
    required this.projectName,
    required this.organization,
    required this.displayName,
    required this.minimal,
    required this.environments,
    this.platforms = defaultPlatforms,
    this.defaultEnvironment = 'dev',
    this.explicitDefaultEnvironment = false,
    this.template = 'modular',
    String? composition,
  }) : composition = composition ?? (minimal ? 'minimal' : 'full');

  factory EnvironmentManifest.defaults({
    required String projectName,
    String organization = defaultOrganization,
    bool minimal = false,
  }) {
    final baseDisplayName = _titleCaseProjectName(projectName);
    final dev = deriveApplicationIds(projectName, organization, 'dev');
    final staging = deriveApplicationIds(projectName, organization, 'staging');
    final prod = deriveApplicationIds(projectName, organization, 'prod');
    return EnvironmentManifest(
      projectName: projectName,
      organization: organization,
      displayName: baseDisplayName,
      minimal: minimal,
      environments: [
        EnvironmentSpec(
          name: 'dev',
          flavor: 'dev',
          iosScheme: 'dev',
          androidApplicationId: dev.androidApplicationId,
          iosBundleId: dev.iosBundleId,
          displayName: '$baseDisplayName DEV',
          envFile: 'config/.env.dev',
          apiUrl: 'https://dev-api.example.com',
          webOrigin: 'https://dev.example.com',
          webPort: 5171,
          storageNamespace: '${projectName}_dev',
          logLevel: 'debug',
          debugInspectionEnabled: true,
          mcpEnabled: true,
        ),
        EnvironmentSpec(
          name: 'staging',
          flavor: 'staging',
          iosScheme: 'staging',
          androidApplicationId: staging.androidApplicationId,
          iosBundleId: staging.iosBundleId,
          displayName: '$baseDisplayName STG',
          envFile: 'config/.env.staging',
          apiUrl: 'https://staging-api.example.com',
          webOrigin: 'https://staging.example.com',
          webPort: 5172,
          storageNamespace: '${projectName}_staging',
          logLevel: 'info',
          debugInspectionEnabled: true,
          mcpEnabled: true,
        ),
        EnvironmentSpec(
          name: 'prod',
          flavor: 'prod',
          iosScheme: 'prod',
          androidApplicationId: prod.androidApplicationId,
          iosBundleId: prod.iosBundleId,
          displayName: baseDisplayName,
          envFile: 'config/.env.prod',
          apiUrl: 'https://api.example.com',
          webOrigin: 'https://app.example.com',
          webPort: 5173,
          storageNamespace: '${projectName}_prod',
          logLevel: 'warning',
          debugInspectionEnabled: false,
          mcpEnabled: false,
        ),
      ],
    );
  }

  static const String defaultOrganization = 'com.example';
  static const List<String> defaultPlatforms = ['android', 'ios', 'web'];
  static const List<String> requiredEnvironments = ['dev', 'staging', 'prod'];
  static const Set<String> _requiredPublicEnvKeys = {
    'VF_ENV',
    'VF_APP_NAME',
    'VF_API_URL',
    'VF_WEB_ORIGIN',
    'VF_STORAGE_NAMESPACE',
    'VF_LOG_LEVEL',
  };
  static final RegExp _projectNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');
  static final RegExp _organizationPattern = RegExp(
    r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$',
  );
  static final RegExp _secretKeyPattern = RegExp(
    r'(^|_)(SECRET|PRIVATE_KEY|PASSWORD|PASSWD|TOKEN|API_KEY|ACCESS_KEY|CREDENTIAL)(_|$)',
    caseSensitive: false,
  );
  static const Set<String> _dartKeywords = {
    'abstract',
    'as',
    'assert',
    'async',
    'await',
    'base',
    'break',
    'case',
    'catch',
    'class',
    'const',
    'continue',
    'covariant',
    'default',
    'deferred',
    'do',
    'dynamic',
    'else',
    'enum',
    'export',
    'extends',
    'extension',
    'external',
    'factory',
    'false',
    'final',
    'finally',
    'for',
    'function',
    'get',
    'hide',
    'if',
    'implements',
    'import',
    'in',
    'interface',
    'is',
    'late',
    'library',
    'mixin',
    'new',
    'null',
    'of',
    'on',
    'operator',
    'part',
    'required',
    'rethrow',
    'return',
    'sealed',
    'set',
    'show',
    'static',
    'super',
    'switch',
    'sync',
    'this',
    'throw',
    'true',
    'try',
    'type',
    'typedef',
    'var',
    'void',
    'when',
    'while',
    'with',
    'yield',
  };

  final String projectName;
  final String organization;
  final String displayName;
  final bool minimal;
  final List<EnvironmentSpec> environments;
  final List<String> platforms;
  final String defaultEnvironment;
  final bool explicitDefaultEnvironment;
  final String template;
  final String composition;

  /// Validates that [name] is a safe Dart package identifier without path parts.
  static List<EnvironmentValidationIssue> validateProjectName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return const [
        EnvironmentValidationIssue(
          field: 'projectName',
          message: 'Project name is required.',
          correction: 'Pass a lowercase snake_case Dart package name.',
        ),
      ];
    }
    if (trimmed.contains('/') ||
        trimmed.contains(r'\') ||
        trimmed.contains('..')) {
      return const [
        EnvironmentValidationIssue(
          field: 'projectName',
          message:
              'Project name must not contain path separators or traversal.',
          correction: 'Pass a plain package name and use --output for a path.',
        ),
      ];
    }
    if (!_projectNamePattern.hasMatch(trimmed)) {
      return [
        EnvironmentValidationIssue(
          field: 'projectName',
          message: '"$name" is not a valid Dart package name.',
          correction: 'Use lowercase letters, digits, and underscores starting with a letter.',
        ),
      ];
    }
    if (_dartKeywords.contains(trimmed)) {
      return [
        EnvironmentValidationIssue(
          field: 'projectName',
          message: '"$name" is a reserved Dart keyword.',
          correction: 'Choose a non-reserved snake_case package name.',
        ),
      ];
    }
    return const [];
  }

  /// Validates that [organization] is a reverse-DNS identifier.
  static List<EnvironmentValidationIssue> validateOrganization(
    String organization,
  ) {
    if (!_organizationPattern.hasMatch(organization)) {
      return [
        EnvironmentValidationIssue(
          field: 'organization',
          message: '"$organization" is not a valid reverse-DNS organization.',
          correction: 'Use lowercase dot-separated segments like com.example.',
        ),
      ];
    }
    return const [];
  }

  /// Parses simple `KEY=VALUE` lines from a public `.env` file.
  static Map<String, String> parseEnvContent(String content) {
    final result = <String, String>{};
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final separator = line.indexOf('=');
      if (separator <= 0) continue;
      final key = line.substring(0, separator).trim();
      var value = line.substring(separator + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      result[key] = value;
    }
    return result;
  }

  /// Validates public `.env` entries and rejects secret-like keys.
  static List<EnvironmentValidationIssue> validatePublicEnvEntries(
    Map<String, String> entries, {
    String? expectedEnv,
  }) {
    final issues = <EnvironmentValidationIssue>[];
    for (final key in _requiredPublicEnvKeys) {
      final value = entries[key]?.trim() ?? '';
      if (value.isEmpty) {
        issues.add(
          EnvironmentValidationIssue(
            field: key,
            message: 'Required public setting "$key" is missing or empty.',
            correction: 'Set a non-empty public value for $key.',
          ),
        );
      }
    }
    if (expectedEnv != null &&
        entries['VF_ENV'] != null &&
        entries['VF_ENV'] != expectedEnv) {
      issues.add(
        EnvironmentValidationIssue(
          field: 'VF_ENV',
          message:
              'Environment mismatch: expected "$expectedEnv" but found "${entries['VF_ENV']}".',
          correction: 'Set VF_ENV=$expectedEnv in the matching env file.',
        ),
      );
    }
    for (final key in entries.keys) {
      if (_secretKeyPattern.hasMatch(key)) {
        issues.add(
          EnvironmentValidationIssue(
            field: key,
            message:
                'Secret-like key "$key" is not allowed in public .env files.',
            correction:
                'Remove "$key" from client configuration and keep secrets on the backend.',
          ),
        );
      }
    }
    return issues;
  }

  /// Validates the registry and the isolation facts used by declared targets.
  List<EnvironmentValidationIssue> validate() {
    final issues = <EnvironmentValidationIssue>[
      ...validateProjectName(projectName),
      ...validateOrganization(organization),
    ];
    final seen = <String, Set<Object>>{};
    final targets = platforms.map(VfTarget.tryParse).toSet();
    if (platforms.isEmpty ||
        targets.contains(null) ||
        targets.length != platforms.length) {
      _addIssue(
        issues,
        'app.platforms',
        'Declare a nonempty list of distinct canonical application targets.',
      );
    }
    if (!_isSafePublicText(displayName)) {
      _addIssue(issues, 'app.display_name', 'Use a visible one-line name.');
    }

    void require(bool valid, String field, String correction) {
      if (!valid) _addIssue(issues, field, correction);
    }

    void distinct(String field, Object value) {
      final key = field.split('.').last;
      if (!seen.putIfAbsent(key, () => {}).add(value)) {
        _addIssue(issues, field, 'Use a distinct value per environment.');
      }
    }

    for (final env in environments) {
      final path = env.name;
      final builtInRole = EnvironmentRole.builtIn(env.name);
      final role = env.role ?? builtInRole;
      require(
        isEnvironmentId(env.name),
        'environments',
        'Use a safe environment ID.',
      );
      distinct('$path.name', env.name.toLowerCase());
      require(
        role != null && (builtInRole == null || builtInRole == role),
        '$path.role',
        builtInRole == null
            ? 'Declare development, staging, or production.'
            : 'Use ${builtInRole.name} for this built-in ID.',
      );
      require(
        role != EnvironmentRole.production || !env.mcpEnabled,
        '$path.mcpEnabled',
        'Disable MCP for production-role environments.',
      );
      require(
        _isSafePublicText(env.displayName),
        '$path.displayName',
        'Use a visible one-line name.',
      );
      require(
        env.envFile.toLowerCase() != 'config/.env.example' &&
            _envPath.hasMatch(env.envFile) &&
            env.envFile.split('/').every((part) => part != '.' && part != '..'),
        '$path.envFile',
        'Use a safe public file under config/ separate from config/.env.example.',
      );
      distinct('$path.envFile', env.envFile.toLowerCase());
      require(
        _storageNamespace.hasMatch(env.storageNamespace),
        '$path.storageNamespace',
        'Use a nonempty namespace of letters, digits, dots, underscores, or hyphens.',
      );
      distinct('$path.storageNamespace', env.storageNamespace.toLowerCase());
      require(
        _publicApiUrl(env.apiUrl),
        '$path.apiUrl',
        'Use a public absolute HTTP(S) URL without credentials.',
      );
      require(
        VfLogLevel.values.any((level) => level.name == env.logLevel),
        '$path.logLevel',
        'Use debug, info, warning, or error.',
      );
      final origin = _webOrigin(env.webOrigin);
      require(
        origin != null,
        '$path.webOrigin',
        'Use a public HTTP(S) origin.',
      );

      if (targets.contains(VfTarget.android) ||
          env.flavor.isNotEmpty ||
          env.androidApplicationId.isNotEmpty) {
        require(
          _androidFlavor.hasMatch(env.flavor),
          '$path.flavor',
          'Use an Android flavor with letters, digits, or underscores.',
        );
        require(
          _androidId.hasMatch(env.androidApplicationId),
          '$path.androidApplicationId',
          'Use a reverse-DNS Android application ID.',
        );
        distinct('$path.flavor', env.flavor.toLowerCase());
        distinct(
          '$path.androidApplicationId',
          env.androidApplicationId.toLowerCase(),
        );
      }
      if (targets.contains(VfTarget.ios) ||
          env.iosScheme.isNotEmpty ||
          env.iosBundleId.isNotEmpty) {
        require(
          isEnvironmentId(env.iosScheme),
          '$path.iosScheme',
          'Use a safe iOS scheme ID.',
        );
        require(
          _iosId.hasMatch(env.iosBundleId) ||
              (builtInRole != null &&
                  env.iosBundleId ==
                      deriveApplicationIds(
                        projectName,
                        organization,
                        env.name,
                      ).iosBundleId),
          '$path.iosBundleId',
          'Use a reverse-DNS iOS bundle ID.',
        );
        distinct('$path.iosScheme', env.iosScheme.toLowerCase());
        distinct('$path.iosBundleId', env.iosBundleId.toLowerCase());
      }
      if (env.androidIcon case final icon?) {
        require(
          targets.contains(VfTarget.android),
          '$path.androidIcon',
          'Declare the android target to configure this field.',
        );
        require(
          _androidIconResource.hasMatch(icon),
          '$path.androidIcon',
          'Use @mipmap/name or @drawable/name with a lowercase resource name '
              'of up to 63 letters, digits, or underscores, starting with a letter.',
        );
      }
      if (env.iosIcon case final icon?) {
        require(
          targets.contains(VfTarget.ios),
          '$path.iosIcon',
          'Declare the ios target to configure this field.',
        );
        require(
          _iosIconName.hasMatch(icon),
          '$path.iosIcon',
          'Use an app icon set name without its suffix, starting with an ASCII '
              'letter and using up to 63 letters, digits, underscores, or hyphens.',
        );
      }
      if (targets.contains(VfTarget.web) ||
          env.webPort != 0 ||
          env.webHostname != null) {
        require(
          env.webPort >= 1024 && env.webPort <= 65535,
          '$path.webPort',
          'Choose an unprivileged port between 1024 and 65535.',
        );
        distinct('$path.webPort', env.webPort);
        if (origin != null) distinct('$path.webOrigin', origin);
        if (targets.contains(VfTarget.web) || env.webHostname != null) {
          final host = _loopbackIdentity(env.webLoopbackHost);
          require(
            host != null && (builtInRole != null || env.webHostname != null),
            '$path.webHostname',
            'Declare a distinct loopback host for a custom Web environment.',
          );
          if (host != null) distinct('$path.webHostname', host);
        }
      }
    }
    if (environments.isEmpty) {
      _addIssue(issues, 'environments', 'Declare at least one environment.');
    } else if (!environments.any((env) => env.name == defaultEnvironment)) {
      _addIssue(
        issues,
        'default_environment',
        'Select a declared environment ID.',
      );
    }
    return issues;
  }

  /// IDs usable as manifest keys and managed path segments.
  static bool isEnvironmentId(String value) => _environmentId.hasMatch(value);

  /// Returns the [EnvironmentSpec] matching [name].
  EnvironmentSpec environmentByName(String name) => environments.firstWhere(
    (env) => env.name == name,
    orElse: () => throw ArgumentError('Unknown environment "$name".'),
  );

  /// Renders the deterministic initial `vf.yaml` manifest.
  ///
  /// For existing source, patch the owned fragments so unrelated keys survive.
  String renderVfYaml() {
    final buffer = StringBuffer()
      ..writeln('schema_version: 1')
      ..writeln('app:')
      ..writeln('  name: $projectName')
      ..writeln('  display_name: ${_yamlQuote(displayName)}')
      ..writeln('  org: $organization')
      ..writeln('  template: ${_identifierYaml(template)}')
      ..writeln('  composition: $composition')
      ..writeln('  platforms:');
    for (final platform in platforms) {
      buffer.writeln('    - $platform');
    }
    return (buffer
          ..write(renderDefaultEnvironmentYaml())
          ..write(renderEnvironmentsYaml()))
        .toString();
  }

  /// Renders the authoritative default when it is stored in `vf.yaml`.
  String renderDefaultEnvironmentYaml() =>
      explicitDefaultEnvironment || defaultEnvironment != 'dev'
      ? 'default_environment: ${_identifierYaml(defaultEnvironment)}\n'
      : '';

  /// Renders the registry in declaration order without touching application keys.
  String renderEnvironmentsYaml() => [
    'environments:\n',
    for (final env in environments) _renderEnvironment(env),
  ].join();

  /// Renders one entry including its key and indentation.
  String renderEnvironmentYaml(String name) =>
      _renderEnvironment(environmentByName(name));

  /// Renders one normalized scalar for a narrow source patch.
  String? renderEnvironmentFieldValueYaml(String name, String field) {
    final value = environmentByName(name).toManifestFields()[field];
    return value == null ? null : _renderField(field, value);
  }

  /// Renders a deterministic public `config/.env.<name>` file.
  String renderEnvFile(EnvironmentSpec environment) {
    final buffer = StringBuffer()
      ..writeln(
        '# Public runtime configuration for the ${environment.name} environment.',
      )
      ..writeln(
        '# Do NOT store secrets, private keys, or backend credentials here.',
      );
    for (final entry in environment.toPublicEnvMap().entries) {
      buffer.writeln('${entry.key}=${_dotenvValue(entry.value)}');
    }
    return buffer.toString();
  }

  /// Renders the deterministic `config/.env.example` template.
  String renderEnvExample() {
    final environment = environmentByName(defaultEnvironment);
    final names = environments.map((env) => env.name).toList();
    final filePattern = names.length == 1
        ? names.single
        : '{${names.join(',')}}';
    final buffer = StringBuffer()
      ..writeln('# Example public runtime configuration for $projectName.')
      ..writeln('# Copy values into config/.env.$filePattern as needed.')
      ..writeln(
        '# Keep secrets and private credentials out of client env files.',
      );
    for (final entry in environment.toPublicEnvMap().entries) {
      buffer.writeln('${entry.key}=${_dotenvValue(entry.value)}');
    }
    return buffer.toString();
  }
}

final _environmentId = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,62}$');
final _envPath = RegExp(r'^config/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+$');
final _storageNamespace = RegExp(r'^[A-Za-z0-9_.-]+$');
final _androidIconResource = RegExp(
  r'^@(?:mipmap|drawable)/[a-z][a-z0-9_]{0,62}$',
);
final _iosIconName = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,62}$');
final _controlCharacter = RegExp(r'[\x00-\x1f\x7f]');
final _androidFlavor = RegExp(r'^[A-Za-z][A-Za-z0-9_]*$');
final _androidId = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$');
final _iosId = RegExp(r'^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$');

void _addIssue(
  List<EnvironmentValidationIssue> issues,
  String field,
  String correction,
) {
  issues.add(
    EnvironmentValidationIssue(
      field: field,
      message: 'Invalid managed environment configuration.',
      correction: correction,
    ),
  );
}

bool _isSafePublicText(String value) =>
    value.isNotEmpty &&
    value.trim() == value &&
    !_controlCharacter.hasMatch(value);

Uri? _publicHttpUri(String raw) {
  if (!_isSafePublicText(raw)) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.authority.contains('@')) {
    return null;
  }
  return uri;
}

bool _publicApiUrl(String raw) {
  final uri = _publicHttpUri(raw);
  if (uri == null || uri.hasFragment) return false;
  try {
    return !uri.queryParameters.keys.any(_credentialQueryKey);
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

bool _credentialQueryKey(String key) {
  final normalized = key
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match[1]}_${match[2]}',
      )
      .replaceAll('-', '_')
      .toLowerCase();
  return EnvironmentManifest._secretKeyPattern.hasMatch(normalized) ||
      const {
        'authorization',
        'auth',
        'key',
        'signature',
        'sig',
      }.contains(normalized);
}

String? _webOrigin(String raw) {
  final uri = _publicHttpUri(raw);
  if (uri == null ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri.origin;
}

String? _loopbackIdentity(String host) {
  if (host == 'localhost') return host;
  if (!_isSafePublicText(host) || host.contains('%') || host.startsWith('[')) {
    return null;
  }
  // Numeric parsing is local and deterministic. Binding it is a separate host gate.
  final address = InternetAddress.tryParse(host);
  if (address == null) return null;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 && bytes.first == 127) {
    return 'ipv4:${bytes.join('.')}';
  }
  if (address.type != InternetAddressType.IPv6) return null;
  if (bytes.take(15).every((byte) => byte == 0) && bytes.last == 1) {
    return 'ipv6:loopback';
  }
  if (bytes.take(10).every((byte) => byte == 0) &&
      bytes[10] == 255 &&
      bytes[11] == 255 &&
      bytes[12] == 127) {
    return 'ipv6-mapped:${bytes.skip(12).join('.')}';
  }
  return null;
}

String _renderEnvironment(EnvironmentSpec env) {
  final buffer = StringBuffer()..writeln('  ${_identifierYaml(env.name)}:');
  for (final entry in env.toManifestFields().entries) {
    buffer.writeln('    ${entry.key}: ${_renderField(entry.key, entry.value)}');
  }
  return buffer.toString();
}

String _renderField(String field, Object value) => switch ((field, value)) {
  (
    'display_name' || 'api_url' || 'web_origin' || 'web_hostname',
    String text,
  ) =>
    _yamlQuote(text),
  (_, String text) => _identifierYaml(text),
  _ => value.toString(),
};

String _yamlQuote(String value) => jsonEncode(value);

String _identifierYaml(String value) {
  // YAML scalar keywords and strings beginning with a numeric sign need quotes.
  if (const {'true', 'false', 'null'}.contains(value.toLowerCase()) ||
      !RegExp(r'^[A-Za-z_][A-Za-z0-9_./-]*$').hasMatch(value)) {
    return _yamlQuote(value);
  }
  return value;
}

String _dotenvValue(String value) {
  if (value.startsWith('"') ||
      value.startsWith("'") ||
      value.startsWith(_backtick) ||
      value.contains('#')) {
    final quote = value.startsWith('"') ? "'" : '"';
    return '$quote$value$quote';
  }
  return value;
}

final _backtick = String.fromCharCode(96);

String _titleCaseProjectName(String name) => name
    .split('_')
    .where((part) => part.isNotEmpty)
    .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
    .join(' ');

/// Derives the identities shared by the legacy starter and managed additions.
({String androidApplicationId, String iosBundleId}) deriveApplicationIds(
  String projectName,
  String organization,
  String environment,
) {
  final primary = environment == 'prod';
  final androidSuffix = primary ? '' : '.${environment.replaceAll('-', '_')}';
  final iosSuffix = primary
      ? ''
      : '.${environment.replaceAll('_', '-').toLowerCase()}';
  return (
    androidApplicationId: '$organization.$projectName$androidSuffix',
    iosBundleId:
        '$organization.${_camelCaseProjectName(projectName)}$iosSuffix',
  );
}

String _camelCaseProjectName(String name) {
  final parts = name.split('_').where((part) => part.isNotEmpty).toList();
  if (parts.isEmpty) return name;
  final first = parts.first;
  final rest = parts
      .skip(1)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join();
  return '$first$rest';
}
