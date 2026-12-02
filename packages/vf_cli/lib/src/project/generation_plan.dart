import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dart_style/dart_style.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

import '../../generator.dart';
import '../flutter/flutter_launch_environment.dart';
import 'ai_guidance_generator.dart';
import 'android_environment_patch.dart';
import 'author_kit_scaffold.dart';
import 'environment_manifest.dart';
import 'external_provider_registry.dart';
import 'extension_distribution.dart';
import 'generated_file_transaction.dart';
import 'feature_scaffold.dart';
import 'json_model_recipe.dart';
import 'managed_environment_edit.dart';
import 'managed_environment_manifest.dart' show ManagedEnvironmentManifest;
import 'managed_icon_resources.dart';
import 'module_selection.dart';
import 'page_recipe.dart';
import 'project_generator.dart';
import 'app_feedback_source.dart';
import 'reference_impact.dart';

part 'workspace_provider_proof.dart';

const _planMaxBytes = 4 * 1024 * 1024;
const _projectFileMaxBytes = 1024 * 1024;
const _generatorRegistry = '.vf/generators';
const _templateRegistry = '.vf/templates';
const _selectedTemplatePath = 'vf.template.json';
const _extensionRecipeId = 'vf.project.extension';
const _resolvedPackageGraphPath = '.dart_tool/package_graph.json';
const _projectExtensionProofPaths = {
  _selectedTemplatePath,
  runtimeExtensionRegistryPath,
  runtimeExtensionAggregatePath,
};
const _authorKitCommands = {
  'adapter',
  'generator',
  'template',
  'recipe',
  'inspector',
};
const _pageRecipeId = 'vf.page';
const _maintenanceRecipeId = 'vf.project.maintenance';
const _aiGuidanceRecipeId = 'vf.project.ai_guidance';
const _aiGuidanceManifest = 'docs/vf/guide-manifest.json';
const _aiGuidanceRoot = 'AGENTS.md';
const _aiGuidanceIndex = 'llms.txt';
const _aiGuidanceBasePaths = {
  _aiGuidanceRoot,
  'docs/vf/usage.md',
  'docs/vf/architecture.md',
  '.agents/skills/vf-project/SKILL.md',
};
const _aiGuidanceProfile = 'default';
const _aiGuidanceProofSchema = 2;
const _aiGuidanceManifestMaxBytes = 64 * 1024;
const _settingsRecipeId = 'vf.project.public_setting';
const _environmentRecipeIds = {
  'add': 'vf.project.environment_add',
  'set': 'vf.project.environment_set',
  'remove': 'vf.project.environment_remove',
};
const _pageCapabilitiesYaml = 'navigation, navigation.flutter_mount, state';
List<String> get connectedPageCapabilities => _pageCapabilitiesYaml.split(', ');
// Flutter 3.50.0 create --no-pub seeds only the Flutter SDK dependencies.
const _flutterStarterLockSha256 =
    '1daf9c499f5737a438d3c3bb4ff51984a64bbbcb5a9c6c9958ec28e6069a9b48';
const _pageRecipeYaml =
    '''
schemaVersion: 1
id: vf.page
inputs:
  name: {type: identifier}
  feature: {type: identifier}
  path: {type: string}
  codec: {type: identifier}
requiredCapabilities: [$_pageCapabilitiesYaml]
targets: [android, ios, web]
operations:
  - {type: route.register, id: '{{name}}', path: '{{path}}', codec: '{{codec}}', feature: '{{feature}}'}
  - {type: binding.register, key: '{{name}}.controller', ownerRoute: '{{name}}'}
''';

typedef _DependencyProposal = ({String package, String constraint});
typedef _Project = ({
  Directory root,
  ProjectSettings settings,
  String packageName,
  ModuleSelection selection,
  Map<String, String> providers,
  List<String> targets,
  List<ManagedRouteEntry> routes,
  Map<String, Map<String, Object?>> routeDetails,
  Map<String, ManagedGuardEntry> guards,
  Map<String, String?> witnesses,
  _WorkspaceProof? workspaceProof,
  String pubspec,
  String packageConstraint,
  bool hasFlutterTest,
});

/// A checked request and its separately materialized file effects.
final class GenerationPlan {
  GenerationPlan._({
    required this.root,
    required this.intent,
    required this.writes,
    required this.expectedSha256,
    this.expectedRemovalSha256 = const {},
    required this.expectedWitnessSha256,
    this._workspaceProof,
    required this._postimages,
    required this._dependencies,
    this._pendingResolution = false,
    this._extensionPackageEffects = const [],
  });

  factory GenerationPlan.page(
    Directory directory,
    String name, {
    String? feature,
    String? path,
  }) {
    final id = _pageIdentifier(name, 'page');
    final routePath = path ?? '/${id.replaceAll('_', '-')}';
    final codec = generatorPathParameters(routePath).isEmpty
        ? 'none'
        : 'segments';
    final recipe = GeneratorRecipe.parse(_pageRecipeYaml);
    return _buildPlan(
      directory,
      recipe,
      recipe.normalizeInputs({
        'name': id,
        'feature': _pageIdentifier(feature ?? id, 'feature'),
        'path': routePath,
        'codec': codec,
      }),
    );
  }

  /// Previews exact source changes; approval must replay the local proof.
  factory GenerationPlan.maintenance(
    Directory directory, {
    required String action,
    required String kind,
    required String id,
    String? newName,
  }) {
    if (action != 'rename' && action != 'remove' ||
        (action == 'rename') != (newName != null)) {
      throw const FormatException(
        'Use rename with a new name, or remove without one.',
      );
    }
    final prepared = _prepareProjectMaintenance(
      directory,
      kind: kind,
      id: id,
      newName: newName,
    );
    final impact = prepared.impact;
    final context = prepared.context;
    if (!impact.canApply || context == null) {
      throw FormatException(
        'Use the editor to review these project paths: ${impact.editorPaths.join(', ')}.',
      );
    }
    return _finishOfficialPlan(
      context,
      recipeId: _maintenanceRecipeId,
      recipeSha256: _digest('vf.project.maintenance.v1'),
      inputs: {
        'action': action,
        'kind': impact.kind,
        'id': impact.id,
        'newName': ?impact.newName,
      },
      effects: prepared.writes,
      removals: prepared.removals,
      provedRemovalPaths: prepared.removals.toSet(),
      preserveEffectBytes: prepared.writes
          .map((file) => file.relativePath)
          .toSet(),
      requiredCapabilities: connectedPageCapabilities,
      needsReview: true,
    );
  }

  /// Previews an official recipe through the trusted host catalog.
  factory GenerationPlan.official(
    Directory root,
    String recipeId,
    Map<String, List<String>> tokens,
  ) {
    final descriptor = officialRecipeCatalog[recipeId];
    if (descriptor == null) {
      throw FormatException('Unknown official generator "$recipeId".');
    }
    return GenerationPlan._official(root, descriptor, tokens);
  }

  factory GenerationPlan._official(
    Directory root,
    OfficialRecipeDescriptor descriptor,
    Map<String, List<String>> tokens,
  ) {
    final inputs = descriptor.normalize(tokens);
    if (descriptor.id == _pageRecipeId &&
        inputs.keys.every(const {'name', 'feature', 'path'}.contains)) {
      return GenerationPlan.page(
        root,
        inputs['name']! as String,
        feature: inputs['feature'] as String?,
        path: inputs['path'] as String?,
      );
    }
    try {
      return _buildOfficialPlan(root, descriptor, inputs);
    } on ArgumentError catch (error) {
      throw FormatException(
        error.message is String
            ? error.message as String
            : 'The official recipe inputs could not be rendered.',
      );
    }
  }

  /// Previews the fixed AI guidance outputs through reviewed v2 publication.
  factory GenerationPlan.aiGuidance(
    Directory directory, {
    required List<Map<String, Object?>> commandSchema,
    String profile = _aiGuidanceProfile,
    bool? llms,
  }) {
    final guidance = _deriveAiGuidance(
      directory,
      commandSchema: commandSchema,
      profile: profile,
      llms: llms,
    );
    final edited = guidance.statuses.entries
        .where((entry) => entry.value == 'edited')
        .map((entry) => entry.key)
        .toList();
    if (edited.isNotEmpty) {
      throw FormatException(
        'Move or restore these edited AI guidance files before previewing: ${edited.join(', ')}.',
      );
    }
    final reader = guidance.context.reader;
    return _finishOfficialPlan(
      guidance.context,
      recipeId: _aiGuidanceRecipeId,
      recipeSha256: _digest('vf.project.ai_guidance.v1'),
      inputs: guidance.inputs,
      effects: [
        for (final entry in guidance.outputs.entries)
          if (guidance.statuses[entry.key] != 'current')
            PlannedFileWrite(
              relativePath: entry.key,
              content: entry.value,
              allowOverwrite: reader.hashes[entry.key] != null,
            ),
      ],
      requiredCapabilities: const [],
      needsReview: true,
    );
  }

  /// Previews one checked change in the selected runtime capabilities.
  factory GenerationPlan.capability(Directory root, CapabilityChange change) =>
      _buildCapabilityPlan(root, change);

  /// Previews one inert, explicitly reviewed extension management operation.
  factory GenerationPlan.extension(
    Directory root, {
    required ExtensionKind kind,
    required String action,
    String? id,
    String? source,
    String? capability,
  }) => _buildExtensionPlan(root, (
    kind: kind,
    action: action,
    id: id,
    source: source,
    capability: capability,
  ));

  factory GenerationPlan.installed(
    Directory directory,
    String id,
    Map<String, String> inputs,
  ) {
    final recipe = readInstalledGenerator(directory, id);
    return _buildPlan(directory, recipe, recipe.normalizeInputs(inputs));
  }

  /// Previews one allowlisted key in the manifest and its public env file.
  factory GenerationPlan.publicSetting(
    Directory directory,
    String environment,
    String key,
    String value,
  ) {
    final publicKey = switch (key) {
      'api_url' => 'VF_API_URL',
      'log_level' => 'VF_LOG_LEVEL',
      _ => throw const FormatException(
        'Choose an editable public setting: api_url or log_level.',
      ),
    };
    if (key == 'api_url') {
      final url = Uri.tryParse(value);
      if (url == null ||
          !const {'https', 'http'}.contains(url.scheme) ||
          url.host.isEmpty ||
          url.hasAuthority && url.authority.contains('@') ||
          url.hasQuery ||
          url.hasFragment ||
          _control.hasMatch(value) ||
          RegExp(r'''[\s"'`]''').hasMatch(value)) {
        throw const FormatException(
          'Set api_url to a public HTTP or HTTPS URL without credentials, a query or a fragment.',
        );
      }
    } else if (!_publicLogLevels.contains(value)) {
      throw const FormatException(
        'Set log_level to debug, info, warning or error.',
      );
    }

    final state = readProjectSettings(directory);
    final mapping = state.environments[environment];
    if (mapping is! YamlMap || !_settingName.hasMatch(environment)) {
      throw const FormatException(
        'Choose one declared environment from vf env list.',
      );
    }
    final envPath = _managedSettingsEnvPath(state, environment, mapping);
    final oldEnv = _projectFile(
      state.root,
      envPath,
      flutterLaunchConfigMaxBytes,
    );
    if (oldEnv == null) {
      throw FormatException('Restore the public environment file "$envPath".');
    }
    final identity = _publicAssignment(oldEnv, 'VF_ENV').literal;
    if (_unquoteDefine(identity) != environment) {
      throw FormatException(
        'Set VF_ENV=$environment in the selected managed public file.',
      );
    }
    final launcherWitnesses = _proveSettingsLaunchers(state);
    final newYaml = _replaceYamlSetting(
      state.manifestSource,
      mapping,
      key,
      value,
    );
    final newEnv = _replacePublicDefine(oldEnv, publicKey, value);
    _verifyLaunchConfigBytes('vf.yaml', newYaml);
    _verifyLaunchConfigBytes(envPath, newEnv);
    final oldFiles = {'vf.yaml': state.manifestSource, envPath: oldEnv};
    final newFiles = {'vf.yaml': newYaml, envPath: newEnv};
    final writes = [
      for (final entry in newFiles.entries)
        if (oldFiles[entry.key] != entry.value)
          PlannedFileWrite(
            relativePath: entry.key,
            content: entry.value,
            allowOverwrite: true,
          ),
    ];
    final preimages = {
      for (final write in writes)
        write.relativePath: _digest(oldFiles[write.relativePath]!),
    };
    final witnesses = {
      starterSelectionPath: _digest(state.selectionSource),
      _starterConfigPath: _proveCompiledStarterConfig(state),
      if (state.template case final template?)
        _selectedTemplatePath: _digest(template.canonicalText),
      if (_projectFile(state.root, runtimeExtensionRegistryPath)
          case final registry?)
        runtimeExtensionRegistryPath: _digest(registry),
      for (final path in _runtimeHookPaths(
        state.runtimeExtensions.installed.keys,
      ))
        path: null,
      ...launcherWitnesses,
      for (final entry in oldFiles.entries)
        if (!preimages.containsKey(entry.key)) entry.key: _digest(entry.value),
    };
    return GenerationPlan._(
      root: state.root,
      intent: Map.unmodifiable({
        'schemaVersion': 1,
        'recipeId': _settingsRecipeId,
        'projectRoot': state.root.path,
        'inputs': {'environment': environment, 'key': key, 'value': value},
        'targets': state.targets,
        'preimages': preimages,
        'witnesses': witnesses,
      }),
      writes: List.unmodifiable(writes),
      expectedSha256: Map.unmodifiable(preimages),
      expectedWitnessSha256: Map.unmodifiable(witnesses),
      postimages: {
        for (final write in writes) write.relativePath: _digest(write.content),
      },
      dependencies: const [],
    );
  }

  /// Routes public scalar updates through the current projection. Historical
  /// projects outside the qualified workflow keep their original recipe.
  factory GenerationPlan.environmentSetting(
    Directory directory,
    String environment,
    String key,
    String value,
  ) {
    if (key == 'api_url' || key == 'log_level') {
      final state = readProjectSettings(directory);
      if (state.catalog == null && !_isWebOnlyStarter(state)) {
        return GenerationPlan.publicSetting(directory, environment, key, value);
      }
    }
    final Object typed = switch (key) {
      'web_port' =>
        int.tryParse(value) ??
            (throw const FormatException('Supply an integer for web_port.')),
      'debug_inspection' ||
      'mcp_enabled' ||
      'log_console' ||
      'log_export' => switch (value) {
        'true' => true,
        'false' => false,
        _ => throw FormatException('Supply true or false for $key.'),
      },
      _ => value,
    };
    return GenerationPlan.managedEnvironment(directory, 'set', {
      'name': environment,
      'field': key,
      'value': typed,
    });
  }

  /// Materializes one managed environment change from public typed inputs.
  factory GenerationPlan.managedEnvironment(
    Directory directory,
    String action,
    Map<String, Object?> inputs,
  ) {
    final root = canonicalGenerationRoot(directory);
    final reader = _environmentReader(root);
    final (
      observed: observed,
      bytes: inspectBytes,
      iconBytes: _,
      text: inspect,
      requiredText: readRequired,
    ) = reader;

    final state = _readProjectSettings(
      root,
      readRequired,
      readOptional: inspect,
    );
    _witnessRuntimeHookAbsence(state.runtimeExtensions.installed.keys, inspect);
    final before =
        state.catalog ?? ManagedEnvironmentManifest.parse(state.manifestSource);
    final name = inputs['name'];
    if (name is! String || !EnvironmentManifest.isEnvironmentId(name)) {
      throw const FormatException('Use a safe environment ID.');
    }
    final nativeTargets = _managedNativeTargets(state.targets);
    final ({ManagedEnvironmentManifest after, String? field, String? copyFrom})
    edit;
    final Map<String, Object?> normalizedInputs;
    switch (action) {
      case 'add':
        final role = inputs['role'];
        final from = inputs['from'];
        final values = inputs['values'];
        final parsedRole = EnvironmentRole.values
            .where((candidate) => candidate.name == role)
            .singleOrNull;
        if (parsedRole == null ||
            from != null && from is! String ||
            values is! Map<String, Object?> ||
            values.values.any((value) => !_isPublicScalar(value))) {
          throw const FormatException(
            'Supply a valid role and typed public settings for the environment.',
          );
        }
        _requireQualifiedEnvironmentFields(values.keys, nativeTargets);
        _requireSafeApiUrl(values['api_url']);
        normalizedInputs = {
          'name': name,
          'from': ?from,
          'role': parsedRole.name,
          'values': Map<String, Object?>.unmodifiable(values),
        };
        edit = (
          after: before.add(
            name,
            from: from as String?,
            role: parsedRole,
            values: values,
          ),
          field: null,
          copyFrom: from,
        );
      case 'set':
        final field = inputs['field'];
        final value = inputs['value'];
        if (field is! String || !_isPublicScalar(value)) {
          throw const FormatException(
            'Supply one typed public environment setting.',
          );
        }
        _requireQualifiedEnvironmentFields([field], nativeTargets);
        if (field == 'api_url') _requireSafeApiUrl(value);
        normalizedInputs = {'name': name, 'field': field, 'value': value};
        edit = (
          after: before.set(name, field, value),
          field: field,
          copyFrom: null,
        );
      case 'remove':
        final replacement = inputs['default'];
        if (replacement != null && replacement is! String) {
          throw const FormatException(
            'Supply a valid replacement default environment.',
          );
        }
        if (replacement == null &&
            name == before.manifest.defaultEnvironment &&
            before.manifest.environments.length > 1) {
          throw const FormatException(
            'Choose another declared environment with --default before removing the current default.',
          );
        }
        normalizedInputs = {'name': name, 'default': ?replacement};
        edit = (
          after: before.remove(
            name,
            replacementDefault: replacement as String?,
          ),
          field: null,
          copyFrom: null,
        );
      default:
        throw const FormatException(
          'Choose add, set or remove for a managed environment plan.',
        );
    }

    _requireManagedEnvironmentTree(state, inspect);
    final native = _nativeEnvironmentArtifacts(
      root,
      before.manifest,
      edit.after.manifest,
      nativeTargets,
      reader: reader,
    );
    final legacy = state.catalog == null;
    final beforeArtifacts = {
      ...renderManagedEnvironmentArtifacts(
        before,
        state.selection,
        sourceVersion: state.sourceVersion,
        legacyStarter: legacy,
        extensions: state.extensions,
        template: state.template,
        generatedExtensions: _hasRuntimeStartup(state.runtimeExtensions),
      ),
      ...native.before,
      'config/.env.example': (legacy ? state.manifest : before.manifest)
          .renderEnvExample(),
    };
    final afterArtifacts = {
      ...renderManagedEnvironmentArtifacts(
        edit.after,
        state.selection,
        sourceVersion: state.sourceVersion,
        extensions: state.extensions,
        template: state.template,
        generatedExtensions: _hasRuntimeStartup(state.runtimeExtensions),
      ),
      ...native.after,
      'config/.env.example': edit.after.manifest.renderEnvExample(),
    };
    for (final entry in beforeArtifacts.entries) {
      if (readRequired(entry.key) != entry.value) {
        throw FormatException(
          'Restore the managed "${entry.key}" before planning environment changes.',
        );
      }
    }
    _verifyStarterSources(state, readRequired);
    readRequired('pubspec.yaml');

    final launchers = {
      ..._managedLauncherPaths(
        root,
        removing:
            action == 'remove' ||
            edit.field == 'flavor' ||
            edit.field == 'ios_scheme',
      ),
      ...native.retainedLaunchers,
    };
    for (final path in {
      ...afterArtifacts.keys,
      ...launchers,
      for (final spec in before.manifest.environments) spec.envFile,
      for (final spec in edit.after.manifest.environments) spec.envFile,
    }) {
      inspectBytes(path);
    }
    final materialized = planManagedEnvironmentEdit(
      originalYaml: state.manifestSource,
      before: before,
      after: edit.after,
      name: name,
      field: edit.field,
      copyFrom: edit.copyFrom,
      beforeArtifacts: beforeArtifacts,
      afterArtifacts: afterArtifacts,
      inspectedFiles: observed,
      launcherPaths: launchers,
      qualifiedNativeTargets: nativeTargets,
      nativeWitnessPaths: native.witnesses,
    );
    final writes = {
      for (final write in materialized.writes)
        write.relativePath: write.content,
    };
    _verifyLaunchConfigBytes(
      'vf.yaml',
      writes['vf.yaml'] ?? state.manifestSource,
    );
    for (final env in materialized.manifest.manifest.environments) {
      _verifyPublicEnvironment(
        env,
        writes[env.envFile] ?? inspect(env.envFile),
      );
    }
    final postimages = Map<String, String>.unmodifiable(
      writes.map((path, content) => MapEntry(path, _digest(content))),
    );
    final witnesses = {
      ...materialized.expectedWitnessSha256,
      for (final MapEntry(:key, :value) in observed.entries)
        if (!materialized.expectedSha256.containsKey(key) &&
            !materialized.expectedRemovalSha256.containsKey(key))
          key: value == null ? null : sha256.convert(value).toString(),
    };
    try {
      GeneratedFileTransaction.validateReviewedFilePaths(
        writes: materialized.writes,
        removalPaths: materialized.expectedRemovalSha256.keys,
        witnessPaths: witnesses.keys,
      );
    } on TransactionException catch (error) {
      throw FormatException(error.message);
    }
    final plan = GenerationPlan._(
      root: root,
      intent: Map.unmodifiable({
        'schemaVersion': 1,
        'recipeId': _environmentRecipeIds[action]!,
        'projectRoot': root.path,
        'inputs': Map<String, Object?>.unmodifiable(normalizedInputs),
        'targets': state.targets,
        'preimages': materialized.expectedSha256,
        'postimages': postimages,
        'removals': materialized.expectedRemovalSha256,
        'witnesses': witnesses,
      }),
      writes: materialized.writes,
      expectedSha256: materialized.expectedSha256,
      expectedRemovalSha256: materialized.expectedRemovalSha256,
      expectedWitnessSha256: Map.unmodifiable(witnesses),
      postimages: postimages,
      dependencies: const [],
    );
    if (utf8.encode(jsonEncode(plan.toJson())).length > _planMaxBytes) {
      throw const FormatException(
        'The managed environment plan exceeds the plan size limit.',
      );
    }
    return plan;
  }

  /// Rebuild an untrusted saved plan from the current sources and preimages.
  factory GenerationPlan.reviewed(
    Directory directory,
    String planPath,
    String approval, {
    List<Map<String, Object?>> Function()? aiCommandSchema,
  }) {
    if (_shaPattern.stringMatch(approval) != approval) {
      throw const FormatException(
        'Supply the full lowercase plan ID to --approve.',
      );
    }
    final source = File.fromUri(
      directory.absolute.uri.resolveUri(Uri.file(planPath)),
    );
    final document = jsonDecode(_requiredFile(source, _planMaxBytes));
    if (document is! Map<String, Object?> ||
        !const {1, 2}.contains(document['schemaVersion']) ||
        document['planId'] != approval ||
        document['intent'] is! Map<String, Object?>) {
      throw const FormatException(
        'The reviewed plan and approval ID must match.',
      );
    }
    final intent = document['intent']! as Map<String, Object?>;
    final recipeId = intent['recipeId'];
    final inputs = intent['inputs'];
    final root = canonicalGenerationRoot(directory);
    if (intent['projectRoot'] != root.path ||
        recipeId is! String ||
        inputs is! Map<String, Object?>) {
      throw const FormatException(
        'The reviewed plan belongs to a different project or has invalid inputs.',
      );
    }
    final GenerationPlan rebuilt;
    if (document['schemaVersion'] == 2) {
      if (recipeId == _aiGuidanceRecipeId) {
        final profile = inputs['profile'];
        final llms = inputs['llms'];
        if (profile is! String || llms is! bool || aiCommandSchema == null) {
          throw const FormatException(
            'Replay AI guidance with the registered VF command schema and checked profile settings.',
          );
        }
        rebuilt = GenerationPlan.aiGuidance(
          root,
          profile: profile,
          llms: llms,
          commandSchema: aiCommandSchema(),
        );
      } else if (recipeId == _extensionRecipeId) {
        rebuilt = _buildExtensionPlan(root, _replayExtension(inputs));
      } else if (recipeId == _capabilityRecipeId) {
        rebuilt = GenerationPlan.capability(root, _replayCapability(inputs));
      } else if (recipeId == _maintenanceRecipeId) {
        final action = inputs['action'];
        final kind = inputs['kind'];
        final id = inputs['id'];
        final newName = inputs['newName'];
        if (action is! String ||
            kind is! String ||
            id is! String ||
            newName != null && newName is! String) {
          throw const FormatException(
            'The reviewed maintenance inputs are invalid.',
          );
        }
        rebuilt = GenerationPlan.maintenance(
          root,
          action: action,
          kind: kind,
          id: id,
          newName: newName as String?,
        );
      } else {
        final descriptor = recipeId == _pageRecipeId
            ? _pageRecipeForDigest(intent['recipeSha256'])
            : officialRecipeCatalog[recipeId];
        if (descriptor == null) {
          throw const FormatException(
            'Unknown official recipe in reviewed plan.',
          );
        }
        rebuilt = GenerationPlan._official(
          root,
          descriptor,
          descriptor.replayTokens(inputs),
        );
      }
    } else if (recipeId == _pageRecipeId) {
      final name = inputs['name'];
      final feature = inputs['feature'];
      final path = inputs['path'];
      if (name is! String || feature is! String || path is! String) {
        throw const FormatException('The reviewed page inputs are invalid.');
      }
      rebuilt = GenerationPlan.page(root, name, feature: feature, path: path);
    } else if (recipeId == _settingsRecipeId) {
      final environment = inputs['environment'];
      final key = inputs['key'];
      final value = inputs['value'];
      if (environment is! String || key is! String || value is! String) {
        throw const FormatException(
          'The reviewed public setting inputs are invalid.',
        );
      }
      rebuilt = GenerationPlan.publicSetting(root, environment, key, value);
    } else if (_environmentRecipeIds.containsValue(recipeId)) {
      final action = _environmentRecipeIds.entries
          .singleWhere((entry) => entry.value == recipeId)
          .key;
      rebuilt = GenerationPlan.managedEnvironment(root, action, inputs);
    } else {
      final recipe = readInstalledGenerator(
        root,
        recipeId,
        requireQualifiedId: true,
      );
      if (recipe.sourceSha256 != intent['recipeSha256']) {
        throw const FormatException(
          'The installed generator descriptor changed. Preview again and approve the new plan.',
        );
      }
      final normalized = recipe.normalizeInputs({
        for (final MapEntry(:key, :value) in inputs.entries)
          key: switch (value) {
            String() || int() || bool() => value.toString(),
            _ => throw const FormatException(
              'The reviewed inputs are invalid.',
            ),
          },
      });
      rebuilt = _buildPlan(root, recipe, normalized);
    }
    if (rebuilt.id != approval || !_sameJson(document, rebuilt.toJson())) {
      throw const FormatException(
        'The reviewed plan is stale or its intent or effects changed. Preview again and approve the new plan.',
      );
    }
    return rebuilt;
  }

  final Directory root;
  final Map<String, Object?> intent;
  final List<PlannedFileWrite> writes;
  final Map<String, String?> expectedSha256;
  final Map<String, String> expectedRemovalSha256;
  final Map<String, String?> expectedWitnessSha256;
  final _WorkspaceProof? _workspaceProof;

  /// Rechecks resolved workspace dependencies at the file settlement boundary.
  void Function()? get recheckWorkspaceResolution {
    final proof = _workspaceProof;
    if (proof == null) return null;
    return () {
      try {
        if (proof.readDigest() == proof.digest) return;
      } on FormatException {
        // The resolution is no longer eligible.
      } on FileSystemException {
        // A required workspace input became unavailable.
      }
      throw const TransactionException(
        'Workspace dependency resolution changed since review. Preview again.',
      );
    };
  }

  final Map<String, String> _postimages;
  final List<_DependencyProposal> _dependencies;

  final bool _pendingResolution;
  final List<Map<String, Object?>> _extensionPackageEffects;

  bool get requiresDependencyResolution =>
      _pendingResolution || _dependencies.isNotEmpty;

  bool get requiresReview =>
      requiresDependencyResolution || intent['requiresReview'] == true;

  String get id => _digest(_canonicalJson(intent));

  /// The rebuilt, immutable dependency proposals for an approved resolver.
  List<Map<String, Object?>> get dependencyEffects => List.unmodifiable(
    _dependencyEffects.map(
      (effect) => _freezeJson(effect)! as Map<String, Object?>,
    ),
  );

  /// Exact rebuilt postimages of files this plan writes.
  Map<String, String> get postimageSha256 => Map.unmodifiable(_postimages);

  List<Map<String, Object?>> get _dependencyEffects => [
    for (final dependency in _dependencies)
      {
        'package': dependency.package,
        'source': 'hosted',
        'constraint': dependency.constraint,
        'buildHooks': 'unverified',
        'resolution': 'requires_separate_approval',
      },
    ..._extensionPackageEffects,
  ];

  Map<String, Object?> toJson() {
    final schemaVersion = intent['schemaVersion'];
    final managed = _environmentRecipeIds.containsValue(intent['recipeId']);
    final effects = [
      for (final write in writes)
        {
          'path': write.relativePath,
          'beforeSha256': expectedSha256[write.relativePath],
          'afterSha256': _postimages[write.relativePath],
          if (managed || schemaVersion == 2)
            'disposition': expectedSha256[write.relativePath] == null
                ? 'add'
                : 'write',
          if (schemaVersion != 2 &&
              !managed &&
              intent['recipeId'] != _settingsRecipeId)
            'content': write.content,
        },
      for (final MapEntry(:key, :value) in expectedRemovalSha256.entries)
        {
          'path': key,
          'beforeSha256': value,
          'afterSha256': null,
          'disposition': 'remove',
        },
    ];
    return {
      'schemaVersion': schemaVersion == 2 ? 2 : 1,
      'status': 'ok',
      'planId': id,
      'intent': intent,
      'realizedDigest': _digest(
        _canonicalJson({
          'effects': effects,
          'dependencyProposals': _dependencyEffects,
        }),
      ),
      'effects': effects,
      'dependencyProposals': _dependencyEffects,
    };
  }

  String describe() {
    return [
      'Plan $id',
      for (final write in writes) write.relativePath,
      for (final path in expectedRemovalSha256.keys) 'Remove $path',
      if (_pendingResolution) 'Resolve and verify the staged package graph after applying the reviewed files.',
      for (final effect in _extensionPackageEffects)
        'Proposed dependency ${effect['action']} ${effect['package']} at ${effect['path']}.',
      for (final dependency in _dependencies)
        'Proposed hosted dependency ${dependency.package} ${dependency.constraint}; resolution and build hooks require separate review.',
    ].join('\n');
  }
}

const _capabilityRecipeId = 'vf.project.capability';
const _officialMarkerPaths = [
  'vf.yaml',
  starterSelectionPath,
  'lib/framework/vf.dart',
  _starterConfigPath,
  managedRoutesPath,
  generatedModulesPath,
  generatedLocalizationPath,
];

/// Whether any known VF marker rules out the completely unmanaged lane.
bool hasVfGenerationMarkers(Directory directory) {
  final root = canonicalGenerationRoot(directory);
  return _officialMarkerPaths.any((path) => _checkedPath(root, path).exists) ||
      _projectExtensionProofPaths.any(
        (path) => _checkedPath(root, path).exists,
      ) ||
      _checkedPath(root, _generatorRegistry, isDirectory: true).exists;
}

enum _OfficialProjectMode { managedStarter, dartPackage, authorParent }

typedef _OfficialReader = ({
  Map<String, String?> hashes,
  String? Function(String path, [int limit]) read,
  String Function(String path, [int limit]) require,
  String? Function(String path, [int limit]) readSha256,
});

