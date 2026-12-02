import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'cli_version.dart';
import 'command_context.dart';
import 'command_result.dart';
import 'commands/adapter_command.dart';
import 'commands/ai_command.dart';
import 'commands/build_command.dart';
import 'commands/capability_command.dart';
import 'commands/commands_command.dart';
import 'commands/config_command.dart';
import 'commands/create_command.dart';
import 'commands/devtools_command.dart';
import 'commands/diagnose_command.dart';
import 'commands/doctor_command.dart';
import 'commands/env_command.dart';
import 'commands/generate_command.dart';
import 'commands/generator_command.dart';
import 'commands/inspect_command.dart';
import 'commands/inspector_command.dart';
import 'commands/logs_command.dart';
import 'commands/mcp_command.dart';
import 'commands/plan_command.dart';
import 'commands/project_command.dart';
import 'commands/report_command.dart';
import 'commands/run_command.dart';
import 'commands/template_command.dart';
import 'commands/test_command.dart';
import 'commands/trace_command.dart';

/// Runs a VF invocation through the caller's process, filesystem and I/O ports.
Future<int> runVf(List<String> arguments, {required CommandContext context}) =>
    CliRunner(context).runCli(arguments);

enum _Format {
  json('--json'),
  jsonl('--jsonl');

  const _Format(this.option);
  final String option;

  static _Format? fromOption(String argument) => switch (argument) {
    '--json' => json,
    '--jsonl' => jsonl,
    _ => null,
  };
}

typedef _Invocation = ({
  _Format? format,
  bool conflictingFormats,
  String? missingValue,
  List<String> path,
  int? protocolPrefixLength,
});

/// Parses VF's global options and dispatches commands.
final class CliRunner extends CommandRunner<CommandResult> {
  CliRunner(this.context) : super('vf', 'V CLI Flutter command-line tools.') {
    argParser
      ..addFlag(
        'version',
        negatable: false,
        help: 'Print the CLI package version.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Write one structured JSON result.',
      )
      ..addFlag(
        'jsonl',
        negatable: false,
        help: 'Select JSON Lines for streaming commands.',
      );
    addCommand(DoctorCommand(context));
    addCommand(CreateCommand(context));
    addCommand(RunCommand(context));
    addCommand(BuildCommand(context));
    addCommand(TestCommand(context));
    addCommand(InspectCommand(context));
    addCommand(LogsCommand(context));
    addCommand(TraceCommand(context));
    addCommand(DiagnoseCommand(context));
    addCommand(ReportCommand(context));
    addCommand(DevtoolsCommand(context));
    addCommand(McpCommand(context));
    addCommand(GenerateCommand(context));
    addCommand(GeneratorCommand(context));
    addCommand(TemplateCommand(context));
    addCommand(InspectorCommand(context));
    addCommand(AdapterCommand(context));
    addCommand(ProjectCommand(context));
    final discovery = CommandsCommand(
      context,
      machineFormats: (command) =>
          _acceptedMachineFormats(command)
              .map((format) => format.name)
              .toList(),
    );
    final schema = discovery.registeredSchema;
    addCommand(PlanCommand(context, aiCommandSchema: schema));
    addCommand(AiCommand(context, aiCommandSchema: schema));
    addCommand(ConfigCommand(context));
    addCommand(EnvCommand(context));
    addCommand(CapabilityCommand(context));
    addCommand(discovery);
  }

  final CommandContext context;

  @override
  String get invocation => 'vf [options]';

  @override
  void printUsage() => context.writeOut(usage);

  @override
  Future<CommandResult?> runCommand(ArgResults topLevelResults) async {
    final machine = topLevelResults.flag('json') || context.machineOutput;
    final target = topLevelResults.command;
    final version = topLevelResults.flag('version');
    if (version) {
      if (target != null ||
          topLevelResults.flag('help') ||
          topLevelResults.rest.isNotEmpty) {
        usageException(
          'Use --version on its own with an optional --json. Unexpected arguments: '
          '${[if (target != null) target.name, if (topLevelResults.flag('help')) '--help', ...topLevelResults.rest].join(' ')}.',
        );
      }
      return CommandResult.success(renderCliVersion(json: machine));
    }

    if (target?.name == 'help') {
      if (topLevelResults.rest.isNotEmpty) {
        return super.runCommand(topLevelResults);
      }
      final command = resolveRegisteredCommand(this, target!.rest);
      final helpUsage = command?.usage ?? usage;
      return _helpResult(helpUsage, machine: machine);
    }

    Command<CommandResult>? command;
    var parsed = topLevelResults;
    while (parsed.command != null) {
      final next = parsed.command!;
      command = (command?.subcommands ?? commands)[next.name]!;
      parsed = next;
      if (parsed.flag('help')) {
        return _commandHelp(command, machine);
      }
    }
    if (topLevelResults.flag('help') ||
        (target == null && topLevelResults.rest.isEmpty)) {
      return command == null
          ? _helpResult(usage, machine: machine)
          : _commandHelp(command, machine);
    }
    return super.runCommand(topLevelResults);
  }

