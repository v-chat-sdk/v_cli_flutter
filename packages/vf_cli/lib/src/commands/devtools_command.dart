import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_protocol.dart';
import '../inspection/session_reader.dart';
import '../inspection/session_summary.dart';
import 'inspect_command.dart';

const _devtoolsInstructions =
    "Open Flutter DevTools from your IDE for the selected running application, "
    "then open the VF extension using the IDE's authorized connection.";

/// Opens only the selected target, without returning its private endpoint.
typedef PrivateDevtoolsLauncher = Future<void> Function(
  Uri endpoint,
  SessionSummary session,
);

/// Selects an authorized target for the DevTools extension.
final class DevtoolsCommand extends Command<CommandResult> {
  DevtoolsCommand(
    CommandContext context, {
    SessionReader? reader,
    this._launcher,
  }) : _reader = reader ?? diagnosticSessionReader(context) {
    addDiagnosticSelectionOptions(argParser);
    argParser
      ..addFlag(
        'open',
        negatable: false,
        help: 'Open with a supported private launcher.',
      )
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
  }
  final SessionReader _reader;
  final PrivateDevtoolsLauncher? _launcher;
  @override
  String get name => 'devtools';
  @override
  String get description => 'Select an authorized session for DevTools.';
  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = diagnosticJson(args, globalResults);
    try {
      if (args.rest.isNotEmpty) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Use named options for devtools.',
        );
      }
      final filter = diagnosticFilter(args);
      if (args.flag('open')) {
        final opened = await _reader
            .withDevtoolsEndpoint<
              ({String status, VfDiagnosticIdentity identity})
            >(
              filter: filter,
              launch: (endpoint, session) async {
                final launcher = _launcher;
                if (launcher == null) {
                  return (
                    status: 'launcher_unavailable',
                    identity: session.identity,
                  );
                }
                try {
                  await launcher(endpoint, session);
                  return (status: 'opened', identity: session.identity);
                } on Object {
                  return (
                    status: 'launcher_failed',
                    identity: session.identity,
                  );
                }
              },
            );
        if (opened.status != 'opened') {
          final message = opened.status == 'launcher_unavailable'
              ? 'No supported private DevTools launcher is available.'
              : 'The private DevTools launcher failed.';
          final result = diagnosticResult({
            'version': vfDiagnosticHandshakeVersion,
            'identity': opened.identity.toJson(),
            'error': {
              'code': opened.status,
              'message': message,
              if (opened.status == 'launcher_unavailable')
                'remedy': _devtoolsInstructions,
            },
          }, json: json);
          return CommandResult(
            exitCode: 1,
            stdout: json ? result.stdout : null,
            stderr: json
                ? null
                : opened.status == 'launcher_unavailable'
                ? '$message $_devtoolsInstructions'
                : message,
          );
        }
        return diagnosticResult({
          'version': vfDiagnosticHandshakeVersion,
          'identity': opened.identity.toJson(),
          'status': 'opened',
        }, json: json);
      }
      final selected = await selectDiagnosticReader(
        _reader,
        filter,
        client: SessionClientRole.devtools,
      );
      final page = await selected.reader.readSnapshotPage(
        identity: selected.identity,
        limit: 1,
      );
      return diagnosticResult({
        'version': vfDiagnosticHandshakeVersion,
        'identity': page.identity.toJson(),
        'status': page.status.name,
        'instructions': _devtoolsInstructions,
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
    } on Object {
      final result = diagnosticResult({
        'version': vfDiagnosticHandshakeVersion,
        'error': {
          'code': 'launcher_failed',
          'message': 'The private DevTools launcher failed.',
        },
      }, json: json);
      return CommandResult(
        exitCode: 1,
        stdout: json ? result.stdout : null,
        stderr: json ? null : 'The private DevTools launcher failed.',
      );
    }
  }
}
