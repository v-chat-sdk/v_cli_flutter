import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

import 'app_config.dart';
import 'environment_config.dart';
import 'platform_identity.dart';

part 'config_error_codes.dart';
part 'validated_config.dart';

/// A startup source for allowlisted public configuration.
typedef VfPublicConfigSource = FutureOr<Map<String, Object?>> Function(
  VfCancellationSignal cancellation,
);

/// Scalar types accepted from a public configuration source.
enum VfPublicConfigValueType { boolean, integer, number, string }

/// How startup proceeds when the source fails to load or exceeds its deadline.
enum VfPublicConfigFailurePolicy { failStartup, useLocalValues }

/// Validates [VfAppConfig] before dependent runtime services initialize.
final class VfConfigValidator {
  const VfConfigValidator();

  static const String _operation = 'vf_config.validate';
  static const int _maxSourceEntries = 64;
  static const int _maxSourceKeyLength = 128;
  static const int _maxSourceStringLength = 4096;

  /// Failure code for a source that did not complete by its deadline.
  static const String sourceTimeoutCode = 'vf.config.source_timeout';

  /// Failure code for a source that threw while loading public values.
  static const String sourceFailedCode = 'vf.config.source_failed';

  /// Decodes a canonical role ID at a configuration input boundary.
  static VfEnvironmentRole parseEnvironmentRole(String id) {
    for (final role in VfEnvironmentRole.values) {
      if (role.name == id) return role;
    }
    throw const VfFailure(
      code: VfConfigErrorCodes.invalidValue,
      operation: _operation,
      message: 'Set the role to development, staging, or production.',
      context: {'field': 'role'},
    );
  }

  /// Validates [config] and returns an immutable [VfValidatedConfig].
  ///
  /// When provided, [targetId] must be a canonical [VfTarget.id]. It must
  /// agree with [runtimeTarget] and the targets of any declared or observed
  /// active platform identities. Otherwise, the available identities supply
  /// the target.
  ///
  /// Debug inspection and MCP require an explicitly declared environment role.
  /// A built-in role inferred from the environment name supplies local defaults.
  ///
  /// Throws [VfFailure] with a stable [VfConfigErrorCodes] value and safe
  /// context when validation fails.
  VfValidatedConfig validate(
    VfAppConfig config, {
    String? targetId,
    VfTarget? runtimeTarget,
  }) {
    _validateSchemaVersion(config);
    _validateAppId(config);
    _validateEnvironmentDeclarations(config);
    final selectedName = config.normalizedSelectedEnvironment;
    final active = _validateSelectedEnvironment(config, selectedName);
    final role = _requireRole(active);
    final apiBaseUrl = _validateApiBaseUrl(active);
    _validateNamespaceIsolation(config);
    _validatePlatformIdentities(config, active);
    final target = _validateTarget(
      targetId,
      active.platformIdentity?.target,
      runtimeTarget,
      config.actualPlatformIdentity?.target,
    );
    _validateInspectionPolicy(active, role);
    final explicitRole = active.role;
    final isDebug = config.buildMode == VfBuildMode.debug;
    final canUseMcp =
        explicitRole == VfEnvironmentRole.development ||
        explicitRole == VfEnvironmentRole.staging;
    final effectiveInspectionEnabled =
        explicitRole != null &&
        isDebug &&
        (active.inspectionEnabled ?? canUseMcp);
    final effectiveMcpEnabled =
        effectiveInspectionEnabled && canUseMcp && active.mcpEnabled;
    final effectiveValues = config.resolveEffectiveValues();
    return VfValidatedConfig._(
      appConfig: config,
      activeEnvironment: active,
      environmentRole: role,
      target: target,
      effectiveNamespace: config.effectiveNamespaceFor(selectedName),
      apiBaseUrl: apiBaseUrl,
      effectiveValues: Map.unmodifiable({
        for (final entry in effectiveValues.entries)
          entry.key: _freezeValue(entry.value, 0),
      }),
      effectiveInspectionEnabled: effectiveInspectionEnabled,
      effectiveMcpEnabled: effectiveMcpEnabled,
    );
  }

