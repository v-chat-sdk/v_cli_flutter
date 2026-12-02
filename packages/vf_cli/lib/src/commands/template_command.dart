import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/extension_bundle.dart';
import '../project/extension_distribution.dart';
import '../project/generation_plan.dart';
import '../project/project_creation_options.dart';
import '../project/project_generator.dart';
import '../project/template_layout.dart';
import 'config_command.dart';
import 'plan_command.dart';

/// Discovers, validates, and previews reviewed template bundle management.
final class TemplateCommand extends Command<CommandResult> {
  TemplateCommand(this.context) : _action = null {
    for (final action in const ['list', 'info', 'validate', 'add', 'remove']) {
      addSubcommand(TemplateCommand._action(context, action));
    }
  }

  TemplateCommand._action(this.context, this._action) {
    argParser
      ..addOption('project', help: 'Select a generated VF project directory.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    if (_action == 'add' || _action == 'remove') {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview the reviewed template plan without writes.',
      );
    }
  }

  final CommandContext context;
  final String? _action;

  @override
  String get name => _action ?? 'template';

  @override
  String get description => switch (_action) {
    'list' => 'List the built-in template and locally installed templates.',
    'info' => 'Describe a built-in or locally installed template.',
    'validate' => 'Validate a local template bundle without writing files.',
    'add' => 'Preview installing a local template bundle.',
    'remove' => 'Preview removing an unused locally installed template.',
    _ => 'Inspect, validate, and manage project starter templates.',
  };

  @override
  String get invocation => switch (_action) {
    'list' => 'vf template list [--project <dir>] [--json]',
    'info' => 'vf template info <id> [--project <dir>] [--json]',
    'validate' => 'vf template validate <source> [--project <dir>] [--json]',
    'add' => 'vf template add <source> [--project <dir>] [--dry-run] [--json]',
    'remove' =>
      'vf template remove <id> [--project <dir>] [--dry-run] [--json]',
    _ => 'vf template <command>',
  };

  @override
  CommandResult run() {
    final args = argResults!;
    final json =
        context.machineOutput ||
        args.flag('json') ||
        (globalResults?.flag('json') ?? false);
    final arity = _action == 'list' ? 0 : 1;
    if (args.rest.length != arity) {
      return generationFailure(
        arity == 0
            ? 'Use named options for vf template list. Usage: $invocation'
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
        'add' => _previewTemplatePlan(
          () => GenerationPlan.extension(
            root,
            kind: ExtensionKind.template,
            action: 'add',
            source: args.rest.single,
          ),
          json: json,
        ),
        'remove' => _previewTemplatePlan(
          () => GenerationPlan.extension(
            root,
            kind: ExtensionKind.template,
            action: 'remove',
            id: args.rest.single,
          ),
          json: json,
        ),
        _ => generationFailure('Unsupported action.', json: json, exitCode: 64),
      };
    } on FormatException catch (error) {
      return projectSettingsFailure(error.message, json: json);
    } on FileSystemException {
      return projectSettingsFailure(
        'Choose an accessible generated project with --project.',
        json: json,
      );
    }
  }

  CommandResult _runList(Directory root, {required bool json}) {
    final canonical = canonicalGenerationRoot(root);
    final selected = _readActiveTemplate(canonical);
    final selectedId = selected?.id ?? ProjectCreationOptions.template;
    final entries = <Map<String, Object?>>[
      _builtInTemplateEntry(
        selected: selectedId == ProjectCreationOptions.template,
      ),
    ];
    final seen = <String>{ProjectCreationOptions.template};
    for (final id in installedExtensionIds(canonical, ExtensionKind.template)) {
      final bundle = readInstalledExtensionBundle(
        canonical,
        ExtensionKind.template,
        id,
      );
      if (bundle == null) {
        throw FormatException('Installed template "$id" could not be read.');
      }
      seen.add(bundle.id);
      entries.add(
        _templateEntry(
          bundle,
          installed: true,
          selected: selectedId == bundle.id,
        ),
      );
    }
    if (selected != null && seen.add(selected.id)) {
      entries.add(_templateEntry(selected, installed: false, selected: true));
    }
    final text = [
      'Selected template: $selectedId',
      for (final entry in entries)
        '${entry['id']} (${entry['provenance']}, ${entry['status']}${entry['selected'] == true ? ', selected' : ''}) — featureRoot: ${(entry['layout']! as Map<String, Object?>)['featureRoot']}',
    ].join('\n');
    return projectSettingsResult('template list', json, {
      'selectedTemplate': selectedId,
      'templates': entries,
    }, text);
  }

  CommandResult _runInfo(Directory root, String id, {required bool json}) {
    final canonical = canonicalGenerationRoot(root);
    final selected = _readActiveTemplate(canonical);
    final selectedId = selected?.id ?? ProjectCreationOptions.template;
    if (id == ProjectCreationOptions.template) {
      final isSelected = selectedId == ProjectCreationOptions.template;
      final text = [
        '${ProjectCreationOptions.template} (official, built_in${isSelected ? ', selected' : ''})',
        'Feature root: ${TemplateLayout.standard.featureRoot}',
        'Targets: ${ProjectCreationOptions.acceptedPlatforms.join(', ')}',
      ].join('\n');
      return projectSettingsResult('template info', json, {
        'id': ProjectCreationOptions.template,
        'kind': ExtensionKind.template.name,
        'provenance': 'official',
        'builtIn': true,
        'installed': false,
        'selected': isSelected,
        'layout': {'featureRoot': TemplateLayout.standard.featureRoot},
        'targets': ProjectCreationOptions.acceptedPlatforms,
        'requiredCapabilities': const <String>[],
        'files': const <String>[],
      }, text);
    }
    final installed = readInstalledExtensionBundle(
      canonical,
      ExtensionKind.template,
      id,
    );
    final bundle = installed ?? (selected?.id == id ? selected : null);
    if (bundle == null) {
      throw FormatException(
        'Unknown template "$id". Run vf template list to inspect available templates.',
      );
    }
    if (installed != null &&
        selected != null &&
        selected.id == installed.id &&
        selected.canonicalText != installed.canonicalText) {
      throw FormatException(
        'Selected template "${bundle.id}" disagrees with its installed snapshot.',
      );
    }
    final layout = bundle.templateLayout!;
    final files = bundle.files.keys.toList()..sort();
    final isSelected = selectedId == bundle.id;
    final text = [
      '${bundle.id} (${bundle.canonicalSha256})',
      'Feature root: ${layout.featureRoot}',
      'Targets: ${bundle.targets.join(', ')}',
      if (bundle.requiredCapabilities.isNotEmpty)
        'Required capabilities: ${bundle.requiredCapabilities.join(', ')}',
      if (isSelected) 'Selected by current project.',
    ].join('\n');
    return projectSettingsResult('template info', json, {
      'id': bundle.id,
      'kind': bundle.kind.name,
      'provenance': 'local',
      'builtIn': false,
      'installed': installed != null,
      'selected': isSelected,
      'contentVersion': bundle.contentVersion,
      'sha256': bundle.canonicalSha256,
      'layout': {'featureRoot': layout.featureRoot},
      'targets': bundle.targets,
      'requiredCapabilities': bundle.requiredCapabilities,
      'files': files,
    }, text);
  }

  CommandResult _runValidate(
    Directory root,
    String sourceSpec, {
    required bool json,
  }) {
    final source = readExtensionSource(
      root,
      sourceSpec,
      kinds: const {ExtensionKind.template},
    );
    final bundle = source.bundle;
    final layout = bundle.templateLayout!;
    final files = bundle.files.keys.toList()..sort();
    final text = [
      'Valid template ${bundle.id} (${source.rawSha256}).',
      'Feature root: ${layout.featureRoot}',
      'Targets: ${bundle.targets.join(', ')}',
    ].join('\n');
    return projectSettingsResult('template validate', json, {
      'valid': true,
      'id': bundle.id,
      'kind': bundle.kind.name,
      'contentVersion': bundle.contentVersion,
      'pinned': source.pinned,
      'sha256': bundle.canonicalSha256,
      'sourceSha256': source.rawSha256,
      'layout': {'featureRoot': layout.featureRoot},
      'targets': bundle.targets,
      'requiredCapabilities': bundle.requiredCapabilities,
      'files': files,
    }, text);
  }
}

