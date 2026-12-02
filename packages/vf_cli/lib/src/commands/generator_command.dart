import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../../generator.dart';
import '../command_context.dart';
import '../command_result.dart';
import '../project/extension_distribution.dart';
import '../project/generation_plan.dart';
import 'config_command.dart';
import 'plan_command.dart';

/// Discovers, validates, installs, and plans removal of declarative generators.
final class GeneratorCommand extends Command<CommandResult> {
  GeneratorCommand(this.context) : _action = null {
    for (final action in const ['list', 'info', 'validate', 'add', 'remove']) {
      addSubcommand(GeneratorCommand._action(context, action));
    }
  }

  GeneratorCommand._action(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action == 'add' || _action == 'remove') {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: _action == 'add'
            ? 'Check the descriptor and installation path without writing.'
            : 'Preview the reviewed generator removal without writing.',
      );
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'generator';

  @override
  String get description => switch (_action) {
    'list' => 'List built-in recipes and locally installed generators.',
    'info' => 'Describe a built-in recipe or locally installed generator.',
    'validate' => 'Validate a local generator or recipe bundle without writes.',
    'add' => 'Validate and pin or preview a local generator or recipe source.',
    'remove' => 'Preview removing a locally installed generator or recipe.',
    _ => 'Manage built-in and local declarative generators.',
  };

