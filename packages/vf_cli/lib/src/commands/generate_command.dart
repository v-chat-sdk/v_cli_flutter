import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../../generator.dart';
import '../command_context.dart';
import '../command_result.dart';
import '../project/feature_scaffold.dart';
import '../project/generated_file_transaction.dart';
import '../project/generation_plan.dart';
import 'plan_command.dart';

part 'generate_feature_command.dart';

enum _InputCancellation { endOfInput, interrupted }

/// Groups additive project generators under `vf generate`.
final class GenerateCommand extends Command<CommandResult> {
  static const useMutuallyExclusiveOptions = [
    ['interactive', 'non-interactive'],
  ];

  GenerateCommand(this.context) : _descriptor = null, _installed = false {
    for (final descriptor in officialRecipeCatalog.values) {
      addSubcommand(GenerateCommand._action(context, descriptor: descriptor));
    }
    addSubcommand(GenerateCommand._action(context, installed: true));
  }

  GenerateCommand._action(
    this.context, {
    OfficialRecipeDescriptor? descriptor,
    bool installed = false,
  }) : _descriptor = descriptor,
       _installed = installed {
    argParser
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Preview without writing files.',
      )
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
    descriptor?.register(argParser);
    if (installed) {
      argParser
        ..addOption('project', help: 'Select a generated VF project directory.')
        ..addMultiOption(
          'input',
          splitCommas: false,
          help: 'Set a declared generator input using key=value.',
        )
        ..addFlag(
          'interactive',
          negatable: false,
          help: 'Prompt in a terminal for missing declared generator inputs.',
        )
        ..addFlag(
          'non-interactive',
          negatable: false,
          help: 'Use supplied --input values and defaults without prompting.',
        );
    }
  }

  final CommandContext context;
  final OfficialRecipeDescriptor? _descriptor;
  final bool _installed;

  OfficialRecipeDescriptor? get recipeDescriptor => _descriptor;

  List<List<String>> get mutuallyExclusiveOptions =>
      _installed ? useMutuallyExclusiveOptions : const [];

  @override
  String get name => _descriptor?.command ?? (_installed ? 'use' : 'generate');

  @override
  String get description =>
      _descriptor?.description ??
      (_installed
          ? 'Preview an installed inert generator.'
          : 'Generate files with the official or an installed recipe.');

  @override
  String get invocation =>
      _descriptor?.invocation ??
      (_installed
          ? 'vf generate use <id> [--input <key=value>] [--project <dir>] [--interactive|--non-interactive] --dry-run [--json]'
          : 'vf generate <command>');

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final descriptor = _descriptor;
    final dryRun = args.flag('dry-run');
    final json =
        context.machineOutput ||
        args.flag('json') ||
        _globalMachineOutput(globalResults);
    if (args.rest.length > 1 ||
        (args.rest.isEmpty && descriptor?.optionalPositional != true)) {
      return generationFailure(
        'Supply ${descriptor?.optionalPositional == true ? 'at most' : 'exactly'} one argument. Usage: $invocation',
        json: json,
        exitCode: 64,
      );
    }
    final requestedInteractive = _installed && args.flag('interactive');
    final requestedNonInteractive = _installed && args.flag('non-interactive');
    if (requestedInteractive && requestedNonInteractive) {
      return generationFailure(
        'Pass either --interactive or --non-interactive.',
        json: json,
        exitCode: 64,
      );
    }
    if (json && requestedInteractive) {
      return generationFailure(
        'Supply typed --input values in machine mode.',
        json: json,
        exitCode: 64,
      );
    }
    if (_installed && !dryRun) {
      return generationFailure(
        'Preview the installed generator with --dry-run --json and apply it with vf plan apply after review.',
        json: json,
        exitCode: 64,
      );
    }
    final root = _installed
        ? resolveProjectDirectory(
            context.workingDirectory,
            args.option('project'),
          )
        : Directory(context.workingDirectory);
    try {
      final tokens = descriptor?.tokens(args);
      if (descriptor?.command == 'feature' &&
          tokens!.length == 1 &&
          !hasVfGenerationMarkers(root)) {
        return await _runLegacyFeature(
          root,
          args.rest.single,
          invocation: invocation,
          dryRun: dryRun,
          json: json,
        );
      }
      if (!dryRun) {
        final pending = await pendingGenerationFailure(root, json: json);
        if (pending != null) return pending;
      }
      final GenerationPlan plan;
      if (_installed) {
        final inputs = _parseInputs(args.multiOption('input'));
        if (requestedInteractive) {
          final collected = await _collectInteractiveInputs(
            root,
            args.rest.single,
            inputs,
            json: json,
          );
          if (collected.failure != null) return collected.failure!;
        }
        plan = GenerationPlan.installed(root, args.rest.single, inputs);
      } else {
        plan = GenerationPlan.official(root, descriptor!.id, tokens!);
      }
      if (dryRun) {
        return CommandResult.success(
          json ? jsonEncode(plan.toJson()) : plan.describe(),
        );
      }
      if (plan.requiresReview) {
        return generationFailure(
          'Save the preview with --dry-run --json and apply it with vf plan apply after review.',
          json: json,
          exitCode: 64,
        );
      }
      return await commitGenerationPlan(plan, json: json);
    } on _InputCancellation catch (cancellation) {
      final message = switch (cancellation) {
        _InputCancellation.endOfInput =>
          'Generator preview cancelled at end of input (EOF).',
        _InputCancellation.interrupted =>
          'Generator preview cancelled by Ctrl-C.',
      };
      return generationFailure(message, json: json, exitCode: 130);
    } on FormatException catch (error) {
      return generationFailure(error.message, json: json);
    } on FileSystemException catch (error) {
      return generationFailure(error.toString(), json: json);
    }
  }

  Future<({CommandResult? failure})> _collectInteractiveInputs(
    Directory root,
    String id,
    Map<String, String> inputs, {
    required bool json,
  }) async {
    final reader = context.readTerminalLine;
    if (reader == null) {
      return (
        failure: generationFailure(
          'Interactive input collection requires a terminal. Supply inputs with --input key=value.',
          json: json,
          exitCode: 64,
        ),
      );
    }
    final recipe = readInstalledGenerator(root, id);
    for (final MapEntry(:key, :value) in inputs.entries) {
      final declaration = recipe.inputs[key];
      if (declaration == null) {
        throw FormatException(
          'Unknown input "$key" for generator "${recipe.id}".',
        );
      }
      final issue = _validateTypedInput(key, declaration.kind, value);
      if (issue != null) throw FormatException(issue);
    }
    for (final MapEntry(key: name, value: declaration)
        in recipe.inputs.entries) {
      if (inputs.containsKey(name)) continue;
      final suffix = declaration.defaultValue == null
          ? ''
          : ' [${declaration.defaultValue}]';
      final prompt = '$name (${declaration.kind.name})$suffix';
      while (true) {
        final pending = reader();
        context.writeOut(prompt);
        final answer = await pending;
        if (answer.interrupted) throw _InputCancellation.interrupted;
        final line = answer.line;
        if (line == null) throw _InputCancellation.endOfInput;
        final trimmed = line.trim();
        if (trimmed.isEmpty && declaration.defaultValue != null) break;
        final issue = _validateTypedInput(name, declaration.kind, trimmed);
        if (issue == null) {
          inputs[name] = trimmed;
          break;
        }
        context.writeError(issue);
      }
    }
    return (failure: null);
  }
}