  CommandResult _commandHelp(Command<CommandResult> command, bool machine) {
    if (command.name == 'serve' && command.parent?.name == 'mcp') {
      return CommandResult(exitCode: 0, stderr: command.usage);
    }
    return _helpResult(command.usage, machine: machine);
  }

  /// Returns the process exit code and sends output to the context's sinks.
  Future<int> runCli(Iterable<String> arguments) async {
    final argv = arguments.toList(growable: false);
    final scan = _scan(argv);
    final operation = scan.path.isNotEmpty
        ? scan.path.join(' ')
        : argv.takeWhile((argument) => argument != '--').contains('--version')
        ? 'version'
        : 'vf';
    final protocol = _hasProtocolPrefix(argv, scan.protocolPrefixLength);
    final format = protocol
        ? null
        : scan.format ?? (context.machineOutput ? _Format.json : null);
    CommandResult? result;
    try {
      if (protocol && scan.format != null) {
        usageException(
          'MCP serves its own STDIO protocol. Remove --json and --jsonl.',
        );
      }
      if (scan.conflictingFormats) {
        usageException('Choose one output format: --json or --jsonl.');
      }
      if (scan.missingValue case final option?) {
        usageException(
          'Missing value for "$option". Supply a value or use $option=value.',
        );
      }
      final invocation = scan.format == null && format == _Format.json
          ? ['--json', ...argv]
          : argv;
      final parsed = parse(invocation);
      if (format != null &&
          !_acceptedMachineFormats(_registeredCommand(parsed))
              .contains(format)) {
        usageException(
          'The selected command does not support ${format.option}.',
        );
      }
      if (operation == 'logs' && format != null) {
        final follow = _specifiedFlag(parsed, 'follow');
        if (format == _Format.json && follow) {
          usageException('Use --jsonl with logs --follow.');
        }
        if (format == _Format.jsonl && !follow) {
          usageException('Use --json for a finite logs page or add --follow.');
        }
      }
      if (format != null &&
          operation == 'create' &&
          _specifiedFlag(parsed, 'interactive')) {
        usageException(
          'Use --non-interactive or omit --interactive in machine mode.',
        );
      }
      if (format != null &&
          operation == 'generate use' &&
          _specifiedFlag(parsed, 'interactive')) {
        usageException('Supply typed --input values in machine mode.');
      }
      result = await (format == null
          ? runCommand(parsed)
          : context.inMachineMode(() => runCommand(parsed)));
    } on UsageException catch (error) {
      result = CommandResult.usageError(error.message);
    } on ProcessException {
      result = const CommandResult.failure(
        'Could not start the requested tool. Check that it is installed and accessible.',
      );
    } on TimeoutException {
      result = const CommandResult.failure(
        'The requested tool timed out. Check that it is responsive and try again.',
      );
    } catch (_) {
      if (format == null && !protocol) rethrow;
      result = const CommandResult.failure(
        'VF could not complete the command. Check the project and retry.',
      );
    }

    if (result == null) return 0;
    if (format != null) {
      context.writeOut(_machineResult(result, operation, format));
    } else {
      if (result.stdout case final output?) {
        if (protocol) {
          context.writeError(output);
        } else {
          context.writeOut(output);
        }
      }
      if (result.stderr case final error?) context.writeError(error);
    }
    return result.exitCode;
  }

  Command<CommandResult>? _registeredCommand(ArgResults parsed) {
    Command<CommandResult>? command;
    for (var next = parsed.command; next != null; next = next.command) {
      command = (command?.subcommands ?? commands)[next.name];
    }
    return command;
  }

  List<_Format> _acceptedMachineFormats(Command<CommandResult>? command) {
    if (command is RunCommand) return const [_Format.jsonl];
    if (command is LogsCommand) return const [_Format.json, _Format.jsonl];
    if (_isMcpServe(command)) return const [];
    return const [_Format.json];
  }

  bool _isMcpServe(Command<CommandResult>? command) =>
      command?.name == 'serve' && command?.parent is McpCommand;