_OfficialReader _officialReader(Directory root) {
  final cache = <String, List<int>?>{};
  final hashes = <String, String?>{};
  List<int>? readBytes(String path, int limit) {
    _validateOfficialReadPath(path);
    final bytes = cache.putIfAbsent(
      path,
      () => _projectFileBytes(root, path, limit),
    );
    if (bytes == null) {
      hashes[path] = null;
      return null;
    }
    if (bytes.length > limit) {
      throw FormatException('File "$path" exceeds the allowed size.');
    }
    hashes.putIfAbsent(path, () => sha256.convert(bytes).toString());
    return bytes;
  }

  String? read(String path, [int limit = _projectFileMaxBytes]) {
    final bytes = readBytes(path, limit);
    return bytes == null ? null : _decodeProjectText(bytes, path);
  }

  String? readSha256(String path, [int limit = _projectFileMaxBytes]) {
    readBytes(path, limit);
    return hashes[path];
  }

  String require(String path, [int limit = _projectFileMaxBytes]) =>
      read(path, limit) ??
      (throw FormatException('Restore the required local file "$path".'));

  return (hashes: hashes, read: read, require: require, readSha256: readSha256);
}

void _validateOfficialReadPath(String path) {
  final components = path.split('/');
  if (path.isEmpty ||
      path.length > 900 ||
      components.any(
        (part) =>
            part.trim() != part ||
            part.endsWith('.') ||
            _officialReadSegment.stringMatch(part) != part ||
            _deviceName.hasMatch(part.split('.').first),
      )) {
    throw const FormatException(
      'Use a canonical file path inside the project.',
    );
  }
}

final _officialReadSegment = RegExp(r'^[a-zA-Z0-9_. @+-]{1,255}$');
final _deviceName = RegExp(
  r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])$',
  caseSensitive: false,
);
const _sampleLimit = 256 * 1024;

typedef _OfficialContext = ({
  Directory root,
  _OfficialReader reader,
  _OfficialProjectMode mode,
  _Project? project,
  String packageName,
  YamlMap? pubspec,
});

_OfficialContext _officialContext(Directory directory, String recipe) {
  final root = canonicalGenerationRoot(directory);
  final reader = _officialReader(root);
  if (_authorKitCommands.contains(recipe)) {
    return (
      root: root,
      reader: reader,
      mode: _OfficialProjectMode.authorParent,
      project: null,
      packageName: '',
      pubspec: null,
    );
  }
  var marker = false;
  for (final path in _officialMarkerPaths) {
    if (reader.read(path) != null) marker = true;
  }
  marker =
      marker ||
      _projectExtensionProofPaths.any(
        (path) => _checkedPath(root, path).exists,
      ) ||
      _checkedPath(root, _generatorRegistry, isDirectory: true).exists;
  final project = marker ? _readProject(root, reader: reader) : null;
  final pubspec = _readYaml(reader.require('pubspec.yaml'), 'pubspec.yaml');
  final packageName = pubspec is YamlMap ? pubspec['name'] : null;
  if (pubspec is! YamlMap ||
      packageName is! String ||
      EnvironmentManifest.validateProjectName(packageName).isNotEmpty) {
    throw const FormatException('Choose a package with a valid pubspec name.');
  }
  return (
    root: root,
    reader: reader,
    mode: marker
        ? _OfficialProjectMode.managedStarter
        : _OfficialProjectMode.dartPackage,
    project: project,
    packageName: packageName,
    pubspec: pubspec,
  );
}

_Project _requireManaged(_OfficialContext context, String recipe) =>
    context.project ??
    (throw FormatException(
      'The "$recipe" recipe needs an intact generated VF starter.',
    ));

bool _sdkDependency(Object? section, String package) =>
    section is YamlMap &&
    section[package] is YamlMap &&
    (section[package] as YamlMap)['sdk'] == 'flutter';

String _testLibrary(_OfficialContext context, {bool flutter = false}) {
  final dev = context.pubspec?['dev_dependencies'];
  if (_sdkDependency(dev, 'flutter_test')) {
    return 'package:flutter_test/flutter_test.dart';
  }
  if (!flutter && dev is YamlMap && dev.containsKey('test')) {
    return 'package:test/test.dart';
  }
  throw FormatException(
    'Declare ${flutter ? 'flutter_test from the Flutter SDK' : 'test or flutter_test'} in dev_dependencies.',
  );
}

bool _hasDevelopmentDependency(_OfficialContext context, String name) {
  final dev = context.pubspec?['dev_dependencies'];
  return dev is YamlMap && dev.containsKey(name);
}

TemplateLayout _projectLayout(_Project? project) =>
    project?.settings.template?.templateLayout ?? TemplateLayout.standard;

bool _hasRuntimeStartup(ProjectRuntimeExtensions runtime) =>
    runtime.replacements.isNotEmpty;

Set<String> _displacedRuntimeProviders(ProjectRuntimeExtensions runtime) => {
  for (final replacements in runtime.replacements.values)
    ...replacements.values,
};

bool _supportsEffectiveTarget(
  ModuleSelection official,
  ProjectRuntimeExtensions runtime,
  String capability,
  String target,
) => runtime.providers.containsKey(capability)
    ? runtime.supportsTarget(capability, target)
    : official.supportsPlanningTarget(capability, target);

bool _supportsProjectTarget(
  _Project project,
  String capability,
  String target,
) => _supportsEffectiveTarget(
  project.selection,
  project.settings.runtimeExtensions,
  capability,
  target,
);

void _verifyTemplateRequirements(
  ExtensionBundle? template,
  List<String> targets,
  ModuleSelection official,
  ProjectRuntimeExtensions runtime,
) {
  if (template == null) return;
  final providers = {
    ...ModuleSelection.mandatoryCapabilities,
    ...official.planningProviders.keys,
    ...runtime.providers.keys,
  };
  if (targets.any((target) => !template.targets.contains(target))) {
    throw FormatException(
      'Template "${template.id}" does not support all project targets.',
    );
  }
  for (final capability in template.requiredCapabilities) {
    if (!providers.contains(capability) ||
        targets.any(
          (target) =>
              !_supportsEffectiveTarget(official, runtime, capability, target),
        )) {
      throw FormatException(
        'Template "${template.id}" requires "$capability" on all project targets.',
      );
    }
  }
}

void _requireCapabilities(_Project project, Iterable<String> ids) {
  for (final capability in ids) {
    if (!project.providers.containsKey(capability)) {
      throw FormatException(
        'The project lacks the required VF capability "$capability". Choose a compatible provider.',
      );
    }
    if (project.targets.every(
      (target) => !_supportsProjectTarget(project, capability, target),
    )) {
      throw FormatException(
        'Capability "$capability" has no compatible project target.',
      );
    }
  }
}

String _name(String value, String label) => _pageIdentifier(value, label);

final _capabilityPattern = RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)*$');
final _symbolPattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,127}$');

String _capabilityId(String value) {
  if (value.length > 100 || _capabilityPattern.stringMatch(value) != value) {
    throw const FormatException('Use a lowercase capability ID.');
  }
  return value;
}

String _pascal(String name) => name
    .split('_')
    .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
    .join();

List<String> _orderedIds(Object? input, String Function(String) normalize) {
  final values = (input as List<String>? ?? const []).map(normalize).toList()
    ..sort();
  if (values.toSet().length != values.length) {
    throw const FormatException('Duplicate entries in the recipe input.');
  }
  return values;
}

GenerationPlan _finishOfficialPlan(
  _OfficialContext context, {
  required String recipeId,
  required String recipeSha256,
  required Map<String, Object?> inputs,
  required Iterable<PlannedFileWrite> effects,
  required Iterable<String> requiredCapabilities,
  List<Map<String, Object?>> operations = const [],
  List<_DependencyProposal> dependencies = const [],
  List<String> removals = const [],
  Set<String> provedRemovalPaths = const {},
  bool pendingResolution = false,
  bool needsReview = false,
  Set<String> extensionEffectPaths = const {},
  Set<String> preserveEffectBytes = const {},
  List<Map<String, Object?>> extensionPackageEffects = const [],
}) {
  final aiGuidance = recipeId == _aiGuidanceRecipeId;
  final aiPaths = aiGuidance
      ? {_aiGuidanceManifest, ..._aiGuidancePaths(inputs['llms'] == true)}
      : const <String>{};
  final writes = [
    for (final effect in effects)
      PlannedFileWrite(
        relativePath: effect.relativePath,
        content:
            (aiPaths.contains(effect.relativePath) ||
                extensionEffectPaths.contains(effect.relativePath) ||
                preserveEffectBytes.contains(effect.relativePath))
            ? effect.content
            : _formattedOfficialOutput(effect),
        allowOverwrite: effect.allowOverwrite,
      ),
  ]..sort((a, b) => a.relativePath.compareTo(b.relativePath));
  _verifyWritePaths(writes);
  final expected = <String, String?>{};
  final postimages = <String, String>{};
  var total = 0;
  for (final effect in writes) {
    final path = effect.relativePath;
    _validateOfficialReadPath(path);
    if (aiGuidance && !aiPaths.contains(path)) {
      throw const FormatException('Unexpected AI guidance write.');
    }
    if (effect.allowOverwrite) {
      if (!(aiPaths.contains(path) ||
              extensionEffectPaths.contains(path) ||
              _managedOfficialEffect(context, path)) ||
          context.reader.hashes[path] == null) {
        throw FormatException('Unproved managed rewrite "$path".');
      }
    } else {
      if (!aiPaths.contains(path) && !extensionEffectPaths.contains(path)) {
        _validateOfficialOutput(context, path, inputs['name'] as String?);
      }
      if (context.reader.read(path) != null) {
        throw FormatException(
          'The additive destination "$path" already exists.',
        );
      }
    }
    expected[path] = context.reader.hashes[path];
    final bytes = utf8.encode(effect.content);
    total += bytes.length;
    postimages[path] = sha256.convert(bytes).toString();
  }
  if (total > _projectFileMaxBytes) {
    throw const FormatException('The generated file effects exceed 1 MiB.');
  }
  final removed = <String, String>{};
  for (final path in removals.toList()..sort()) {
    _validateOfficialReadPath(path);
    if (aiGuidance) {
      throw const FormatException('AI guidance cannot remove files.');
    }
    if (!(provedRemovalPaths.contains(path) ||
            extensionEffectPaths.contains(path) ||
            path == managedRoutesPath &&
                _managedOfficialEffect(context, path)) ||
        expected.containsKey(path) ||
        context.reader.hashes[path] == null) {
      throw FormatException('Unproved managed removal "$path".');
    }
    removed[path] = context.reader.hashes[path]!;
  }
  final project = context.project;
  final keys = context.reader.hashes.keys.toList()..sort();
  final witnesses = {for (final key in keys) key: context.reader.hashes[key]};
  final applyWitnesses = Map<String, String?>.unmodifiable({
    if (project != null)
      for (final path in _projectExtensionProofPaths)
        if (!witnesses.containsKey(path) &&
            !expected.containsKey(path) &&
            !removed.containsKey(path))
          path: null,
    for (final entry in witnesses.entries)
      if (!expected.containsKey(entry.key) && !removed.containsKey(entry.key))
        entry.key: entry.value,
  });
  try {
    GeneratedFileTransaction.validateReviewedFilePaths(
      writes: writes,
      removalPaths: removed.keys,
      witnessPaths: applyWitnesses.keys,
    );
  } on TransactionException catch (error) {
    throw FormatException(error.message);
  }
  final review =
      needsReview ||
      context.mode != _OfficialProjectMode.managedStarter ||
      dependencies.isNotEmpty ||
      pendingResolution;
  final plan = GenerationPlan._(
    root: context.root,
    intent: {
      'schemaVersion': 2,
      'recipeId': recipeId,
      'recipeSha256': recipeSha256,
      'template': project == null
          ? context.mode.name
          : project.settings.template?.id ?? 'vf.feature_first',
      'projectMode': context.mode.name,
      'projectRoot': context.root.path,
      if (context.packageName.isNotEmpty) 'projectPackage': context.packageName,
      'toolchain': {'host': Platform.operatingSystem, 'dart': Platform.version},
      'inputs': inputs,
      'requiresReview': review,
      'providers': project?.providers ?? const <String, String>{},
      'providerTargets': {
        if (project != null)
          for (final capability in project.providers.keys)
            capability: [
              for (final target in project.targets)
                if (_supportsProjectTarget(project, capability, target)) target,
            ],
      },
      'requiredCapabilities': requiredCapabilities.toSet().toList()..sort(),
      'targets': project?.targets ?? const <String>[],
      'witnessSha256': witnesses,
      if (project?.workspaceProof case final proof?)
        'workspaceResolutionSha256': proof.digest,
      'operations': [
        for (final effect in writes)
          {
            'type': effect.allowOverwrite ? 'file.rewrite' : 'file.create',
            'path': effect.relativePath,
          },
        for (final path in removed.keys) {'type': 'file.remove', 'path': path},
        ...operations,
      ],
      'authorizedEffects': [
        for (final effect in writes)
          {
            'path': effect.relativePath,
            'expectedSha256': expected[effect.relativePath],
            'postimageSha256': postimages[effect.relativePath],
          },
        for (final entry in removed.entries)
          {
            'path': entry.key,
            'expectedSha256': entry.value,
            'postimageSha256': null,
          },
      ],
      if (pendingResolution) 'resolution': 'requires_separate_approval',
      if (extensionPackageEffects.isNotEmpty)
        'packageEffects': extensionPackageEffects,
    },
    writes: List.unmodifiable(writes),
    expectedSha256: Map.unmodifiable(expected),
    expectedRemovalSha256: Map.unmodifiable(removed),
    expectedWitnessSha256: applyWitnesses,
    workspaceProof: project?.workspaceProof,
    postimages: Map.unmodifiable(postimages),
    dependencies: List.unmodifiable(dependencies),
    pendingResolution: pendingResolution,
    extensionPackageEffects: List.unmodifiable(extensionPackageEffects),
  );
  if (utf8.encode(jsonEncode(plan.toJson())).length > _planMaxBytes) {
    throw const FormatException(
      'The complete generation preview exceeds 4 MiB.',
    );
  }
  return plan;
}

/// Checks the planned guidance bytes and their ownership without writing.
Map<String, Object?> inspectAiGuidance(
  Directory directory, {
  required List<Map<String, Object?>> commandSchema,
}) {
  final guidance = _deriveAiGuidance(
    directory,
    commandSchema: commandSchema,
    profile: _aiGuidanceProfile,
  );
  return {
    'schemaVersion': 1,
    'profile': guidance.inputs['profile'],
    'llms': guidance.inputs['llms'],
    'current': guidance.statuses.values.every((state) => state == 'current'),
    'outputs': [
      for (final entry in guidance.statuses.entries)
        {'path': entry.key, 'status': entry.value},
    ],
  };
}

Set<String> _aiGuidancePaths(bool llms) => {
  ..._aiGuidanceBasePaths,
  if (llms) _aiGuidanceIndex,
};

typedef _AiGuidance = ({
  _OfficialContext context,
  Map<String, Object?> inputs,
  Map<String, String> outputs,
  Map<String, String> statuses,
});

_AiGuidance _deriveAiGuidance(
  Directory directory, {
  required List<Map<String, Object?>> commandSchema,
  required String profile,
  bool? llms,
}) {
  if (profile != _aiGuidanceProfile) {
    throw const FormatException(
      'Use the supported AI guidance profile "default".',
    );
  }
  final context = _officialContext(directory, _aiGuidanceRecipeId);
  final project = _requireManaged(context, _aiGuidanceRecipeId);
  if (project.packageName != project.packageName.trim()) {
    throw const FormatException('Use a canonical VF project package name.');
  }
  final settings = project.settings;
  final reader = context.reader;
  final proofHash = reader.readSha256(
    _aiGuidanceManifest,
    _aiGuidanceManifestMaxBytes,
  );
  final prior = proofHash == null ? null : _readAiGuidanceProof(reader);
  final managedLlms = prior?.valid == true && prior!.llms;
  if (llms == false && managedLlms) {
    throw const FormatException(
      'Keep the managed llms.txt setting enabled when refreshing AI guidance.',
    );
  }
  final includeLlms = llms ?? managedLlms;
  final layout = _projectLayout(project);
  final template = settings.template?.id ?? 'vf.feature_first';
  final roles = _aiGuidanceEnvironmentRoles(settings);
  final capabilityIds = <String>{
    ...ModuleSelection.mandatoryCapabilities,
    ...project.providers.keys,
  }.toList()..sort();
  final capabilities = {
    for (final capability in capabilityIds)
      capability: [
        for (final target in project.targets)
          if (_supportsProjectTarget(project, capability, target)) target,
      ],
  };
  final schema = List<Map<String, Object?>>.unmodifiable(
    commandSchema.map((entry) => _freezeJson(entry)! as Map<String, Object?>),
  );
  final schemaSha256 = _digest(_canonicalJson(schema));
  final renderInputs = (
    projectName: project.packageName,
    composition: project.selection.composition,
    template: template,
    profile: profile,
    featureRoot: layout.featureRoot,
    defaultEnvironment: settings.defaultEnvironment,
    targets: project.targets,
    environmentRoles: roles,
    capabilityTargets: capabilities,
    commandSchema: projectAiGuidanceCommandSchema(schema),
    llms: includeLlms,
  );
  final inputs = Map<String, Object?>.unmodifiable({
    'profile': profile,
    'llms': includeLlms,
    'commandSchemaSha256': schemaSha256,
    'projectFacts': _freezeJson(_aiGuidanceFacts(renderInputs)),
  });
  final rendered = _renderCheckedAiGuidance(renderInputs);
  final allowed = _aiGuidancePaths(includeLlms);
  final hashes = _aiGuidanceHashes(rendered);
  final proof = _aiGuidanceProofBytes(renderInputs, hashes);
  if (utf8.encode(proof).length > _aiGuidanceManifestMaxBytes) {
    throw const FormatException(
      'The AI guidance ownership proof exceeds 64 KiB.',
    );
  }
  final outputs = {...rendered, _aiGuidanceManifest: proof};
  final statuses = <String, String>{};
  for (final path in {...allowed, if (prior?.llms == true) _aiGuidanceIndex}) {
    final actual = reader.readSha256(path);
    if (actual == null) {
      if (allowed.contains(path)) statuses[path] = 'missing';
      continue;
    }
    final proved = prior?.hashes[path];
    if (proved == actual) {
      statuses[path] = actual == hashes[path] ? 'current' : 'stale';
    } else if (proofHash == null &&
        path == _aiGuidanceRoot &&
        [true, false].any(
          (includeAppMedia) =>
              actual ==
              _digest(
                renderStockStarterAgents(
                  settings.manifest,
                  project.targets,
                  helpers: settings.sourceVersion.usesDeveloperHelpers,
                  includeAppMedia: includeAppMedia,
                ),
              ),
        )) {
      statuses[path] = 'stale';
    } else {
      statuses[path] = 'edited';
    }
  }
  statuses[_aiGuidanceManifest] = proofHash == null
      ? 'missing'
      : prior?.valid != true
      ? 'edited'
      : proofHash == _digest(proof)
      ? 'current'
      : 'stale';
  return (
    context: context,
    inputs: inputs,
    outputs: outputs,
    statuses: statuses,
  );
}

Map<String, String> _aiGuidanceEnvironmentRoles(ProjectSettings settings) {
  final names = <String>[];
  for (final key in settings.environments.keys) {
    if (key is! String || !EnvironmentManifest.isEnvironmentId(key)) {
      throw const FormatException(
        'Use valid environment identifiers in vf.yaml.',
      );
    }
    names.add(key);
  }
  return {
    for (final name in names..sort())
      name:
          settings.catalog?.verificationFor(name).role.name ??
          switch (settings.environments[name]) {
            final YamlMap mapping => _environmentRole(mapping, name),
            _ => throw const FormatException(
              'Declare environment roles in vf.yaml.',
            ),
          },
  };
}

Map<String, Object?> _aiGuidanceFacts(AiGuidanceInputs inputs) => {
  'projectName': inputs.projectName,
  'composition': inputs.composition,
  'template': inputs.template,
  'featureRoot': inputs.featureRoot,
  'defaultEnvironment': inputs.defaultEnvironment,
  'targets': inputs.targets,
  'environmentRoles': inputs.environmentRoles,
  'capabilityTargets': inputs.capabilityTargets,
};

Map<String, String> _renderCheckedAiGuidance(
  AiGuidanceInputs inputs, {
  bool includeAppMedia = true,
}) {
  final rendered = renderAiGuidance(inputs, includeAppMedia: includeAppMedia);
  final allowed = _aiGuidancePaths(inputs.llms);
  if (rendered.length != allowed.length ||
      !allowed.every(rendered.containsKey)) {
    throw const FormatException('Unexpected AI guidance output set.');
  }
  return {for (final path in allowed) path: rendered[path]!};
}

Map<String, String> _aiGuidanceHashes(Map<String, String> rendered) =>
    rendered.map((path, content) => MapEntry(path, _digest(content)));

typedef _AiGuidanceProof = ({
  bool llms,
  bool valid,
  Map<String, String> hashes,
});

_AiGuidanceProof? _readAiGuidanceProof(_OfficialReader reader) {
  try {
    final source = reader.require(
      _aiGuidanceManifest,
      _aiGuidanceManifestMaxBytes,
    );
    final value = jsonDecode(source);
    if (value is! Map<String, Object?> || value.length != 6) return null;
    final schemaVersion = value['schemaVersion'];
    final llms = value['llms'];
    final declared = value['outputs'];
    if (schemaVersion is! int ||
        (schemaVersion != 1 && schemaVersion != _aiGuidanceProofSchema) ||
        value['profile'] != _aiGuidanceProfile ||
        llms is! bool ||
        declared is! Map<String, Object?>) {
      return null;
    }
    final prior = _readPriorAiGuidanceInputs(
      value['facts'],
      value['commandSchema'],
      llms: llms,
    );
    final allowed = _aiGuidancePaths(llms);
    if (prior == null || declared.length != allowed.length) return null;
    final hashes = <String, String>{};
    for (final path in allowed) {
      final hash = declared[path];
      if (hash is! String || _shaPattern.stringMatch(hash) != hash) return null;
      hashes[path] = hash;
    }
    if (source != _aiGuidanceProofBytes(prior, hashes, schema: schemaVersion)) {
      return null;
    }

    // A digest in a user-writable manifest is never a write grant by itself.
    final reproduced = _aiGuidanceHashes(
      _renderCheckedAiGuidance(prior, includeAppMedia: schemaVersion >= 2),
    );
    final proved = {
      for (final path in allowed)
        if (hashes[path] == reproduced[path]) path: hashes[path]!,
    };
    return (llms: llms, valid: proved.length == allowed.length, hashes: proved);
  } on FormatException {
    return null;
  }
}

AiGuidanceInputs? _readPriorAiGuidanceInputs(
  Object? facts,
  Object? schema, {
  required bool llms,
}) {
  if (facts is! Map<String, Object?> ||
      facts.length != 8 ||
      schema is! List<Object?>) {
    return null;
  }
  final projectName = facts['projectName'];
  final composition = facts['composition'];
  final template = facts['template'];
  final featureRoot = facts['featureRoot'];
  final defaultEnvironment = facts['defaultEnvironment'];
  final environmentRoles = facts['environmentRoles'];
  final capabilityTargets = facts['capabilityTargets'];
  final targets = _readAiGuidanceTargets(
    facts['targets'],
    ProjectGenerator.acceptedPlatforms,
  );
  if (projectName is! String ||
      projectName != projectName.trim() ||
      EnvironmentManifest.validateProjectName(projectName).isNotEmpty ||
      composition is! String ||
      !const {'full', 'minimal', 'custom'}.contains(composition) ||
      template is! String ||
      !isQualifiedGeneratorId(template) ||
      featureRoot is! String ||
      defaultEnvironment is! String ||
      targets == null ||
      targets.isEmpty ||
      environmentRoles is! Map<String, Object?> ||
      !environmentRoles.containsKey(defaultEnvironment) ||
      capabilityTargets is! Map<String, Object?>) {
    return null;
  }
  final layout = TemplateLayout(featureRoot: featureRoot);
  _validateOfficialReadPath('${layout.sourceRoot}/feature.dart');
  final roles = <String, String>{};
  for (final MapEntry(key: name, :value) in environmentRoles.entries) {
    if (name != name.trim() ||
        !EnvironmentManifest.isEnvironmentId(name) ||
        value is! String ||
        !_starterEnvironmentRoles.containsValue(value) ||
        _starterEnvironmentRoles.containsKey(name) &&
            _starterEnvironmentRoles[name] != value) {
      return null;
    }
    roles[name] = value;
  }
  final capabilities = <String, List<String>>{};
  for (final MapEntry(key: id, :value) in capabilityTargets.entries) {
    final supported = _readAiGuidanceTargets(value, targets);
    if (supported == null) return null;
    capabilities[_capabilityId(id)] = supported;
  }
  final rows = <Map<String, Object?>>[];
  for (final row in schema) {
    if (row is! Map<String, Object?> || row.containsKey('subcommands')) {
      return null;
    }
    rows.add(row);
  }
  final commands = projectAiGuidanceCommandSchema(rows);
  if (!_sameJson(schema, commands)) return null;
  return (
    projectName: projectName,
    composition: composition,
    template: template,
    profile: _aiGuidanceProfile,
    featureRoot: layout.featureRoot,
    defaultEnvironment: defaultEnvironment,
    targets: targets,
    environmentRoles: roles,
    capabilityTargets: capabilities,
    commandSchema: commands,
    llms: llms,
  );
}

List<String>? _readAiGuidanceTargets(Object? value, Iterable<String> allowed) {
  if (value is! List<Object?>) return null;
  final targets = allowed.where(value.contains).toList();
  return _matchesStrings(value, targets) ? targets : null;
}

String _aiGuidanceProofBytes(
  AiGuidanceInputs inputs,
  Map<String, String> hashes, {
  int schema = _aiGuidanceProofSchema,
}) {
  final proof = _sortedJson({
    'schemaVersion': schema,
    'profile': inputs.profile,
    'llms': inputs.llms,
    'facts': _aiGuidanceFacts(inputs),
    'commandSchema': inputs.commandSchema,
    'outputs': hashes,
  });
  return '${const JsonEncoder.withIndent('  ').convert(proof)}\n';
}

typedef _MaintenanceRoute = ({
  ManagedRouteEntry entry,
  Map<String, Object?>? details,
  List<PlannedFileWrite> files,
});

/// Inspects through the host's project parser and snapshots the same file reads
/// used for reviewed planning.
ProjectReferenceImpact inspectManagedProjectImpact(
  Directory directory, {
  required String kind,
  required String id,
  String? newName,
}) => _prepareProjectMaintenance(
  directory,
  kind: kind,
  id: id,
  newName: newName,
).impact;

