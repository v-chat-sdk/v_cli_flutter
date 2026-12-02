import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/environment_manifest.dart';
import '../project/module_selection.dart';
import '../project/project_creation_options.dart';
import '../project/extension_bundle.dart';
import '../project/project_generator.dart';
import 'plan_command.dart';

enum _CreationCancellation { declined, endOfInput, interrupted }

/// Creates a Flutter application with VF environment shells and tooling.
final class CreateCommand extends Command<CommandResult> {
  CreateCommand(this.context) {
    argParser
      ..addOption(
        'org',
        defaultsTo: EnvironmentManifest.defaultOrganization,
        help: 'Organization identifier in reverse-DNS order.',
      )
      ..addOption('display-name', help: 'Display name for the application.')
      ..addOption('output', help: 'Existing parent for the new project.')
      ..addOption('config', help: 'Read creation fields from a YAML mapping.')
      ..addOption(
        'setup',
        allowed: const ['quick', 'custom'],
        defaultsTo: 'quick',
        help: 'Select the interactive setup workflow.',
      )
      ..addFlag(
        'interactive',
        negatable: false,
        help: 'Confirm setup in a terminal.',
      )
      ..addFlag(
        'non-interactive',
        negatable: false,
        help: 'Use configuration, flags and defaults without prompts.',
      )
      ..addOption(
        'template',
        defaultsTo: ProjectCreationOptions.template,
        help: 'Select the starter template.',
      )
      ..addMultiOption(
        'platforms',
        allowed: ProjectCreationOptions.acceptedPlatforms,
        defaultsTo: ProjectCreationOptions.defaultPlatforms,
        help: 'Select a comma-separated set of Flutter scaffold targets.',
      )
      ..addOption(
        'composition',
        allowed: const ['full', 'minimal', 'custom'],
        help: 'Select the runtime composition. Custom uses --include or --exclude.',
      )
      ..addFlag(
        'minimal',
        negatable: false,
        help: 'Generate the engine-free VF Flutter foundation.',
      )
      ..addFlag(
        'appearance',
        defaultsTo: true,
        help: 'Generate light and dark themes and app preference utilities.',
      )
      ..addMultiOption(
        'include',
        splitCommas: false,
        help:
            'Select only these comma-separated modules: ${ModuleSelection.official.join(', ')}.',
      )
      ..addMultiOption(
        'exclude',
        splitCommas: false,
        help: 'Remove comma-separated modules from the default selection.',
      )
      ..addMultiOption(
        'set',
        splitCommas: false,
        valueHelp: 'field=JSON',
        help: 'Supply a typed create field. Named flags take precedence.',
      )
      ..addOption('flutter', help: 'Select the installed Flutter executable.')
      ..addFlag(
        'git',
        help: 'Initialize a local Git repository in the new project.',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Validate inputs and preview effects without writes or tools.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Print a structured JSON summary without prompting.',
      );
  }

  final CommandContext context;

  @override
  String get name => 'create';

  @override
  String get description =>
      'Create a Flutter application with VF environment shells.';

  @override
  String get invocation => 'vf create [<project_name>] [options]';