  bool _hasProtocolPrefix(List<String> arguments, int? prefixLength) {
    if (prefixLength == null) return false;
    try {
      // Validate only through "serve". Errors among its startup arguments
      // must still stay off protocol stdout. Format flags are registered.
      final parsed = argParser.parse(arguments.take(prefixLength));
      final parent = parsed.command;
      return parsed.rest.isEmpty &&
          parent != null &&
          parent.rest.isEmpty &&
          parent.command?.rest.isEmpty == true &&
          _isMcpServe(_registeredCommand(parsed));
    } on ArgParserException {
      return false;
    }
  }

  _Invocation _scan(List<String> arguments) {
    final path = <String>[];
    final parsers = [argParser];
    String? pendingOption;
    String? missingValue;
    _Format? format;
    var conflictingFormats = false;
    var commandPrefix = true;
    int? protocolPrefixLength;
    for (final (index, argument) in arguments.indexed) {
      if (argument == '--') {
        missingValue ??= pendingOption;
        break;
      }
      if (_Format.fromOption(argument) case final requested?) {
        conflictingFormats |= format != null && format != requested;
        format ??= requested;
        missingValue ??= pendingOption;
        pendingOption = null;
        continue;
      }
      if (pendingOption != null) {
        pendingOption = null;
        continue;
      }
      if (argument.startsWith('-')) {
        pendingOption = _optionAwaitingValue(argument, parsers.reversed);
      } else if (commandPrefix) {
        final child = parsers.last.commands[argument];
        if (child == null) {
          // args rejects a later subcommand after an unmatched positional.
          commandPrefix = false;
        } else {
          parsers.add(child);
          path.add(argument);
          if (path.length == 2 && path.first == 'mcp' && argument == 'serve') {
            protocolPrefixLength = index + 1;
          }
        }
      }
    }
    return (
      format: format,
      conflictingFormats: conflictingFormats,
      missingValue: missingValue ?? pendingOption,
      path: path,
      protocolPrefixLength: protocolPrefixLength,
    );
  }
}

bool _specifiedFlag(ArgResults parsed, String name) =>
    (parsed.options.contains(name) && parsed.flag(name)) ||
    (parsed.command != null && _specifiedFlag(parsed.command!, name));

String? _optionAwaitingValue(String argument, Iterable<ArgParser> parsers) {
  if (argument.contains('=') || argument.length < 2) return null;
  final long = argument.startsWith('--');
  if (!long && argument.length != 2) return null;
  final name = argument.substring(long ? 2 : 1);
  for (final parser in parsers) {
    for (final option in parser.options.values) {
      if (long && (option.name == name || option.aliases.contains(name)) ||
          !long && option.abbr == name) {
        return option.isFlag ? null : argument;
      }
    }
  }
  return null;
}

CommandResult _helpResult(String usage, {required bool machine}) =>
    CommandResult.success(
      machine
          ? jsonEncode({'schemaVersion': 1, 'status': 'ok', 'usage': usage})
          : usage,
    );

String _machineResult(CommandResult result, String operation, _Format format) {
  final payload = <String, Object?>{};
  if (result.stdout case final stdout?) {
    try {
      if (jsonDecode(stdout) case Map<String, Object?> document) {
        payload.addAll(document);
      }
    } on FormatException {
      // Legacy rendering must never write a raw record to a machine stream.
    }
  }
  if (result.exitCode == 0 && payload.isNotEmpty && format == _Format.json) {
    return jsonEncode(payload);
  }
  final code = switch (result.exitCode) {
    0 => 'ok',
    64 => 'invalid_invocation',
    130 => 'cancelled',
    _ => 'operation_failed',
  };
  final remedy = switch (result.exitCode) {
    64 => 'Run vf help for the accepted arguments and options.',
    130 => 'Run the command again when ready.',
    _ => 'Correct the reported issue and run the command again.',
  };
  final previousError = payload['error'];
  final message =
      result.stderr ??
      (previousError is Map ? previousError['message'] : null) ??
      payload['message'] ??
      (result.exitCode == 130
          ? 'The operation was cancelled.'
          : 'The command could not complete.');
  return jsonEncode({
    ...payload,
    'schemaVersion': 1,
    if (format == _Format.jsonl) 'type': 'result',
    'operation': operation,
    'status':
        payload['status'] ??
        switch (result.exitCode) {
          0 => 'ok',
          130 => 'cancelled',
          _ => 'error',
        },
    if (result.exitCode != 0) ...{
      'message': message,
      'error': {
        'code': code,
        'message': message,
        'remedy': remedy,
        if (previousError is Map<String, Object?>) ...previousError,
      },
    },
  });
}