({
  _OfficialContext? context,
  ProjectReferenceImpact impact,
  List<PlannedFileWrite> writes,
  List<String> removals,
})
_prepareProjectMaintenance(
  Directory directory, {
  required String kind,
  required String id,
  String? newName,
}) {
  if (kind != 'page' && kind != 'feature') {
    throw const FormatException(
      'Choose project maintenance kind page or feature.',
    );
  }
  id = _pageIdentifier(id, kind);
  if (newName != null) newName = _pageIdentifier(newName, 'new name');
  final root = canonicalGenerationRoot(directory);
  final blockers = <ProjectReferenceBlocker>[];
  final references = <ProjectReference>[];
  final wiringPaths = <String>{managedRoutesPath};
  final owned = <String, String>{};
  final trusted = <String, String>{};
  final writes = <PlannedFileWrite>[];
  final removals = <String>[];
  _OfficialContext? context;

  void block(String path, String reason) =>
      blockers.add((path: path, reason: reason));

  try {
    context = _officialContext(root, 'maintenance');
    if (context.project == null) {
      block('vf.yaml', 'Maintenance needs a managed VF starter.');
    }
  } on FormatException catch (error) {
    block(
      _maintenanceErrorPath(error.message.toString()),
      'Restore or review the managed project input before maintenance.',
    );
  } on FileSystemException {
    block('vf.yaml', 'Cannot read the managed project.');
  }

  final project = context?.project;
  final reader = context?.reader ?? _officialReader(root);
  final diagnosticSettings = project == null
      ? _diagnosticMaintenanceSettings(root, reader)
      : null;
  final layout =
      diagnosticSettings?.template?.templateLayout ?? _projectLayout(project);
  final featureFolders = {
    if (kind == 'feature')
      for (final name in [id, ?newName]) ...[
        '${layout.sourceRoot}/$name',
        '${layout.testRoot}/$name',
      ],
  };
  final routes = project?.routes ?? _diagnosticMaintenanceRoutes(reader);
  final selected = routes
      .where((route) => kind == 'page' ? route.id == id : route.feature == id)
      .toList();
  if (selected.isEmpty) {
    block(
      managedRoutesPath,
      'No matching managed $kind declaration was proved.',
    );
  }
  if (newName == id || newName == 'home') {
    block(managedRoutesPath, 'Choose a distinct, unreserved $kind name.');
  }
  final routeIds = selected.map((route) => route.id).toSet();
  final symbols = <String>{
    if (kind == 'page') ...[
      '${_pascal(id)}Route',
      '${_pascal(id)}Page',
      '${_pascal(id)}Controller',
    ],
    for (final route in selected) ...[
      route.symbol,
      '${_pascal(route.id)}Page',
      '${_pascal(route.id)}Controller',
    ],
  };
  final literals = {
    id,
    for (final route in selected) ...[route.id, route.bindingKey],
  };
  final routePaths = selected.map((route) => route.path).toSet();

  if (project != null) {
    final verified = context!;
    final details = project.routeDetails;
    final packageName = project.packageName;
    for (final path in _unformattedStarterPaths) {
      trusted[path] = reader.require(path);
    }
    if (project.settings.sourceVersion.usesAppearance) {
      trusted[starterPreferencesSupportPath] = reader.require(
        starterPreferencesSupportPath,
      );
    }
    trusted[managedRoutesPath] = reader.require(managedRoutesPath);
    if (_hasRuntimeStartup(project.settings.runtimeExtensions)) {
      references.add((
        path: runtimeExtensionRegistryPath,
        kind: 'unknown_external',
      ));
    }
    for (final section in ['dependencies', 'dev_dependencies']) {
      final dependencies = verified.pubspec?[section];
      if (dependencies is YamlMap &&
          dependencies.values.any(
            (value) =>
                value is YamlMap &&
                (value.containsKey('path') || value.containsKey('git')),
          )) {
        references.add((path: 'pubspec.yaml', kind: 'unknown_external'));
      }
    }

    final retained = routes
        .where((route) => !routeIds.contains(route.id))
        .toList();
    final stagedDetails = {
      for (final entry in details.entries)
        if (!routeIds.contains(entry.key)) entry.key: entry.value,
    };
    for (final route in routes) {
      final isTarget = routeIds.contains(route.id);
      final typed = details[route.id];
      final shape = typed == null
          ? null
          : _readRouteFacts(route, typed, layout);
      if (project.guards.containsKey(route.id) ||
          shape != null &&
              (shape.registration.existingPage != null ||
                  shape.primaryController != null ||
                  shape.auxiliaryControllers.isNotEmpty ||
                  shape.parent != null ||
                  shape.transition != null)) {
        block(route.sourcePath, 'Review the route relationship in the editor.');
        if (project.guards[route.id] case final guard?) {
          block(
            guard.sourcePath,
            'Review the attached route guard in the editor.',
          );
        }
        continue;
      }
      final before = _renderMaintenanceRoute(packageName, route, shape, layout);
      for (final file in before.files) {
        final path = file.relativePath;
        trusted[path] = file.content;
        if (isTarget) {
          owned[path] = file.content;
          try {
            if (reader.read(path) != file.content) {
              block(
                path,
                'Restore the exact generated file or maintain it in the editor.',
              );
            }
          } on FormatException {
            block(path, 'Cannot verify the generated file safely.');
          } on FileSystemException {
            block(path, 'Cannot read the generated file.');
          }
        }
      }
      if (!isTarget) continue;
      if (newName == null) {
        removals.addAll(before.files.map((file) => file.relativePath));
        continue;
      }
      final after = _renderMaintenanceRoute(
        packageName,
        route,
        shape,
        layout,
        newId: kind == 'page' ? newName : route.id,
        newFeature: kind == 'feature' ? newName : route.feature,
      );
      try {
        _verifyRouteSlot(
          retained,
          after.entry.id,
          after.entry.path,
          after.entry.bindingKey,
        );
        _verifyRuntimeRouteSlot(
          project.settings.runtimeExtensions,
          route: after.entry.id,
          binding: after.entry.bindingKey,
        );
      } on FormatException {
        block(
          managedRoutesPath,
          'The requested name conflicts with a route or binding.',
        );
      }
      retained.add(after.entry);
      if (after.details case final facts?) {
        stagedDetails[after.entry.id] = facts;
      }
      writes.addAll(after.files);
      removals.addAll(before.files.map((file) => file.relativePath));
    }

    final features = routes.map((route) => route.feature).toSet().toList()
      ..sort();
    for (final feature in features) {
      final marker = _maintenanceFeatureMarker(feature, layout);
      try {
        final source = reader.read(marker.relativePath);
        if (source == null) continue;
        if (source != marker.content) {
          block(
            marker.relativePath,
            'Review the feature declaration and its module owner.',
          );
          continue;
        }
        trusted[marker.relativePath] = marker.content;
        if (kind != 'feature' || feature != id) continue;
        owned[marker.relativePath] = marker.content;
        removals.add(marker.relativePath);
        if (newName != null) {
          writes.add(_maintenanceFeatureMarker(newName, layout));
        }
      } on FormatException {
        block(
          marker.relativePath,
          'Cannot verify the feature declaration safely.',
        );
      } on FileSystemException {
        block(marker.relativePath, 'Cannot read the feature declaration.');
      }
    }

    try {
      final modules = _checkedModules(verified);
      if (project.settings.extensions.contains('modules')) {
        trusted[generatedModulesPath] = reader.require(generatedModulesPath);
      }
      for (final row in modules) {
        if (kind == 'feature' &&
            (row.owner == id ||
                row.name == id ||
                newName != null &&
                    (row.owner == newName || row.name == newName))) {
          wiringPaths.add(generatedModulesPath);
          block(
            _appModuleRef(row, layout).path,
            'Review the related module or binding.',
          );
        }
        for (final file in _appModuleFiles(verified, row)) {
          trusted[file.relativePath] = _formattedOfficialOutput(file);
        }
      }
      final locales = _checkedLocales(verified);
      if (project.settings.extensions.contains('localization')) {
        trusted[generatedLocalizationPath] = reader.require(
          generatedLocalizationPath,
        );
      }
      for (final row in locales) {
        if (kind == 'feature' &&
            row.feature != null &&
            (row.feature == id || row.feature == newName)) {
          wiringPaths.add(generatedLocalizationPath);
          block(
            generatedLocalizationPath,
            'Review the related feature localization.',
          );
        }
        for (final file in _localeFiles(row)) {
          trusted[file.relativePath] = _formattedOfficialOutput(file);
        }
      }
    } on FormatException catch (error) {
      block(
        _maintenanceErrorPath(error.message.toString()),
        'Review the managed module or localization input.',
      );
    } on FileSystemException {
      block(
        generatedModulesPath,
        'Cannot verify the managed module or localization input.',
      );
    }

    if (kind == 'feature' &&
        newName != null &&
        routes.any((route) => route.feature == newName)) {
      block(
        managedRoutesPath,
        'A managed feature already uses the requested name.',
      );
    }
    if (selected.isNotEmpty && blockers.isEmpty) {
      try {
        writes.add(
          _routeAggregate(project, retained, stagedDetails, project.guards),
        );
        if (details.isNotEmpty && stagedDetails.isEmpty) {
          final extensions = {...project.settings.extensions}
            ..remove('typedRoutes');
          for (final file in _stageStarterProjection(
            verified,
            selection: project.selection,
            extensions: extensions,
          )) {
            writes.add(file);
            wiringPaths.add(file.relativePath);
          }
        }
      } on FormatException catch (error) {
        block(
          _maintenanceErrorPath(error.message.toString()),
          'Cannot reconstruct managed project wiring.',
        );
      } on FileSystemException {
        block(managedRoutesPath, 'Cannot verify managed project wiring.');
      }
    }
  } else if (diagnosticSettings != null) {
    final state = diagnosticSettings;
    final starter = renderStarterSources(
      state.manifest,
      state.selection,
      sourceVersion: state.sourceVersion,
      extensions: state.extensions,
      template: state.template,
      generatedExtensions: _hasRuntimeStartup(state.runtimeExtensions),
    );
    for (final path in _unformattedStarterPaths) {
      trusted[path] = state.managedArtifacts[path] ?? starter[path]!;
    }
    if (starter[starterPreferencesSupportPath] case final support?) {
      trusted[starterPreferencesSupportPath] = support;
    }
    _diagnoseMaintenanceRoutes(
      reader,
      state,
      layout,
      routes,
      routeIds,
      trusted,
      owned,
    );
  }

  for (final file in writes.where((file) => !file.allowOverwrite)) {
    final path = file.relativePath;
    try {
      if (reader.read(path) != null) {
        block(path, 'The maintenance destination already exists.');
      }
    } on FormatException {
      block(path, 'The maintenance destination has an unsafe path or alias.');
    } on FileSystemException {
      block(path, 'Cannot verify the maintenance destination.');
    }
  }

  final scan = scanProjectReferenceScope(
    list: (relative, optional) =>
        _maintenanceDirectoryEntries(root, relative, optional: optional),
    read: reader.read,
    featureFolders: featureFolders,
  );
  blockers.addAll(scan.blockers);
  references.addAll(scan.external);
  final packageName =
      project?.packageName ?? diagnosticSettings?.manifest.projectName;
  final starter = project?.settings ?? diagnosticSettings;
  if (starter != null) {
    trusted.addAll(
      starterUtilities(starter.sourceVersion, starter.manifest.projectName),
    );
    trusted[_feedbackUtilityPath] = _formattedOfficialOutput(
      PlannedFileWrite(
        relativePath: _feedbackUtilityPath,
        content: renderAppFeedback(),
      ),
    );
  }
  if (starter != null && starter.sourceVersion.usesResolvedStartup) {
    trusted['test/widget_test.dart'] = renderResolvedStarterSmokeTest(
      starter.manifest.projectName,
      starter.template,
      helpers: starter.sourceVersion.usesDeveloperHelpers,
    );
  }
  for (final entry in scan.sources.entries) {
    if (trusted[entry.key] == entry.value ||
        packageName != null && _isStockFlutterScaffold(entry, packageName)) {
      if (kind == 'feature' &&
          featureFolders.any((path) => entry.key.startsWith('$path/')) &&
          !owned.containsKey(entry.key)) {
        block(entry.key, 'The feature scope contains retained code.');
      }
      continue;
    }
    final hits = reportProjectReferenceKinds(
      entry.value,
      symbols: symbols,
      literals: literals,
      routePaths: routePaths,
      ownedPaths: owned.keys.toSet(),
    );
    if (hits.isEmpty || entry.key.startsWith('web/')) {
      hits.add('unknown_external');
    }
    references.addAll(hits.map((kind) => (path: entry.key, kind: kind)));
  }

  return (
    context: context,
    impact: ProjectReferenceImpact(
      kind: kind,
      id: id,
      newName: newName,
      ownedPaths: owned.keys,
      wiringPaths: wiringPaths,
      references: references,
      blockers: blockers,
    ),
    writes: writes,
    removals: removals,
  );
}

