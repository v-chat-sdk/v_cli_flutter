import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_reader.dart';
import 'inspect_command.dart';

/// Returns one bounded, identity-bound snapshot page.
final class ReportCommand extends Command<CommandResult> {
  ReportCommand(CommandContext context, {SessionReader? reader})
    : _reader = reader ?? diagnosticSessionReader(context) {
    addDiagnosticSelectionOptions(argParser);
    argParser
      ..addOption('section', help: 'Select one exact diagnostic namespace.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
  }
  final SessionReader _reader;
  @override
  String get name => 'report';
  @override
  String get description => 'Report a bounded observed snapshot.';
  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = diagnosticJson(args, globalResults);
    try {
      if (args.rest.isNotEmpty) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Use named options for report.',
        );
      }
      final sectionOption = args.option('section');
      final section = sectionOption == null
          ? null
          : diagnosticSection(sectionOption);
      final selected = await selectDiagnosticReader(
        _reader,
        diagnosticFilter(args),
      );
      final page = await selected.reader.readSnapshotPage(
        identity: selected.identity,
        filter: (namespace: section, ownerId: null),
      );
      return diagnosticResult({
        ...vfDiagnosticSnapshotPageToJson(page),
        if (section != null && page.sections.isEmpty)
          'sectionObservation': 'not_observed',
      }, json: json);
    } on InspectionException catch (error) {
      return diagnosticFailure(error, json: json);
    } on FileSystemException {
      return diagnosticFailure(
        const InspectionException(
          InspectionErrorCode.transportFailed,
          'Could not read the local session registry.',
        ),
        json: json,
      );
    }
  }
}