  /// Validates local settings before loading optional public values once.
  ///
  /// Precedence is defaults, selected environment, source, project overrides,
  /// from lowest to highest. The source may supply up to 64 allowlisted scalar
  /// values. Keys have 1 to 128 code units and strings at most 4096 code units.
  /// Numbers must be finite. Invalid source values always fail validation,
  /// including values shadowed by project overrides.
  ///
  /// [timeout] must be positive. If it elapses, the source receives
  /// cooperative cancellation and any late result is discarded.
  /// [failurePolicy] controls how load errors and timeouts are handled.
  Future<VfValidatedConfig> validateWithSource(
    VfAppConfig config, {
    required VfPublicConfigSource source,
    required Map<String, VfPublicConfigValueType> allowedSourceValues,
    required Duration timeout,
    required VfPublicConfigFailurePolicy failurePolicy,
    String? targetId,
    VfTarget? runtimeTarget,
  }) async {
    final local = validate(
      config,
      targetId: targetId,
      runtimeTarget: runtimeTarget,
    );
    if (timeout <= Duration.zero) {
      throw const VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: _operation,
        message: 'Set a positive public configuration source timeout.',
        context: {'field': 'publicConfigSource'},
      );
    }
    if (allowedSourceValues.length > _maxSourceEntries ||
        allowedSourceValues.keys.any(
          (key) => key.isEmpty || key.length > _maxSourceKeyLength,
        )) {
      throw const VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: _operation,
        message:
            'Declare at most 64 public source keys of 1 to 128 code units.',
        context: {'field': 'publicConfigSource'},
      );
    }
    final allowed = Map<String, VfPublicConfigValueType>.of(
      allowedSourceValues,
    );
    final cancellation = VfCancellationSignal();
    final elapsed = Stopwatch()..start();
    Map<String, Object?>? supplied;
    try {
      supplied = await Future<Map<String, Object?>?>.microtask(
        () => source(cancellation),
      ).timeout(timeout, onTimeout: () => null);
    } on Object {
      if (elapsed.elapsed < timeout) {
        return _handleSourceFailure(local, failurePolicy, timedOut: false);
      }
    }
    if (supplied == null || elapsed.elapsed >= timeout) {
      cancellation.cancel();
      return _handleSourceFailure(local, failurePolicy, timedOut: true);
    }

    Map<String, Object?>? values;
    try {
      values = _readSourceValues(supplied, allowed);
    } on Object {
      // A source map may validate its casts lazily while being traversed.
    }
    if (values == null) {
      throw const VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: _operation,
        message: 'Supply only allowlisted public source keys and values within their declared type and size limits.',
        context: {'field': 'publicConfigSource'},
      );
    }

    return local._withEffectiveValues(
      Map<String, Object?>.unmodifiable({
        ...local.effectiveValues,
        for (final entry in values.entries)
          if (!config.overrides.containsKey(entry.key)) entry.key: entry.value,
      }),
    );
  }

  VfValidatedConfig _handleSourceFailure(
    VfValidatedConfig local,
    VfPublicConfigFailurePolicy policy, {
    required bool timedOut,
  }) {
    if (policy == VfPublicConfigFailurePolicy.useLocalValues) return local;
    throw VfFailure(
      code: timedOut ? sourceTimeoutCode : sourceFailedCode,
      operation: _operation,
      message: timedOut
          ? 'The public configuration source exceeded its startup timeout.'
          : 'The public configuration source could not load values.',
      context: const {'field': 'publicConfigSource'},
    );
  }

  Map<String, Object?>? _readSourceValues(
    Map<String, Object?> supplied,
    Map<String, VfPublicConfigValueType> allowed,
  ) {
    if (supplied.length > _maxSourceEntries) return null;

    final values = <String, Object?>{};
    for (final entry in supplied.entries) {
      final key = entry.key;
      if (key.length > _maxSourceKeyLength ||
          values.length == _maxSourceEntries ||
          values.containsKey(key)) {
        return null;
      }
      final value = entry.value;
      final valid = switch (allowed[key]) {
        VfPublicConfigValueType.boolean => value is bool,
        VfPublicConfigValueType.integer => value is int,
        VfPublicConfigValueType.number => value is num && value.isFinite,
        VfPublicConfigValueType.string =>
          value is String && value.length <= _maxSourceStringLength,
        null => false,
      };
      if (!valid) return null;
      values[key] = value;
    }
    return values;
  }

  VfTarget? _validateTarget(
    String? targetId,
    VfTarget? expected,
    VfTarget? runtime,
    VfTarget? observed,
  ) {
    final configured = targetId == null ? null : VfTarget.tryParse(targetId);
    if (targetId != null && configured == null) {
      throw const VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: _operation,
        message: 'Set targetId to android, ios, web, macos, windows, or linux.',
        context: {'field': 'targetId'},
      );
    }
    final target = configured ?? expected ?? runtime ?? observed;
    for (final candidate in [expected, runtime, observed]) {
      if (candidate != null && candidate != target) {
        throw VfFailure(
          code: VfConfigErrorCodes.identityMismatch,
          operation: _operation,
          message: 'The configured and runtime application targets must match.',
          context: {
            'field': 'targetId',
            'expected': target?.id,
            'actual': candidate.id,
          },
        );
      }
    }
    return target;
  }

  void _validateSchemaVersion(VfAppConfig config) {
    if (config.schemaVersion != vfConfigSchemaVersion) {
      throw VfFailure(
        code: VfConfigErrorCodes.unsupportedSchemaVersion,
        operation: _operation,
        message:
            'Unsupported configuration schema version ${config.schemaVersion}. Expected $vfConfigSchemaVersion.',
        context: {
          'field': 'schemaVersion',
          'actual': config.schemaVersion,
          'expected': vfConfigSchemaVersion,
        },
      );
    }
  }

  void _validateAppId(VfAppConfig config) {
    if (config.appId.trim().isEmpty) {
      throw const VfFailure(
        code: VfConfigErrorCodes.missingRequiredValue,
        operation: _operation,
        message: 'Application ID must be a non-empty string.',
        context: {'field': 'appId'},
      );
    }
  }

  void _validateEnvironmentDeclarations(VfAppConfig config) {
    final seenNormalizedKeys = <String>{};
    for (final entry in config.environments.entries) {
      final normalizedKey = entry.key.trim();
      final normalizedName = entry.value.name.trim();
      if (normalizedKey.isEmpty) {
        throw const VfFailure(
          code: VfConfigErrorCodes.missingRequiredValue,
          operation: _operation,
          message: 'Environment map key must be non-empty.',
          context: {'field': 'environments'},
        );
      }
      if (!seenNormalizedKeys.add(normalizedKey)) {
        throw VfFailure(
          code: VfConfigErrorCodes.invalidValue,
          operation: _operation,
          message: 'Duplicate environment key "$normalizedKey" after trimming.',
          context: {'field': 'environments.$normalizedKey'},
        );
      }
      if (normalizedName.isEmpty || normalizedKey != normalizedName) {
        throw VfFailure(
          code: VfConfigErrorCodes.invalidValue,
          operation: _operation,
          message:
              'Environment map key "$normalizedKey" does not match environment name "$normalizedName".',
          context: {
            'field': 'environments.$normalizedKey.name',
            'key': normalizedKey,
            'name': normalizedName,
          },
        );
      }
      _requireRole(entry.value);
    }
  }

  VfEnvironmentRole _requireRole(VfEnvironmentConfig env) {
    final role = env.resolvedRole;
    final defaultRole = env.defaultRole;
    if (defaultRole != null && role != defaultRole) {
      throw VfFailure(
        code: VfConfigErrorCodes.policyViolation,
        operation: _operation,
        message:
            'Built-in environment "${env.name.trim()}" must use the ${defaultRole.name} role.',
        context: {'field': 'environments.${env.name.trim()}.role'},
      );
    }
    if (role == null) {
      final envName = env.name.trim();
      throw VfFailure(
        code: VfConfigErrorCodes.missingRequiredValue,
        operation: _operation,
        message:
            'Custom environment "$envName" must explicitly declare a canonical VfEnvironmentRole.',
        context: {
          'field': 'environments.$envName.role',
          'environment': envName,
        },
      );
    }
    return role;
  }

  Object? _freezeValue(Object? value, int depth) {
    if (value == null ||
        value is String ||
        value is num ||
        value is bool ||
        value is Uri) {
      return value;
    }
    if (depth < 32) {
      if (value is List<Object?>) {
        return List<Object?>.unmodifiable(
          value.map((item) => _freezeValue(item, depth + 1)),
        );
      }
      if (value is Map<String, Object?>) {
        return Map<String, Object?>.unmodifiable({
          for (final entry in value.entries)
            entry.key: _freezeValue(entry.value, depth + 1),
        });
      }
    }
    throw const VfFailure(
      code: VfConfigErrorCodes.invalidValue,
      operation: _operation,
      message: 'Public configuration values must be scalars or nested lists and string-keyed maps up to 32 levels.',
      context: {'field': 'effectiveValues'},
    );
  }

  VfEnvironmentConfig _validateSelectedEnvironment(
    VfAppConfig config,
    String selectedName,
  ) {
    if (selectedName.isEmpty) {
      throw const VfFailure(
        code: VfConfigErrorCodes.missingRequiredValue,
        operation: _operation,
        message: 'Selected environment must be non-empty.',
        context: {'field': 'selectedEnvironment'},
      );
    }
    final active = config.activeEnvironment;
    if (active == null) {
      throw VfFailure(
        code: VfConfigErrorCodes.unknownEnvironment,
        operation: _operation,
        message: 'Selected environment "$selectedName" is not declared.',
        context: {
          'field': 'selectedEnvironment',
          'selectedEnvironment': selectedName,
          'availableEnvironments': config.environments.keys
              .map((k) => k.trim())
              .toList(),
        },
      );
    }
    return active;
  }

  Uri _validateApiBaseUrl(VfEnvironmentConfig active) {
    final envName = active.name.trim();
    final field = 'environments.$envName.apiBaseUrl';
    final uri = active.apiBaseUrl;
    if (uri == null) {
      throw VfFailure(
        code: VfConfigErrorCodes.missingRequiredValue,
        operation: _operation,
        message: 'API base URL is required for environment "$envName".',
        context: {'field': field, 'environment': envName},
      );
    }
    final origin = safeUriOrigin(uri);
    if (origin == null) {
      throw VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: _operation,
        message:
            'API base URL for environment "$envName" must be an absolute http or https URI with a host.',
        context: {'field': field, 'environment': envName},
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw VfFailure(
        code: VfConfigErrorCodes.invalidValue,
        operation: _operation,
        message:
            'API base URL for environment "$envName" must not embed credentials.',
        context: {'field': field, 'environment': envName, 'apiOrigin': origin},
      );
    }
    return uri;
  }

  void _validateNamespaceIsolation(VfAppConfig config) {
    final seen = <String, String>{};
    for (final entry in config.environments.entries) {
      final envName = entry.key.trim();
      final namespace = config.effectiveNamespaceFor(envName).trim();
      if (namespace.isEmpty) {
        throw VfFailure(
          code: VfConfigErrorCodes.missingRequiredValue,
          operation: _operation,
          message: 'Storage namespace must be non-empty for "$envName".',
          context: {'field': 'environments.$envName.storageNamespace'},
        );
      }
      final normalized = namespace.toLowerCase();
      final existingEnv = seen[normalized];
      if (existingEnv != null) {
        throw VfFailure(
          code: VfConfigErrorCodes.namespaceConflict,
          operation: _operation,
          message:
              'Storage namespace "$namespace" collides between "$existingEnv" and "$envName".',
          context: {
            'field': 'environments.$envName.storageNamespace',
            'namespace': namespace,
            'conflictingEnvironments': [existingEnv, envName],
          },
        );
      }
      seen[normalized] = envName;
    }
  }

  void _validatePlatformIdentities(
    VfAppConfig config,
    VfEnvironmentConfig active,
  ) {
    final seenByTarget = <VfTarget, Map<String, String>>{};
    for (final entry in config.environments.entries) {
      final envName = entry.key.trim();
      final identity = entry.value.platformIdentity;
      if (identity == null) {
        continue;
      }
      _validateExpectedIdentity(envName, identity);
      final canonical = identity.canonicalId.toLowerCase();
      final targetSeen = seenByTarget.putIfAbsent(
        identity.target,
        () => <String, String>{},
      );
      final existingEnv = targetSeen[canonical];
      if (existingEnv != null) {
        throw VfFailure(
          code: VfConfigErrorCodes.duplicatePlatformIdentity,
          operation: _operation,
          message:
              'Platform identity "${identity.canonicalId}" for ${identity.target.name} is duplicated between "$existingEnv" and "$envName".',
          context: {
            'field': 'environments.$envName.platformIdentity',
            'target': identity.target.name,
            'canonicalId': identity.canonicalId,
            'conflictingEnvironments': [existingEnv, envName],
          },
        );
      }
      targetSeen[canonical] = envName;
    }
    final expected = active.platformIdentity;
    final actual = config.actualPlatformIdentity;
    if (expected != null && actual != null) {
      _validateActualIdentityMatch(expected, actual);
    }
  }

  void _validateExpectedIdentity(String envName, VfPlatformIdentity identity) {
    final prefix = 'environments.$envName.platformIdentity';
    if (identity.target == VfTarget.web) {
      if (identity.normalizedWebOrigin == null) {
        throw VfFailure(
          code: VfConfigErrorCodes.invalidValue,
          operation: _operation,
          message:
              'Web platform identity for "$envName" requires a valid http or https webOrigin.',
          context: {'field': '$prefix.webOrigin', 'environment': envName},
        );
      }
      return;
    }
    if (identity.applicationId == null ||
        identity.applicationId!.trim().isEmpty) {
      throw VfFailure(
        code: VfConfigErrorCodes.missingRequiredValue,
        operation: _operation,
        message:
            'Native platform identity for "$envName" requires a non-empty applicationId.',
        context: {'field': '$prefix.applicationId', 'environment': envName},
      );
    }
  }

  void _validateActualIdentityMatch(
    VfPlatformIdentity expected,
    VfPlatformIdentity actual,
  ) {
    if (expected.target != actual.target) {
      throw VfFailure(
        code: VfConfigErrorCodes.identityMismatch,
        operation: _operation,
        message:
            'Actual platform target "${actual.target.name}" does not match expected "${expected.target.name}".',
        context: {
          'field': 'platformIdentity.target',
          'expected': expected.target.name,
          'actual': actual.target.name,
        },
      );
    }
    if (expected.applicationId != null &&
        expected.applicationId!.trim() != actual.applicationId?.trim()) {
      throw VfFailure(
        code: VfConfigErrorCodes.identityMismatch,
        operation: _operation,
        message:
            'Actual applicationId "${actual.applicationId}" does not match expected "${expected.applicationId}".',
        context: {
          'field': 'platformIdentity.applicationId',
          'expected': expected.applicationId,
          'actual': actual.applicationId,
        },
      );
    }
    if (expected.flavor != null &&
        expected.flavor!.trim() != actual.flavor?.trim()) {
      throw VfFailure(
        code: VfConfigErrorCodes.identityMismatch,
        operation: _operation,
        message:
            'Actual native flavor "${actual.flavor}" does not match expected "${expected.flavor}".',
        context: {
          'field': 'platformIdentity.flavor',
          'expected': expected.flavor,
          'actual': actual.flavor,
        },
      );
    }
    if (expected.normalizedWebOrigin != null &&
        expected.normalizedWebOrigin != actual.normalizedWebOrigin) {
      throw VfFailure(
        code: VfConfigErrorCodes.identityMismatch,
        operation: _operation,
        message:
            'Actual Web origin "${actual.normalizedWebOrigin}" does not match expected "${expected.normalizedWebOrigin}".',
        context: {
          'field': 'platformIdentity.webOrigin',
          'expected': expected.normalizedWebOrigin,
          'actual': actual.normalizedWebOrigin,
        },
      );
    }
  }

  void _validateInspectionPolicy(
    VfEnvironmentConfig active,
    VfEnvironmentRole role,
  ) {
    if (role == VfEnvironmentRole.production && active.mcpEnabled) {
      final envName = active.name.trim();
      throw VfFailure(
        code: VfConfigErrorCodes.policyViolation,
        operation: _operation,
        message:
            'Read-only MCP access must remain disabled for production-role environment "$envName".',
        context: {
          'field': 'environments.$envName.mcpEnabled',
          'environment': envName,
          'role': role.name,
        },
      );
    }
  }
}
