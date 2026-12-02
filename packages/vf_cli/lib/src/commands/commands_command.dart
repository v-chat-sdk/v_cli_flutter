import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../project/generation_plan.dart';
import 'build_command.dart';
import 'generate_command.dart';
import 'plan_command.dart';

/// Publishes the grammar of the same commands used for dispatch.
final class CommandsCommand extends Command<CommandResult> {
  CommandsCommand(this.context, {required this.machineFormats}) {
    argParser
      ..addFlag('json', negatable: false, help: 'Print one JSON schema.')
      ..addOption('project', help: 'Include applicability for this project.');
  }

  final CommandContext context;
  final List<String> Function(Command<CommandResult>?) machineFormats;

  /// The exact registered-command projection used by machine discovery.
  List<Map<String, Object?>> registeredSchema() => [
    for (final command in _visibleCommands(runner!.commands.values))
      _describeCommand(command, machineFormats),
  ];

  @override
  String get name => 'commands';

  @override
  String get description => 'List registered commands and their arguments.';

  @override
  String get invocation => 'vf commands [<command path>] [options]';

  @override
  CommandResult run() {
    final args = argResults!;
    final owner = runner!;
    final selected = resolveRegisteredCommand(owner, args.rest);
    final commands = selected == null
        ? _visibleCommands(owner.commands.values).toList()
        : [selected];
    final project = args.option('project');
    Map<String, Object?>? applicability;
    if (project != null) {
      try {
        final state = readProjectSettings(
          resolveProjectDirectory(context.workingDirectory, project),
        );
        applicability = {
          'targets': state.targets,
          'declaredCapabilities': state.selection.planningProviders.keys
              .toList(),
        };
      } on FormatException catch (error) {
        return generationFailure(error.message, json: context.machineOutput);
      } on FileSystemException {
        return generationFailure(
          'Choose an accessible generated project with --project.',
          json: context.machineOutput,
        );
      }
    }
    return CommandResult.success(
      context.machineOutput
          ? jsonEncode({
              'schemaVersion': 1,
              'status': 'ok',
              'operation': 'commands',
              'globalOptions': _describeOptions(owner.argParser),
              'machineFormats': machineFormats(null),
              'commands': selected == null
                  ? registeredSchema()
                  : [_describeCommand(selected, machineFormats)],
              'project': ?applicability,
            })
          : [
              if (selected != null) selected.usage,
              if (selected == null)
                for (final command in commands)
                  '${command.name}: ${command.description}',
              if (applicability != null)
                'Project targets: ${(applicability['targets']! as List).join(', ')}',
            ].join('\n'),
    );
  }
}

Command<CommandResult>? resolveRegisteredCommand(
  CommandRunner<CommandResult> runner,
  Iterable<String> path,
) {
  Command<CommandResult>? selected;
  for (final segment in path) {
    final found = (selected?.subcommands ?? runner.commands)[segment];
    if (found == null || found.hidden) {
      final message =
          'Unknown command "${[..._commandPath(selected), segment].join(' ')}". Run vf commands to list available commands.';
      if (selected != null) selected.usageException(message);
      runner.usageException(message);
    }
    selected = found;
  }
  return selected;
}

Iterable<Command<CommandResult>> _visibleCommands(
  Iterable<Command<CommandResult>> commands,
) => commands.toSet().where((command) => !command.hidden);

List<String> _commandPath(Command<CommandResult>? command) =>
    command == null ? [] : [..._commandPath(command.parent), command.name];

Map<String, Object?> _describeCommand(
  Command<CommandResult> command,
  List<String> Function(Command<CommandResult>?) machineFormats,
) {
  final path = _commandPath(command);
  final children = _visibleCommands(command.subcommands.values).toList();
  final syntax = command.invocation.split(' ').skip(path.length + 1).join(' ');
  final firstOption = syntax.indexOf(RegExp(r'\[?--'));
  final positionals = firstOption == -1
      ? syntax
      : syntax.substring(0, firstOption);
  final operation = path.join(' ');
  final recipe = command is GenerateCommand ? command.recipeDescriptor : null;
  return {
    'path': path,
    'aliases': command.aliases,
    'description': command.description,
    'usage': command.usage,
    'arguments': [
      if (children.isEmpty)
        for (final match in RegExp(
          r'(\[)?<([^>]+)>(?:\.\.\.)?',
        ).allMatches(positionals))
          {
            'name': match.group(2)!.contains('|') ? 'target' : match.group(2),
            'type': 'string',
            'required': match.group(1) == null,
            'repeatable':
                match.group(0)!.endsWith('...') || operation == 'commands',
            if (match.group(2)!.contains('|'))
              'allowed': match.group(2)!.split('|'),
          },
    ],
    'options': _describeOptions(command.argParser, syntax: syntax),
    'machineFormats': machineFormats(command),
    if (command is BuildCommand)
      'mutuallyExclusiveOptions': BuildCommand.mutuallyExclusiveOptions,
    if (operation == 'generate use')
      'mutuallyExclusiveOptions': GenerateCommand.useMutuallyExclusiveOptions,
    if (recipe != null) 'recipe': recipe.toJson(),
    'access': switch (operation) {
      _ when recipe != null => 'project_write',
      'create' ||
      'capability enable' ||
      'capability disable' ||
      'generate use' ||
      'generator add' ||
      'generator remove' ||
      'template add' ||
      'template remove' ||
      'inspector add' ||
      'inspector remove' ||
      'adapter select' ||
      'adapter remove' ||
      'project rename' ||
      'project remove' ||
      'project recover' ||
      'plan apply' ||
      'ai init' ||
      'config set' ||
      'env add' ||
      'env set' ||
      'env remove' => 'project_write',
      'run' || 'build' || 'test' || 'devtools' => 'tool_execution',
      'mcp serve' => 'protocol',
      _ => 'read_only',
    },
    'requiredCapabilities': recipe?.requiredCapabilities ?? const <String>[],
    'exitCodes': const {
      'success': 0,
      'operation_failed': 1,
      'invalid_invocation': 64,
      'cancelled': 130,
    },
    if (children.isNotEmpty)
      'subcommands': [
        for (final child in children) _describeCommand(child, machineFormats),
      ],
  };
}

List<Map<String, Object?>> _describeOptions(
  ArgParser parser, {
  String syntax = '',
}) => [
  for (final option in parser.options.values)
    if (!option.hide)
      {
        'name': option.name,
        'type': option.isFlag ? 'boolean' : 'string',
        'required': option.mandatory || _requiredInUsage(syntax, option.name),
        'repeatable': option.isMultiple,
        'default': option.valueOrDefault(null),
        if (option.help != null) 'description': option.help,
        if (option.valueHelp != null) 'valueName': option.valueHelp,
        if (option.allowed != null) 'allowed': option.allowed,
        if (option.abbr != null) 'abbreviation': option.abbr,
        if (option.aliases.isNotEmpty) 'aliases': option.aliases,
        if (option.isFlag) 'negatable': option.negatable,
        if (option.isMultiple) 'splitCommas': option.splitCommas,
      },
];

bool _requiredInUsage(String syntax, String name) =>
    RegExp('(?:^| )--${RegExp.escape(name)}(?= |\$|=)')
        .hasMatch(syntax.replaceAll(RegExp(r'\[[^\]]*\]'), ''));