  @override
  Future<CommandResult> run() async {
    final arguments = argResults!;
    final global = globalResults;
    final json =
        context.machineOutput ||
        arguments.flag('json') ||
        (global != null &&
            global.options.any(
              (option) =>
                  (option == 'json' || option == 'jsonl') &&
                  global.flag(option),
            ));
    final dryRun = arguments.flag('dry-run');
    final requestedInteractive = arguments.flag('interactive');

    try {
      if (json && requestedInteractive) {
        throw const FormatException(
          'Use --non-interactive or omit --interactive in machine mode.',
        );
      }
      if (arguments.rest.length > 1 ||
          requestedInteractive && arguments.flag('non-interactive')) {
        throw FormatException(
          'Supply one project name and one input mode.\nUsage: $invocation',
        );
      }
      final configPath = arguments.option('config');
      final config = configPath == null
          ? const <String, Object?>{}
          : await ProjectCreationOptions.readConfig(
              configPath,
              workingDirectory: context.workingDirectory,
            );
      final overrides = ProjectCreationOptions.readOverrides(
        arguments.multiOption('set'),
      );
      final fields = ProjectCreationOptions.merge(
        ProjectCreationOptions.merge(config, overrides),
        _explicitFields(arguments),
      );
      final reader = context.readTerminalLine;
      final interactive =
          !json &&
          !arguments.flag('non-interactive') &&
          (requestedInteractive ||
              reader != null && !fields.containsKey('name'));

      if (interactive) {
        if (reader == null) {
          throw const FormatException(
            'Interactive setup requires a terminal. Supply a name with --non-interactive.',
          );
        }
        if (!fields.containsKey('name')) {
          while (true) {
            final value = await _read('Project name');
            final issues = EnvironmentManifest.validateProjectName(value);
            if (issues.isEmpty) {
              fields['name'] = value;
              break;
            }
            context.writeError(issues.first.toString());
          }
        }
        if (!fields.containsKey('org')) {
          while (true) {
            final value = await _read(
              'Organization [${EnvironmentManifest.defaultOrganization}]',
            );
            if (value.isEmpty) break;
            final issues = EnvironmentManifest.validateOrganization(value);
            if (issues.isEmpty) {
              fields['org'] = value;
              break;
            }
            context.writeError(issues.first.toString());
          }
        }
        if (arguments.option('setup') == 'custom') {
          await _readCustomFields(fields);
        }
        if (!fields.containsKey('git')) {
          fields['git'] = await _confirm(
            'Initialize a local Git repository? [y/N]',
            defaultValue: false,
          );
        }
      }
      if (!fields.containsKey('name')) {
        throw FormatException(
          'Expected exactly one project name in arguments or config.\nUsage: $invocation',
        );
      }

      final options = ProjectCreationOptions.normalize(
        fields,
        workingDirectory: context.workingDirectory,
      );
      final selectedTemplate =
          options.templateId == ProjectCreationOptions.template
          ? null
          : await _readInstalledTemplate(options.templateId);
      if (selectedTemplate != null) {
        if (!selectedTemplate.targets.toSet().containsAll(options.platforms) ||
            !selectedTemplate.requiredCapabilities.every(
              (capability) =>
                  (ModuleSelection.mandatoryCapabilities.contains(capability) ||
                      options.selection.planningProviders.containsKey(
                        capability,
                      )) &&
                  options.platforms.every(
                    (target) => options.selection.supportsPlanningTarget(
                      capability,
                      target,
                    ),
                  ),
            )) {
          throw const FormatException(
            'The installed template does not support the selected targets or capabilities.',
          );
        }
      }
      Future<void> verifyTemplate() async {
        if (selectedTemplate != null) {
          final current = await _readInstalledTemplate(options.templateId);
          if (current.canonicalText != selectedTemplate.canonicalText) {
            throw const FormatException(
              'The installed template changed; preview creation again.',
            );
          }
        }
      }

      final generator = ProjectGenerator(context);
      if (interactive && !dryRun) {
        final preview = await generator.create(
          options,
          dryRun: true,
          template: selectedTemplate,
        );
        context.writeOut(_renderTextSummary(preview, options));
        if (!await _confirm('Create project? [Y/n]', defaultValue: true)) {
          throw _CreationCancellation.declined;
        }
      }

      Map<String, Object?>? intent;
      final result = await generator.create(
        options,
        dryRun: dryRun,
        reportIntent: (value) => intent = value,
        template: selectedTemplate,
        verifyTemplate: verifyTemplate,
      );
      final output = json
          ? jsonEncode({
              'schemaVersion': 1,
              'status': 'ok',
              ...options.toJson(),
              'dryRun': result.dryRun,
              'environments': result.environments,
              'generatedFiles': result.generatedFiles,
              ...?intent,
            })
          : _renderTextSummary(result, options, intent: intent);
      return CommandResult.success(output);
    } on _CreationCancellation catch (cancellation) {
      final message = switch (cancellation) {
        _CreationCancellation.declined => 'Project creation cancelled.',
        _CreationCancellation.endOfInput =>
          'Project creation cancelled at end of input (EOF).',
        _CreationCancellation.interrupted =>
          'Project creation cancelled by Ctrl-C.',
      };
      return generationFailure(message, json: json, exitCode: 130);
    } on FormatException catch (error) {
      return generationFailure(error.message, json: json, exitCode: 64);
    } on ProjectGenerationException catch (error) {
      return generationFailure(
        error.message,
        json: json,
        exitCode: error.exitCode,
        details: {
          if (error.conflicts.isNotEmpty)
            'conflicts': [
              for (final conflict in error.conflicts)
                {'path': conflict.relativePath, 'reason': conflict.reason},
            ],
        },
      );
    }
  }