  @override
  String get invocation => switch (_action) {
    'list' => 'vf generator list [--project <dir>] [--json]',
    'info' => 'vf generator info <id> [--project <dir>] [--json]',
    'validate' => 'vf generator validate <source> [--project <dir>] [--json]',
    'add' => 'vf generator add <source> [--project <dir>] [--dry-run] [--json]',
    'remove' =>
      'vf generator remove <id> [--project <dir>] [--dry-run] [--json]',
    _ => 'vf generator <command>',
  };

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json =
        context.machineOutput ||
        args.flag('json') ||
        (globalResults?.flag('json') ?? false);
    final arity = _action == 'list' ? 0 : 1;
    if (args.rest.length != arity) {
      return generationFailure(
        arity == 0
            ? 'Use named options for vf generator list. Usage: $invocation'
            : 'Supply exactly one argument. Usage: $invocation',
        json: json,
        exitCode: 64,
      );
    }
    final root = resolveProjectDirectory(
      context.workingDirectory,
      args.option('project'),
    );
    try {
      return switch (_action) {
        'list' => _runList(root, json: json),
        'info' => _runInfo(root, args.rest.single, json: json),
        'validate' => _runValidate(root, args.rest.single, json: json),
        'add' => await _runAdd(
          root,
          args.rest.single,
          dryRun: args.flag('dry-run'),
          json: json,
        ),
        'remove' => _previewExtensionPlan(
          () => GenerationPlan.extension(
            root,
            kind: ExtensionKind.generator,
            action: 'remove',
            id: args.rest.single,
          ),
          json: json,
        ),
        _ => generationFailure('Unsupported action.', json: json, exitCode: 64),
      };
    } on FormatException catch (error) {
      return generationFailure(error.message, json: json);
    } on FileSystemException catch (error) {
      return generationFailure(error.toString(), json: json);
    }
  }

  CommandResult _runList(Directory root, {required bool json}) {
    final canonical = canonicalGenerationRoot(root);
    final official = [
      for (final descriptor in officialRecipeCatalog.values)
        _officialEntry(descriptor),
    ];
    final installed = <Map<String, Object?>>[];
    for (final id in installedExtensionIds(
      canonical,
      ExtensionKind.generator,
    )) {
      final recipe = readInstalledGenerator(
        canonical,
        id,
        requireQualifiedId: true,
      );
      final bundle = readInstalledExtensionBundle(
        canonical,
        ExtensionKind.generator,
        id,
      );
      _verifyInstalledBundleParity(recipe, bundle);
      installed.add(_installedEntry(recipe, bundle));
    }
    final generators = [...official, ...installed];
    final text = [
      for (final entry in generators)
        '${entry['id']} (${entry['provenance']}, ${entry['status']})',
    ].join('\n');
    return projectSettingsResult('generator list', json, {
      'generators': generators,
      'officialCount': official.length,
      'installedCount': installed.length,
    }, text);
  }

  CommandResult _runInfo(
    Directory root,
    String argument, {
    required bool json,
  }) {
    if (officialRecipeCatalog[argument] case final descriptor?) {
      final catalog = descriptor.toJson();
      final text = [
        '${descriptor.id} (${descriptor.sha256Digest})',
        'Provenance: official (built_in)',
        'Command: vf generate ${descriptor.command}',
        if (descriptor.requiredCapabilities.isNotEmpty)
          'Required capabilities: ${descriptor.requiredCapabilities.join(', ')}',
      ].join('\n');
      return projectSettingsResult('generator info', json, {
        'id': descriptor.id,
        'command': descriptor.command,
        'kind': ExtensionKind.generator.name,
        'provenance': 'official',
        'availability': 'built_in',
        'builtIn': true,
        'contentVersion': descriptor.contentVersion,
        'sha256': descriptor.sha256Digest,
        'description': descriptor.description,
        'requiredCapabilities': descriptor.requiredCapabilities,
        'recipe': catalog,
        if (descriptor.id == 'vf.page') 'legacyV1Compatible': true,
      }, text);
    }
    final recipe = readInstalledGenerator(root, argument);
    final bundle = readInstalledExtensionBundle(
      root,
      ExtensionKind.generator,
      recipe.id,
    );
    _verifyInstalledBundleParity(recipe, bundle);
    return CommandResult.success(
      json
          ? jsonEncode({
              'schemaVersion': 1,
              'status': 'ok',
              'id': recipe.id,
              'sha256': recipe.sourceSha256,
              'inputs': _recipeInputsJson(recipe),
              'requiredCapabilities': recipe.requiredCapabilities,
              'targets': recipe.targets,
              'operations': recipe.operations
                  .map((operation) => operation.kind.id)
                  .toList(),
              if (bundle != null) ...{
                'kind': bundle.kind.name,
                'provenance': 'local',
                'contentVersion': bundle.contentVersion,
                'bundleSha256': bundle.canonicalSha256,
              },
            })
          : '${recipe.id} (${recipe.sourceSha256})\n'
                'Inputs: ${recipe.inputs.keys.join(', ')}\n'
                'Targets: ${recipe.targets.join(', ')}',
    );
  }

  CommandResult _runValidate(
    Directory root,
    String argument, {
    required bool json,
  }) {
    final source = readExtensionSource(
      root,
      argument,
      kinds: const {ExtensionKind.generator, ExtensionKind.recipe},
    );
    final bundle = source.bundle;
    final recipe = bundle.recipe!;
    final kind = bundle.kind.name;
    final text = [
      'Valid $kind ${recipe.id} (${source.rawSha256}).',
      'Inputs: ${recipe.inputs.keys.join(', ')}',
      'Targets: ${recipe.targets.join(', ')}',
    ].join('\n');
    return projectSettingsResult('generator validate', json, {
      'valid': true,
      'id': recipe.id,
      'kind': kind,
      'legacy': source.legacyGenerator,
      'pinned': source.pinned,
      'sha256': recipe.sourceSha256,
      'sourceSha256': source.rawSha256,
      if (!source.legacyGenerator) ...{
        'contentVersion': bundle.contentVersion,
        'bundleSha256': bundle.canonicalSha256,
      },
      'inputs': _recipeInputsJson(recipe),
      'requiredCapabilities': recipe.requiredCapabilities,
      'targets': recipe.targets,
      'operations': recipe.operations
          .map((operation) => operation.kind.id)
          .toList(),
    }, text);
  }

  Future<CommandResult> _runAdd(
    Directory root,
    String argument, {
    required bool dryRun,
    required bool json,
  }) async {
    if (!argument.startsWith('sha256:') &&
        _isArbitraryLegacyFile(root, argument)) {
      return await _runLegacyAdd(root, argument, dryRun: dryRun, json: json);
    }
    final source = readExtensionSource(
      root,
      argument,
      kinds: const {ExtensionKind.generator, ExtensionKind.recipe},
    );
    if (!source.pinned && source.legacyGenerator) {
      return await _runLegacyAdd(root, argument, dryRun: dryRun, json: json);
    }
    return _previewExtensionPlan(
      () => GenerationPlan.extension(
        root,
        kind: source.bundle.kind,
        action: 'add',
        source: argument,
      ),
      json: json,
    );
  }

  Future<CommandResult> _runLegacyAdd(
    Directory root,
    String argument, {
    required bool dryRun,
    required bool json,
  }) async {
    if (!dryRun) {
      final pending = await pendingGenerationFailure(root, json: json);
      if (pending != null) return pending;
    }
    final installation = prepareGeneratorInstallation(root, argument);
    if (installation.write case final write? when !dryRun) {
      final (_, failure) = await commitReviewedFiles(
        root: installation.root,
        id: installation.transactionId,
        writes: [write],
        expectedSha256: {write.relativePath: null},
        json: json,
      );
      if (failure != null) return failure;
    }
    final recipe = installation.recipe;
    return CommandResult.success(
      json
          ? jsonEncode({
              'schemaVersion': 1,
              'status': 'ok',
              'id': recipe.id,
              'sha256': recipe.sourceSha256,
              'path': installation.relativePath,
              'alreadyInstalled': installation.write == null,
              'dryRun': dryRun,
              if (!dryRun && installation.write != null)
                'transactionId': installation.transactionId,
            })
          : switch ((dryRun, installation.write)) {
              (true, _) =>
                'Planned generator ${recipe.id} at ${installation.relativePath}.',
              (_, null) => 'Generator ${recipe.id} is already pinned.',
              _ =>
                'Pinned generator ${recipe.id} at ${installation.relativePath}.',
            },
    );
  }
}