List<({String name, FileSystemEntityType kind})> _maintenanceDirectoryEntries(
  Directory root,
  String relative, {
  required bool optional,
}) {
  final Directory directory;
  if (relative.isEmpty) {
    directory = root;
  } else {
    _validateOfficialReadPath(relative);
    final checked = _checkedPath(root, relative, isDirectory: true);
    if (!checked.exists) {
      if (optional) return const [];
      throw const FormatException(
        'Source directory disappeared during inspection.',
      );
    }
    directory = Directory(checked.path);
  }
  return [
    for (final entry in directory.listSync(followLinks: false))
      (
        name: _leaf(entry.path),
        kind: FileSystemEntity.typeSync(entry.path, followLinks: false),
      ),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

String _maintenanceErrorPath(String message) {
  final paths = RegExp(r'"([a-zA-Z0-9_.@+ /-]+)"').allMatches(message);
  for (final match in paths) {
    final path = match[1]!;
    if (!path.contains('/') && !path.contains('.')) continue;
    try {
      _validateOfficialReadPath(path);
      return path;
    } on FormatException {
      // Report the managed entry point for an unsafe or ambiguous diagnostic.
    }
  }
  return message.contains('modules registry')
      ? generatedModulesPath
      : message.contains('localization registry')
      ? generatedLocalizationPath
      : 'vf.yaml';
}

// Only exact Flutter 3.50.0 scaffold bytes with a normalized project name
// prove these stock files have no app-specific route/link entry points.
const _stockFlutterReferenceSha256 = {
  'test/widget_test.dart':
      'aa638a4f169495cbf04d7fb60b1196059277b691c9ec4a75f1e22d4bbd58768c',
  'web/index.html':
      'abb60fa00652a8cb6251a87b64e53a9283705c5bd0587e1551ebc26bb1a52ad0',
  'web/manifest.json':
      '02b1cceda8cc9ddb4ce16c66f68af67d49162c251de28273eea8e16fe67fff6e',
};

bool _isStockFlutterScaffold(
  MapEntry<String, String> entry,
  String packageName,
) {
  const placeholder = '<project-name>';
  if (entry.value.contains(placeholder)) return false;
  final normalized = switch (entry.key) {
    'test/widget_test.dart' => entry.value.replaceFirst(
      'package:$packageName/main.dart',
      'package:$placeholder/main.dart',
    ),
    'web/index.html' =>
      entry.value
          .replaceFirst(
            '<title>$packageName</title>',
            '<title>$placeholder</title>',
          )
          .replaceFirst(
            'name="apple-mobile-web-app-title" content="$packageName"',
            'name="apple-mobile-web-app-title" content="$placeholder"',
          ),
    'web/manifest.json' =>
      entry.value
          .replaceFirst('"name": "$packageName"', '"name": "$placeholder"')
          .replaceFirst(
            '"short_name": "$packageName"',
            '"short_name": "$placeholder"',
          ),
    _ => null,
  };
  return normalized != null &&
      _digest(normalized) == _stockFlutterReferenceSha256[entry.key];
}

ProjectSettings? _diagnosticMaintenanceSettings(
  Directory root,
  _OfficialReader reader,
) {
  try {
    return _readProjectSettings(
      root,
      reader.require,
      readOptional: reader.read,
    );
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

void _diagnoseMaintenanceRoutes(
  _OfficialReader reader,
  ProjectSettings state,
  TemplateLayout layout,
  List<ManagedRouteEntry> routes,
  Set<String> routeIds,
  Map<String, String> trusted,
  Map<String, String> owned,
) {
  try {
    final source = reader.require(managedRoutesPath);
    final details = readManagedRouteDetails(source);
    final guards = readManagedGuardEntries(source);
    if (_canonicalRouteAggregate(state.selection, routes, details, guards) ==
        source) {
      trusted[managedRoutesPath] = source;
    }
    for (final route in routes) {
      final facts = details[route.id];
      final shape = facts == null
          ? null
          : _readRouteFacts(route, facts, layout);
      for (final file in _renderMaintenanceRoute(
        state.manifest.projectName,
        route,
        shape,
        layout,
      ).files) {
        if (routeIds.contains(route.id)) {
          owned[file.relativePath] = file.content;
        }
        trusted[file.relativePath] = file.content;
      }
    }
  } on FormatException {
    // The strict project read has already blocked apply.
  } on FileSystemException {
    // The strict project read has already blocked apply.
  }
}

List<ManagedRouteEntry> _diagnosticMaintenanceRoutes(_OfficialReader reader) {
  try {
    final source = reader.read(managedRoutesPath);
    return source == null ? const [] : readManagedRouteEntries(source);
  } on FormatException {
    return const [];
  } on FileSystemException {
    return const [];
  }
}

PlannedFileWrite _maintenanceFeatureMarker(
  String feature,
  TemplateLayout layout,
) {
  final file = PlannedFileWrite(
    relativePath: '${layout.sourceRoot}/$feature/${feature}_feature.dart',
    content: "const featureId = '$feature';\nconst parentModuleId = null;\n",
  );
  return PlannedFileWrite(
    relativePath: file.relativePath,
    content: _formattedOfficialOutput(file),
  );
}

_MaintenanceRoute _renderMaintenanceRoute(
  String packageName,
  ManagedRouteEntry source,
  _TypedRoute? shape,
  TemplateLayout layout, {
  String? newId,
  String? newFeature,
}) {
  final id = newId ?? source.id;
  final feature = newFeature ?? source.feature;
  if (shape == null) {
    final declaration = connectedRouteDeclaration(
      routeId: id,
      feature: feature,
      layout: layout,
    );
    final files = renderConnectedPage(
      packageName: packageName,
      routeId: id,
      routePath: source.path,
      feature: feature,
      bindingKey: '$id.controller',
      layout: layout,
    );
    return (
      entry: (
        sourcePath: declaration.path,
        symbol: declaration.symbol,
        id: id,
        path: source.path,
        codec: source.codec,
        feature: feature,
        bindingKey: '$id.controller',
        declarationSha256: _digest(
          files
              .singleWhere((file) => file.relativePath == declaration.path)
              .content,
        ),
      ),
      details: null,
      files: files,
    );
  }
  final typed = (
    registration: (
      id: id,
      path: source.path,
      feature: feature,
      parameters: shape.registration.parameters,
      result: shape.registration.result,
      existingPage: shape.registration.existingPage,
    ),
    primaryController: shape.primaryController,
    pageControllerParameter: shape.pageControllerParameter,
    existingControllerConstructor: shape.existingControllerConstructor,
    auxiliaryControllers: shape.auxiliaryControllers,
    ownsTests: shape.ownsTests,
    pattern: shape.pattern,
    parent: shape.parent,
    transition: shape.transition,
  );
  final raw = _typedRouteFiles(packageName, typed, layout);
  return (
    entry: _makeRouteEntry(typed, raw, layout),
    details: _routeFacts(typed, layout),
    files: [
      for (final file in raw)
        PlannedFileWrite(
          relativePath: file.relativePath,
          content: _formattedOfficialOutput(file),
        ),
    ],
  );
}

Object? _freezeJson(Object? value) => switch (value) {
  Map<String, Object?>() => Map<String, Object?>.unmodifiable(
    value.map((key, item) => MapEntry(key, _freezeJson(item))),
  ),
  List<Object?>() => List<Object?>.unmodifiable(value.map(_freezeJson)),
  _ => value,
};

bool _managedOfficialEffect(_OfficialContext context, String path) {
  final project = context.project;
  if (project == null) return false;
  return const {
        'pubspec.yaml',
        'vf.yaml',
        starterSelectionPath,
        managedRoutesPath,
        generatedModulesPath,
        generatedLocalizationPath,
        ..._unformattedStarterPaths,
      }.contains(path) ||
      (path == starterPreferencesSupportPath &&
          project.settings.sourceVersion.usesAppearance) ||
      project.settings.managedArtifacts.containsKey(path) ||
      project.routes.any((route) => route.sourcePath == path);
}

void _validateOfficialOutput(
  _OfficialContext context,
  String path,
  String? name,
) {
  if (context.mode == _OfficialProjectMode.authorParent) {
    final prefix = '$name/';
    if (name == null || !path.startsWith(prefix)) {
      throw const FormatException(
        'Plugin output must stay in its named package.',
      );
    }
    final nested = path.substring(prefix.length);
    if (const {
          'pubspec.yaml',
          'README.md',
          'analysis_options.yaml',
        }.contains(nested) ||
        const {
          'bundle/bundle.json',
          'bundle.json',
          'bundle/generator.yaml',
          'generator.yaml',
        }.contains(nested) ||
        nested.startsWith('example/')) {
      return;
    }
    validateGeneratorFilePath(nested);
  } else if (path.startsWith('integration_test/')) {
    validateGeneratorFilePath(
      'test/${path.substring('integration_test/'.length)}',
    );
  } else if (!const {
    managedRoutesPath,
    generatedModulesPath,
    generatedLocalizationPath,
  }.contains(path)) {
    validateGeneratorFilePath(path);
  }
}

typedef _TypedRoute = ({
  RouteRegistration registration,
  SourceRef? primaryController,
  String? pageControllerParameter,
  ExistingControllerConstructor? existingControllerConstructor,
  List<({String key, SourceRef controller})> auxiliaryControllers,
  bool ownsTests,
  String? pattern,
  String? parent,
  String? transition,
});

OfficialRecipeDescriptor? _pageRecipeForDigest(Object? digest) {
  if (digest == previousOfficialPageRecipe.sha256Digest) {
    return previousOfficialPageRecipe;
  }
  if (digest == counterOfficialPageRecipe.sha256Digest) {
    return counterOfficialPageRecipe;
  }
  return officialRecipeCatalog[_pageRecipeId];
}

const _feedbackUtilityPath = 'lib/utils/app_feedback.dart';

Map<String, Object?> _sourceFacts(SourceRef ref) => {
  'path': ref.relativePath,
  'symbol': ref.symbol,
};

SourceRef _readSourceFacts(Object? value) {
  if (value case {'path': final String path, 'symbol': final String symbol}
      when value.length == 2 &&
          path.startsWith('lib/') &&
          path.endsWith('.dart') &&
          _symbolPattern.stringMatch(symbol) == symbol) {
    validateGeneratorFilePath(path);
    return (relativePath: path, symbol: symbol);
  }
  throw const FormatException('Invalid checked generated source reference.');
}

Map<String, Object?> _routeFacts(_TypedRoute route, TemplateLayout layout) {
  final registration = route.registration;
  final declaration = connectedRouteDeclaration(
    routeId: registration.id,
    feature: registration.feature,
    layout: layout,
  );
  final fallbackPage = _connectedPageRef(
    registration.id,
    registration.feature,
    layout,
  );
  return {
    'name': registration.id,
    'source': {'path': declaration.path, 'symbol': declaration.symbol},
    'page': _sourceFacts(registration.existingPage ?? fallbackPage),
    'bindingKey': '${registration.id}.controller',
    'attachedPage': registration.existingPage != null,
    if (route.primaryController case final ref?)
      'primaryController': _sourceFacts(ref),
    'pageControllerParameter': ?route.pageControllerParameter,
    'existingControllerConstructor': ?route.existingControllerConstructor?.name,
    if (route.auxiliaryControllers.isNotEmpty)
      'auxiliaryControllers': [
        for (final entry in route.auxiliaryControllers)
          {'key': entry.key, ..._sourceFacts(entry.controller)},
      ],
    'parameters': [
      for (final parameter in registration.parameters)
        {
          'location': parameter.location.name,
          'name': parameter.name,
          'scalar': parameter.type.name,
          'nullable': parameter.nullable,
        },
    ],
    'result': ?registration.result?.name,
    if (route.ownsTests)
      'generatedTests': _routeTestFacts(registration, layout),
    'pattern': ?route.pattern,
    'parent': ?route.parent,
    'transition': ?route.transition,
  };
}

Map<String, Object?> _routeTestFacts(
  RouteRegistration registration,
  TemplateLayout layout,
) {
  final tests = typedRouteTestPaths(registration, layout);
  return {
    'contentVersion': 1,
    'paths': [tests.controller, tests.page],
  };
}

SourceRef _connectedPageRef(String id, String feature, TemplateLayout layout) =>
    (
      relativePath: 'lib/${layout.featureRoot}/$feature/${id}_page.dart',
      symbol: '${_pascal(id)}Page',
    );

SourceRef _connectedControllerRef(
  String id,
  String feature,
  TemplateLayout layout,
) => (
  relativePath: 'lib/${layout.featureRoot}/$feature/${id}_controller.dart',
  symbol: '${_pascal(id)}Controller',
);

_TypedRoute _readRouteFacts(
  ManagedRouteEntry entry,
  Map<String, Object?> facts,
  TemplateLayout layout,
) {
  final attached = facts['attachedPage'];
  final parameters = facts['parameters'];
  final rawResult = facts['result'];
  final rawConstructor = facts['existingControllerConstructor'];
  final result = RouteScalar.values.asNameMap()[rawResult];
  final constructor = ExistingControllerConstructor.values
      .asNameMap()[rawConstructor];
  final primary = facts['primaryController'];
  final controllerParameter = facts['pageControllerParameter'];
  final rawAuxiliary = facts['auxiliaryControllers'];
  final ownsTests = facts.containsKey('generatedTests');
  final pattern = facts['pattern'];
  final parent = facts['parent'];
  final transition = facts['transition'];
  if (attached is! bool ||
      attached && ownsTests ||
      pattern != null && (pattern != 'async-list' || !ownsTests) ||
      parameters is! List<Object?> ||
      parameters.length > 32 ||
      rawResult != null && result == null ||
      rawConstructor != null && constructor == null ||
      controllerParameter != null && controllerParameter != 'controller' ||
      rawAuxiliary != null &&
          (rawAuxiliary is! List<Object?> || rawAuxiliary.length > 24) ||
      parent != null && parent is! String ||
      transition != null && transition is! String) {
    throw FormatException('Invalid typed route metadata for "${entry.id}".');
  }

  final route = (
    registration: (
      id: entry.id,
      path: entry.path,
      feature: entry.feature,
      parameters: [for (final raw in parameters) _readParameter(raw)],
      result: result,
      existingPage: attached ? _readSourceFacts(facts['page']) : null,
    ),
    primaryController: primary == null ? null : _readSourceFacts(primary),
    pageControllerParameter: controllerParameter as String?,
    existingControllerConstructor: constructor,
    auxiliaryControllers: [
      if (rawAuxiliary is List<Object?>)
        for (final raw in rawAuxiliary) _readAuxiliary(raw),
    ],
    ownsTests: ownsTests,
    pattern: pattern as String?,
    parent: parent as String?,
    transition: transition as String?,
  );
  final bindings = route.auxiliaryControllers
      .map((entry) => entry.key)
      .toList();
  if (!_sameJson(facts, _routeFacts(route, layout)) ||
      !_matchesStrings(bindings, bindings.toSet().toList()..sort())) {
    throw FormatException(
      'Uncanonical typed route metadata for "${entry.id}".',
    );
  }
  _validateParameters(entry.path, route.registration.parameters);
  return route;
}

RouteParameter _readParameter(Object? value) {
  if (value
      case {
        'location': final String location,
        'name': final String name,
        'scalar': final String scalar,
        'nullable': final bool nullable,
      }
      when value.length == 4) {
    final locationValue = RouteParamLocation.values.asNameMap()[location];
    final type = RouteScalar.values.asNameMap()[scalar];
    if (locationValue != null && type != null && isGeneratorIdentifier(name)) {
      return (
        location: locationValue,
        name: name,
        type: type,
        nullable: nullable,
      );
    }
  }
  throw const FormatException('Invalid typed route parameter.');
}

({String key, SourceRef controller}) _readAuxiliary(Object? value) {
  if (value
      case {
        'path': final String path,
        'symbol': final String symbol,
        'key': final String key,
      }
      when value.length == 3) {
    return (
      key: _capabilityId(key),
      controller: _readSourceFacts({'path': path, 'symbol': symbol}),
    );
  }
  throw const FormatException('Invalid auxiliary route binding.');
}

RouteScalar _scalar(String value) => switch (value) {
  'String' || 'string' => RouteScalar.string,
  'int' => RouteScalar.intValue,
  'bool' => RouteScalar.boolValue,
  'double' => RouteScalar.doubleValue,
  'num' => RouteScalar.numValue,
  _ => throw FormatException(
    'Unsupported route type "$value". Use String, int, bool, double or num.',
  ),
};

List<RouteParameter> _parameters(
  String path,
  List<String> values, {
  Iterable<RouteParameter> inherited = const [],
}) {
  final declarations = <RouteParameter>[];
  for (final value in values) {
    final parts = value.split(':');
    final location = RouteParamLocation.values.asNameMap()[parts.first];
    if (parts.length != 3 ||
        location == null ||
        !isGeneratorIdentifier(parts[1])) {
      throw const FormatException(
        'Use --param path|query|local:<name>:<type>.',
      );
    }
    final typeToken = parts[2];
    final nullable = typeToken.endsWith('?');
    declarations.add((
      location: location,
      name: parts[1],
      type: _scalar(
        nullable ? typeToken.substring(0, typeToken.length - 1) : typeToken,
      ),
      nullable: nullable,
    ));
  }
  _checkInheritedPathParameters(declarations, inherited, allowImplicit: true);
  final byName = {
    for (final parameter in inherited) parameter.name: parameter,
    for (final parameter in declarations)
      if (parameter.location == RouteParamLocation.path)
        parameter.name: parameter,
  };
  final result = [
    for (final parameter in generatorPathParameters(path))
      byName[parameter] ??
          (
            location: RouteParamLocation.path,
            name: parameter,
            type: RouteScalar.string,
            nullable: false,
          ),
    for (final location in [RouteParamLocation.query, RouteParamLocation.local])
      ...(declarations.where((item) => item.location == location).toList()
        ..sort((a, b) => a.name.compareTo(b.name))),
  ];
  if (!declarations.every(result.contains) ||
      declarations.map((item) => item.name).toSet().length !=
          declarations.length) {
    throw const FormatException(
      'Duplicate parameter or path parameter absent from route pattern.',
    );
  }
  _validateParameters(path, result);
  return result;
}

Iterable<RouteParameter> _parentPathParameters(
  ManagedRouteEntry parent,
  Map<String, Object?>? facts,
  TemplateLayout layout,
) =>
    (facts == null
            ? _parameters(parent.path, const [])
            : _readRouteFacts(parent, facts, layout).registration.parameters)
        .where((parameter) => parameter.location == RouteParamLocation.path);

void _checkInheritedPathParameters(
  List<RouteParameter> child,
  Iterable<RouteParameter> parent, {
  bool allowImplicit = false,
}) {
  final childByName = {
    for (final parameter in child) parameter.name: parameter,
  };
  for (final parameter in parent) {
    final selected = childByName[parameter.name];
    if (selected != parameter && !(allowImplicit && selected == null)) {
      throw FormatException(
        'Route parameter "${parameter.name}" must match the parent path type.',
      );
    }
  }
}

void _validateParameters(String path, List<RouteParameter> parameters) {
  final placeholders = generatorPathParameters(path);
  if (!_matchesStrings([
        for (final parameter in parameters)
          if (parameter.location == RouteParamLocation.path) parameter.name,
      ], placeholders) ||
      parameters.any(
        (parameter) =>
            (parameter.location == RouteParamLocation.path &&
                parameter.nullable) ||
            (parameter.location == RouteParamLocation.local &&
                !parameter.nullable),
      ) ||
      parameters.map((parameter) => parameter.name).toSet().length !=
          parameters.length) {
    throw const FormatException(
      'Use required path fields and nullable local fields with a safe fallback.',
    );
  }
}

List<PlannedFileWrite> _typedRouteFiles(
  String packageName,
  _TypedRoute route,
  TemplateLayout layout,
) {
  final standard = renderTypedRoute(
    packageName: packageName,
    route: route.registration,
    bindingKey: '${route.registration.id}.controller',
    primaryController: route.primaryController,
    pageControllerParameter: route.pageControllerParameter,
    existingControllerConstructor: route.existingControllerConstructor,
    auxiliaryControllers: route.auxiliaryControllers,
    layout: layout,
    generateTests: route.ownsTests,
  );
  if (route.pattern != 'async-list') return standard;
  final replacements = {
    for (final write in renderAsyncListPageFiles(
      packageName: packageName,
      route: route.registration,
      layout: layout,
    ))
      write.relativePath: write,
  };
  return [
    for (final write in standard) replacements[write.relativePath] ?? write,
  ];
}

ManagedRouteEntry _makeRouteEntry(
  _TypedRoute route,
  List<PlannedFileWrite> writes,
  TemplateLayout layout,
) {
  final registration = route.registration;
  final declaration = connectedRouteDeclaration(
    routeId: registration.id,
    feature: registration.feature,
    layout: layout,
  );
  final source = writes.singleWhere(
    (write) => write.relativePath == declaration.path,
  );
  return (
    sourcePath: declaration.path,
    symbol: declaration.symbol,
    id: registration.id,
    path: registration.path,
    codec: generatorPathParameters(registration.path).isEmpty
        ? 'none'
        : 'segments',
    feature: registration.feature,
    bindingKey: '${registration.id}.controller',
    declarationSha256: _digest(_formattedOfficialOutput(source)),
  );
}

({String feature, String name}) _sourceOwner(
  String path,
  String suffix,
  TemplateLayout layout,
) {
  final match = RegExp(
    '^lib/${RegExp.escape(layout.featureRoot)}/([a-z][a-z0-9_]*)/([a-z][a-z0-9_]*)_$suffix\\.dart\$',
  ).firstMatch(path);
  if (match == null ||
      !isGeneratorIdentifier(match[1]!) ||
      !isGeneratorIdentifier(match[2]!)) {
    throw FormatException('Unverified generated $suffix source "$path".');
  }
  return (feature: match[1]!, name: match[2]!);
}

String _guardSymbol(String name) {
  final pascal = _pascal(name);
  return '${pascal[0].toLowerCase()}${pascal.substring(1)}Guard';
}

ManagedGuardEntry _checkedGuard(
  _OfficialContext context,
  String name,
  String feature,
) {
  final layout = _projectLayout(context.project);
  final path = 'lib/${layout.featureRoot}/$feature/${name}_guard.dart';
  final source = context.reader.require(path);
  for (final asynchronous in [false, true]) {
    final write = renderStandaloneGuard(
      packageName: context.packageName,
      feature: feature,
      name: name,
      asynchronous: asynchronous,
      layout: layout,
    ).singleWhere((write) => write.relativePath == path);
    if (_formattedOfficialOutput(write) == source) {
      return (
        sourcePath: path,
        symbol: _guardSymbol(name),
        sourceSha256: context.reader.hashes[path]!,
      );
    }
  }
  throw FormatException(
    'Restore the generated guard source "$path" before attachment.',
  );
}

ManagedRouteEntry _findRoute(_Project project, String input) {
  final owner = _name(input, 'route or feature');
  final byId = project.routes.where((route) => route.id == owner).singleOrNull;
  if (byId != null) return byId;
  final matches = project.routes
      .where((route) => route.feature == owner)
      .toList();
  if (matches.length != 1) {
    throw FormatException('Choose one proved route ID for "$input".');
  }
  return matches.single;
}

bool _isPageOrigin(
  ManagedRouteEntry entry,
  Map<String, Object?>? facts,
  TemplateLayout layout,
) =>
    facts?['attachedPage'] != true ||
    _readSourceFacts(facts!['page']) ==
        _connectedPageRef(entry.id, entry.feature, layout);

void _proveRoutePage(_OfficialContext context, ManagedRouteEntry route) {
  final layout = _projectLayout(context.project);
  final details = context.project!.routeDetails[route.id];
  final legacy = details == null || details['attachedPage'] == true;
  final files = legacy
      ? renderConnectedPage(
          packageName: context.packageName,
          routeId: route.id,
          routePath: route.path,
          feature: route.feature,
          bindingKey: route.bindingKey,
          layout: layout,
        )
      : _typedRouteFiles(
          context.packageName,
          _readRouteFacts(route, details, layout),
          layout,
        );
  for (final file in files.where(
    (file) =>
        file.relativePath.endsWith('_page.dart') ||
        file.relativePath.endsWith('_controller.dart'),
  )) {
    final content = legacy ? file.content : _formattedOfficialOutput(file);
    if (context.reader.require(file.relativePath) != content) {
      throw FormatException(
        'Restore the generated page/controller source "${file.relativePath}".',
      );
    }
  }
}

_TypedRoute _routeForExistingPage(
  _OfficialContext context,
  RouteRegistration request,
  String pageSymbol, {
  String? parent,
  String? transition,
}) {
  if (_symbolPattern.stringMatch(pageSymbol) != pageSymbol) {
    throw const FormatException('Use the exact generated Dart page symbol.');
  }
  final project = context.project!;
  final layout = _projectLayout(project);
  final candidates = project.routes.where((route) {
    final facts = project.routeDetails[route.id];
    return _isPageOrigin(route, facts, layout) &&
        _connectedPageRef(route.id, route.feature, layout).symbol ==
            pageSymbol &&
        route.feature == request.feature;
  }).toList();
  if (candidates.length != 1) {
    throw FormatException(
      'No unique proved page "$pageSymbol" in "${request.feature}".',
    );
  }
  final owner = candidates.single;
  _proveRoutePage(context, owner);
  final facts = project.routeDetails[owner.id];
  late final ExistingControllerConstructor constructor;
  if (facts == null || facts['attachedPage'] == true) {
    final first = generatorPathParameters(owner.path).firstOrNull;
    if (first != null &&
        !request.parameters.any(
          (param) => param.location == RouteParamLocation.path,
        )) {
      throw FormatException('Page "$pageSymbol" needs a path label.');
    }
    constructor = first == null
        ? ExistingControllerConstructor.noArguments
        : ExistingControllerConstructor.legacyPathLabel;
  } else {
    final expected = _readRouteFacts(
      owner,
      facts,
      layout,
    ).registration.parameters;
    if (expected.length != request.parameters.length ||
        !expected.every(request.parameters.contains)) {
      throw FormatException(
        'Supply the same typed parameters accepted by "$pageSymbol".',
      );
    }
    constructor = expected.isEmpty
        ? ExistingControllerConstructor.noArguments
        : ExistingControllerConstructor.typedParameters;
  }
  return (
    registration: (
      id: request.id,
      path: request.path,
      feature: request.feature,
      parameters: request.parameters,
      result: request.result,
      existingPage: _connectedPageRef(owner.id, owner.feature, layout),
    ),
    primaryController: _connectedControllerRef(owner.id, owner.feature, layout),
    pageControllerParameter: 'controller',
    existingControllerConstructor: constructor,
    auxiliaryControllers: const [],
    ownsTests: false,
    pattern: null,
    parent: parent,
    transition: transition,
  );
}

PlannedFileWrite _routeAggregate(
  _Project project,
  List<ManagedRouteEntry> routes,
  Map<String, Map<String, Object?>> routeDetails,
  Map<String, ManagedGuardEntry> guards,
) => PlannedFileWrite(
  relativePath: managedRoutesPath,
  content: _canonicalRouteAggregate(
    project.selection,
    routes,
    routeDetails,
    guards,
  ),
  allowOverwrite: true,
);

const _modulePrefix = '// vf-module-v2 ';
const _localePrefix = '// vf-locale-v2 ';

List<Map<String, Object?>> _readOfficialRows(String source, String prefix) {
  final rows = <Map<String, Object?>>[];
  for (final line in const LineSplitter().convert(source)) {
    if (!line.startsWith(prefix)) continue;
    final row = jsonDecode(line.substring(prefix.length));
    if (row is! Map<String, Object?> || rows.length >= 64) {
      throw const FormatException('Invalid generated registry records.');
    }
    rows.add(row);
  }
  return rows;
}

typedef _AppModule = ({
  String kind,
  String name,
  String? owner,
  String? port,
  List<String> provides,
  List<String> requires,
  List<String> dependencies,
});

String _appModuleId(_AppModule row) => row.kind == 'module'
    ? row.name
    : '${row.kind}.${row.owner == null ? '' : '${row.owner}.'}${row.name}';

Map<String, Object?> _appModuleFacts(_AppModule row) => {
  'kind': row.kind,
  'name': row.name,
  'owner': ?row.owner,
  'port': ?row.port,
  'provides': row.provides,
  'requires': row.requires,
  'dependencies': row.dependencies,
};

List<String> _checkedIds(Object? value) {
  if (value is! List<Object?> || value.any((item) => item is! String)) {
    throw const FormatException(
      'Invalid generated module capability or dependency list.',
    );
  }
  return _orderedIds(value.cast<String>(), _capabilityId);
}

_AppModule _readAppModule(Map<String, Object?> row) {
  final kind = row['kind'];
  final name = row['name'];
  final owner = row['owner'];
  final port = row['port'];
  if (!const {'module', 'service', 'repository'}.contains(kind) ||
      name is! String ||
      !isGeneratorIdentifier(name) ||
      owner != null && (owner is! String || !isGeneratorIdentifier(owner)) ||
      port != null && port is! String) {
    throw const FormatException('Invalid generated module metadata.');
  }
  final value = (
    kind: kind! as String,
    name: name,
    owner: owner as String?,
    port: port == null ? null : _capabilityId(port as String),
    provides: _checkedIds(row['provides']),
    requires: _checkedIds(row['requires']),
    dependencies: _checkedIds(row['dependencies']),
  );
  if (!_sameJson(row, _appModuleFacts(value)) ||
      (value.kind == 'module'
          ? value.port != null
          : value.provides.isNotEmpty ||
                value.dependencies.isNotEmpty ||
                !_matchesStrings(value.requires, [?value.port]))) {
    throw const FormatException('Uncanonical generated module record.');
  }
  return value;
}

({String path, String symbol}) _appModuleRef(
  _AppModule row,
  TemplateLayout layout,
) => row.kind == 'module'
    ? companionModuleReference(row.name, parent: row.owner)
    : companionBindingReference(
        row.kind,
        row.name,
        feature: row.owner,
        layout: layout,
      );

List<PlannedFileWrite> _appModuleFiles(
  _OfficialContext context,
  _AppModule row,
) {
  final testImport = _testLibrary(context);
  final layout = _projectLayout(context.project);
  return switch (row.kind) {
    'module' => renderModuleRecipe(
      packageName: context.packageName,
      name: row.name,
      moduleId: _appModuleId(row),
      parent: row.owner,
      capabilities: row.provides,
      dependencies: {...row.dependencies, ?row.owner},
      requiredCapabilities: row.requires,
      testImport: testImport,
    ),
    'service' => renderServiceRecipe(
      packageName: context.packageName,
      name: row.name,
      feature: row.owner,
      provider: row.port,
      scope: 'root',
      testImport: testImport,
      layout: layout,
    ),
    'repository' => renderRepositoryRecipe(
      packageName: context.packageName,
      name: row.name,
      feature: row.owner,
      source: row.port,
      scope: 'root',
      testImport: testImport,
      layout: layout,
    ),
    _ => throw const FormatException('Unknown generated binding.'),
  };
}

void _validateModuleGraph(
  ProjectSettings settings,
  List<_AppModule> rows, {
  ModuleSelection? official,
  ProjectRuntimeExtensions? runtimeExtensions,
}) {
  final selection = official ?? settings.selection;
  final runtime = runtimeExtensions ?? settings.runtimeExtensions;
  final installedProviders = selection.installedProviders;
  final installedModules = {
    ...installedProviders.values,
    ...runtime.installed.keys,
  };
  final activeModules = {
    ...selection.activeModules,
    ...runtime.replacements.keys,
  }..removeAll(_displacedRuntimeProviders(runtime));
  final ids = {...installedModules};
  final providers = {...installedProviders, ...runtime.providers};
  for (final row in rows) {
    final id = _appModuleId(row);
    if (!ids.add(id)) throw FormatException('Duplicate module "$id".');
    for (final provided in row.provides) {
      if (providers.containsKey(provided) ||
          runtime.installed.values.any(
            (bundle) => bundle.package!.descriptor.provides.any(
              (declaration) => declaration.id == provided,
            ),
          ) ||
          ModuleSelection.officialCapabilities.contains(provided) ||
          ModuleSelection.mandatoryCapabilities.contains(provided)) {
        throw FormatException(
          'Capability "$provided" already has a declared provider.',
        );
      }
      providers[provided] = id;
    }
  }
  final registered = {for (final row in rows) _appModuleId(row): row};
  final activeProviders = {
    ...selection.planningProviders,
    ...runtime.providers,
  };
  final effectiveCapabilities = {
    ...activeProviders.keys,
    for (final row in rows) ...row.provides,
  };
  final checked = <String>{};
  final visiting = <String>{};
  void visit(String id) {
    if (checked.contains(id)) return;
    if (!visiting.add(id)) {
      throw FormatException('Cyclic generated module dependency at "$id".');
    }
    final row = registered[id];
    if (row != null) {
      final parent = row.kind == 'module' ? row.owner : null;
      for (final dependency in {
        ...row.dependencies,
        ?parent,
        for (final requirement in row.requires) ?providers[requirement],
      }) {
        if (!ids.contains(dependency)) {
          throw FormatException(
            'Missing module "$dependency" required by "$id".',
          );
        }
        if (installedModules.contains(dependency)) {
          if (!activeModules.contains(dependency)) {
            throw FormatException(
              'Module "$id" requires disabled module "$dependency".',
            );
          }
          final external = runtime.installed[dependency];
          final capabilities = installedProviders.entries
              .where((entry) => entry.value == dependency)
              .map((entry) => entry.key);
          final unsupported = settings.targets
              .where(
                (target) => external == null
                    ? capabilities.any(
                        (capability) => !selection.supportsPlanningTarget(
                          capability,
                          target,
                        ),
                      )
                    : !external.package!.descriptor.targets.any(
                        (candidate) => candidate.id == target,
                      ),
              )
              .toList();
          if (unsupported.isNotEmpty) {
            throw FormatException(
              'Module "$id" requires "$dependency", which is unavailable on ${unsupported.join(', ')}.',
            );
          }
        }
        visit(dependency);
      }
      for (final requirement in row.requires) {
        if (!effectiveCapabilities.contains(requirement)) {
          throw FormatException(
            'Missing capability "$requirement" required by "$id".',
          );
        }
        if (activeProviders.containsKey(requirement) &&
            settings.targets.any(
              (target) => !_supportsEffectiveTarget(
                selection,
                runtime,
                requirement,
                target,
              ),
            )) {
          throw FormatException(
            'Module "$id" requires "$requirement" on every declared target.',
          );
        }
      }
    }
    visiting.remove(id);
    checked.add(id);
  }

  for (final id in registered.keys) {
    visit(id);
  }
}

PlannedFileWrite _moduleAggregate(
  _OfficialContext context,
  List<_AppModule> rows, {
  required bool existing,
}) => PlannedFileWrite(
  relativePath: generatedModulesPath,
  allowOverwrite: existing,
  content: _moduleAggregateSource(
    context.packageName,
    _projectLayout(context.project),
    rows,
  ),
);

String _moduleAggregateSource(
  String packageName,
  TemplateLayout layout,
  List<_AppModule> rows,
) {
  if (rows.length > 64) {
    throw const FormatException(
      'The generated module registry is limited to 64 entries.',
    );
  }
  final ordered = rows.toList()
    ..sort((a, b) => _appModuleId(a).compareTo(_appModuleId(b)));
  final metadata = ordered
      .map((row) => '$_modulePrefix${_canonicalJson(_appModuleFacts(row))}')
      .join('\n');
  final source = renderCompanionModules(
    packageName: packageName,
    modules: ordered.map((row) => _appModuleRef(row, layout)),
  );
  return '$source\n$metadata\n';
}

List<_AppModule> _checkedModules(_OfficialContext context) {
  final project = context.project;
  if (project == null || !project.settings.extensions.contains('modules')) {
    return [];
  }
  final source = context.reader.require(generatedModulesPath);
  final rows = _readOfficialRows(
    source,
    _modulePrefix,
  ).map(_readAppModule).toList();
  _validateModuleGraph(project.settings, rows);
  _verifyRetainedRuntimeSlots(
    project,
    rows,
    project.settings.runtimeExtensions,
  );
  if (source !=
      _formattedOfficialOutput(
        _moduleAggregate(context, rows, existing: true),
      )) {
    throw const FormatException(
      'Restore the canonical generated modules registry.',
    );
  }
  for (final row in rows) {
    final files = _appModuleFiles(
      context,
      row,
    ).where((file) => file.relativePath.startsWith('lib/'));
    for (final file in files) {
      if (context.reader.require(file.relativePath) !=
          _formattedOfficialOutput(file)) {
        throw FormatException(
          'Restore the generated module file "${file.relativePath}".',
        );
      }
    }
  }
  return rows;
}

typedef _LocaleRecord = ({
  String locale,
  String? feature,
  bool typed,
  Map<String, Object?> resources,
});

Map<String, Object?> _localeFacts(_LocaleRecord row) => {
  'locale': row.locale,
  'feature': ?row.feature,
  'typed': row.typed,
  'resources': row.resources,
};

_LocaleRecord _readLocaleRecord(Map<String, Object?> row) {
  final locale = row['locale'];
  final feature = row['feature'];
  final typed = row['typed'];
  final resources = row['resources'];
  if (locale is! String ||
      normalizeRecipeLocale(locale) != locale ||
      feature != null &&
          (feature is! String || !isGeneratorIdentifier(feature)) ||
      typed is! bool ||
      resources is! Map<String, Object?>) {
    throw const FormatException('Invalid generated localization record.');
  }
  final result = (
    locale: locale,
    feature: feature as String?,
    typed: typed,
    resources: resources,
  );
  if (!_sameJson(row, _localeFacts(result))) {
    throw const FormatException('Uncanonical generated locale record.');
  }
  return result;
}

List<PlannedFileWrite> _localeFiles(_LocaleRecord row) =>
    renderLocalizationRecipe(
      locale: row.locale,
      resources: row.resources,
      feature: row.feature,
      typed: row.typed,
    );

PlannedFileWrite _localeAggregate(
  _OfficialContext context,
  List<_LocaleRecord> rows, {
  required bool existing,
}) {
  if (rows.length > 64) {
    throw const FormatException(
      'The generated localization registry is limited to 64 entries.',
    );
  }
  final ordered = rows.toList()
    ..sort(
      (a, b) => recipeLocaleReference(a.locale, feature: a.feature).path
          .compareTo(recipeLocaleReference(b.locale, feature: b.feature).path),
    );
  final metadata = ordered
      .map((row) => '$_localePrefix${_canonicalJson(_localeFacts(row))}')
      .join('\n');
  final source = renderRecipeLocaleAggregate(
    packageName: context.packageName,
    entries: [
      for (final row in ordered) (locale: row.locale, feature: row.feature),
    ],
  );
  return PlannedFileWrite(
    relativePath: generatedLocalizationPath,
    allowOverwrite: existing,
    content: '$source\n$metadata\n',
  );
}

List<_LocaleRecord> _checkedLocales(_OfficialContext context) {
  final project = context.project;
  if (project == null ||
      !project.settings.extensions.contains('localization')) {
    return [];
  }
  final source = context.reader.require(generatedLocalizationPath);
  final rows = _readOfficialRows(
    source,
    _localePrefix,
  ).map(_readLocaleRecord).toList();
  if (source !=
      _formattedOfficialOutput(
        _localeAggregate(context, rows, existing: true),
      )) {
    throw const FormatException(
      'Restore the canonical generated localization registry.',
    );
  }
  for (final row in rows) {
    for (final file in _localeFiles(row)) {
      if (context.reader.require(file.relativePath) !=
          _formattedOfficialOutput(file)) {
        throw FormatException(
          'Restore the generated locale file "${file.relativePath}".',
        );
      }
    }
  }
  return rows;
}

Iterable<PlannedFileWrite> _stageStarterProjection(
  _OfficialContext context, {
  required ModuleSelection selection,
  required Set<String> extensions,
  String? afterManifest,
  ProjectRuntimeExtensions? runtimeExtensions,
}) sync* {
  final state = context.project!.settings;
  final runtime = runtimeExtensions ?? state.runtimeExtensions;
  _verifyTemplateRequirements(
    state.template,
    state.targets,
    selection,
    runtime,
  );
  final generatedExtensions = _hasRuntimeStartup(runtime);
  final catalog = state.catalog == null
      ? null
      : (afterManifest == null
            ? state.catalog
            : ManagedEnvironmentManifest.parse(afterManifest));
  final manifest = afterManifest == null
      ? state.manifest
      : buildStarterManifest(
          projectName: state.manifest.projectName,
          organization: state.manifest.organization,
          minimal: selection.composition == 'minimal',
          displayName: state.manifest.displayName,
        );
  final after = {
    ...renderStarterSources(
      manifest,
      selection,
      sourceVersion: state.sourceVersion,
      extensions: extensions,
      template: state.template,
      generatedExtensions: generatedExtensions,
    ),
    if (catalog == null)
      starterSelectionPath: renderStarterSelection(
        manifest,
        selection,
        sourceVersion: state.sourceVersion,
        platforms: state.targets,
        extensions: extensions,
        template: state.template,
        generatedExtensions: generatedExtensions,
      )
    else
      ...renderManagedEnvironmentArtifacts(
        catalog,
        selection,
        sourceVersion: state.sourceVersion,
        extensions: extensions,
        template: state.template,
        generatedExtensions: generatedExtensions,
      ),
  };
  for (final entry in after.entries) {
    if (context.reader.require(entry.key) == entry.value) continue;
    yield PlannedFileWrite(
      relativePath: entry.key,
      content: entry.value,
      allowOverwrite: true,
    );
  }
}

const _unformattedStarterPaths = [
  'lib/main.dart',
  'lib/framework/vf.dart',
  _starterConfigPath,
];

final _officialDartFormatter = DartFormatter(
  languageVersion: DartFormatter.latestLanguageVersion,
);

String _formattedOfficialOutput(PlannedFileWrite output) {
  final path = output.relativePath;
  if (!path.endsWith('.dart') ||
      path == managedRoutesPath ||
      _unformattedStarterPaths.contains(path)) {
    return output.content;
  }
  return _formatOfficialDart(path, output.content);
}

String _formatOfficialDart(String path, String content) {
  try {
    return _officialDartFormatter.format(content);
  } on FormatterException {
    throw FormatException(
      'The recipe could not render valid Dart at "$path". Check the selected inputs.',
    );
  }
}

GenerationPlan _buildOfficialPlan(
  Directory root,
  OfficialRecipeDescriptor descriptor,
  Map<String, Object> inputs,
) {
  final context = _officialContext(root, descriptor.command);
  final project = context.project;
  final layout = _projectLayout(project);
  final command = descriptor.command;
  final name = switch (inputs['name']) {
    final String value => _name(value, 'generator'),
    _ => '',
  };
  final modules = _checkedModules(context);
  final locales = _checkedLocales(context);
  final feature = _recipeFeature(inputs, modules);
  final files = <PlannedFileWrite>[];
  final operations = <Map<String, Object?>>[];
  final capabilities = <String>{};
  final extensions = {...?project?.settings.extensions};
  final navigationMode = command != 'page' || inputs['standalone'] != true;
  if (descriptor.requiredCapabilities.isNotEmpty && navigationMode) {
    _requireCapabilities(
      _requireManaged(context, command),
      descriptor.requiredCapabilities,
    );
    capabilities.addAll(descriptor.requiredCapabilities);
  }
  switch (command) {
    case 'feature' || 'page' || 'route':
      if (!navigationMode) {
        if (inputs.keys.any(
          (key) => !const {'name', 'standalone'}.contains(key),
        )) {
          throw const FormatException(
            'Standalone pages do not accept connected route options.',
          );
        }
        final direct = context.pubspec?['dependencies'];
        if (!_sdkDependency(direct, 'flutter') ||
            direct is! YamlMap ||
            !direct.containsKey('material_ui')) {
          throw const FormatException(
            'Standalone pages need the Flutter SDK and material_ui.',
          );
        }
        _testLibrary(context, flutter: true);
        files.addAll(
          renderStandaloneFeature(context.packageName, name, layout: layout),
        );
        break;
      }
      final managed = _requireManaged(context, command);
      final pattern = inputs['pattern'] as String?;
      if (pattern != null &&
          !managed.settings.sourceVersion.usesDeveloperHelpers) {
        throw const FormatException(
          'The async-list pattern needs a starter with developer helpers, state and routing.',
        );
      }
      if (command != 'route') _testLibrary(context, flutter: true);
      final id = switch (inputs['route-name']) {
        final String value => _name(value, 'route'),
        _ => name,
      };
      final owner = command == 'route'
          ? _existingPageOwner(managed, inputs['page']! as String, feature)
          : feature ?? name;
      final parentInput = inputs['parent'] as String?;
      final parentName = command == 'feature' || parentInput == null
          ? null
          : _name(parentInput, 'parent route');
      final parentRoute = parentName == null || parentName == 'home'
          ? null
          : _findRoute(managed, parentName);
      final parent = parentRoute?.id ?? parentName;
      final parentPath = parent == 'home' ? '/' : parentRoute?.path;
      final inferred =
          '${parentPath == null || parentPath == '/' ? '' : parentPath}/${id.replaceAll('_', '-')}';
      final path = inputs['path'] as String? ?? inferred;
      if (parentPath != null && !_isChildRoute(parentPath, path)) {
        throw FormatException(
          'Route "$path" must be a strict child of "$parentPath".',
        );
      }
      final transition = inputs['transition'] as String?;
      if (transition != null &&
          !const {'platform', 'fade', 'none'}.contains(transition)) {
        throw const FormatException(
          'Use platform, fade or none as the route transition.',
        );
      }
      final params = _parameters(
        path,
        inputs['param'] as List<String>? ?? const [],
        inherited: parentRoute == null
            ? const []
            : _parentPathParameters(
                parentRoute,
                managed.routeDetails[parentRoute.id],
                layout,
              ),
      );
      final result = inputs['result'] as String?;
      final registration = (
        id: id,
        path: path,
        feature: owner,
        parameters: params,
        result: result == null || result == 'void' ? null : _scalar(result),
        existingPage: null as SourceRef?,
      );
      final _TypedRoute route;
      if (command == 'route') {
        route = _routeForExistingPage(
          context,
          registration,
          inputs['page']! as String,
          parent: parent,
          transition: transition,
        );
      } else {
        if (command == 'feature') {
          final parentModule = parentInput == null
              ? null
              : _name(parentInput, 'parent module');
          _verifyModuleOwner(parentModule, modules);
          files.add(
            PlannedFileWrite(
              relativePath:
                  'lib/${layout.featureRoot}/$name/${name}_feature.dart',
              content:
                  "const featureId = '$name';\n"
                  "const parentModuleId = ${parentModule == null ? 'null' : "'$parentModule'"};\n",
            ),
          );
        }
        route = (
          registration: registration,
          primaryController: null,
          pageControllerParameter: null,
          existingControllerConstructor: null,
          auxiliaryControllers: const [],
          ownsTests: command == 'page' && descriptor.contentVersion >= 2,
          pattern: pattern,
          parent: parent,
          transition: transition,
        );
      }
      _verifyRouteSlot(managed.routes, id, path, '$id.controller');
      _verifyRuntimeRouteSlot(
        managed.settings.runtimeExtensions,
        route: id,
        binding: '$id.controller',
      );
      extensions.add('typedRoutes');
      final routeFiles = _typedRouteFiles(context.packageName, route, layout);
      final entry = _makeRouteEntry(route, routeFiles, layout);
      final details = _routeFacts(route, layout);
      files.addAll(routeFiles);
      final guards = {...managed.guards};
      if (inputs['guard'] case final String guardInput) {
        final guard = _name(guardInput, 'guard');
        final localPath =
            'lib/${layout.featureRoot}/$owner/${guard}_guard.dart';
        final feature = context.reader.read(localPath) == null ? guard : owner;
        guards[id] = _checkedGuard(context, guard, feature);
        extensions.add('guards');
        operations.add({
          'type': 'guard.attach',
          'route': id,
          'sourcePath': guards[id]!.sourcePath,
        });
      }
      files.add(
        _routeAggregate(
          managed,
          [...managed.routes, entry],
          {...managed.routeDetails, id: details},
          guards,
        ),
      );
      operations.add({'type': 'route.register', 'path': path, ...details});
      operations.add({
        'type': 'binding.register',
        'key': entry.bindingKey,
        'ownerRoute': id,
      });
    case 'controller':
      final bind = inputs['bind'] as String?;
      final managed = bind == null
          ? context.project
          : _requireManaged(context, command);
      final owner = bind == null ? null : _findRoute(managed!, bind);
      final featureId = feature ?? owner?.feature ?? name;
      if (bind == null &&
          (managed == null || !managed.providers.containsKey('state'))) {
        files.addAll(
          renderPlainController(
            packageName: context.packageName,
            feature: featureId,
            name: name,
            testImport: _testLibrary(context),
            layout: layout,
          ),
        );
        break;
      }
      _requireCapabilities(managed!, const ['state']);
      capabilities.add('state');
      _testLibrary(context, flutter: true);
      if (owner != null && owner.feature != featureId) {
        throw const FormatException(
          'Bind a controller within the existing route feature.',
        );
      }
      final controllerFiles = renderStandaloneController(
        packageName: context.packageName,
        feature: featureId,
        name: name,
        layout: layout,
      );
      files.addAll(controllerFiles);
      if (owner != null) {
        extensions.add('typedRoutes');
        _requireCapabilities(managed, const [
          'navigation',
          'navigation.flutter_mount',
        ]);
        capabilities.addAll(const ['navigation', 'navigation.flutter_mount']);
        final sourceRef = _connectedControllerRef(name, featureId, layout);
        final key = '${owner.id}.$name';
        _verifyRuntimeRouteSlot(
          managed.settings.runtimeExtensions,
          binding: key,
        );
        final previous = managed.routeDetails[owner.id];
        final route = previous == null
            ? _routeForExistingPage(context, (
                id: owner.id,
                path: owner.path,
                feature: owner.feature,
                parameters: _parameters(owner.path, const []),
                result: null,
                existingPage: null,
              ), _connectedPageRef(owner.id, owner.feature, layout).symbol)
            : _readRouteFacts(owner, previous, layout);
        if (key == owner.bindingKey ||
            route.auxiliaryControllers.any((binding) => binding.key == key)) {
          throw FormatException('Duplicate controller binding "$key".');
        }
        final updated = (
          registration: route.registration,
          primaryController: route.primaryController,
          pageControllerParameter: route.pageControllerParameter,
          existingControllerConstructor: route.existingControllerConstructor,
          auxiliaryControllers: ([
            ...route.auxiliaryControllers,
            (key: key, controller: sourceRef),
          ]..sort((a, b) => a.key.compareTo(b.key))),
          ownsTests: route.ownsTests,
          pattern: route.pattern,
          parent: route.parent,
          transition: route.transition,
        );
        final realized = _typedRouteFiles(
          context.packageName,
          updated,
          layout,
        ).where((file) => file.relativePath == owner.sourcePath).toList();
        final replacement = _makeRouteEntry(updated, realized, layout);
        files.add(
          PlannedFileWrite(
            relativePath: realized.single.relativePath,
            content: realized.single.content,
            allowOverwrite: true,
          ),
        );
        files.add(
          _routeAggregate(
            managed,
            [
              for (final current in managed.routes)
                current.id == owner.id ? replacement : current,
            ],
            {...managed.routeDetails, owner.id: _routeFacts(updated, layout)},
            managed.guards,
          ),
        );
        operations.add({
          'type': 'binding.register',
          'key': key,
          'ownerRoute': owner.id,
          ..._sourceFacts(sourceRef),
        });
      }
    case 'guard':
      final managed = _requireManaged(context, command);
      _testLibrary(context, flutter: true);
      final attach = inputs['attach'] as String?;
      final route = attach == null ? null : _findRoute(managed, attach);
      final guardFiles = renderStandaloneGuard(
        packageName: context.packageName,
        feature: feature ?? route?.feature ?? name,
        name: name,
        asynchronous: inputs['async'] == true,
        layout: layout,
      );
      files.addAll(guardFiles);
      if (route != null) {
        final source = guardFiles.singleWhere(
          (file) => file.relativePath.startsWith('lib/'),
        );
        if (managed.guards.containsKey(route.id)) {
          throw FormatException(
            'Route "${route.id}" already has a registered guard.',
          );
        }
        final guard = (
          sourcePath: source.relativePath,
          symbol: _guardSymbol(name),
          sourceSha256: _digest(_formattedOfficialOutput(source)),
        );
        files.add(
          _routeAggregate(managed, managed.routes, managed.routeDetails, {
            ...managed.guards,
            route.id: guard,
          }),
        );
        extensions.add('guards');
        operations.add({
          'type': 'guard.attach',
          'route': route.id,
          'sourcePath': source.relativePath,
        });
      }
    case 'service' || 'repository':
      final portInput =
          inputs[command == 'service' ? 'provider' : 'source'] as String?;
      final port = portInput == null ? null : _capabilityId(portInput);
      final scope = inputs['scope'] as String?;
      if (port != null) {
        _requireCapabilities(_requireManaged(context, command), [port]);
        capabilities.add(port);
      }
      if (scope == null) {
        final testImport = _testLibrary(context);
        files.addAll(
          command == 'service'
              ? renderServiceRecipe(
                  packageName: context.packageName,
                  name: name,
                  feature: feature,
                  provider: port,
                  testImport: testImport,
                  layout: layout,
                )
              : renderRepositoryRecipe(
                  packageName: context.packageName,
                  name: name,
                  feature: feature,
                  source: port,
                  testImport: testImport,
                  layout: layout,
                ),
        );
      } else {
        final managed = _requireManaged(context, command);
        final row = (
          kind: command,
          name: name,
          owner: feature,
          port: port,
          provides: const <String>[],
          requires: [?port],
          dependencies: const <String>[],
        );
        if (port != null &&
            managed.targets.any(
              (target) => !_supportsProjectTarget(managed, port, target),
            )) {
          throw FormatException(
            'A root binding for "$port" must support every declared project target.',
          );
        }
        _validateModuleGraph(managed.settings, [...modules, row]);
        _verifyRetainedRuntimeSlots(managed, [
          ...modules,
          row,
        ], managed.settings.runtimeExtensions);
        files.addAll(_appModuleFiles(context, row));
        files.add(
          _moduleAggregate(context, [
            ...modules,
            row,
          ], existing: extensions.contains('modules')),
        );
        extensions.add('modules');
        operations.add({'type': 'module.register', ..._appModuleFacts(row)});
      }
    case 'model':
      final sample = inputs['from']! as String;
      final sampleJson = _readRecipeSample(context, sample);
      final modelFiles = renderJsonModelRecipe(
        packageName: context.packageName,
        name: name,
        sampleJson: sampleJson,
        typeOverrides: _typeOverrides(
          inputs['type'] as List<String>? ?? const [],
        ),
      );
      for (final operation in modelFiles) {
        if (operation.kind != GeneratorOperationKind.createFile) {
          throw const FormatException(
            'The model recipe must produce literal add-only Dart files.',
          );
        }
        files.add(
          PlannedFileWrite(
            relativePath: operation.fields['path']!,
            content: operation.fields['template']!,
          ),
        );
      }
      operations.add({
        'type': 'sample.read',
        'path': sample,
        'sha256': context.reader.hashes[sample],
      });
    case 'module':
      final managed = _requireManaged(context, command);
      final parentInput = inputs['parent'] as String?;
      final parent = parentInput == null
          ? null
          : _name(parentInput, 'parent module');
      _verifyModuleOwner(parent, modules);
      final row = (
        kind: command,
        name: name,
        owner: parent,
        port: null as String?,
        provides: _orderedIds(inputs['provides'], _capabilityId),
        requires: _orderedIds(inputs['requires'], _capabilityId),
        dependencies: _orderedIds([
          ...?inputs['depends-on'] as List<String>?,
        ], _capabilityId),
      );
      _validateModuleGraph(managed.settings, [...modules, row]);
      _verifyRetainedRuntimeSlots(managed, [
        ...modules,
        row,
      ], managed.settings.runtimeExtensions);
      files.addAll(_appModuleFiles(context, row));
      files.add(
        _moduleAggregate(context, [
          ...modules,
          row,
        ], existing: extensions.contains('modules')),
      );
      extensions.add('modules');
      operations.add({'type': 'module.register', ..._appModuleFacts(row)});
    case 'localization':
      final locale = normalizeRecipeLocale(inputs['locale'] as String? ?? 'en');
      final sample = inputs['from'] as String?;
      final Map<String, Object?> resources;
      if (sample == null) {
        resources = switch (locale.split('-').first) {
          'ar' => {
            'hello': 'مرحبًا',
            'items': {
              'plural': {'one': 'عنصر واحد', 'other': '{count} عناصر'},
            },
          },
          _ => {
            'hello': 'Hello',
            'items': {
              'plural': {'one': '1 item', 'other': '{count} items'},
            },
          },
        };
      } else {
        final source = _readRecipeSample(context, sample);
        parseRecipeTranslations(source);
        resources = jsonDecode(source) as Map<String, Object?>;
        operations.add({
          'type': 'sample.read',
          'path': sample,
          'sha256': context.reader.hashes[sample],
        });
      }
      final row = (
        locale: locale,
        feature: feature,
        typed: inputs['typed'] == true,
        resources: resources,
      );
      files.addAll(_localeFiles(row));
      files.add(
        _localeAggregate(context, [
          ...locales,
          row,
        ], existing: extensions.contains('localization')),
      );
      extensions.add('localization');
      operations.add({
        'type': 'localization.register',
        'locale': locale,
        'namespace': feature ?? 'app',
      });
    case 'feedback':
      _requireManaged(context, command);
      if (name.isNotEmpty) {
        throw const FormatException('Run vf generate feedback without a name.');
      }
      files.add(
        PlannedFileWrite(
          relativePath: _feedbackUtilityPath,
          content: renderAppFeedback(),
        ),
      );
    case 'test':
      final kind = inputs['kind']! as String;
      final testImport = _testLibrary(context, flutter: kind != 'unit');
      if (kind == 'integration' &&
          !_sdkDependency(
            context.pubspec?['dev_dependencies'],
            'integration_test',
          )) {
        throw const FormatException(
          'Declare integration_test from the Flutter SDK before generating this test.',
        );
      }
      final subject = inputs['for'] as String?;
      final reference = subject == null
          ? null
          : _testSubject(context, modules, subject, feature);
      files.addAll(
        renderTestRecipe(
          packageName: context.packageName,
          name: name,
          feature: feature,
          kind: kind,
          sourceImport: reference?.relativePath.substring(4),
          sourceSymbol: reference?.symbol,
          useVfTesting: _hasDevelopmentDependency(context, 'vf_testing'),
          testImport: testImport,
          layout: layout,
        ),
      );
    case 'adapter' || 'generator' || 'template' || 'recipe' || 'inspector':
      final issue = EnvironmentManifest.validateProjectName(name).firstOrNull;
      if (issue != null) {
        throw FormatException('${issue.message} ${issue.correction}');
      }
      if (_checkedPath(context.root, name, isDirectory: true).exists) {
        throw FormatException(
          'Choose a new author directory. "$name" already exists.',
        );
      }
      final options = descriptor.replayTokens(inputs)
        ..remove(descriptor.positional);
      final namespace = options['namespace']?.single;
      if (namespace != null &&
          (namespace == 'vf' ||
              namespace.startsWith('vf.') ||
              !isQualifiedGeneratorId('$namespace.$name'))) {
        throw const FormatException('Use a valid extension author namespace.');
      }
      for (final operation in renderAuthorKit(
        kind: command,
        name: name,
        inputs: options,
      )) {
        final fields = operation.fields;
        final path = fields['path'];
        final template = fields['template'];
        if (operation.kind != GeneratorOperationKind.createFile ||
            fields.length != 2 ||
            path == null ||
            template == null) {
          throw const FormatException('Author a kit with additive files only.');
        }
        _validateOfficialOutput(context, path, name);
        if (path.endsWith('.dart')) _formatOfficialDart(path, template);
        files.add(PlannedFileWrite(relativePath: path, content: template));
      }
    default:
      throw FormatException('Unknown official recipe "${descriptor.id}".');
  }
  if (project != null && !project.settings.extensions.containsAll(extensions)) {
    files.addAll(
      _stageStarterProjection(
        context,
        selection: project.selection,
        extensions: extensions,
      ),
    );
  }
  return _finishOfficialPlan(
    context,
    recipeId: descriptor.id,
    recipeSha256: descriptor.sha256Digest,
    inputs: Map.unmodifiable(inputs),
    effects: files,
    requiredCapabilities: capabilities,
    operations: operations,
    needsReview: inputs.containsKey('guard') || inputs.containsKey('attach'),
    preserveEffectBytes: {
      if (_authorKitCommands.contains(command))
        for (final file in files) file.relativePath,
    },
  );
}

String? _recipeFeature(Map<String, Object> inputs, List<_AppModule> modules) {
  final featureInput = inputs['feature'] as String?;
  final moduleInput = inputs['module'] as String?;
  if (featureInput != null && moduleInput != null) {
    throw const FormatException('Choose one owner with --feature or --module.');
  }
  if (moduleInput != null) {
    final module = _name(moduleInput, 'module');
    _verifyModuleOwner(module, modules);
    return module;
  }
  return featureInput == null ? null : _name(featureInput, 'feature');
}

void _verifyModuleOwner(String? owner, List<_AppModule> modules) {
  if (owner != null &&
      !modules.any((row) => row.kind == 'module' && row.name == owner)) {
    throw FormatException('No proved generated module "$owner".');
  }
}

String _existingPageOwner(_Project project, String symbol, String? feature) {
  if (feature != null) return feature;
  final layout = _projectLayout(project);
  final owners = project.routes
      .where(
        (route) =>
            _isPageOrigin(route, project.routeDetails[route.id], layout) &&
            _connectedPageRef(route.id, route.feature, layout).symbol == symbol,
      )
      .map((route) => route.feature)
      .toSet();
  if (owners.length != 1) {
    throw FormatException(
      'Choose the feature owning the proved page "$symbol".',
    );
  }
  return owners.single;
}

bool _isChildRoute(String parent, String child) =>
    child != parent && child.startsWith(parent == '/' ? '/' : '$parent/');

String _readRecipeSample(_OfficialContext context, String path) {
  _validateOfficialReadPath(path);
  if (!path.endsWith('.json') ||
      path.split('/').any((part) => part.startsWith('.'))) {
    throw const FormatException(
      'Choose a local .json sample inside the project.',
    );
  }
  return context.reader.require(path, _sampleLimit);
}

Map<String, String> _typeOverrides(List<String> values) {
  final overrides = <String, String>{};
  for (final value in values) {
    final equal = value.lastIndexOf('=');
    if (equal <= 0 || equal == value.length - 1) {
      throw const FormatException('Use --type <field=Type>.');
    }
    final key = value.substring(0, equal);
    if (overrides.containsKey(key)) {
      throw FormatException('Specify the type override for "$key" once.');
    }
    overrides[key] = value.substring(equal + 1);
  }
  return {
    for (final key in overrides.keys.toList()..sort()) key: overrides[key]!,
  };
}

SourceRef _testSubject(
  _OfficialContext context,
  List<_AppModule> modules,
  String symbol,
  String? feature,
) {
  final layout = _projectLayout(context.project);
  final sources = <SourceRef>{
    if (context.project case final project?)
      for (final route in project.routes)
        if (feature == null || route.feature == feature) ...[
          _connectedPageRef(route.id, route.feature, layout),
          _connectedControllerRef(route.id, route.feature, layout),
          (relativePath: route.sourcePath, symbol: route.symbol),
        ],
    if (feature == null)
      for (final row in modules)
        (
          relativePath: _appModuleRef(row, layout).path,
          symbol: _appModuleRef(row, layout).symbol,
        ),
  };
  final selected = sources
      .where((source) => source.symbol == symbol)
      .singleOrNull;
  if (selected == null) {
    throw FormatException('No unique generated test subject "$symbol".');
  }
  context.reader.require(selected.relativePath);
  return selected;
}

typedef _ExtensionRequest = ({
  ExtensionKind kind,
  String action,
  String? id,
  String? source,
  String? capability,
});

_ExtensionRequest _replayExtension(Map<String, Object?> inputs) {
  final kindName = inputs['kind'];
  if (kindName == 'plugin') {
    throw const FormatException(
      'This saved plan uses the retired runtime plugin workflow. Use the previous VF CLI version to remove installed plugins, then make a fresh preview.',
    );
  }
  final kind = ExtensionKind.values.asNameMap()[kindName];
  final action = inputs['action'];
  if (kind == null ||
      action is! String ||
      inputs.keys.any(
        (key) => !const {
          'kind',
          'action',
          'id',
          'source',
          'capability',
        }.contains(key),
      ) ||
      inputs.values.any((value) => value is! String)) {
    throw const FormatException('Invalid reviewed extension request.');
  }
  return (
    kind: kind,
    action: action,
    id: inputs['id'] as String?,
    source: inputs['source'] as String?,
    capability: inputs['capability'] as String?,
  );
}

Set<ExtensionKind> _extensionKinds(ExtensionKind kind) => switch (kind) {
  ExtensionKind.generator ||
  ExtensionKind.recipe => {ExtensionKind.generator, ExtensionKind.recipe},
  _ => {kind},
};

bool _usesRuntimeRegistry(ExtensionKind kind) => kind.isRuntime;

void _validateExtensionRequest(_ExtensionRequest request) {
  final (:kind, :action, :id, :source, :capability) = request;
  final accepted = switch (action) {
    'add' =>
      kind != ExtensionKind.adapter &&
          id == null &&
          source != null &&
          capability == null,
    'remove' => id != null && source == null && capability == null,
    'select' =>
      kind == ExtensionKind.adapter && id != null && capability != null,
    _ => false,
  };
  if (!accepted ||
      source != null &&
          (source.isEmpty ||
              source.length > 4096 ||
              source.contains(_control)) ||
      id != null &&
          !isQualifiedGeneratorId(id) &&
          !(action == 'select' && isGeneratorIdentifier(id)) ||
      id != null && id.startsWith('vf.')) {
    throw const FormatException(
      'Use a valid extension action, ID, capability and source.',
    );
  }
  if (capability != null) {
    _capabilityId(capability);
    if (capability == 'navigation' ||
        capability == 'navigation.flutter_mount') {
      throw const FormatException(
        'The generated router and Flutter mount require a compatible typed startup adapter.',
      );
    }
  }
}

_OfficialContext _extensionContext(Directory root, {required bool runtime}) {
  if (runtime ||
      _checkedPath(root, starterSelectionPath).exists ||
      _checkedPath(root, 'vf.yaml').exists) {
    return _officialContext(root, 'extension');
  }
  final reader = _officialReader(root);
  // A plain registration root must remain outside managed app selection.
  reader.read('vf.yaml');
  reader.read(starterSelectionPath);
  final source = reader.read('pubspec.yaml');
  final pubspec = source == null ? null : _readYaml(source, 'pubspec.yaml');
  final name = pubspec is YamlMap ? pubspec['name'] : null;
  if (source != null &&
      (name is! String ||
          EnvironmentManifest.validateProjectName(name).isNotEmpty)) {
    throw const FormatException('Choose a project with a valid pubspec name.');
  }
  return (
    root: root,
    reader: reader,
    mode: _OfficialProjectMode.dartPackage,
    project: null,
    packageName: name as String? ?? '',
    pubspec: pubspec as YamlMap?,
  );
}

GenerationPlan _buildExtensionPlan(
  Directory directory,
  _ExtensionRequest request,
) {
  _validateExtensionRequest(request);
  final root = canonicalGenerationRoot(directory);
  final kind = request.kind;
  final runtime = _usesRuntimeRegistry(kind);
  final context = _extensionContext(root, runtime: runtime);
  final source = request.source;
  final artifact = source == null
      ? null
      : readExtensionSource(root, source, kinds: _extensionKinds(kind));
  final bundle = artifact?.bundle;
  final id = request.id ?? bundle!.id;
  if (bundle != null && bundle.id != id) {
    throw FormatException(
      'The selected extension ID "$id" does not match the source.',
    );
  }
  final inputs = <String, Object?>{
    'kind': kind.name,
    'action': request.action,
    'id': ?request.id,
    'source': ?source,
    'capability': ?request.capability,
  };
  final effectiveKind =
      bundle?.kind ??
      (runtime
          ? context.project?.settings.runtimeExtensions.installed[id]?.kind
          : null) ??
      kind;
  if (!_extensionKinds(kind).contains(effectiveKind)) {
    throw FormatException(
      'Extension "$id" does not belong to the requested group.',
    );
  }
  final sourceSha256 = artifact?.rawSha256;
  final operation = <String, Object?>{
    'type': 'extension.${request.action}',
    'kind': effectiveKind.name,
    'id': id,
    'sourceSha256': ?sourceSha256,
  };
  if (runtime) {
    return _buildRuntimeExtensionPlan(
      context,
      request,
      effectiveKind,
      id,
      bundle,
      inputs,
      operation,
    );
  }

  final reader = context.reader;
  final template = kind == ExtensionKind.template;
  if (!template && context.pubspec == null) {
    throw const FormatException(
      'Choose a project root containing pubspec.yaml.',
    );
  }
  final registry = template ? _templateRegistry : _generatorRegistry;
  final recordPath = '$registry/$id.json';
  final recipePath = template ? null : '$registry/$id.yaml';
  final current = reader.read(recordPath);
  final recipe = recipePath == null
      ? null
      : reader.read(recipePath, generatorDescriptorMaxBytes);
  final writes = <PlannedFileWrite>[];
  final removals = <String>[];
  if (request.action == 'add') {
    if (current != null ||
        recipe != null ||
        template && context.project?.settings.template?.id == id) {
      throw FormatException('Extension "$id" is already installed.');
    }
    if (recipePath != null) {
      writes.add(
        PlannedFileWrite(
          relativePath: recipePath,
          content: bundle!.recipeText!,
        ),
      );
    }
    if (artifact?.legacyGenerator != true) {
      writes.add(
        PlannedFileWrite(
          relativePath: recordPath,
          content: bundle!.canonicalText,
        ),
      );
    }
  } else {
    if (template) {
      final selected = reader.read(_selectedTemplatePath);
      if (selected != null &&
          _parseStoredExtension(selected, {
                ExtensionKind.template,
              }, path: _selectedTemplatePath).id ==
              id) {
        throw FormatException('Template "$id" is selected by this project.');
      }
    }
    if (current == null && recipe == null) {
      throw FormatException('Extension "$id" is not installed.');
    }
    if (current != null) {
      final installed = _parseStoredExtension(
        current,
        _extensionKinds(kind),
        path: recordPath,
        expectedId: id,
      );
      if (recipePath != null && installed.recipeText != recipe) {
        throw FormatException(
          'Restore the pinned descriptor "$recipePath" before removal.',
        );
      }
      removals.add(recordPath);
    }
    if (recipePath != null && recipe != null) {
      if (GeneratorRecipe.parse(recipe).id != id) {
        throw FormatException(
          'Restore the pinned descriptor "$recipePath" before removal.',
        );
      }
      removals.add(recipePath);
    }
  }
  return _finishOfficialPlan(
    context,
    recipeId: _extensionRecipeId,
    recipeSha256: _digest('$_extensionRecipeId:2:1'),
    inputs: inputs,
    effects: writes,
    requiredCapabilities: const [],
    operations: [operation],
    removals: removals,
    needsReview: true,
    extensionEffectPaths: {recordPath, ?recipePath},
  );
}

/// Lists the exact qualified IDs in the project-local extension registry.
List<String> installedExtensionIds(Directory directory, ExtensionKind kind) {
  final root = canonicalGenerationRoot(directory);
  if (_usesRuntimeRegistry(kind)) {
    final runtime = readProjectSettings(root).runtimeExtensions;
    return [
      for (final bundle in runtime.installed.values)
        if (_extensionKinds(kind).contains(bundle.kind)) bundle.id,
    ]..sort();
  }
  final registry = kind == ExtensionKind.template
      ? _templateRegistry
      : _generatorRegistry;
  final entry = _checkedPath(root, registry, isDirectory: true);
  if (!entry.exists) return const [];
  final ids = <String>{};
  for (final file in Directory(entry.path).listSync(followLinks: false)) {
    final leaf = _leaf(file.path);
    final postfix =
        leaf.endsWith('.json') ||
        kind != ExtensionKind.template && leaf.endsWith('.yaml');
    if (!postfix) continue;
    final id = leaf.substring(0, leaf.length - 5);
    if (isQualifiedGeneratorId(id) && !id.startsWith('vf.')) {
      _checkedPath(root, '$registry/$leaf');
      ids.add(id);
    }
  }
  return ids.toList()..sort();
}

/// Reads an exact pinned bundle. The older bare generator has a YAML pin only.
ExtensionBundle? readInstalledExtensionBundle(
  Directory directory,
  ExtensionKind kind,
  String id,
) {
  if (!isQualifiedGeneratorId(id) || id.startsWith('vf.')) {
    throw const FormatException('Supply an exact installed extension ID.');
  }
  final root = canonicalGenerationRoot(directory);
  if (_usesRuntimeRegistry(kind)) {
    final bundle = readProjectSettings(root).runtimeExtensions.installed[id];
    return bundle != null && _extensionKinds(kind).contains(bundle.kind)
        ? bundle
        : null;
  }
  final registry = kind == ExtensionKind.template
      ? _templateRegistry
      : _generatorRegistry;
  final path = '$registry/$id.json';
  final source = _projectFile(root, path);
  if (source == null) return null;
  final bundle = _parseStoredExtension(
    source,
    _extensionKinds(kind),
    path: path,
    expectedId: id,
  );
  if (kind != ExtensionKind.template &&
      _projectFile(root, '$registry/$id.yaml', generatorDescriptorMaxBytes) !=
          bundle.recipeText) {
    throw FormatException('Restore the pinned descriptor for "$id".');
  }
  return bundle;
}

/// Reads the canonical retained template of a generated application.
ExtensionBundle? readSelectedTemplate(Directory directory) {
  final root = canonicalGenerationRoot(directory);
  if (!_checkedPath(root, _selectedTemplatePath).exists) return null;
  return readProjectSettings(root).template;
}

ExtensionBundle _parseStoredExtension(
  String text,
  Set<ExtensionKind> kinds, {
  required String path,
  String? expectedId,
}) {
  final bundle = ExtensionBundle.parse(text);
  if (!kinds.contains(bundle.kind) ||
      expectedId != null && bundle.id != expectedId ||
      bundle.canonicalText != text) {
    throw FormatException('Restore the canonical extension snapshot "$path".');
  }
  return bundle;
}

void _verifyRuntimeSlots(
  List<ManagedRouteEntry> managedRoutes,
  Map<String, Map<String, Object?>> routeDetails,
  List<_AppModule> rows,
  ProjectRuntimeExtensions runtime,
  TemplateLayout layout,
) {
  if (!_hasRuntimeStartup(runtime)) return;
  if (runtime.providers.containsKey('navigation') ||
      runtime.providers.containsKey('navigation.flutter_mount')) {
    throw const FormatException(
      'The generated router and Flutter mount require a compatible typed startup adapter.',
    );
  }
  final routes = {'home', for (final route in managedRoutes) route.id};
  final bindings = {
    for (final route in managedRoutes) ...[
      route.bindingKey,
      if (routeDetails[route.id] case final facts?)
        for (final binding in _readRouteFacts(
          route,
          facts,
          layout,
        ).auxiliaryControllers)
          binding.key,
    ],
    for (final row in rows)
      ...switch (row.kind) {
        'module' => ['${_appModuleId(row)}.label'],
        'repository' => [_appModuleId(row), '${_appModuleId(row)}.source'],
        _ => [_appModuleId(row)],
      },
  };
  for (final id in runtime.replacements.keys) {
    final descriptor = runtime.installed[id]!.package!.descriptor;
    if (descriptor.routeIds.any(routes.contains) ||
        descriptor.bindingIds.any(bindings.contains)) {
      throw FormatException(
        'Runtime extension "$id" conflicts with an existing app route or binding.',
      );
    }
  }
}

void _verifyRetainedRuntimeSlots(
  _Project project,
  List<_AppModule> rows,
  ProjectRuntimeExtensions runtime,
) => _verifyRuntimeSlots(
  project.routes,
  project.routeDetails,
  rows,
  runtime,
  _projectLayout(project),
);

void _verifyRuntimeRouteSlot(
  ProjectRuntimeExtensions runtime, {
  String? route,
  String? binding,
}) {
  for (final id in runtime.replacements.keys) {
    final descriptor = runtime.installed[id]!.package!.descriptor;
    if (route != null && descriptor.routeIds.contains(route) ||
        binding != null && descriptor.bindingIds.contains(binding)) {
      throw FormatException(
        'The route or binding is already declared by "$id".',
      );
    }
  }
}

final _packageUriPattern = RegExp(r'''package:[^'"\s]+''');

bool _matchesPackageUri(String uri, String package) {
  if (uri.startsWith('package:$package/')) return true;
  if (!uri.contains('%')) return false;
  try {
    return Uri.decodeComponent(uri).startsWith('package:$package/');
  } on ArgumentError {
    // An ambiguous URI cannot prove this package is unused.
    return true;
  }
}

void _verifyNoRetainedPackageImports(
  _OfficialContext context,
  Iterable<ExtensionBundle> removed,
) {
  final packages = removed.toList(growable: false);
  if (packages.isEmpty) return;
  final directories = [
    'lib',
    'test',
    'integration_test',
    'bin',
    'tool',
    'example',
  ];
  var entries = 0;
  var measuredBytes = 0;
  var dartFiles = 0;
  while (directories.isNotEmpty) {
    final relative = directories.removeLast();
    final directory = _checkedPath(context.root, relative, isDirectory: true);
    if (!directory.exists) continue;
    for (final child in Directory(
      directory.path,
    ).listSync(followLinks: false)) {
      if (++entries > 1024) {
        throw const FormatException(
          'The project source scan exceeds its path limit.',
        );
      }
      final path = '$relative/${_leaf(child.path)}';
      final kind = FileSystemEntity.typeSync(child.path, followLinks: false);
      if (kind == FileSystemEntityType.directory) {
        directories.add(path);
        continue;
      }
      if (kind != FileSystemEntityType.file) {
        throw FormatException(
          'Cannot prove the app source at "$path" before removal.',
        );
      }
      if (!path.endsWith('.dart') || path == runtimeExtensionAggregatePath) {
        continue;
      }
      if (++dartFiles > 128) {
        throw const FormatException(
          'The project source scan exceeds its Dart file limit.',
        );
      }
      final source = context.reader.require(path);
      measuredBytes += utf8.encode(source).length;
      if (measuredBytes > 8 * _projectFileMaxBytes) {
        throw const FormatException(
          'The project source scan exceeds its size limit.',
        );
      }
      final imports = _packageUriPattern
          .allMatches(source)
          .map((match) => match[0]!)
          .toList(growable: false);
      for (final bundle in packages) {
        final package = bundle.package!.name;
        if (imports.any((uri) => _matchesPackageUri(uri, package)) ||
            source.contains('vf_extensions/${bundle.id}/')) {
          throw FormatException(
            'Remove the retained reference to "$package" in "$path" before uninstalling it.',
          );
        }
      }
    }
  }
}

Iterable<String> _runtimeHookPaths(Iterable<String> packageIds) sync* {
  for (final id in packageIds) {
    yield 'vf_extensions/$id/hook/build.dart';
    yield 'vf_extensions/$id/hook/link.dart';
  }
}

// Close the interval between rebuilding the plan and the reviewed transaction.
void _witnessRuntimeHookAbsence(
  Iterable<String> packageIds,
  String? Function(String path) read,
) {
  for (final path in _runtimeHookPaths(packageIds)) {
    if (read(path) != null) {
      throw FormatException('Remove the unreviewed native hook "$path".');
    }
  }
}

GenerationPlan _buildRuntimeExtensionPlan(
  _OfficialContext context,
  _ExtensionRequest request,
  ExtensionKind effectiveKind,
  String id,
  ExtensionBundle? bundle,
  Map<String, Object?> inputs,
  Map<String, Object?> operation,
) {
  final project = _requireManaged(context, 'extension');
  final before = project.settings.runtimeExtensions;
  final modules = _checkedModules(context);
  final requirements = _retainedCapabilities(
    project,
    modules,
    _checkedLocales(context),
  );
  final change = planRuntimeExtensionChange(
    root: context.root,
    before: before,
    official: project.selection,
    targets: project.targets,
    requiredCapabilities: requirements,
    pubspec: project.pubspec,
    read: context.reader.read,
    kind: effectiveKind,
    action: request.action,
    id: id,
    bundle: bundle,
    capability: request.capability,
  );
  _witnessRuntimeHookAbsence({
    ...before.installed.keys,
    ...change.after.installed.keys,
  }, context.reader.read);
  _validateModuleGraph(
    project.settings,
    modules,
    runtimeExtensions: change.after,
  );
  _verifyRetainedRuntimeSlots(project, modules, change.after);
  _verifyNoRetainedPackageImports(context, [
    for (final bundle in before.installed.values)
      if (!change.after.installed.containsKey(bundle.id)) bundle,
  ]);
  final owned = {
    'pubspec.yaml',
    runtimeExtensionRegistryPath,
    runtimeExtensionAggregatePath,
    for (final installed in {
      ...before.installed,
      ...change.after.installed,
    }.values)
      for (final path in installed.files.keys)
        'vf_extensions/${installed.id}/$path',
  };
  final effects = <PlannedFileWrite>[];
  for (final MapEntry(:key, :value) in change.writes.entries) {
    if (!owned.contains(key)) {
      throw FormatException('Unproved runtime extension write "$key".');
    }
    final current = context.reader.read(key);
    if (current != value) {
      effects.add(
        PlannedFileWrite(
          relativePath: key,
          content: value,
          allowOverwrite: current != null,
        ),
      );
    }
  }
  for (final path in change.removals) {
    if (!owned.contains(path) || path == 'pubspec.yaml') {
      throw FormatException('Unproved runtime extension removal "$path".');
    }
    context.reader.require(path);
  }
  effects.addAll(
    _stageStarterProjection(
      context,
      selection: project.selection,
      extensions: project.settings.extensions,
      runtimeExtensions: change.after,
    ),
  );
  final proposed = [
    for (final proposal in change.packageProposals)
      <String, Object?>{
        'package': proposal.package,
        'source': 'path',
        'path': proposal.path,
        'action': proposal.action,
        'buildHooks': 'unverified',
        'resolution': 'requires_separate_approval',
      },
  ];
  return _finishOfficialPlan(
    context,
    recipeId: _extensionRecipeId,
    recipeSha256: _digest('$_extensionRecipeId:2:1'),
    inputs: inputs,
    effects: effects,
    removals: change.removals,
    requiredCapabilities: requirements,
    operations: [
      {...change.op, ...operation},
    ],
    needsReview: true,
    pendingResolution: proposed.isNotEmpty,
    extensionEffectPaths: {...change.writes.keys, ...change.removals},
    extensionPackageEffects: proposed,
  );
}

CapabilityChange _replayCapability(Map<String, Object?> inputs) {
  final action = CapabilityAction.values.asNameMap()[inputs['action']];
  final capability = inputs['capabilityId'];
  final provider = inputs['providerId'];
  if (action == null ||
      capability is! String ||
      provider != null && provider is! String ||
      inputs.length != (provider == null ? 2 : 3)) {
    throw const FormatException('Invalid reviewed capability selection.');
  }
  return (
    action: action,
    capabilityId: capability,
    providerId: provider as String?,
  );
}

Set<String> _retainedCapabilities(
  _Project project,
  List<_AppModule> modules,
  List<_LocaleRecord> locales,
) => _requiredAppCapabilities(
  project.settings,
  hasRoutes: project.routes.isNotEmpty,
  hasGuards: project.guards.isNotEmpty,
  hasLocales: locales.isNotEmpty,
  modules: modules,
);

Set<String> _requiredAppCapabilities(
  ProjectSettings settings, {
  required bool hasRoutes,
  required bool hasGuards,
  required bool hasLocales,
  required List<_AppModule> modules,
}) {
  final installedProviders = settings.selection.installedProviders;
  final providerIds = {for (final row in modules) ...row.provides};
  return {
    if (hasRoutes) ...connectedPageCapabilities,
    if (hasGuards) ...const ['navigation', 'navigation.flutter_mount'],
    if (hasLocales) 'localization',
    ...?settings.template?.requiredCapabilities,
    for (final row in modules)
      ...row.requires.where((id) => !providerIds.contains(id)),
    for (final row in modules)
      for (final dependency in row.dependencies)
        for (final entry in {
          ...installedProviders,
          ...settings.runtimeExtensions.providers,
        }.entries)
          if (entry.value == dependency) entry.key,
  };
}

GenerationPlan _buildCapabilityPlan(Directory root, CapabilityChange change) {
  final context = _officialContext(root, 'capability');
  final project = _requireManaged(context, 'capability');
  final modules = _checkedModules(context);
  final locales = _checkedLocales(context);
  final required = _retainedCapabilities(project, modules, locales);
  if (project.settings.runtimeExtensions.providers.containsKey(
    change.capabilityId,
  )) {
    throw const FormatException(
      'Choose an explicit adapter selection before changing its official capability.',
    );
  }
  final proposal = project.selection.changeCapability(
    change,
    projectTargets: project.targets,
    requiredCapabilities: required,
  );
  final after = proposal.after;
  final runtime = project.settings.runtimeExtensions;
  if (_hasRuntimeStartup(runtime)) {
    validateRuntimeExtensionGraph(
      runtime,
      official: after,
      targets: project.targets,
      requiredCapabilities: required,
    );
    _validateModuleGraph(project.settings, modules, official: after);
  }
  final files = <PlannedFileWrite>[];
  final removals = <String>[];
  final additions = [
    for (final package in proposal.addedPackages)
      (package: package, constraint: project.packageConstraint),
  ];
  if (proposal.changed) {
    final oldManifest = project.settings.manifestSource;
    final manifest = _stageCapabilityManifest(project, after);
    if (manifest != oldManifest) {
      files.add(
        PlannedFileWrite(
          relativePath: 'vf.yaml',
          content: manifest,
          allowOverwrite: true,
        ),
      );
    }
    files.addAll(
      _stageStarterProjection(
        context,
        selection: after,
        extensions: project.settings.extensions,
        afterManifest: manifest,
      ),
    );
    if (after.hasRouter) {
      final content = _canonicalRouteAggregate(
        after,
        project.routes,
        project.routeDetails,
        project.guards,
      );
      final current = context.reader.read(managedRoutesPath);
      if (current != content) {
        files.add(
          PlannedFileWrite(
            relativePath: managedRoutesPath,
            content: content,
            allowOverwrite: current != null,
          ),
        );
      }
    } else if (project.selection.hasRouter) {
      context.reader.require(managedRoutesPath);
      removals.add(managedRoutesPath);
    }
    if (proposal.requiresDependencyResolution) {
      final staged = _removeCapabilityDependencies(
        project.pubspec,
        proposal.removedPackages,
        project.packageConstraint,
      );
      final newPubspec = _stageDependencies(staged, additions);
      if (newPubspec != project.pubspec) {
        files.add(
          PlannedFileWrite(
            relativePath: 'pubspec.yaml',
            content: newPubspec,
            allowOverwrite: true,
          ),
        );
      }
    }
  }
  return _finishOfficialPlan(
    context,
    recipeId: _capabilityRecipeId,
    recipeSha256: _digest('$_capabilityRecipeId:2:1'),
    inputs: {
      'action': change.action.name,
      'capabilityId': change.capabilityId,
      'providerId': ?change.providerId,
    },
    effects: files,
    removals: removals,
    requiredCapabilities: required,
    operations: [
      {
        'type': 'capability.${change.action.name}',
        'id': proposal.capabilityId,
        'provider': proposal.providerId,
        'affectedCapabilities': proposal.affectedCapabilities,
        'changed': proposal.changed,
        'compositionChanged': proposal.compositionChanged,
        'before': {
          'composition': proposal.before.composition,
          'providers': proposal.before.planningProviders,
          'disabledModules': proposal.before.disabledModules,
          'packages': proposal.before.packages.toList()..sort(),
        },
        'after': {
          'composition': after.composition,
          'providers': after.planningProviders,
          'disabledModules': after.disabledModules,
          'packages': after.packages.toList()..sort(),
        },
        'addedPackages': proposal.addedPackages,
        'removedPackages': proposal.removedPackages,
        'retainedPackages': proposal.retainedPackages,
        'supportedTargets': proposal.supportedTargets,
        'unsupportedTargets': proposal.unsupportedTargets,
      },
    ],
    dependencies: additions,
    pendingResolution:
        proposal.requiresDependencyResolution ||
        (proposal.changed && change.action == CapabilityAction.exclude),
    needsReview: true,
  );
}

String _stageCapabilityManifest(_Project project, ModuleSelection after) {
  final source = project.settings.manifestSource;
  final before = project.selection;
  final oldLines = [
    '  composition: ${before.composition}',
    '  modules: [${before.modules.join(', ')}]',
    if (before.disabledModules.isNotEmpty)
      '  disabled_modules: [${before.disabledModules.join(', ')}]',
  ];
  final newLines = [
    '  composition: ${after.composition}',
    '  modules: [${after.modules.join(', ')}]',
    if (after.disabledModules.isNotEmpty)
      '  disabled_modules: [${after.disabledModules.join(', ')}]',
  ];
  if (_matchesStrings(oldLines, newLines)) return source;
  final lineEnding = source.contains('\r\n') ? '\r\n' : '\n';
  final anchor = oldLines.join(lineEnding) + lineEnding;
  final found = RegExp(
    '^${RegExp.escape(anchor)}',
    multiLine: true,
  ).allMatches(source).singleOrNull;
  final app = project.settings.document['app'] as YamlMap;
  final compositionKey = app.nodes.keys
      .cast<YamlNode>()
      .where((node) => node.value == 'composition')
      .single;
  if (found == null || found.start + 2 != compositionKey.span.start.offset) {
    throw const FormatException(
      'Restore the generated VF composition fields in vf.yaml before editing.',
    );
  }
  final result = source.replaceRange(
    found.start,
    found.end,
    newLines.join(lineEnding) + lineEnding,
  );
  final staged = _readYaml(result, 'vf.yaml') as YamlMap;
  final stagedApp = staged['app'] as YamlMap;
  if (stagedApp['composition'] != after.composition ||
      !_matchesStrings(stagedApp['modules'], after.modules) ||
      !_matchesStrings(
        stagedApp['disabled_modules'] ?? const [],
        after.disabledModules,
      )) {
    throw const FormatException(
      'The new capability selection could not be safely staged.',
    );
  }
  return result;
}

String _removeCapabilityDependencies(
  String source,
  List<String> packages,
  String constraint,
) {
  if (packages.isEmpty) return source;
  final yaml = _readYaml(source, 'pubspec.yaml') as YamlMap;
  final direct = yaml['dependencies'] as YamlMap;
  final ranges = <({int start, int end})>[];
  for (final package in packages) {
    final keys = direct.nodes.keys.cast<YamlNode>().where(
      (node) => node.value == package,
    );
    final key = keys.singleOrNull;
    final value = key == null ? null : direct.nodes[key];
    if (key is! YamlScalar ||
        value is! YamlScalar ||
        value.value != constraint) {
      throw FormatException(
        'Restore the generated hosted constraint for "$package".',
      );
    }
    final keySpan = key.span;
    final valueSpan = value.span;
    final start = keySpan.start.offset - keySpan.start.column;
    final lineEnd = source.indexOf('\n', valueSpan.end.offset);
    final end = lineEnd < 0 ? source.length : lineEnd + 1;
    if (keySpan.text != package ||
        valueSpan.text != constraint &&
            valueSpan.text != jsonEncode(constraint) ||
        keySpan.end.offset > valueSpan.start.offset ||
        source.substring(start, keySpan.start.offset) !=
            ' ' * keySpan.start.column ||
        source.substring(keySpan.end.offset, valueSpan.start.offset) != ': ' ||
        source.substring(valueSpan.end.offset, end).trim().isNotEmpty) {
      throw FormatException(
        'Cannot remove the noncanonical dependency declaration for "$package".',
      );
    }
    ranges.add((start: start, end: end));
  }
  var result = source;
  for (final range in ranges..sort((a, b) => b.start.compareTo(a.start))) {
    result = result.replaceRange(range.start, range.end, '');
  }
  final after = _readYaml(result, 'pubspec.yaml') as YamlMap;
  final remaining = after['dependencies'] as YamlMap;
  if (packages.any(remaining.containsKey)) {
    throw const FormatException(
      'Could not stage the exact dependency removals.',
    );
  }
  return result;
}

void _verifyTypedRouteSources(
  String packageName,
  List<ManagedRouteEntry> routes,
  Map<String, Map<String, Object?>> details,
  String Function(String path) require,
  TemplateLayout layout,
) {
  for (final route in routes) {
    final facts = details[route.id];
    if (facts == null) continue;
    final typed = _readRouteFacts(route, facts, layout);
    final parent = typed.parent;
    if (parent != null && parent != 'home') {
      final parentRoute = routes
          .where((candidate) => candidate.id == parent)
          .single;
      _checkInheritedPathParameters(
        typed.registration.parameters,
        _parentPathParameters(parentRoute, details[parent], layout),
      );
    }
    for (final auxiliary in typed.auxiliaryControllers) {
      final ref = auxiliary.controller;
      final owner = _sourceOwner(ref.relativePath, 'controller', layout);
      if (ref.symbol !=
              _connectedControllerRef(
                owner.name,
                owner.feature,
                layout,
              ).symbol ||
          auxiliary.key != '${route.id}.${owner.name}' ||
          owner.feature != route.feature) {
        throw FormatException(
          'Unverified auxiliary binding for route "${route.id}".',
        );
      }
      final expected = renderStandaloneController(
        packageName: packageName,
        feature: owner.feature,
        name: owner.name,
        layout: layout,
      ).singleWhere((file) => file.relativePath == ref.relativePath);
      if (require(ref.relativePath) != _formattedOfficialOutput(expected)) {
        throw FormatException(
          'Restore the generated controller "${ref.relativePath}".',
        );
      }
    }
    final page = typed.registration.existingPage;
    if (page == null) continue;
    final sourceOwner = _sourceOwner(page.relativePath, 'page', layout);
    final owner = routes
        .where(
          (candidate) =>
              candidate.feature == sourceOwner.feature &&
              candidate.id == sourceOwner.name,
        )
        .singleOrNull;
    final controller = typed.primaryController;
    if (owner == null ||
        page != _connectedPageRef(owner.id, owner.feature, layout) ||
        controller !=
            _connectedControllerRef(owner.id, owner.feature, layout)) {
      throw FormatException(
        'Invalid existing page source for route "${route.id}".',
      );
    }
    final ownerFacts = details[owner.id];
    final legacy = ownerFacts == null || ownerFacts['attachedPage'] == true;
    final List<PlannedFileWrite> files;
    final ExistingControllerConstructor constructor;
    if (legacy) {
      if (ownerFacts != null &&
          _readSourceFacts(ownerFacts['page']) !=
              _connectedPageRef(owner.id, owner.feature, layout)) {
        throw const FormatException(
          'Cannot use an attached route as a page source.',
        );
      }
      final hasPath = generatorPathParameters(owner.path).isNotEmpty;
      constructor = hasPath
          ? ExistingControllerConstructor.legacyPathLabel
          : ExistingControllerConstructor.noArguments;
      if (hasPath &&
          !typed.registration.parameters.any(
            (parameter) => parameter.location == RouteParamLocation.path,
          )) {
        throw const FormatException(
          'The existing controller needs a path label.',
        );
      }
      files = renderConnectedPage(
        packageName: packageName,
        routeId: owner.id,
        routePath: owner.path,
        feature: owner.feature,
        bindingKey: owner.bindingKey,
        layout: layout,
      );
    } else {
      final original = _readRouteFacts(owner, ownerFacts, layout);
      final parameters = original.registration.parameters;
      if (parameters.length != typed.registration.parameters.length ||
          !parameters.every(typed.registration.parameters.contains)) {
        throw const FormatException(
          'The checked page controller parameters changed.',
        );
      }
      constructor = parameters.isEmpty
          ? ExistingControllerConstructor.noArguments
          : ExistingControllerConstructor.typedParameters;
      files = _typedRouteFiles(packageName, original, layout);
    }
    if (typed.existingControllerConstructor != constructor ||
        typed.pageControllerParameter != 'controller') {
      throw const FormatException(
        'The checked existing controller constructor changed.',
      );
    }
    for (final ref in [page, controller!]) {
      final file = files.singleWhere(
        (file) => file.relativePath == ref.relativePath,
      );
      if (require(ref.relativePath) !=
          (legacy ? file.content : _formattedOfficialOutput(file))) {
        throw FormatException(
          'Restore the generated source "${ref.relativePath}".',
        );
      }
    }
  }
}

String _canonicalRouteAggregate(
  ModuleSelection selection,
  List<ManagedRouteEntry> routes,
  Map<String, Map<String, Object?>> details,
  Map<String, ManagedGuardEntry> guards,
) {
  final content = renderManagedRoutes(
    selection,
    routes,
    routeDetails: details,
    guards: guards,
  );
  if (details.isEmpty && guards.isEmpty) return content;
  return _formatOfficialDart(managedRoutesPath, content);
}

final _shaPattern = RegExp(r'^[a-f0-9]{64}$');

String _pageIdentifier(String value, String label) {
  final normalized = value.replaceAll('-', '_');
  if (!isGeneratorIdentifier(normalized)) {
    throw FormatException(
      'Use a lowercase page or feature identifier for $label.',
    );
  }
  return normalized;
}

GenerationPlan _buildPlan(
  Directory directory,
  GeneratorRecipe recipe,
  Map<String, Object> inputs,
) {
  final project = _readProject(directory);
  final layout = _projectLayout(project);
  final operations = recipe.materialize(inputs);
  final selectedTargets = project.targets
      .where(recipe.targets.contains)
      .toList();
  if (selectedTargets.isEmpty) {
    throw FormatException(
      'Generator "${recipe.id}" needs one of these project targets: ${recipe.targets.join(', ')}.',
    );
  }
  final capabilities = {
    ...recipe.requiredCapabilities,
    if (operations.any(
      (operation) =>
          operation.kind == GeneratorOperationKind.registerRoute ||
          operation.kind == GeneratorOperationKind.registerBinding,
    )) ...const {'navigation', 'navigation.flutter_mount', 'state'},
  };
  final missing = capabilities.where(
    (id) => !project.providers.containsKey(id),
  );
  if (missing.isNotEmpty) {
    throw FormatException(
      'The project lacks the required VF capabilities: ${missing.join(', ')}. '
      'Select compatible generated providers or use the supported standalone vf generate feature command.',
    );
  }

  for (final capability in capabilities) {
    final unsupported = selectedTargets.where(
      (target) => !_supportsProjectTarget(project, capability, target),
    );
    if (unsupported.isNotEmpty) {
      throw FormatException(
        'Required VF capability "$capability" is unavailable on ${unsupported.join(', ')}. Limit the recipe targets to supported platforms.',
      );
    }
  }
  if (operations.any(
        (operation) => operation.kind == GeneratorOperationKind.registerRoute,
      ) &&
      !project.hasFlutterTest) {
    throw const FormatException(
      'Add flutter_test from the Flutter SDK to dev_dependencies in pubspec.yaml before generating a connected page.',
    );
  }
  final dependencies = <String, _DependencyProposal>{};
  final bindingKeys = <String, String>{};
  final definitions = <Map<String, String>>[];
  final writes = <PlannedFileWrite>[];
  for (final operation in operations) {
    final fields = operation.fields;
    switch (operation.kind) {
      case GeneratorOperationKind.createFile:
        writes.add(
          PlannedFileWrite(
            relativePath: fields['path']!,
            content: fields['template']!,
          ),
        );
      case GeneratorOperationKind.registerRoute:
        definitions.add(fields);
      case GeneratorOperationKind.registerBinding:
        final owner = fields['ownerRoute']!;
        if (bindingKeys.containsKey(owner)) {
          throw FormatException(
            'Duplicate controller binding for route "$owner".',
          );
        }
        bindingKeys[owner] = fields['key']!;
      case GeneratorOperationKind.proposeDependency:
        final package = fields['package']!;
        if (dependencies.containsKey(package)) {
          throw FormatException(
            'Duplicate dependency proposal for "$package".',
          );
        }
        if (package == project.packageName) {
          throw FormatException(
            'The project cannot depend on itself: "$package".',
          );
        }
        dependencies[package] = (
          package: package,
          constraint: fields['constraint']!,
        );
    }
  }

  final routes = [...project.routes];
  for (final fields in definitions) {
    final id = fields['id']!;
    final routePath = fields['path']!;
    final codec = fields['codec']!;
    final feature = fields['feature'] ?? id;
    final bindingKey = bindingKeys.remove(id);
    if (bindingKey == null) {
      throw FormatException(
        'Route "$id" requires its declared route-owned controller binding.',
      );
    }
    _verifyRouteSlot(routes, id, routePath, bindingKey);
    _verifyRuntimeRouteSlot(
      project.settings.runtimeExtensions,
      route: id,
      binding: bindingKey,
    );
    final declaration = connectedRouteDeclaration(
      routeId: id,
      feature: feature,
      layout: layout,
    );
    final pageWrites = renderConnectedPage(
      packageName: project.packageName,
      routeId: id,
      routePath: routePath,
      feature: feature,
      bindingKey: bindingKey,
      layout: layout,
    );
    routes.add((
      sourcePath: declaration.path,
      symbol: declaration.symbol,
      id: id,
      path: routePath,
      codec: codec,
      feature: feature,
      bindingKey: bindingKey,
      declarationSha256: _digest(
        pageWrites
            .singleWhere((write) => write.relativePath == declaration.path)
            .content,
      ),
    ));
    writes.addAll(pageWrites);
  }
  if (bindingKeys.isNotEmpty) {
    throw FormatException(
      'Binding owner route was not declared: ${bindingKeys.keys.join(', ')}.',
    );
  }
  if (definitions.isNotEmpty) {
    writes.add(
      PlannedFileWrite(
        relativePath: managedRoutesPath,
        content: _canonicalRouteAggregate(
          project.selection,
          routes,
          project.routeDetails,
          project.guards,
        ),
        allowOverwrite: true,
      ),
    );
  }
  if (dependencies.isNotEmpty) {
    final source = _stageDependencies(project.pubspec, dependencies.values);
    if (source != project.pubspec) {
      writes.add(
        PlannedFileWrite(
          relativePath: 'pubspec.yaml',
          content: source,
          allowOverwrite: true,
        ),
      );
    }
  }

  _verifyWritePaths(writes);
  final expected = <String, String?>{};
  final postimages = <String, String>{};
  var totalBytes = 0;
  for (final write in writes) {
    final path = write.relativePath;
    if (!write.allowOverwrite) validateGeneratorFilePath(path);
    final content = _projectFile(project.root, path);
    if (content != null && !write.allowOverwrite) {
      throw FormatException(
        'The additive destination "$path" already exists. Choose another name or move it and preview again.',
      );
    }
    expected[path] = content == null ? null : _digest(content);
    if (project.witnesses.containsKey(path) &&
        expected[path] != project.witnesses[path]) {
      throw FormatException('"$path" changed during preview. Preview again.');
    }
    final bytes = utf8.encode(write.content);
    postimages[path] = sha256.convert(bytes).toString();
    totalBytes += bytes.length;
  }
  if (totalBytes > _projectFileMaxBytes) {
    throw const FormatException('The generated file effects exceed 1 MiB.');
  }

  final descriptorPath = '$_generatorRegistry/${recipe.id}.yaml';
  final companionWitnesses = <String, String?>{};
  if (recipe.id != _pageRecipeId) {
    final descriptor = _projectFile(
      project.root,
      descriptorPath,
      generatorDescriptorMaxBytes,
    );
    if (descriptor == null || _digest(descriptor) != recipe.sourceSha256) {
      throw const FormatException(
        'The installed generator changed during preview. Preview again.',
      );
    }
    project.witnesses[descriptorPath] = recipe.sourceSha256;
    companionWitnesses[_generatorCompanionPath(recipe.id)] =
        _verifyGeneratorCompanion(project.root, recipe.id, descriptor);
  }
  final plan = GenerationPlan._(
    root: project.root,
    intent: {
      'schemaVersion': 1,
      'recipeId': recipe.id,
      'recipeSha256': recipe.sourceSha256,
      'template': project.settings.template?.id ?? 'vf.feature_first',
      'projectRoot': project.root.path,
      'projectPackage': project.packageName,
      'toolchain': {'host': Platform.operatingSystem, 'dart': Platform.version},
      'inputs': inputs,
      'providers': project.providers,
      'providerTargets': {
        for (final capability in project.providers.keys)
          capability: project.targets
              .where(
                (target) => _supportsProjectTarget(project, capability, target),
              )
              .toList(),
      },
      'requiredCapabilities': capabilities.toList()..sort(),
      'targets': selectedTargets,
      'unmatchedProjectTargets': project.targets
          .where((target) => !recipe.targets.contains(target))
          .toList(),
      'witnessSha256': project.witnesses,
      if (project.workspaceProof case final proof?)
        'workspaceResolutionSha256': proof.digest,
      'operations': [
        for (final operation in operations)
          {
            'type': operation.kind.id,
            for (final MapEntry(:key, :value) in operation.fields.entries)
              if (key != 'template') key: value,
          },
      ],
      'authorizedEffects': [
        for (final write in writes)
          {
            'path': write.relativePath,
            'expectedSha256': expected[write.relativePath],
            'postimageSha256': postimages[write.relativePath],
          },
      ],
    },
    writes: List.unmodifiable(writes),
    expectedSha256: Map.unmodifiable(expected),
    expectedWitnessSha256: Map.unmodifiable({
      ...companionWitnesses,
      for (final path in _projectExtensionProofPaths)
        if (!project.witnesses.containsKey(path) && !expected.containsKey(path))
          path: null,
      for (final MapEntry(:key, :value) in project.witnesses.entries)
        if (!expected.containsKey(key)) key: value,
    }),
    workspaceProof: project.workspaceProof,
    postimages: Map.unmodifiable(postimages),
    dependencies: List.unmodifiable(dependencies.values),
  );
  if (utf8.encode(jsonEncode(plan.toJson())).length > _planMaxBytes) {
    throw const FormatException(
      'The complete generation preview exceeds 4 MiB.',
    );
  }
  return plan;
}

/// A known environment workflow whose target or scaffold is unqualified.
final class ManagedEnvironmentUnavailable extends FormatException {
  const ManagedEnvironmentUnavailable(super.message);
}

bool _isPublicScalar(Object? value) =>
    value is String || value is int || value is bool;

typedef _EnvironmentFileReader = ({
  Map<String, List<int>?> observed,
  List<int>? Function(String path) bytes,
  List<int>? Function(String path) iconBytes,
  String? Function(String path) text,
  String Function(String path) requiredText,
});

final _managedBinaryIcon = RegExp(r'\.(?:png|webp|jpe?g|gif|heic|pdf)$');

_EnvironmentFileReader _environmentReader(Directory root) {
  final observed = <String, List<int>?>{};
  List<int>? read(String path, int limit) =>
      observed.putIfAbsent(path, () => _projectFileBytes(root, path, limit));
  List<int>? bytes(String path) => read(
    path,
    path == 'vf.yaml' || path.startsWith('config/')
        ? flutterLaunchConfigMaxBytes
        : _projectFileMaxBytes,
  );
  String? text(String path) {
    final content = bytes(path);
    return content == null ? null : _decodeProjectText(content, path);
  }

  return (
    observed: observed,
    bytes: bytes,
    iconBytes: (path) => _managedBinaryIcon.hasMatch(path)
        ? read(path, GeneratedFileTransaction.reviewedFileImageMaxBytes)
        : bytes(path),
    text: text,
    requiredText: (path) =>
        text(path) ??
        (throw FormatException(
          'Restore the generated "$path" before planning environment changes.',
        )),
  );
}

Set<String> _managedNativeTargets(List<String> targets) {
  if (targets.any(
    (target) => !const {'android', 'ios', 'web'}.contains(target),
  )) {
    throw const ManagedEnvironmentUnavailable(
      'Managed environment changes require a generated Android, iOS or Web project. Desktop anchors are unqualified.',
    );
  }
  return targets.where((target) => target != 'web').toSet();
}

void _requireManagedEnvironmentTree(
  ProjectSettings state,
  String? Function(String path) inspect,
) {
  if (_matchesStrings(state.targets, ['web'])) {
    if (!_isWebOnlyStarter(state, inspect: inspect)) {
      throw const ManagedEnvironmentUnavailable(
        'Managed environment changes require a generated Web scaffold with no native or desktop project directories.',
      );
    }
    return;
  }

  for (final target in const [
    'android',
    'ios',
    'web',
    'macos',
    'windows',
    'linux',
  ]) {
    final kind = FileSystemEntity.typeSync(
      File.fromUri(state.root.uri.resolve(target)).path,
      followLinks: false,
    );
    if (state.targets.contains(target)) {
      if (kind != FileSystemEntityType.directory) {
        throw FormatException(
          'Restore the regular generated $target project directory.',
        );
      }
    } else if (kind != FileSystemEntityType.notFound ||
        inspect(target) != null) {
      throw FormatException(
        'The undeclared "$target" project directory prevents a managed environment edit.',
      );
    }
  }
  if (state.targets.contains('web') && inspect('web/index.html') == null) {
    throw const FormatException(
      'Restore web/index.html before editing managed environments.',
    );
  }
}

const _managedAndroidGradle = 'android/app/build.gradle.kts';
const _managedAndroidManifest = 'android/app/src/main/AndroidManifest.xml';
const _managedAndroidSourceSets = 'android/app/src';
const _androidBuildModes = ['Debug', 'Profile', 'Release'];
const _managedIosProject = 'ios/Runner.xcodeproj/project.pbxproj';
const _managedIosInfo = 'ios/Runner/Info.plist';
const _iosGeneratedLauncherDirectories = {
  'Pods',
  '.symlinks',
  'Flutter/ephemeral',
};

typedef _NativeEnvironmentArtifacts = ({
  Map<String, String> before,
  Map<String, String> after,
  Set<String> witnesses,
  Set<String> retainedLaunchers,
});

_NativeEnvironmentArtifacts _nativeEnvironmentArtifacts(
  Directory root,
  EnvironmentManifest before,
  EnvironmentManifest after,
  Set<String> targets, {
  required _EnvironmentFileReader reader,
}) {
  final preimages = <String, String>{};
  final postimages = <String, String>{};
  final witnesses = <String>{};
  final retainedLaunchers = <String>{};
  Map<String, String> icons(
    EnvironmentManifest manifest,
    String? Function(EnvironmentSpec) select,
  ) => {for (final env in manifest.environments) env.name: ?select(env)};

  final beforeAndroid = icons(before, (env) => env.androidIcon);
  final afterAndroid = icons(after, (env) => env.androidIcon);
  final beforeIos = icons(before, (env) => env.iosIcon);
  final afterIos = icons(after, (env) => env.iosIcon);
  if (beforeAndroid.isNotEmpty ||
      afterAndroid.isNotEmpty ||
      beforeIos.isNotEmpty ||
      afterIos.isNotEmpty) {
    final resources = inspectManagedIconResources(
      projectRoot: root,
      androidIcons: {...beforeAndroid.values, ...afterAndroid.values},
      iosIcons: {...beforeIos.values, ...afterIos.values},
      readReviewedBytes: reader.iconBytes,
    );
    witnesses.addAll(resources);
  }

  if (targets.contains('android')) {
    final gradle = reader.requiredText(_managedAndroidGradle);
    final manifest = reader.requiredText(_managedAndroidManifest);
    _verifyAndroidSourceSetOwnership(root, before, after, reader.text);
    final patched = patchManagedAndroidEnvironments(
      gradleSource: gradle,
      manifestSource: manifest,
      before: before,
      after: after,
      beforeIcons: beforeAndroid,
      afterIcons: afterAndroid,
    );
    preimages[_managedAndroidGradle] = gradle;
    preimages[_managedAndroidManifest] = manifest;
    postimages[_managedAndroidGradle] = patched.gradleSource;
    postimages[_managedAndroidManifest] = patched.manifestSource;
  }
  if (targets.contains('ios')) {
    final project = reader.requiredText(_managedIosProject);
    final info = reader.requiredText(_managedIosInfo);
    for (final mode in const ['Debug', 'Profile', 'Release']) {
      reader.requiredText('ios/Flutter/$mode.xcconfig');
    }
    final ({
      String projectSource,
      Map<String, String> beforeFiles,
      Map<String, String> afterFiles,
    })
    patched;
    try {
      patched = patchManagedIosEnvironments(
        projectSource: project,
        infoPlistSource: info,
        before: before,
        after: after,
        beforeIcons: beforeIos,
        afterIcons: afterIos,
      );
    } on ProjectGenerationException catch (error) {
      throw FormatException(error.message);
    }
    preimages[_managedIosProject] = project;
    postimages[_managedIosProject] = patched.projectSource;
    preimages.addAll(patched.beforeFiles);
    postimages.addAll(patched.afterFiles);
    final retainedSchemes = after.environments
        .map((env) => env.iosScheme)
        .toSet();
    if (before.environments.any(
      (env) => !retainedSchemes.contains(env.iosScheme),
    )) {
      for (final path in _retainedIosSchemePaths(root)) {
        if (preimages.containsKey(path) || postimages.containsKey(path)) {
          continue;
        }
        reader.requiredText(path);
        retainedLaunchers.add(path);
      }
    }
  }
  return (
    before: preimages,
    after: postimages,
    witnesses: witnesses,
    retainedLaunchers: retainedLaunchers,
  );
}

void _verifyAndroidSourceSetOwnership(
  Directory root,
  EnvironmentManifest before,
  EnvironmentManifest after,
  String? Function(String) inspect,
) {
  final location = _checkedPath(
    root,
    _managedAndroidSourceSets,
    isDirectory: true,
  );
  if (!location.exists) {
    throw const FormatException(
      'Restore android/app/src before editing Android environments.',
    );
  }
  final current = {for (final env in before.environments) env.name: env};
  final proposed = {for (final env in after.environments) env.name: env};
  _verifyAndroidSourceSetNames({
    for (final env in before.environments) env.flavor,
    for (final env in after.environments) env.flavor,
  });
  Object? setting(EnvironmentSpec? env) => env == null
      ? null
      : (
          env.flavor,
          env.androidApplicationId,
          env.displayName,
          env.androidIcon,
        );
  final affected = <String>{};
  for (final name in {...current.keys, ...proposed.keys}) {
    final old = current[name];
    final next = proposed[name];
    if (setting(old) != setting(next)) {
      if (old != null) affected.add(old.flavor);
      if (next != null) affected.add(next.flavor);
    }
  }
  final stems = <String>{
    for (final flavor in affected) ..._androidSourceSetStems(flavor),
  };
  final reserved = _androidSourceSetVariants(stems).toSet();
  final folded = reserved.map((name) => name.toLowerCase()).toSet();
  final entries = Directory(location.path).listSync(followLinks: false);
  if (entries.length > _workspaceInventoryMaxEntries) {
    throw const FormatException(
      'Cannot complete the Android source-set inventory.',
    );
  }
  for (final entry in entries) {
    final name = _leaf(entry.path);
    final lower = name.toLowerCase();
    final customVariant = stems.any(
      (stem) =>
          lower.startsWith(stem.toLowerCase()) &&
          name.length > stem.length &&
          RegExp(r'^[A-Z]').hasMatch(name.substring(stem.length)),
    );
    if (folded.contains(lower) || customVariant) {
      throw FormatException(
        'Developer-owned Android source set "$_managedAndroidSourceSets/$name" overlaps this environment change.',
      );
    }
  }
  // The supported Flutter scaffold has only app-level managed configuration.
  // Exact missing variants and known build-type manifests become witnesses.
  for (final path in reserved) {
    inspect('$_managedAndroidSourceSets/$path');
  }
  for (final mode in _androidBuildModes) {
    final path =
        '$_managedAndroidSourceSets/${mode.toLowerCase()}/AndroidManifest.xml';
    final manifest = inspect(path);
    if (manifest != null &&
        RegExp(
          r'<\s*(?:(?:\w+):)?application\b|<!\s*(?:DOCTYPE|ENTITY)\b',
          caseSensitive: false,
        ).hasMatch(manifest)) {
      throw FormatException(
        'Verify the developer-owned application overlay in "$path" before editing Android environments.',
      );
    }
  }
}

List<String> _androidSourceSetStems(String flavor) {
  final suffix = '${flavor[0].toUpperCase()}${flavor.substring(1)}';
  return [flavor, 'test$suffix', 'androidTest$suffix'];
}

Iterable<String> _androidSourceSetVariants(Iterable<String> stems) sync* {
  for (final stem in stems) {
    yield stem;
    for (final mode in _androidBuildModes) {
      yield '$stem$mode';
    }
  }
}

void _verifyAndroidSourceSetNames(Set<String> flavors) {
  final reserved = {
    'main',
    ..._androidSourceSetVariants(const [
      '',
      'test',
      'androidTest',
      'testFixtures',
    ]).map((name) => name.toLowerCase()),
  };
  final owners = <String, String>{};
  for (final flavor in flavors) {
    for (final sourceSet in _androidSourceSetVariants(
      _androidSourceSetStems(flavor),
    )) {
      final key = sourceSet.toLowerCase();
      if (reserved.contains(key)) {
        throw FormatException(
          'Choose another Android flavor. "$flavor" overlaps the reserved Android source set "$sourceSet".',
        );
      }
      final owner = owners.putIfAbsent(key, () => flavor);
      if (owner != flavor) {
        throw FormatException(
          'Choose a distinct Android flavor. "$flavor" and "$owner" share the case-insensitive source-set name "$sourceSet".',
        );
      }
    }
  }
}

Set<String> _retainedIosSchemePaths(Directory root) {
  final location = _checkedPath(root, 'ios', isDirectory: true);
  if (!location.exists) {
    throw const FormatException('Restore the generated iOS project.');
  }
  return {
    for (final path in _projectLauncherInventory(
      Directory(location.path),
      suffix: '.xcscheme',
      label: 'iOS scheme',
      recursive: true,
      excludedDirectories: _iosGeneratedLauncherDirectories,
    ))
      'ios/$path',
  };
}

void _verifyNativeEnvironmentView(ProjectSettings state) {
  final catalog = state.catalog;
  if (catalog == null ||
      !state.targets.any((target) => target == 'android' || target == 'ios')) {
    return;
  }
  final reader = _environmentReader(state.root);
  final targets = _managedNativeTargets(state.targets);
  _requireManagedEnvironmentTree(state, reader.text);
  final native = _nativeEnvironmentArtifacts(
    state.root,
    catalog.manifest,
    catalog.manifest,
    targets,
    reader: reader,
  );
  for (final entry in native.before.entries) {
    if (reader.requiredText(entry.key) != entry.value) {
      throw FormatException(
        'Restore the managed native environment artifact "${entry.key}".',
      );
    }
  }
}

void _requireQualifiedEnvironmentFields(
  Iterable<String> fields,
  Set<String> nativeTargets,
) {
  const owner = {
    'flavor': 'android',
    'android_application_id': 'android',
    'android_icon': 'android',
    'ios_scheme': 'ios',
    'ios_bundle_id': 'ios',
    'ios_icon': 'ios',
  };
  for (final field in fields) {
    final target = owner[field];
    if (target != null && !nativeTargets.contains(target)) {
      throw FormatException(
        'Declare and qualify $target before editing "$field".',
      );
    }
    if (field == 'icon' || field.startsWith('icon_')) {
      throw const ManagedEnvironmentUnavailable(
        'Specify android_icon or ios_icon to select an existing native resource.',
      );
    }
  }
}

void _requireSafeApiUrl(Object? value) {
  if (value is! String) return;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException(
      'Set api_url to a public URL without credentials, a query or a fragment.',
    );
  }
}

bool _isWebOnlyStarter(
  ProjectSettings state, {
  String? Function(String path)? inspect,
}) {
  if (!_matchesStrings(state.targets, ['web'])) return false;
  const inactive = ['android', 'ios', 'macos', 'windows', 'linux'];
  for (final path in inactive) {
    if (FileSystemEntity.typeSync(
          File.fromUri(state.root.uri.resolve(path)).path,
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      return false;
    }
    if (inspect != null && inspect(path) != null) return false;
  }
  return (inspect ?? (path) => _projectFile(state.root, path))(
        'web/index.html',
      ) !=
      null;
}

Set<String> _managedLauncherPaths(Directory root, {required bool removing}) {
  final paths = <String>{};
  for (final directoryPath in ['.run', '.idea/runConfigurations']) {
    final location = _checkedPath(root, directoryPath, isDirectory: true);
    if (!location.exists) continue;
    for (final entry in Directory(location.path).listSync(followLinks: false)) {
      final name = _leaf(entry.path);
      if (name.toLowerCase().endsWith('.xml')) {
        paths.add('$directoryPath/$name');
      }
    }
  }
  paths.addAll(_projectWorkspacePaths(root, recursive: removing));
  final ordered = paths.toList()..sort();
  return ordered.toSet();
}

const _workspaceInventoryMaxDepth = 32;
const _workspaceInventoryMaxEntries = 10000;
const _workspaceInventoryMaxFiles = 64;

/// Inspect VS Code workspace documents stored under the managed project root.
/// Workspace folder declarations are data, never paths to scan. Removal walks
/// the physical project tree, with local tool caches and root build and VF
/// transaction output and generated iOS internals excluded. A link or exhausted budget leaves the removal
/// inventory unproved. Add and scalar set retain the root-level witness inventory;
/// a native selector rename also checks retained launchers.
Set<String> _projectWorkspacePaths(Directory root, {required bool recursive}) =>
    _projectLauncherInventory(
      root,
      suffix: '.code-workspace',
      label: 'workspace launcher',
      recursive: recursive,
      excludedDirectories: {
        for (final path in _iosGeneratedLauncherDirectories) 'ios/$path',
      },
    );

Set<String> _projectLauncherInventory(
  Directory root, {
  required String suffix,
  required String label,
  required bool recursive,
  Set<String> excludedDirectories = const {},
}) {
  final paths = <String>{};
  final pending = [(directory: root, relative: '', depth: 0)];
  var visited = 0;
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    final shown = current.relative.isEmpty ? '.' : current.relative;
    if (FileSystemEntity.typeSync(current.directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      _launcherInventoryFailure(
        label,
        shown,
        'Use a regular project directory.',
      );
    }
    final List<FileSystemEntity> entries;
    try {
      entries = current.directory.listSync(followLinks: false);
    } on FileSystemException {
      _launcherInventoryFailure(
        label,
        shown,
        'Restore access to the project directory.',
      );
    }
    visited += entries.length;
    if (visited > _workspaceInventoryMaxEntries) {
      _launcherInventoryFailure(
        label,
        shown,
        'The inventory exceeds $_workspaceInventoryMaxEntries entries.',
      );
    }
    for (final entry in entries) {
      final name = _leaf(entry.path);
      final path = current.relative.isEmpty
          ? name
          : '${current.relative}/$name';
      if (entry is Directory && excludedDirectories.contains(path)) continue;
      if (entry is! File &&
          _isWorkspaceCache(name, atRoot: current.depth == 0)) {
        continue;
      }
      if (name.toLowerCase().endsWith(suffix)) {
        if (entry is! File) {
          _launcherInventoryFailure(
            label,
            path,
            'Use a regular launcher file without a symbolic link.',
          );
        }
        paths.add(path);
        if (paths.length > _workspaceInventoryMaxFiles) {
          _launcherInventoryFailure(
            label,
            path,
            'The inventory exceeds $_workspaceInventoryMaxFiles matching launcher files.',
          );
        }
      } else if (recursive && entry is Link) {
        _launcherInventoryFailure(
          label,
          path,
          'Cannot verify launchers behind a symbolic link.',
        );
      } else if (recursive && entry is Directory) {
        if (current.depth == _workspaceInventoryMaxDepth) {
          _launcherInventoryFailure(
            label,
            path,
            'The inventory exceeds $_workspaceInventoryMaxDepth directory levels.',
          );
        }
        pending.add((
          directory: entry,
          relative: path,
          depth: current.depth + 1,
        ));
      }
    }
  }
  return paths;
}

bool _isWorkspaceCache(String name, {required bool atRoot}) {
  final id = name.toLowerCase();
  return const {
        '.git',
        '.dart_tool',
        '.pub-cache',
        '.gradle',
        '.cache',
      }.contains(id) ||
      atRoot && const {'build', '.vf'}.contains(id);
}

Never _launcherInventoryFailure(String label, String path, String remedy) =>
    throw FormatException(
      'Cannot complete the $label inventory at "$path". $remedy',
    );

void _verifyLaunchConfigBytes(String path, String source) {
  if (utf8.encode(source).length > flutterLaunchConfigMaxBytes) {
    throw FormatException(
      '$path exceeds the 64 KiB configuration limit after the proposed edit.',
    );
  }
}

void _verifyPublicEnvironment(EnvironmentSpec env, String? source) {
  if (source == null) {
    throw FormatException(
      'Restore the public environment file "${env.envFile}".',
    );
  }
  _verifyLaunchConfigBytes(env.envFile, source);
  final expected = env.toPublicEnvMap();
  final values = <String, String>{};
  for (final raw in const LineSplitter().convert(source)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final assignment = _managedPublicAssignment.firstMatch(line);
    final key = assignment?.group(1);
    final input = assignment?.group(2);
    final value = input == null ? null : _managedPublicValue(input);
    if (key == null ||
        value == null ||
        _control.hasMatch(value) ||
        values.containsKey(key) ||
        !expected.containsKey(key) &&
            !(key == 'VF_ENV_ROLE' && env.role != null)) {
      throw FormatException(
        'Use unique declared public settings in "${env.envFile}". Preserve unrelated values outside the managed file.',
      );
    }
    values[key] = value;
  }
  for (final entry in expected.entries) {
    if (values[entry.key] != entry.value) {
      throw FormatException(
        'Match ${entry.key} in "${env.envFile}" to the declared public manifest value.',
      );
    }
  }
  if (values.containsKey('VF_ENV_ROLE') &&
      values['VF_ENV_ROLE'] != env.role?.name) {
    throw FormatException(
      'Match VF_ENV_ROLE in "${env.envFile}" to the declared role.',
    );
  }
}

final _managedPublicAssignment = RegExp(
  r'^([a-zA-Z_][a-zA-Z0-9_]*)[ \t]*=[ \t]*(.*)$',
);
final _managedQuotedValue = RegExp(r"""^(["'`])(.*)\1[ \t]*(?:#.*)?$""");

String? _managedPublicValue(String input) {
  if (input.startsWith('"""')) return null;
  if (input.startsWith('"') || input.startsWith("'") || input.startsWith('`')) {
    return _managedQuotedValue.firstMatch(input)?.group(2);
  }
  if (!input.contains('#')) return input;
  return RegExp(r'^([^\s#]+)[ \t]+#.*$').firstMatch(input)?.group(1);
}

typedef ProjectSettings = ({
  Directory root,
  EnvironmentManifest manifest,
  ModuleSelection selection,
  List<String> targets,
  String defaultEnvironment,
  String manifestSource,
  String selectionSource,
  YamlMap document,
  YamlMap environments,
  ManagedEnvironmentManifest? catalog,
  Map<String, String> managedArtifacts,
  StarterSourceVersion sourceVersion,
  Set<String> extensions,
  ExtensionBundle? template,
  ProjectRuntimeExtensions runtimeExtensions,
});

/// Resolves a relative project against the invocation's working directory.
Directory resolveProjectDirectory(String workingDirectory, String? project) =>
    project == null
    ? Directory(workingDirectory)
    : Directory.fromUri(
        Directory(workingDirectory).absolute.uri.resolveUri(Uri.file(project)),
      );

/// Reads the declared configuration and canonical starter provider selection.
ProjectSettings readProjectSettings(Directory directory) {
  final root = canonicalGenerationRoot(directory);
  return _readProjectSettings(root, (path) {
    final source = _projectFile(root, path);
    if (source == null) {
      throw FormatException(
        'Missing "$path". Run from a generated VF project or pass --project.',
      );
    }
    return source;
  });
}

ProjectSettings _readProjectSettings(
  Directory root,
  String Function(String) readRequired, {
  String? Function(String)? readOptional,
}) {
  final selectionSource = readRequired(starterSelectionPath);
  final selection = jsonDecode(selectionSource);
  if (selection is! Map<String, Object?> ||
      selection['schemaVersion'] != 1 ||
      selection['projectName'] is! String ||
      selection['organization'] is! String ||
      selection['composition'] is! String ||
      selection['modules'] is! List ||
      (selection['modules']! as List).any(
        (Object? module) => module is! String,
      )) {
    throw FormatException(
      'Unverifiable starter selection in "$starterSelectionPath". Restore the starter proof.',
    );
  }
  final projectName = selection['projectName']! as String;
  final organization = selection['organization']! as String;
  if (EnvironmentManifest.validateProjectName(projectName).isNotEmpty ||
      EnvironmentManifest.validateOrganization(organization).isNotEmpty) {
    throw FormatException(
      'Invalid project identity in "$starterSelectionPath".',
    );
  }
  final composition = ModuleSelection.fromComposition(
    selection['composition']! as String,
    (selection['modules']! as List).cast<String>(),
    disabledModules: _disabledSelectionModules(selection['disabledModules']),
  );

  final manifestSource = readRequired('vf.yaml');
  final document = _readYaml(manifestSource, 'vf.yaml');
  final app = document is YamlMap ? document['app'] : null;
  if (document is! YamlMap ||
      document['schema_version'] != 1 ||
      app is! YamlMap ||
      app['name'] != projectName ||
      app['org'] != organization ||
      app['template'] != 'modular' ||
      app['composition'] != composition.composition ||
      !_matchesStrings(app['modules'], composition.modules) ||
      app.containsKey('disabled_modules') !=
          composition.disabledModules.isNotEmpty ||
      !_matchesStrings(
        app['disabled_modules'] ?? const [],
        composition.disabledModules,
      )) {
    throw const FormatException(
      'Unverifiable VF provider selection. Check vf.yaml app and vf.selection.json.',
    );
  }
  final display = app['display_name'];
  if (display is! String ||
      display.trim().isEmpty ||
      _control.hasMatch(display)) {
    throw const FormatException(
      'Set a valid public string at app.display_name in vf.yaml.',
    );
  }
  final manifest = buildStarterManifest(
    projectName: projectName,
    organization: organization,
    minimal: composition.composition == 'minimal',
    displayName: display,
  );
  final targets = _projectTargets(app);
  final selectedTemplate = selection['templateSnapshot'];
  final ExtensionBundle? template;
  if (selectedTemplate != null) {
    final text = readRequired(_selectedTemplatePath);
    template = _parseStoredExtension(text, {
      ExtensionKind.template,
    }, path: _selectedTemplatePath);
    if (!_sameJson(selectedTemplate, {
      'id': template.id,
      'sha256': _digest(text),
    })) {
      throw const FormatException(
        'Restore the selected template snapshot and digest.',
      );
    }
  } else {
    if (_checkedPath(root, _selectedTemplatePath).exists) {
      throw const FormatException(
        'The project has an unselected template snapshot.',
      );
    }
    template = null;
  }
  final runtime = readRuntimeExtensions((path) {
    if (_checkedPath(root, path).exists) return readRequired(path);
    // Observe a missing optional Pub graph for an existing runtime registry.
    // Keep absent extension markers out of legacy plan identity.
    return path == _resolvedPackageGraphPath ? readOptional?.call(path) : null;
  }, projectName: projectName);
  validateRuntimeExtensionTrees(root, runtime);
  final generatedExtensions = _hasRuntimeStartup(runtime);
  _verifyTemplateRequirements(template, targets, composition, runtime);
  final extensions = readOfficialStarterExtensions(
    selection[officialStarterExtensionsKey],
  );
  final sourceVersion = StarterSourceVersion.read(selection);
  final ManagedEnvironmentManifest? catalog;
  final Map<String, String> managedArtifacts;
  final String? expectedSelection;
  if (selection.containsKey(environmentProjectionVersionKey)) {
    if (selection[environmentProjectionVersionKey] !=
        managedEnvironmentProjectionVersion) {
      throw const FormatException(
        'Unsupported managed environment projection in vf.selection.json.',
      );
    }
    catalog = ManagedEnvironmentManifest.parse(manifestSource);
    managedArtifacts = renderManagedEnvironmentArtifacts(
      catalog,
      composition,
      sourceVersion: sourceVersion,
      extensions: extensions,
      template: template,
      generatedExtensions: generatedExtensions,
    );
    expectedSelection = managedArtifacts[starterSelectionPath];
  } else {
    catalog = null;
    managedArtifacts = const {};
    expectedSelection = renderStarterSelection(
      manifest,
      composition,
      sourceVersion: sourceVersion,
      platforms: targets,
      extensions: extensions,
      template: template,
      generatedExtensions: generatedExtensions,
    );
  }
  if (selectionSource != expectedSelection) {
    throw const FormatException(
      'Unverifiable starter selection in "$starterSelectionPath". Restore the managed display name, providers and targets.',
    );
  }
  for (final entry in managedArtifacts.entries) {
    if (entry.key != starterSelectionPath &&
        readRequired(entry.key) != entry.value) {
      throw FormatException(
        'Restore the generated managed environment artifact "${entry.key}".',
      );
    }
  }
  final environments = document['environments'];
  if (environments is! YamlMap || environments.isEmpty) {
    throw const FormatException('Declare at least one environment in vf.yaml.');
  }
  final defaultEnv = document.containsKey('default_environment')
      ? document['default_environment']
      : 'dev';
  if (defaultEnv is! String ||
      !_settingName.hasMatch(defaultEnv) ||
      !environments.containsKey(defaultEnv)) {
    throw const FormatException(
      'Set default_environment to a declared environment in vf.yaml.',
    );
  }
  final ProjectSettings settings = (
    root: root,
    manifest: manifest,
    selection: composition,
    targets: targets,
    defaultEnvironment: defaultEnv,
    manifestSource: manifestSource,
    selectionSource: selectionSource,
    document: document,
    environments: environments,
    catalog: catalog,
    managedArtifacts: managedArtifacts,
    sourceVersion: sourceVersion,
    extensions: extensions,
    template: template,
    runtimeExtensions: runtime,
  );
  if (template != null || generatedExtensions) {
    _verifyStarterSources(settings, readRequired);
  }
  if (runtime.installed.isNotEmpty) {
    final routeSource = composition.hasRouter
        ? readRequired(managedRoutesPath)
        : null;
    final routes = routeSource == null
        ? const <ManagedRouteEntry>[]
        : readManagedRouteEntries(routeSource);
    final layout = template?.templateLayout ?? TemplateLayout.standard;
    final details = routeSource == null
        ? const <String, Map<String, Object?>>{}
        : readManagedRouteDetails(routeSource);
    final guards = routeSource == null
        ? const <String, ManagedGuardEntry>{}
        : readManagedGuardEntries(routeSource);
    if (routeSource != null &&
            routeSource !=
                _canonicalRouteAggregate(
                  composition,
                  routes,
                  details,
                  guards,
                ) ||
        extensions.contains('typedRoutes') != details.isNotEmpty ||
        extensions.contains('guards') != guards.isNotEmpty) {
      throw const FormatException(
        'Restore the canonical generated routes registry.',
      );
    }
    final moduleSource = extensions.contains('modules')
        ? readRequired(generatedModulesPath)
        : null;
    final modules = moduleSource == null
        ? const <_AppModule>[]
        : _readOfficialRows(
            moduleSource,
            _modulePrefix,
          ).map(_readAppModule).toList();
    if (moduleSource != null &&
        moduleSource !=
            _formatOfficialDart(
              generatedModulesPath,
              _moduleAggregateSource(projectName, layout, modules),
            )) {
      throw const FormatException(
        'Restore the canonical generated modules registry.',
      );
    }
    _validateModuleGraph(settings, modules);
    validateRuntimeExtensionGraph(
      runtime,
      official: composition,
      targets: targets,
      requiredCapabilities: _requiredAppCapabilities(
        settings,
        hasRoutes: routes.isNotEmpty,
        hasGuards: guards.isNotEmpty,
        hasLocales: extensions.contains('localization'),
        modules: modules,
      ),
    );
    _verifyRuntimeSlots(routes, details, modules, runtime, layout);
  }
  return settings;
}

List<String> _disabledSelectionModules(Object? value) {
  if (value == null) return const [];
  if (value is! List<Object?> ||
      value.isEmpty ||
      value.any((item) => item is! String)) {
    throw const FormatException(
      'Invalid disabled module selection in vf.selection.json.',
    );
  }
  return value.cast<String>();
}

List<String> _projectTargets(YamlMap app) {
  if (!app.containsKey('platforms')) return ProjectGenerator.requiredPlatforms;
  final selected = app['platforms'];
  final allowed = ProjectGenerator.acceptedPlatforms;
  if (selected is List && selected.isNotEmpty) {
    final canonical = allowed.where(selected.contains).toList();
    if (_matchesStrings(selected, canonical)) {
      return List.unmodifiable(canonical);
    }
  }
  throw FormatException(
    'Set app.platforms to a unique list in canonical order: ${allowed.join(', ')}.',
  );
}

final _settingName = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$');
final _control = RegExp(r'[\x00-\x1f\x7f]');
final _envFileName = RegExp(r'^config/(?:[a-zA-Z0-9_.-]+/)*[a-zA-Z0-9_.-]+$');
const _publicLogLevels = {'debug', 'info', 'warning', 'error'};
const _environmentFields = {
  'role',
  'flavor',
  'ios_scheme',
  'android_application_id',
  'ios_bundle_id',
  'android_icon',
  'ios_icon',
  'display_name',
  'env_file',
  'api_url',
  'web_origin',
  'web_port',
  'web_hostname',
  'storage_namespace',
  'log_level',
  'log_console',
  'log_export',
  'debug_inspection',
  'mcp_enabled',
};

String _publicEnvPath(YamlMap environment, String name) {
  final path = environment['env_file'];
  if (path is! String ||
      !_envFileName.hasMatch(path) ||
      path.split('/').any((segment) => segment == '.' || segment == '..')) {
    throw FormatException(
      'Set environments.$name.env_file to a regular public file under config/.',
    );
  }
  return path;
}

const _starterEnvironmentRoles = {
  'dev': 'development',
  'staging': 'staging',
  'prod': 'production',
};
const _starterEnvironmentLabels = {
  'dev': 'Development',
  'staging': 'Staging',
  'prod': 'Production',
};
const _starterConfigPath = 'lib/framework/starter_config.dart';

String _environmentRole(YamlMap mapping, String name) {
  final compiled = _starterEnvironmentRoles[name];
  final role = mapping.containsKey('role') ? mapping['role'] : compiled;
  if (role is! String ||
      !_starterEnvironmentRoles.containsValue(role) ||
      compiled != null && role != compiled) {
    final remedy = compiled == null
        ? 'a declared role'
        : '"$compiled" for this built-in environment';
    throw FormatException('Set environments.$name.role to $remedy in vf.yaml.');
  }
  return role;
}

String _proveCompiledStarterConfig(ProjectSettings state) {
  final actual = _projectFile(state.root, _starterConfigPath);
  final expected =
      state.managedArtifacts[_starterConfigPath] ??
      renderStarterSources(
        state.manifest,
        state.selection,
        sourceVersion: state.sourceVersion,
        extensions: state.extensions,
        template: state.template,
        generatedExtensions: _hasRuntimeStartup(state.runtimeExtensions),
      )[_starterConfigPath];
  if (actual == null || actual != expected) {
    throw const FormatException(
      'Restore the generated $_starterConfigPath before verifying the compiled environment model.',
    );
  }
  return _digest(actual);
}

String _managedSettingsEnvPath(
  ProjectSettings state,
  String name,
  YamlMap mapping,
) {
  final path = _publicEnvPath(mapping, name);
  for (final entry in state.environments.entries) {
    final other = entry.value;
    if (entry.key == name) continue;
    final otherName = entry.key;
    if (other is! YamlMap ||
        otherName is! String ||
        !_starterEnvironmentRoles.containsKey(otherName)) {
      throw const FormatException(
        'Restore the managed environment file mappings in vf.yaml.',
      );
    }
    final otherPath = _publicEnvPath(other, otherName);
    if (otherPath.toLowerCase() == path.toLowerCase()) {
      throw const FormatException(
        'Environment mappings share a public env file. Restore distinct generated env_file paths in vf.yaml.',
      );
    }
  }
  final expectedRows = state.manifest.environments;
  final expected = expectedRows.where((env) => env.name == name).singleOrNull;
  if (expected == null ||
      path != expected.envFile ||
      !_sameJson(
        state.environments.keys.toList(),
        expectedRows.map((env) => env.name).toList(),
      )) {
    throw FormatException(
      'Restore the managed built-in environments and the canonical env_file for "$name" before editing.',
    );
  }
  _environmentRole(mapping, name);
  if ((state.targets.contains('android') || state.targets.contains('ios')) &&
          (mapping['flavor'] != expected.flavor ||
              mapping['ios_scheme'] != expected.iosScheme) ||
      state.targets.contains('web') &&
          mapping['web_port'] != expected.webPort) {
    throw FormatException(
      'Restore the managed native and Web launch mappings for "$name" in vf.yaml before editing.',
    );
  }
  return path;
}

Map<String, String> _proveSettingsLaunchers(ProjectSettings state) {
  final hasMobile =
      state.targets.contains('android') || state.targets.contains('ios');
  final hasWeb = state.targets.contains('web');
  final desktop = {
    for (final target in state.targets)
      if (const {'macos', 'windows', 'linux'}.contains(target))
        target: const {
          'macos': 'macOS',
          'windows': 'Windows',
          'linux': 'Linux',
        }[target]!,
  };
  final builds = [
    if (state.targets.contains('android')) 'apk',
    if (state.targets.contains('ios')) 'ios',
    if (hasWeb) 'web',
  ];
  final rows = state.manifest.environments;
  final expectedLaunch = [
    for (final env in rows)
      for (final (label, arguments) in [
        if (hasMobile)
          ('Native', ['--flavor', env.flavor, ..._nativeDefines(env)]),
        if (hasWeb) ('Web', _webLaunchArguments(env)),
        for (final entry in desktop.entries)
          (entry.value, ['-d', entry.key, _defineFile(env)]),
      ])
        {
          'name':
              '${state.manifest.displayName} (${_starterEnvironmentLabels[env.name]} — $label)',
          'request': 'launch',
          'type': 'dart',
          'cwd': r'${workspaceFolder}',
          'program': r'${workspaceFolder}/lib/main.dart',
          'toolArgs': arguments,
        },
  ];
  const options = {'cwd': r'${workspaceFolder}'};
  final expectedTasks = [
    for (final env in rows)
      {
        'label': 'vf: run ${env.name}',
        'type': 'process',
        'command': 'vf',
        'args': ['run', env.name, r'--device=${input:vfDevice}'],
        'options': options,
        'problemMatcher': <String>[],
      },
    for (final target in builds)
      {
        'label': 'vf: build $target (prod)',
        'type': 'process',
        'command': 'vf',
        'args': ['build', target, '--env=prod'],
        'options': options,
        'problemMatcher': <String>[],
      },
  ];

  final witnesses = <String, String>{};
  final actualLaunch = _readLauncher(state.root, '.vscode/launch.json');
  final actualTasks = _readLauncher(state.root, '.vscode/tasks.json');
  for (final (path, content, version, field, expected) in [
    (
      '.vscode/launch.json',
      actualLaunch,
      '0.2.0',
      'configurations',
      expectedLaunch,
    ),
    ('.vscode/tasks.json', actualTasks, '2.0.0', 'tasks', expectedTasks),
  ]) {
    // JSON guarantees the editor syntax. YAML rejects duplicate mapping keys.
    final json = jsonDecode(content);
    _readYaml(content, path);
    if (json is! Map<String, Object?> ||
        json['version'] != version ||
        !_sameJson(json[field], expected)) {
      _launcherProofFailed(path);
    }
    witnesses[path] = _digest(content);
  }
  for (final env in rows) {
    final label = _starterEnvironmentLabels[env.name]!;
    final path = '.run/$label.run.xml';
    final source = _readLauncher(state.root, path);
    final expected = [
      '<component name="ProjectRunConfigurationManager">',
      if (hasMobile) ...[
        '<configuration default="false" name="$label (Native)" type="FlutterRunConfigurationType" factoryName="Flutter">',
        '<option name="additionalArgs" value="${_nativeDefines(env).join(' ')}" />',
        '<option name="buildFlavor" value="${env.flavor}" />',
        r'<option name="filePath" value="$PROJECT_DIR$/lib/main.dart" />',
        '<method v="2" />',
        '</configuration>',
      ],
      if (hasWeb)
        ..._intellijShellProfile(
          '$label (Web)',
          'vf run ${env.name} --device web-server',
        ),
      for (final entry in desktop.entries)
        ..._intellijShellProfile(
          '$label (${entry.value})',
          'flutter run -d ${entry.key} ${_defineFile(env)}',
        ),
      '</component>',
    ];
    final observed = _launcherLines(source)
        .where(
          (line) => line != "<!-- Select one device matching the configuration's platform in the Flutter toolbar. -->",
        )
        .toList();
    if (!_matchesStrings(observed, expected)) {
      _launcherProofFailed(path);
    }
    witnesses[path] = _digest(source);
  }

  const makefile = 'Makefile';
  final makeSource = _readLauncher(state.root, makefile);
  final targetNames = rows.map((env) => 'run-${env.name}').join(' ');
  final buildNames = [
    for (final target in builds)
      for (final env in rows) 'build-$target-${env.name}',
  ];
  final expectedMake = [
    '# Use make run-dev DEVICE=<id> or make run-dev DEVICE=web-server.',
    '# Export the literal value; expanding it in a recipe would parse it as code.',
    r'override DEVICE := $(value DEVICE)',
    'export DEVICE',
    '',
    '.PHONY: ${[targetNames, ...buildNames].join(' ')}',
    '',
    '$targetNames:',
    '\t'
        r'@if [ -z "$$DEVICE" ]; then \',
    '\t'
        r"  printf '%s\n' 'Set DEVICE to one exact ID from flutter devices --machine, or use DEVICE=web-server.' >&2; \",
    '\t'
        r'  exit 64; \',
    '\tfi',
    '\t'
        r'vf run $(@:run-%=%) --device="$$DEVICE"',
    for (final target in builds)
      for (final env in rows) ...[
        '',
        'build-$target-${env.name}:',
        '\tvf build $target --env=${env.name}',
      ],
  ];
  // Tabs are syntactic in Make; preserve them in the checked recipe.
  if (!_matchesStrings(
    const LineSplitter().convert(makeSource),
    expectedMake,
  )) {
    _launcherProofFailed(makefile);
  }
  witnesses[makefile] = _digest(makeSource);
  return witnesses;
}

String _readLauncher(Directory root, String path) =>
    _projectFile(root, path) ?? _launcherProofFailed(path);

Never _launcherProofFailed(String path) => throw FormatException(
  'Restore the generated launcher mapping in "$path" before editing public settings.',
);

List<String> _launcherLines(String source) => const LineSplitter()
    .convert(source)
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .toList();

String _defineFile(EnvironmentSpec env) =>
    '--dart-define-from-file=${env.envFile}';

List<String> _nativeDefines(EnvironmentSpec env) => [
  _defineFile(env),
  '--dart-define=VF_NATIVE_FLAVOR=${env.flavor}',
];

List<String> _webLaunchArguments(EnvironmentSpec env) {
  final host = defaultWebLoopbackHost(env.name);
  final origin = Uri(scheme: 'http', host: host, port: env.webPort);
  return [
    _defineFile(env),
    '--web-hostname=$host',
    '--web-port=${env.webPort}',
    '--dart-define=VF_WEB_ORIGIN=$origin',
  ];
}

List<String> _intellijShellProfile(String name, String script) => [
  '<configuration default="false" name="$name" type="ShConfigurationType">',
  '<option name="SCRIPT_TEXT" value="$script" />',
  r'<option name="SCRIPT_WORKING_DIRECTORY" value="$PROJECT_DIR$" />',
  '<option name="EXECUTE_IN_TERMINAL" value="true" />',
  '<option name="EXECUTE_SCRIPT_FILE" value="false" />',
  '<method v="2" />',
  '</configuration>',
];

/// Reports validated mappings without serializing arbitrary Dart defines.
Future<List<Map<String, Object?>>> readProjectEnvironments(
  ProjectSettings state, {
  String? environment,
  bool validateFields = false,
}) async {
  if (environment != null &&
      (!_settingName.hasMatch(environment) ||
          !state.environments.containsKey(environment))) {
    throw const FormatException(
      'Choose a declared environment from vf env list.',
    );
  }
  if (validateFields) {
    _proveCompiledStarterConfig(state);
    _verifyNativeEnvironmentView(state);
    _checkKnownFields(state.document, const {
      'schema_version',
      'default_environment',
      'app',
      'environments',
    }, 'vf.yaml');
    _checkKnownFields(state.document['app'] as YamlMap, const {
      'name',
      'display_name',
      'org',
      'template',
      'composition',
      'modules',
      'disabled_modules',
      'platforms',
    }, 'app');
  }
  final output = <Map<String, Object?>>[];
  for (final key in state.environments.keys) {
    if (key is! String || !_settingName.hasMatch(key)) {
      throw const FormatException(
        'Use a valid environment identifier in vf.yaml.',
      );
    }
    if (environment != null && key != environment) continue;
    final mapping = state.environments[key];
    if (mapping is! YamlMap) {
      throw FormatException(
        'Declare environments.$key as a mapping in vf.yaml.',
      );
    }
    if (validateFields) {
      _checkKnownFields(mapping, _environmentFields, 'environments.$key');
    }
    final managed = state.catalog?.verificationFor(key);
    final native = state.catalog?.manifest.environmentByName(key);
    final role = managed?.role.name ?? _environmentRole(mapping, key);
    final envPath = _publicEnvPath(mapping, key);
    if (_projectFile(state.root, envPath, flutterLaunchConfigMaxBytes) ==
        null) {
      throw FormatException('Restore the public environment file "$envPath".');
    }
    final launch = await FlutterLaunchEnvironment.load(state.root.path, key);
    final apiUrl = Uri.tryParse(launch.defines['VF_API_URL']!);
    final logLevel = launch.defines['VF_LOG_LEVEL'];
    if (validateFields) {
      for (final (field, define) in [
        ('api_url', 'VF_API_URL'),
        ('log_level', 'VF_LOG_LEVEL'),
        ('web_origin', 'VF_WEB_ORIGIN'),
      ]) {
        if (mapping[field] != launch.defines[define]) {
          throw FormatException(
            'Match environments.$key.$field to $define in the public environment file.',
          );
        }
      }
      if (!_publicLogLevels.contains(logLevel)) {
        throw FormatException(
          'Set a supported log level at environments.$key.log_level.',
        );
      }
    }
    output.add({
      'id': key,
      'role': role,
      'default': key == state.defaultEnvironment,
      'publicFile': envPath,
      'publicSettings': {
        if (apiUrl != null && !apiUrl.hasQuery && !apiUrl.hasFragment)
          'apiUrl': apiUrl.toString(),
        if (_publicLogLevels.contains(logLevel)) 'logLevel': logLevel,
        if (state.sourceVersion.usesObservability) ...{
          'logConsole': native?.logConsole ?? role != 'production',
          'logExport': native?.logExport ?? false,
        },
      },
      'targets': {
        if (state.targets.contains('android'))
          'android': {
            'flavor': launch.androidFlavor,
            if (native != null) 'applicationId': native.androidApplicationId,
            'icon': ?native?.androidIcon,
          },
        if (state.targets.contains('ios'))
          'ios': {
            'scheme': launch.iosScheme,
            if (native != null) 'bundleId': native.iosBundleId,
            'icon': ?native?.iosIcon,
          },
        if (state.targets.contains('web'))
          'web': {
            'origin': launch.defines['VF_WEB_ORIGIN'],
            'port': launch.webPort,
            if (managed != null) 'hostname': launch.webHostname,
          },
        for (final target in state.targets)
          if (!ProjectGenerator.requiredPlatforms.contains(target))
            target: const {},
      },
    });
  }
  return output;
}

/// Bounded summaries of managed registries and the generated developer tools.
Map<String, Object?> readProjectStructure(ProjectSettings state) {
  final routes = state.selection.hasRouter
      ? _projectFile(state.root, managedRoutesPath)
      : null;
  final registry = _checkedPath(
    state.root,
    _generatorRegistry,
    isDirectory: true,
  );
  return {
    'routes': [
      if (routes != null)
        for (final route in readManagedRouteEntries(routes))
          {'id': route.id, 'path': route.path},
    ],
    'generators': [
      if (registry.exists) ..._installedGeneratorIds(Directory(registry.path)),
    ],
    'tooling': [
      for (final path in [
        '.vscode/launch.json',
        '.vscode/tasks.json',
        'Makefile',
      ])
        if (_checkedPath(state.root, path).exists) path,
      if (_checkedPath(
        state.root,
        '.idea/runConfigurations',
        isDirectory: true,
      ).exists)
        '.idea/runConfigurations',
    ],
  };
}

List<String> _installedGeneratorIds(Directory registry) =>
    registry
        .listSync(followLinks: false)
        .whereType<File>()
        .map((entry) => _leaf(entry.path))
        .where((name) => name.endsWith('.yaml'))
        .map((name) => name.substring(0, name.length - 5))
        .where(isQualifiedGeneratorId)
        .toList()
      ..sort();

void _checkKnownFields(YamlMap data, Set<String> fields, String path) {
  if (data.keys.any((Object? key) => !fields.contains(key))) {
    throw FormatException(
      'Unrecognized field under $path. Choose from: ${fields.join(', ')}.',
    );
  }
}

String _replaceYamlSetting(
  String source,
  YamlMap mapping,
  String key,
  String value,
) {
  final node = mapping.nodes[key];
  final name = mapping.nodes.keys.firstWhere(
    (node) => node.value == key,
    orElse: () => throw FormatException(
      'Declare $key in the selected vf.yaml environment.',
    ),
  );
  if (node is! YamlScalar ||
      node.value is! String ||
      node.span.start.line != name.span.start.line ||
      node.span.end.line != name.span.start.line ||
      node.span.start.offset <= name.span.end.offset ||
      RegExp(r'^[&*!]').hasMatch(node.span.text) ||
      !RegExp(r'^:[ \t]+$').hasMatch(
        source.substring(name.span.end.offset, node.span.start.offset),
      ) ||
      !const {
        ScalarStyle.PLAIN,
        ScalarStyle.SINGLE_QUOTED,
        ScalarStyle.DOUBLE_QUOTED,
      }.contains(node.style)) {
    throw FormatException(
      'Use a single-line scalar for $key in the selected vf.yaml environment.',
    );
  }
  if (node.value == value) return source;
  return source.replaceRange(
    node.span.start.offset,
    node.span.end.offset,
    jsonEncode(value),
  );
}

({int start, int end, String literal, String suffix}) _publicAssignment(
  String source,
  String key,
) {
  final line = RegExp(
    '^([ \\t]*$key[ \\t]*=[ \\t]*)([^\\r\\n]*)',
    multiLine: true,
  );
  final assignment = line.allMatches(source).singleOrNull;
  final syntax = RegExp(
    r'''^("[^"]*"|'[^']*'|`[^`]*`|[^\s"'`#]+)([ \t]+(?:#.*)?|)$''',
  );
  final match = syntax.firstMatch(assignment?.group(2) ?? '');
  if (assignment == null || match == null) {
    throw FormatException(
      'Declare $key once as a single-line public environment assignment.',
    );
  }
  return (
    start: assignment.start + assignment.group(1)!.length,
    end: assignment.end,
    literal: match.group(1)!,
    suffix: match.group(2)!,
  );
}

String _unquoteDefine(String literal) =>
    literal.startsWith('"') ||
        literal.startsWith("'") ||
        literal.startsWith('`')
    ? literal.substring(1, literal.length - 1)
    : literal;

String _replacePublicDefine(String source, String key, String value) {
  final assignment = _publicAssignment(source, key);
  if (_unquoteDefine(assignment.literal) == value) return source;
  return source.replaceRange(
    assignment.start,
    assignment.end,
    '$value${assignment.suffix}',
  );
}

void _verifyStarterSources(
  ProjectSettings state,
  String Function(String path) readRequired,
) {
  for (final entry in renderStarterSources(
    state.manifest,
    state.selection,
    sourceVersion: state.sourceVersion,
    extensions: state.extensions,
    template: state.template,
    generatedExtensions: _hasRuntimeStartup(state.runtimeExtensions),
  ).entries) {
    if (readRequired(entry.key) !=
        (state.managedArtifacts[entry.key] ?? entry.value)) {
      throw FormatException(
        'Cannot prove generated runtime wiring in "${entry.key}". Restore the generated file or preview the recipe in an intact VF starter and port the relevant files into this app.',
      );
    }
  }
}

_Project _readProject(Directory directory, {_OfficialReader? reader}) {
  final root = canonicalGenerationRoot(directory);
  final verifiedReader = reader ?? _officialReader(root);
  final witnesses = verifiedReader.hashes;
  final readWitness = verifiedReader.read;

  String readRequired(String path) {
    final source = readWitness(path);
    if (source == null) {
      throw FormatException(
        'Missing "$path". Run the recipe in an intact VF starter or add the feature manually in this app.',
      );
    }
    return source;
  }

  final state = _readProjectSettings(
    root,
    readRequired,
    readOptional: readWitness,
  );
  _witnessRuntimeHookAbsence(
    state.runtimeExtensions.installed.keys,
    readWitness,
  );
  final layout = state.template?.templateLayout ?? TemplateLayout.standard;
  final projectName = state.manifest.projectName;
  final composition = state.selection;
  final targets = state.targets;
  _verifyStarterSources(state, readRequired);

  final pubspec = readRequired('pubspec.yaml');
  final package = _readYaml(pubspec, 'pubspec.yaml');
  final direct = package is YamlMap ? package['dependencies'] : null;
  final constraint = direct is YamlMap
      ? direct[composition.packages.first]
      : null;
  if (package is! YamlMap ||
      package['name'] != projectName ||
      direct is! YamlMap ||
      direct['flutter'] is! YamlMap ||
      (direct['flutter'] as YamlMap)['sdk'] != 'flutter' ||
      direct['material_ui'] is! String ||
      constraint is! String ||
      !ModuleSelection.isManagedPackageConstraint(constraint) ||
      !composition.packages.every((name) => direct[name] == constraint)) {
    throw const FormatException(
      'Unverifiable Flutter package or VF provider selection in "pubspec.yaml".',
    );
  }
  _verifyProviderDependencies(package, direct, composition);
  _verifyRuntimeDependencies(direct, state.runtimeExtensions);
  final overrides = readWitness('pubspec_overrides.yaml');
  if (overrides != null) {
    throw const FormatException(
      'Cannot prove managed VF providers with pubspec_overrides.yaml. Preview and apply generation before using temporary overrides, or resolve the original declarations as a VF workspace member.',
    );
  }
  final lock = readWitness('pubspec.lock');
  final packageConfig = readWitness('.dart_tool/package_config.json');
  final packageGraph = readWitness(_resolvedPackageGraphPath);
  final hasResolutionMarker = packageConfig != null || packageGraph != null;
  _WorkspaceProof? workspaceProof;
  if (package['resolution'] == 'workspace') {
    if (lock != null || hasResolutionMarker) {
      throw const FormatException(
        'Run Flutter pub get from the workspace to refresh its shared resolution.',
      );
    }
    String readDigest() =>
        _workspaceProviderDigest(root, projectName, composition, constraint);
    workspaceProof = (digest: readDigest(), readDigest: readDigest);
  } else if (lock == null) {
    if (hasResolutionMarker) {
      throw const FormatException(
        'Pub resolution metadata exists without pubspec.lock. Restore the complete hosted lock before planning.',
      );
    }
  } else if (hasResolutionMarker ||
      witnesses['pubspec.lock'] != _flutterStarterLockSha256) {
    _verifyProviderLock(lock, composition);
  }

  final List<ManagedRouteEntry> routes;
  final Map<String, Map<String, Object?>> routeDetails;
  final Map<String, ManagedGuardEntry> guards;
  if (composition.hasRouter) {
    final routesSource = readRequired(managedRoutesPath);
    routes = readManagedRouteEntries(routesSource);
    routeDetails = readManagedRouteDetails(routesSource);
    guards = readManagedGuardEntries(routesSource);
    if (routesSource !=
            _canonicalRouteAggregate(
              composition,
              routes,
              routeDetails,
              guards,
            ) ||
        state.extensions.contains('guards') != guards.isNotEmpty ||
        state.extensions.contains('typedRoutes') != routeDetails.isNotEmpty) {
      throw FormatException(
        'Unverifiable generated route registry in "$managedRoutesPath".',
      );
    }
  } else {
    routes = const [];
    routeDetails = const {};
    guards = const {};
    if (reader != null && reader.read(managedRoutesPath) != null ||
        state.extensions.contains('guards') ||
        state.extensions.contains('typedRoutes')) {
      throw const FormatException(
        'Found a route registry without a selected router.',
      );
    }
  }
  if (reader != null) {
    for (final (extension, path) in [
      ('modules', generatedModulesPath),
      ('localization', generatedLocalizationPath),
    ]) {
      if (state.extensions.contains(extension) != (reader.read(path) != null)) {
        throw FormatException(
          'Unverifiable managed extension registry "$path".',
        );
      }
    }
  }
  final verified = <ManagedRouteEntry>[];
  for (final route in routes) {
    if (!isGeneratorIdentifier(route.id) ||
        !isGeneratorIdentifier(route.feature) ||
        route.bindingKey != '${route.id}.controller' ||
        route.codec !=
            (generatorPathParameters(route.path).isEmpty
                ? 'none'
                : 'segments')) {
      throw FormatException(
        'Unverifiable route entry "${route.id}" in "$managedRoutesPath".',
      );
    }
    _verifyRouteSlot(verified, route.id, route.path, route.bindingKey);
    final declaration = connectedRouteDeclaration(
      routeId: route.id,
      feature: route.feature,
      layout: layout,
    );
    if (declaration.path != route.sourcePath ||
        declaration.symbol != route.symbol) {
      throw FormatException(
        'Unverifiable route declaration for "${route.id}" in "$managedRoutesPath".',
      );
    }
    final facts = routeDetails[route.id];
    final files = facts == null
        ? renderConnectedPage(
            packageName: projectName,
            routeId: route.id,
            routePath: route.path,
            feature: route.feature,
            bindingKey: route.bindingKey,
            layout: layout,
          )
        : _typedRouteFiles(
            projectName,
            _readRouteFacts(route, facts, layout),
            layout,
          );
    final expected = files.singleWhere(
      (write) => write.relativePath == route.sourcePath,
    );
    final expectedSource = facts == null
        ? expected.content
        : _formattedOfficialOutput(expected);
    if (readRequired(route.sourcePath) != expectedSource ||
        witnesses[route.sourcePath] != route.declarationSha256) {
      throw FormatException(
        'Unverifiable generated route declaration in "${route.sourcePath}".',
      );
    }
    verified.add(route);
  }
  _verifyTypedRouteSources(
    projectName,
    routes,
    routeDetails,
    readRequired,
    layout,
  );
  for (final guard in guards.values) {
    final owner = _sourceOwner(guard.sourcePath, 'guard', layout);
    final source = readRequired(guard.sourcePath);
    final matches = [false, true].any((asynchronous) {
      final file = renderStandaloneGuard(
        packageName: projectName,
        feature: owner.feature,
        name: owner.name,
        asynchronous: asynchronous,
        layout: layout,
      ).singleWhere((file) => file.relativePath == guard.sourcePath);
      return source == _formattedOfficialOutput(file);
    });
    if (!matches ||
        guard.symbol != _guardSymbol(owner.name) ||
        witnesses[guard.sourcePath] != guard.sourceSha256) {
      throw FormatException(
        'Restore the generated guard "${guard.sourcePath}".',
      );
    }
  }
  final dev = package['dev_dependencies'];
  final flutterTest = dev is YamlMap ? dev['flutter_test'] : null;
  return (
    root: root,
    settings: state,
    packageName: projectName,
    selection: composition,
    providers: Map.unmodifiable({
      ...composition.planningProviders,
      ...state.runtimeExtensions.providers,
    }),
    targets: targets,
    routes: routes,
    routeDetails: routeDetails,
    guards: guards,
    witnesses: witnesses,
    workspaceProof: workspaceProof,
    pubspec: pubspec,
    packageConstraint: constraint,
    hasFlutterTest: flutterTest is YamlMap && flutterTest['sdk'] == 'flutter',
  );
}

bool _isProviderPackage(String name, Set<String> packages) =>
    packages.contains(name) ||
    (packages.contains('signals_flutter') && name.startsWith('signals_')) ||
    (packages.contains('shared_preferences') &&
        name.startsWith('shared_preferences_')) ||
    (packages.contains('flutter_secure_storage') &&
        name.startsWith('flutter_secure_storage_'));

void _verifyRuntimeDependencies(
  YamlMap direct,
  ProjectRuntimeExtensions runtime,
) {
  for (final bundle in runtime.installed.values) {
    final name = bundle.package!.name;
    final path = 'vf_extensions/${bundle.id}';
    final declaration = direct[name];
    if (declaration is! YamlMap ||
        declaration.length != 1 ||
        declaration['path'] != path) {
      throw FormatException(
        'Restore the reviewed dependency "$name" at "$path".',
      );
    }
  }
}

void _verifyProviderDependencies(
  YamlMap pubspec,
  YamlMap direct,
  ModuleSelection selection,
) {
  final overrides = pubspec['dependency_overrides'];
  if ((overrides != null && (overrides is! YamlMap || overrides.isNotEmpty)) ||
      pubspec.containsKey('workspace') ||
      (pubspec.containsKey('resolution') &&
          pubspec['resolution'] != 'workspace')) {
    throw const FormatException(
      'Cannot prove managed VF providers with dependency overrides or workspace resolution in pubspec.yaml.',
    );
  }
  final providers = selection.planningPackages;
  for (final name in direct.keys.whereType<String>()) {
    if (_isProviderPackage(name, providers) && direct[name] is! String) {
      throw FormatException(
        'Restore the original hosted source for "$name" in pubspec.yaml before planning.',
      );
    }
  }
}

void _verifyProviderLock(
  String source,
  ModuleSelection selection, {
  Set<String> workspaceProviders = const {},
}) {
  final lock = _readYaml(source, 'pubspec.lock');
  final packages = lock is YamlMap ? lock['packages'] : null;
  if (packages is! YamlMap) {
    throw const FormatException(
      'Cannot prove the package sources in pubspec.lock.',
    );
  }
  final providers = selection.planningPackages;
  for (final name in packages.keys.whereType<String>()) {
    if (!_isProviderPackage(name, providers)) continue;
    final entry = packages[name];
    final description = entry is YamlMap ? entry['description'] : null;
    final checksum = description is YamlMap ? description['sha256'] : null;
    final version = entry is YamlMap ? entry['version'] : null;
    if (entry is! YamlMap ||
        entry['source'] != 'hosted' ||
        description is! YamlMap ||
        description['name'] != name ||
        description['url'] != 'https://pub.dev' ||
        checksum is! String ||
        _shaPattern.stringMatch(checksum) != checksum ||
        workspaceProviders.contains(name) ||
        version is! String ||
        version.isEmpty) {
      throw FormatException(
        'Cannot prove the original hosted source for "$name" in pubspec.lock.',
      );
    }
  }
  final missing =
      providers
          .where(
            (name) =>
                !workspaceProviders.contains(name) &&
                !packages.containsKey(name),
          )
          .toList()
        ..sort();
  if (missing.isNotEmpty) {
    throw FormatException(
      'Incomplete resolved provider entries in pubspec.lock. Missing ${missing.join(', ')}. Restore the complete hosted lock before planning.',
    );
  }
}

bool _matchesStrings(Object? source, List<String> expected) =>
    source is List &&
    source.length == expected.length &&
    expected.indexed.every((entry) => source[entry.$1] == entry.$2);

void _verifyWritePaths(List<PlannedFileWrite> writes) {
  final files = <String>{};
  final spellings = <String, String>{};
  for (final write in writes) {
    final path = write.relativePath;
    if (!files.add(path.toLowerCase())) {
      throw FormatException('Duplicate or aliased generator target "$path".');
    }
    var prefix = '';
    for (final segment in path.split('/')) {
      prefix = prefix.isEmpty ? segment : '$prefix/$segment';
      final spelling = spellings.putIfAbsent(
        prefix.toLowerCase(),
        () => prefix,
      );
      if (spelling != prefix) {
        throw FormatException(
          'Aliased generator paths "$spelling" and "$prefix".',
        );
      }
    }
  }
  for (final path in files) {
    if (files.any((other) => path.startsWith('$other/'))) {
      throw FormatException(
        'A generator target is also used as a directory in "$path".',
      );
    }
  }
}

void _verifyRouteSlot(
  List<ManagedRouteEntry> routes,
  String id,
  String path,
  String bindingKey,
) {
  if (id == 'home' || routes.any((route) => route.id == id)) {
    throw FormatException(
      'Duplicate route ID "$id". Choose a different route name.',
    );
  }
  if (path == '/' ||
      routes.any((route) => _routeShape(route.path) == _routeShape(path))) {
    throw FormatException(
      'Duplicate route pattern "$path". Choose a different canonical path.',
    );
  }
  final overlapping = routes.where((route) => _routesOverlap(path, route.path));
  if (overlapping.isNotEmpty) {
    throw FormatException(
      'Route "$path" can also match "${overlapping.first.path}". Choose distinct route paths.',
    );
  }
  if (routes.any((route) => route.bindingKey == bindingKey)) {
    throw FormatException('Duplicate route binding "$bindingKey".');
  }
}

bool _routesOverlap(String left, String right) {
  final one = left.split('/');
  final two = right.split('/');
  return one.length == two.length &&
      one.indexed.every((segment) {
        final other = two[segment.$1];
        return segment.$2 == other ||
            segment.$2.startsWith(':') ||
            other.startsWith(':');
      });
}

String _routeShape(String path) =>
    path.split('/').map((part) => part.startsWith(':') ? ':' : part).join('/');

String _stageDependencies(
  String source,
  Iterable<_DependencyProposal> proposals,
) {
  final document = _readYaml(source, 'pubspec.yaml') as YamlMap;
  final deps = document['dependencies'] as YamlMap;
  final additions = StringBuffer();
  for (final proposal in proposals) {
    if (deps.containsKey(proposal.package)) {
      if (deps[proposal.package] != proposal.constraint) {
        throw FormatException(
          'Existing dependency "${proposal.package}" differs from the proposal. Review pubspec.yaml manually.',
        );
      }
      continue;
    }
    final dev = document['dev_dependencies'];
    if (dev is Map && dev.containsKey(proposal.package)) {
      throw FormatException(
        'Move "${proposal.package}" from dev_dependencies explicitly before adding it as a runtime dependency.',
      );
    }
    additions.writeln(
      '  ${proposal.package}: ${jsonEncode(proposal.constraint)}',
    );
  }
  if (additions.isEmpty) return source;

  // Insert into a standard block mapping while preserving every existing byte.
  final heading = RegExp(
    r'^dependencies:[ \t]*(?:#[^\r\n]*)?\r?$',
    multiLine: true,
  );
  final anchor = heading.allMatches(source).singleOrNull;
  final directKey = deps.nodes.keys.first;
  if (anchor == null ||
      directKey.span.start.column != 2 ||
      directKey.span.start.offset <= anchor.end ||
      anchor.end >= source.length ||
      source[anchor.end] != '\n') {
    throw const FormatException(
      'Use a standard two-space dependencies block in pubspec.yaml to stage this proposal.',
    );
  }
  final lineEnding = source.substring(anchor.start, anchor.end).endsWith('\r')
      ? '\r\n'
      : '\n';
  final staged = source.replaceRange(
    anchor.end + 1,
    anchor.end + 1,
    additions.toString().replaceAll('\n', lineEnding),
  );
  final after = _readYaml(staged, 'staged pubspec.yaml');
  if (after is! YamlMap ||
      after['dependencies'] is! YamlMap ||
      !proposals.every(
        (proposal) =>
            (after['dependencies'] as YamlMap)[proposal.package] ==
            proposal.constraint,
      )) {
    throw const FormatException(
      'Could not validate the staged pubspec.yaml dependency changes.',
    );
  }
  return staged;
}

/// Prepare the exact additive installation authorized by generator add.
({
  Directory root,
  GeneratorRecipe recipe,
  String relativePath,
  String transactionId,
  PlannedFileWrite? write,
})
prepareGeneratorInstallation(Directory directory, String path) {
  final root = canonicalGenerationRoot(directory);
  if (_projectFile(root, 'pubspec.yaml') == null) {
    throw const FormatException(
      'Run vf generator add from a project root containing pubspec.yaml.',
    );
  }
  final (recipe: recipe, source: source) = _readGeneratorSource(
    directory,
    path,
  );
  final relativePath = '$_generatorRegistry/${recipe.id}.yaml';
  final existing = _projectFile(
    root,
    relativePath,
    generatorDescriptorMaxBytes,
  );
  _verifyGeneratorCompanion(root, recipe.id, existing);
  if (existing != null && existing != source) {
    throw FormatException(
      'A different descriptor is pinned at "$relativePath". Review that installation or use a new generator ID.',
    );
  }
  return (
    root: root,
    recipe: recipe,
    relativePath: relativePath,
    transactionId: _digest(
      _canonicalJson({
        'action': 'generator.add',
        'path': relativePath,
        'projectRoot': root.path,
        'recipeSha256': recipe.sourceSha256,
        'schemaVersion': 1,
      }),
    ),
    write: existing == null
        ? PlannedFileWrite(relativePath: relativePath, content: source)
        : null,
  );
}

/// Read and validate the v1 data file at a user-selected local source.
({GeneratorRecipe recipe, String source}) _readGeneratorSource(
  Directory directory,
  String path,
) {
  final uri = directory.absolute.uri.resolveUri(Uri.file(path));
  final entry = FileSystemEntity.typeSync(uri.toFilePath(), followLinks: false);
  final descriptor = entry == FileSystemEntityType.directory
      ? File.fromUri(Directory.fromUri(uri).uri.resolve('generator.yaml'))
      : File.fromUri(uri);
  final source = _requiredFile(descriptor, generatorDescriptorMaxBytes);
  final recipe = GeneratorRecipe.parse(source);
  if (recipe.id.startsWith('vf.')) {
    throw const FormatException(
      'Use your own namespace. The vf namespace is reserved.',
    );
  }
  return (recipe: recipe, source: source);
}

String _generatorCompanionPath(String id) => '$_generatorRegistry/$id.json';

// The transport wrapper must agree with the original YAML pin. Its identity is
// a publication witness only, so plain and bundled v1 use keep the same plan.
String? _verifyGeneratorCompanion(Directory root, String id, String? recipe) {
  final path = _generatorCompanionPath(id);
  final source = _projectFile(root, path);
  if (source == null) return null;
  final bundle = _parseStoredExtension(
    source,
    _extensionKinds(ExtensionKind.generator),
    path: path,
    expectedId: id,
  );
  if (recipe == null || bundle.recipeText != recipe) {
    throw FormatException('Restore the matching v1 descriptor for "$path".');
  }
  return _digest(source);
}

/// Find the pinned installed descriptor by qualified ID or unique short name.
GeneratorRecipe readInstalledGenerator(
  Directory directory,
  String id, {
  bool requireQualifiedId = false,
}) {
  final root = canonicalGenerationRoot(directory);
  String? qualified;
  if (isQualifiedGeneratorId(id)) {
    qualified = id;
  } else if (!requireQualifiedId &&
      isGeneratorIdentifier(id.replaceAll('-', '_'))) {
    final registry = _checkedPath(root, _generatorRegistry, isDirectory: true);
    if (registry.exists) {
      final candidates =
          Directory(registry.path)
              .listSync(followLinks: false)
              .map((entry) => _leaf(entry.path))
              .where((name) => name.endsWith('.yaml'))
              .map((name) => name.substring(0, name.length - 5))
              .where(
                (name) =>
                    isQualifiedGeneratorId(name) &&
                    name.split('.').last.replaceAll('-', '_') ==
                        id.replaceAll('-', '_'),
              )
              .toList()
            ..sort();
      if (candidates.length > 1) {
        throw FormatException(
          'Generator "$id" is ambiguous. Use one of: ${candidates.join(', ')}.',
        );
      }
      qualified = candidates.singleOrNull;
    }
  }
  if (qualified == null || qualified.startsWith('vf.')) {
    throw FormatException(
      'No local generator "$id". Install a descriptor with vf generator add.',
    );
  }
  final source = _projectFile(
    root,
    '$_generatorRegistry/$qualified.yaml',
    generatorDescriptorMaxBytes,
  );
  _verifyGeneratorCompanion(root, qualified, source);
  if (source == null) {
    throw FormatException(
      'No local generator "$id". Install a descriptor with vf generator add.',
    );
  }
  final recipe = GeneratorRecipe.parse(source);
  if (qualified != recipe.id) {
    throw FormatException(
      'The installed generator ID does not match "$qualified". Reinstall the reviewed descriptor.',
    );
  }
  return recipe;
}

/// Opens the concrete root used by both plan replay and recovery preflight.
Directory canonicalGenerationRoot(Directory directory) {
  final root = directory.absolute;
  if (FileSystemEntity.typeSync(root.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FormatException(
      'Choose an existing project directory with a regular root.',
    );
  }
  return Directory(root.resolveSymbolicLinksSync());
}

String? _projectFile(
  Directory root,
  String path, [
  int limit = _projectFileMaxBytes,
]) {
  final target = _checkedPath(root, path);
  return target.exists ? _requiredFile(File(target.path), limit) : null;
}

List<int>? _projectFileBytes(Directory root, String path, int limit) {
  final target = _checkedPath(root, path);
  return target.exists ? _requiredFileBytes(File(target.path), limit) : null;
}

({String path, bool exists}) _checkedPath(
  Directory root,
  String path, {
  bool isDirectory = false,
}) {
  final parts = path.split('/');
  var parent = root;
  for (var index = 0; index < parts.length; index++) {
    final part = parts[index];
    final child = '${parent.path}${Platform.pathSeparator}$part';
    final aliases = parent
        .listSync(followLinks: false)
        .map((entry) => _leaf(entry.path))
        .where(
          (name) => name.toLowerCase() == part.toLowerCase() && name != part,
        );
    if (aliases.isNotEmpty) {
      throw FormatException(
        'Case alias for "$path" at "$part". Use an unambiguous project path.',
      );
    }
    final kind = FileSystemEntity.typeSync(child, followLinks: false);
    if (kind == FileSystemEntityType.notFound) {
      return (path: File.fromUri(root.uri.resolve(path)).path, exists: false);
    }
    final last = index == parts.length - 1;
    final expected = last && !isDirectory
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    if (kind != expected) {
      throw FormatException(
        'Unsafe project path "$path" at "$part". Use regular files and directories without symbolic links.',
      );
    }
    if (last) return (path: child, exists: true);
    parent = Directory(child);
  }
  throw StateError('Cannot check an empty project path.');
}

String _leaf(String path) => path.split(Platform.pathSeparator).last;

String _requiredFile(File file, int maxBytes) =>
    _decodeProjectText(_requiredFileBytes(file, maxBytes), file.path);

List<int> _requiredFileBytes(File file, int maxBytes) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FormatException('Expected a regular local file at "${file.path}".');
  }
  final input = file.openSync();
  try {
    if (input.lengthSync() > maxBytes) {
      throw FormatException('File "${file.path}" exceeds the allowed size.');
    }
    final bytes = input.readSync(maxBytes + 1);
    if (bytes.length > maxBytes) {
      throw FormatException('File "${file.path}" exceeds the allowed size.');
    }
    return bytes;
  } finally {
    input.closeSync();
  }
}

String _decodeProjectText(List<int> bytes, String path) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    throw FormatException('Save "$path" as UTF-8 without a byte order mark.');
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw FormatException('Expected valid UTF-8 in "$path".');
  }
}

Object? _readYaml(String source, String path) {
  try {
    return loadYaml(source);
  } on YamlException {
    throw FormatException('Fix the invalid YAML in "$path" and preview again.');
  }
}

String _digest(String source) => sha256.convert(utf8.encode(source)).toString();

String _canonicalJson(Object? value) => jsonEncode(_sortedJson(value));

Object? _sortedJson(Object? value) => switch (value) {
  Map() => {
    for (final key in value.keys.cast<String>().toList()..sort())
      key: _sortedJson(value[key]),
  },
  List() => [for (final Object? item in value) _sortedJson(item)],
  _ => value,
};

// Walk the trusted expected shape. An untrusted extra or nested mismatch never
// drives recursion or gets serialized for comparison.
bool _sameJson(Object? actual, Object? expected) => switch (expected) {
  Map() =>
    actual is Map &&
        actual.length == expected.length &&
        expected.keys.every(
          (key) =>
              actual.containsKey(key) && _sameJson(actual[key], expected[key]),
        ),
  List() =>
    actual is List &&
        actual.length == expected.length &&
        expected.indexed.every(
          (entry) => _sameJson(actual[entry.$1], entry.$2),
        ),
  _ => actual.runtimeType == expected.runtimeType && actual == expected,
};