  Future<ExtensionBundle> _readInstalledTemplate(String id) async {
    try {
      final root = Directory(context.workingDirectory).absolute.path;
      final paths = [
        '$root/.vf',
        '$root/.vf/templates',
        '$root/.vf/templates/$id.json',
      ];
      final names = ['.vf', 'templates', '$id.json'];
      final parents = [root, paths[0], paths[1]];
      for (var index = 0; index < paths.length; index++) {
        final matches = await Directory(parents[index])
            .list(followLinks: false)
            .where(
              (entry) =>
                  entry.uri.pathSegments
                      .where((part) => part.isNotEmpty)
                      .last
                      .toLowerCase() ==
                  names[index].toLowerCase(),
            )
            .toList();
        if (matches.isEmpty) {
          throw FormatException(
            'Template "$id" is not installed in this project. Run create from the project containing its reviewed template pin.',
          );
        }
        if (matches.length != 1 ||
            matches.single.uri.pathSegments
                    .where((part) => part.isNotEmpty)
                    .last !=
                names[index]) {
          throw const FormatException(
            'The installed template path has an alias or case collision.',
          );
        }
        final type = await FileSystemEntity.type(
          paths[index],
          followLinks: false,
        );
        if (type !=
            (index == paths.length - 1
                ? FileSystemEntityType.file
                : FileSystemEntityType.directory)) {
          throw const FormatException(
            'The installed template pin is missing or is not a regular file in a regular directory.',
          );
        }
      }
      final file = File(paths.last);
      const limit = 1024 * 1024;
      final bytes = await file
          .openRead(0, limit + 1)
          .expand((chunk) => chunk)
          .toList();
      if (bytes.length > limit) {
        throw const FormatException('The installed template pin is too large.');
      }
      final raw = utf8.decode(bytes);
      final bundle = ExtensionBundle.parse(raw);
      if (bundle.kind != ExtensionKind.template ||
          bundle.id != id ||
          bundle.canonicalText != raw) {
        throw const FormatException(
          'The installed template pin is invalid or is not canonical.',
        );
      }
      return bundle;
    } on FileSystemException {
      throw const FormatException('Cannot read the installed template pin.');
    }
  }

  Future<String> _read(String prompt) async {
    final pending = context.readTerminalLine!();
    context.writeOut(prompt);
    final answer = await pending;
    if (answer.interrupted) throw _CreationCancellation.interrupted;
    final line = answer.line;
    if (line == null) throw _CreationCancellation.endOfInput;
    return line.trim();
  }

  Future<bool> _confirm(String prompt, {required bool defaultValue}) async {
    while (true) {
      switch ((await _read(prompt)).toLowerCase()) {
        case '':
          return defaultValue;
        case 'y' || 'yes':
          return true;
        case 'n' || 'no':
          return false;
        default:
          context.writeError('Enter yes or no.');
      }
    }
  }