bool _isArbitraryLegacyFile(Directory root, String argument) {
  if (argument.isEmpty ||
      argument.endsWith('.json') ||
      argument.endsWith('.yaml') ||
      argument.contains('://')) {
    return false;
  }
  final canonical = canonicalGenerationRoot(root);
  final uri = canonical.uri.resolveUri(Uri.file(argument));
  final path = uri.toFilePath();
  return FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.file;
}

void _verifyInstalledBundleParity(
  GeneratorRecipe recipe,
  ExtensionBundle? bundle,
) {
  if (bundle == null) return;
  if (bundle.id != recipe.id ||
      bundle.recipe?.sourceSha256 != recipe.sourceSha256) {
    throw FormatException(
      'Installed generator metadata for "${recipe.id}" disagrees with its pinned YAML.',
    );
  }
}

Map<String, Object?> _officialEntry(OfficialRecipeDescriptor descriptor) => {
  'id': descriptor.id,
  'command': descriptor.command,
  'kind': ExtensionKind.generator.name,
  'provenance': 'official',
  'status': 'built_in',
  'schemaVersion': descriptor.toJson()['schemaVersion'],
  'contentVersion': descriptor.contentVersion,
  'sha256': descriptor.sha256Digest,
  'description': descriptor.description,
  'requiredCapabilities': descriptor.requiredCapabilities,
  if (descriptor.id == 'vf.page') 'legacyV1Compatible': true,
};

Map<String, Object?> _installedEntry(
  GeneratorRecipe recipe,
  ExtensionBundle? bundle,
) => {
  'id': recipe.id,
  'kind': bundle?.kind.name ?? ExtensionKind.generator.name,
  'provenance': 'local',
  'status': 'installed',
  'schemaVersion': bundle?.schemaVersion ?? 1,
  if (bundle != null) 'contentVersion': bundle.contentVersion,
  'legacy': bundle == null,
  'sha256': recipe.sourceSha256,
  if (bundle != null) 'bundleSha256': bundle.canonicalSha256,
  'inputs': _recipeInputsJson(recipe),
  'requiredCapabilities': recipe.requiredCapabilities,
  'targets': recipe.targets,
  'operations': recipe.operations
      .map((operation) => operation.kind.id)
      .toList(),
};

Map<String, Object?> _recipeInputsJson(GeneratorRecipe recipe) => {
  for (final MapEntry(:key, :value) in recipe.inputs.entries)
    key: {
      'type': value.kind.name,
      if (value.defaultValue != null) 'default': value.defaultValue,
    },
};

CommandResult _previewExtensionPlan(
  GenerationPlan Function() build, {
  required bool json,
}) {
  final plan = build();
  return CommandResult.success(
    json
        ? jsonEncode(plan.toJson())
        : '${plan.describe()}\nSave the JSON preview and run vf plan apply with --approve ${plan.id}.',
  );
}