bool _globalMachineOutput(ArgResults? global) =>
    global != null &&
    global.options.any(
      (option) =>
          (option == 'json' || option == 'jsonl') && global.flag(option),
    );

String? _validateTypedInput(
  String name,
  GeneratorInputKind kind,
  String value,
) {
  final valid = switch (kind) {
    GeneratorInputKind.identifier => isGeneratorIdentifier(value),
    GeneratorInputKind.string =>
      value.isNotEmpty &&
          value.length <= 256 &&
          !value.contains(RegExp(r'[\x00-\x1f\x7f]')),
    GeneratorInputKind.boolean => value == 'true' || value == 'false',
    GeneratorInputKind.integer =>
      RegExp(r'^-?(0|[1-9][0-9]*)$').stringMatch(value) == value &&
          int.tryParse(value) != null,
  };
  return valid ? null : 'Expected a ${kind.name} for input "$name".';
}

Map<String, String> _parseInputs(Iterable<String> arguments) {
  final inputs = <String, String>{};
  for (final argument in arguments) {
    final separator = argument.indexOf('=');
    if (separator <= 0) {
      throw const FormatException(
        'Pass generator inputs with --input key=value.',
      );
    }
    final key = argument.substring(0, separator);
    if (inputs.containsKey(key)) {
      throw FormatException('Supply generator input "$key" only once.');
    }
    inputs[key] = argument.substring(separator + 1);
  }
  return inputs;
}