ExtensionBundle? _readActiveTemplate(Directory canonicalRoot) {
  final selectionType = FileSystemEntity.typeSync(
    File.fromUri(canonicalRoot.uri.resolve(starterSelectionPath)).path,
    followLinks: false,
  );
  if (selectionType == FileSystemEntityType.file) {
    return readProjectSettings(canonicalRoot).template;
  }
  return readSelectedTemplate(canonicalRoot);
}

Map<String, Object?> _builtInTemplateEntry({required bool selected}) => {
  'id': ProjectCreationOptions.template,
  'kind': ExtensionKind.template.name,
  'provenance': 'official',
  'status': 'built_in',
  'installed': false,
  'selected': selected,
  'layout': {'featureRoot': TemplateLayout.standard.featureRoot},
  'targets': ProjectCreationOptions.acceptedPlatforms,
  'requiredCapabilities': const <String>[],
  'files': const <String>[],
};

Map<String, Object?> _templateEntry(
  ExtensionBundle bundle, {
  required bool installed,
  required bool selected,
}) => {
  'id': bundle.id,
  'kind': bundle.kind.name,
  'provenance': 'local',
  'status': installed ? 'installed' : 'selected',
  'installed': installed,
  'selected': selected,
  'schemaVersion': bundle.schemaVersion,
  'contentVersion': bundle.contentVersion,
  'sha256': bundle.canonicalSha256,
  'layout': {'featureRoot': bundle.templateLayout!.featureRoot},
  'targets': bundle.targets,
  'requiredCapabilities': bundle.requiredCapabilities,
  'files': bundle.files.keys.toList()..sort(),
};

CommandResult _previewTemplatePlan(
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
