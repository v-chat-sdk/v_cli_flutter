import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_reader.dart';
import 'inspect_command.dart';

/// Reads a bounded page for one observed operation correlation ID.
final class TraceCommand extends Command<CommandResult> {
  TraceCommand(CommandContext context, {SessionReader? reader})
    : _reader = reader ?? diagnosticSessionReader(context) {
    addDiagnosticSelectionOptions(argParser);
    argParser
      ..addOption('after', help: 'Read after this event sequence.')
      ..addOption('limit', help: 'Page size from 1 to 100.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
  }
  final SessionReader _reader;
  @override
  String get name => 'trace';
  @override
  String get description => 'Read observed events for an operation.';
  @override
  String get invocation =>
      'vf trace <operation-id> --session <id> [--after <seq>] [--limit <n>] [--json]';
  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = diagnosticJson(args, globalResults);
    try {
      if (args.rest.length != 1 ||
          !isVfDiagnosticId(args.rest.single) ||
          args.option('session') == null) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Supply an operation ID and exact --session.',
        );
      }
      final query = diagnosticQuery(args);
      final selected = await selectDiagnosticReader(
        _reader,
        diagnosticFilter(args),
      );
      // Operation IDs may be recorded as event data, while traceId is an
      // envelope field. Scan a bounded unfiltered page and report only exact
      // observed links; the reader's continuation still describes the scan.
      const filter = VfDiagnosticEventFilter();
      final cursor = query.after == 0
          ? null
          : (identity: selected.identity, filter: filter, after: query.after);
      final page = await selected.reader.readEventPage(
        identity: selected.identity,
        filter: filter,
        cursor: cursor,
        limit: query.limit,
      );
      final operationId = args.rest.single;
      final matches = page.events
          .where(
            (event) =>
                event.traceId == operationId ||
                event.data['operationId'] == operationId ||
                event.data['parentOperationId'] == operationId,
          )
          .toList(growable: false);
      return diagnosticResult({
        ...vfDiagnosticEventPageToJson(page),
        'events': [for (final event in matches) event.toJson()],
        'operationId': operationId,
        'scannedCount': page.events.length,
        'observation': matches.isEmpty
            ? 'no_matching_events_observed'
            : 'matching_events_observed',
        'coverage':
            page.status != VfDiagnosticPageStatus.current ||
                page.gap != null ||
                page.nextCursor != null ||
                page.oversized ||
                page.droppedCount > 0
            ? 'incomplete'
            : 'bounded_page',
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