  Future<void> _readCustomFields(Map<String, Object?> fields) async {
    final defaultName = EnvironmentManifest.defaults(
      projectName: (fields['name'] as String).trim(),
    ).displayName;
    final choices = <(String, String, String)>[
      ('display-name', 'Display name', defaultName),
      ('output', 'Output parent', context.workingDirectory),
      (
        'platforms',
        'Platforms (${ProjectCreationOptions.acceptedPlatforms.join(', ')})',
        ProjectCreationOptions.defaultPlatforms.join(','),
      ),
    ];
    for (final (field, label, fallback) in choices) {
      if (fields.containsKey(field)) continue;
      final value = await _read('$label [$fallback]');
      if (value.isNotEmpty) fields[field] = value;
    }
    if (!fields.keys.any(ProjectCreationOptions.compositionFields.contains)) {
      while (true) {
        final value = (await _read(
          'Composition (full, minimal, custom) [full]',
        )).toLowerCase();
        if (value.isEmpty || value == 'full') break;
        if (value == 'minimal' || value == 'custom') {
          fields['composition'] = value;
          break;
        }
        context.writeError('Choose full, minimal, or custom.');
      }
    }
    if (fields['composition'] == 'custom' &&
        !const ['include', 'exclude'].any((key) {
          final value = fields[key];
          return value is String && value.isNotEmpty ||
              value is List && value.isNotEmpty;
        })) {
      String mode;
      while (true) {
        mode = (await _read('Module selection (include or exclude) [include]'))
            .toLowerCase();
        if (mode.isEmpty) mode = 'include';
        if (mode == 'include' || mode == 'exclude') break;
        context.writeError('Choose include or exclude.');
      }
      while (true) {
        final modules = await _read(
          'Modules to $mode (${ModuleSelection.official.join(', ')})',
        );
        try {
          if (modules.isEmpty) {
            throw const FormatException('Select one or more modules.');
          }
          ModuleSelection(
            include: mode == 'include' ? [modules] : [],
            exclude: mode == 'exclude' ? [modules] : [],
          );
          fields[mode] = modules;
          break;
        } on FormatException catch (error) {
          context.writeError(error.message);
        }
      }
    }
  }
}

Map<String, Object?> _explicitFields(ArgResults arguments) => {
  if (arguments.rest.isNotEmpty) 'name': arguments.rest.single,
  for (final field in ProjectCreationOptions.fields)
    if (field != 'name' && arguments.wasParsed(field)) field: arguments[field],
};

String _renderTextSummary(
  ProjectGenerationResult result,
  ProjectCreationOptions options, {
  Map<String, Object?>? intent,
}) {
  final verb = result.dryRun ? 'Planned' : 'Created';
  return [
    '$verb ${options.displayName} at ${result.projectDirectory}.',
    'Organization ${options.organization}. Template ${options.templateId}.',
    'Targets ${options.platforms.join(', ')}. Environments ${result.environments.join(', ')}.',
    'Composition ${options.selection.composition}'
        '${options.selection.modules.isEmpty ? '.' : ' (${options.selection.modules.join(', ')}).'}',
    if (result.dryRun) ...[
      'Flutter will stage the platform scaffold and VF will apply ${result.generatedFiles.length} planned overlay paths.',
      'Flutter selector ${options.flutter ?? 'flutter from PATH'}.',
      'Scaffold contents and anchors will be checked during creation. Dependencies are left unresolved.',
      if (options.git) 'Local Git initialization is planned.',
    ] else
      'Overlay files written ${result.generatedFiles.length}. Dependencies are left unresolved.',
    'Replay arguments ${jsonEncode(options.replayArguments)}',
    if (!result.dryRun) ...[
      if (intent?['selectedFlutter'] case final String flutter)
        'Flutter executable $flutter.',
      if (intent?['cleanupWarning'] case final String warning) warning,
      'Open the project directory and run flutter pub get when ready to resolve dependencies.',
    ],
  ].join('\n');
}
