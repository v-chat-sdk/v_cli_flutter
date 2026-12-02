import 'dart:convert';

import 'package:args/command_runner.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../flutter/toolchain_probe.dart';
import '../project/project_creation_options.dart';
import 'plan_command.dart';

final class DoctorCommand extends Command<CommandResult> {
  DoctorCommand(this.context) {
    argParser
      ..addMultiOption(
        'target',
        allowed: ProjectCreationOptions.acceptedPlatforms,
        help: 'Check tools for the selected Flutter targets. Repeat to add targets.',
      )
      ..addOption('flutter', help: 'Select the installed Flutter executable.')
      ..addOption('project', help: 'Check the supplied project directory.')
      ..addFlag('json', negatable: false, help: 'Print a structured report.');
  }

  final CommandContext context;

  @override
  String get name => 'doctor';

  @override
  String get description => 'Check Dart, Flutter, and the selected target.';

  @override
  Future<CommandResult> run() async {
    final arguments = argResults!;
    final json =
        context.machineOutput ||
        arguments.flag('json') ||
        (globalResults?.flag('json') ?? false);
    final List<ToolchainCheck> checks;
    try {
      checks = await ToolchainProbe(context).inspect(
        project: arguments.option('project'),
        targets: arguments.multiOption('target'),
        flutter: arguments.option('flutter'),
      );
    } on FormatException catch (error) {
      return generationFailure(error.message, json: json, exitCode: 64);
    }
    final passed = checks.every((check) => check.passed);
    final output = json
        ? jsonEncode({
            'schemaVersion': 1,
            'status': passed ? 'pass' : 'fail',
            'checks': [
              for (final check in checks)
                {
                  'id': check.id,
                  'status': check.passed ? 'pass' : 'fail',
                  'message': check.message,
                },
            ],
          })
        : checks
              .map(
                (check) => '${check.passed ? 'OK' : 'FAIL'} ${check.message}',
              )
              .join('\n');
    return CommandResult(exitCode: passed ? 0 : 1, stdout: output);
  }
}
