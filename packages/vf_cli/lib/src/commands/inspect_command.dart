import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_protocol.dart';
import '../inspection/session_reader.dart';
import '../inspection/session_selector.dart';
import '../inspection/session_store.dart';

/// Reads bounded, authorized diagnostic views of a local session.
final class InspectCommand extends Command<CommandResult> {
  InspectCommand(CommandContext context, {SessionReader? reader})
    : _reader = reader ?? diagnosticSessionReader(context) {
    addDiagnosticSelectionOptions(argParser);
    argParser
      ..addFlag('list', negatable: false, help: 'List local session metadata.')
      ..addFlag(
        'overview',
        negatable: false,
        help: 'Read the session overview.',
      )
      ..addFlag('events', negatable: false, help: 'Read a bounded event page.')
      ..addOption(
        'scope',
        help: 'Match the exact event scopeId or snapshot row ownerId.',
      )
      ..addOption('cursor', help: 'Continue with the JSON nextCursor object.')
      ..addOption('after', help: 'Read after this event sequence.')
      ..addOption('limit', help: 'Page size from 1 to 100.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
  }

  final SessionReader _reader;
  @override
  String get name => 'inspect';
  @override
  String get description => 'List sessions or read a diagnostic view.';
  @override
  String get invocation =>
      'vf inspect [<section>] [--list | --overview | --events] [filters] [--json]';

  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = diagnosticJson(args, globalResults);
    try {
      final list = args.flag('list');
      final overview = args.flag('overview');
      final events = args.flag('events');
      if (args.rest.length > 1 ||
          (list ? 1 : 0) + (overview ? 1 : 0) + (events ? 1 : 0) > 1 ||
          (args.rest.isNotEmpty && (list || overview || events))) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Select one section, --list, --overview, or --events.',
        );
      }
      if ((!events && args.option('after') != null) ||
          (args.option('after') != null && args.option('cursor') != null) ||
          (list &&
              (args.option('scope') != null ||
                  args.option('cursor') != null ||
                  args.option('limit') != null))) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Use --after only for events, and do not combine it with --cursor. List does not accept page options.',
        );
      }
      final section = args.rest.isEmpty
          ? null
          : diagnosticSection(args.rest.single);
      final filter = diagnosticFilter(args);
      final scope = args.option('scope');
      final eventFilter = VfDiagnosticEventFilter(scopeId: scope);
      if (!eventFilter.isSafe) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          '--scope requires an exact diagnostic identifier.',
        );
      }
      final snapshotFilter = (namespace: section, ownerId: scope);
      final query = diagnosticQuery(args);
      final cursorJson = args.option('cursor');
      VfDiagnosticCursor? eventCursor;
      VfDiagnosticSnapshotCursor? snapshotCursor;
      if (cursorJson != null) {
        final raw = _parseInspectCursor(cursorJson, events: events);
        try {
          if (events) {
            eventCursor = vfDiagnosticEventCursorFromJson(raw);
            if (eventCursor.filter != eventFilter ||
                !_cursorMatchesSelection(eventCursor.identity, filter)) {
              throw const FormatException('Cursor query mismatch.');
            }
          } else {
            snapshotCursor = vfDiagnosticSnapshotCursorFromJson(raw);
            if (snapshotCursor.filter != snapshotFilter ||
                !_cursorMatchesSelection(snapshotCursor.identity, filter)) {
              throw const FormatException('Cursor query mismatch.');
            }
          }
        } on FormatException {
          throw const InspectionException(
            InspectionErrorCode.invalidArguments,
            'Cursor does not match the selected diagnostic query.',
          );
        }
      }
      if (list) {
        final sessions = filter.sessionId == null
            ? await _reader.listSessions(filter: filter, verifyLive: true)
            : [await _reader.verifySession(filter: filter)];
        if (!json && sessions.isEmpty) {
          return const CommandResult.success('No active VF sessions.');
        }
        return diagnosticResult({
          'version': vfDiagnosticHandshakeVersion,
          'sessions': [
            for (final session in sessions)
              {
                'identity': session.identity.toJson(),
                'target': session.target.name,
              },
          ],
        }, json: json);
      }
      final selected = await selectDiagnosticReader(_reader, filter);
      final cursorIdentity = eventCursor?.identity ?? snapshotCursor?.identity;
      if (cursorIdentity != null && cursorIdentity != selected.identity) {
        throw const InspectionException(
          InspectionErrorCode.staleSession,
          'The cursor does not belong to the selected session.',
        );
      }
      if (events) {
        final cursor =
            eventCursor ??
            (query.after == 0
                ? null
                : (
                    identity: selected.identity,
                    filter: eventFilter,
                    after: query.after,
                  ));
        final page = await selected.reader.readEventPage(
          identity: selected.identity,
          filter: eventFilter,
          cursor: cursor,
          limit: query.limit,
        );
        return diagnosticResult(vfDiagnosticEventPageToJson(page), json: json);
      }
      final page = await selected.reader.readSnapshotPage(
        identity: selected.identity,
        filter: snapshotFilter,
        cursor: snapshotCursor,
        limit: query.limit,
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

Map<String, Object?> _parseInspectCursor(String value, {required bool events}) {
  try {
    if (value.length > 8192 || utf8.encode(value).length > 8192) {
      throw const FormatException('Cursor is too large.');
    }
    final raw = jsonDecode(value);
    final keys = events
        ? const {'identity', 'filter', 'after'}
        : const {'identity', 'filter', 'revision', 'after'};
    if (raw is! Map<String, Object?> ||
        raw.length != keys.length ||
        !raw.keys.every(keys.contains)) {
      throw const FormatException('Invalid cursor shape.');
    }
    return raw;
  } on FormatException {
    throw const InspectionException(
      InspectionErrorCode.invalidArguments,
      '--cursor must be a bounded JSON nextCursor object for this view.',
    );
  }
}

bool _cursorMatchesSelection(VfDiagnosticIdentity id, SessionFilter filter) =>
    (filter.appId == null || filter.appId == id.appId) &&
    (filter.environment == null || filter.environment == id.environment) &&
    (filter.instanceId == null || filter.instanceId == id.instanceId) &&
    (filter.sessionId == null || filter.sessionId == id.sessionId);

SessionReader diagnosticSessionReader(CommandContext context) =>
    SessionReader(store: SessionStore(projectRoot: context.workingDirectory));

void addDiagnosticSelectionOptions(ArgParser parser) {
  parser
    ..addOption('app', help: 'Match the exact logical application ID.')
    ..addOption('env', help: 'Match the exact environment name.')
    ..addOption('instance', help: 'Match the exact running instance ID.')
    ..addOption('session', help: 'Match the exact diagnostic session ID.');
}

final _diagnosticIdentifier = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$');
String? _diagnosticOption(ArgResults args, String key) {
  final value = args.option(key);
  if (value != null && !_diagnosticIdentifier.hasMatch(value)) {
    throw InspectionException(
      InspectionErrorCode.invalidArguments,
      '--$key requires an exact VF identifier.',
    );
  }
  return value;
}

SessionFilter diagnosticFilter(ArgResults args) {
  final app = _diagnosticOption(args, 'app');
  if (app != null && !isValidLogicalAppId(app)) {
    throw const InspectionException(
      InspectionErrorCode.invalidArguments,
      '--app requires a logical application ID.',
    );
  }
  return SessionFilter(
    appId: app,
    environment: _diagnosticOption(args, 'env'),
    instanceId: _diagnosticOption(args, 'instance'),
    sessionId: _diagnosticOption(args, 'session'),
  );
}

String diagnosticSection(String section) {
  try {
    vfDiagnosticSnapshotFilterFromJson({'namespace': section});
    return section;
  } on FormatException {
    throw const InspectionException(
      InspectionErrorCode.invalidArguments,
      'Use an exact diagnostic section namespace.',
    );
  }
}

({int after, int limit}) diagnosticQuery(ArgResults args) {
  final query = parseBoundedEventsQuery(
    after: args.option('after'),
    limit: args.option('limit'),
  );
  if (query.after > 9007199254740991) {
    throw const InspectionException(
      InspectionErrorCode.invalidArguments,
      'The event cursor is out of range.',
    );
  }
  return query;
}

Future<({VfDiagnosticIdentity identity, VfRoleAwareDiagnosticReader reader})>
selectDiagnosticReader(
  SessionReader source,
  SessionFilter filter, {
  SessionClientRole client = SessionClientRole.cli,
}) async {
  final selected = await source.verifySession(filter: filter, client: client);
  final id = selected.identity;
  final exact = SessionFilter(
    appId: id.appId,
    environment: id.environment,
    instanceId: id.instanceId,
    sessionId: id.sessionId,
  );
  return (
    identity: id,
    reader: source.asRoleAwareDiagnosticReader(filter: exact, client: client),
  );
}

bool diagnosticJson(ArgResults args, ArgResults? globals) =>
    args.flag('json') || (globals?.flag('json') ?? false);

CommandResult diagnosticResult(
  Map<String, Object?> value, {
  required bool json,
}) => CommandResult.success(
  (json ? const JsonEncoder() : const JsonEncoder.withIndent('  ')).convert(
    _safeDiagnosticOutput(value),
  ),
);

CommandResult diagnosticFailure(
  InspectionException error, {
  required bool json,
}) {
  final message = switch (error.code.wireCode) {
    'invalid_arguments' =>
      'Invalid diagnostic command arguments. Check command help.',
    'session_not_found' => 'No session matched the selection.',
    'ambiguous_session' =>
      'Multiple sessions matched. Specify an exact session.',
    'stale_session' => 'The selected session expired or changed.',
    'timeout' => 'The selected session did not respond in time.',
    'mcp_denied' ||
    'authorization_denied' ||
    'role_denied' ||
    'client_denied' ||
    'unauthorized' => 'The selected session denied this client.',
    'insecure_permissions' ||
    'symlink_rejected' => 'Private diagnostic storage could not be verified.',
    _ => 'The diagnostic operation could not be completed.',
  };
  return CommandResult(
    exitCode: error.code == InspectionErrorCode.invalidArguments ? 64 : 1,
    stdout: json
        ? jsonEncode({
            'version': vfDiagnosticHandshakeVersion,
            'error': {'code': error.code.wireCode, 'message': message},
          })
        : null,
    stderr: json ? null : message,
  );
}

const _privateDiagnosticKeys = {
  'endpoint',
  'debugendpoint',
  'vmserviceuri',
  'serviceuri',
  'token',
  'authtoken',
  'privateauthtoken',
};
Object? _safeDiagnosticOutput(Object? value, [int depth = 0]) {
  if (depth > 32) return '[TRUNCATED]';
  return switch (value) {
    String text => sanitizeInspectionText(text),
    List<Object?> list => [
      for (final item in list) _safeDiagnosticOutput(item, depth + 1),
    ],
    Map<Object?, Object?> map => {
      for (final MapEntry(:key, value: entry) in map.entries)
        if (key is String &&
            !_privateDiagnosticKeys.contains(key.toLowerCase()) &&
            key == sanitizeInspectionText(key))
          key: _safeDiagnosticOutput(entry, depth + 1),
    },
    _ => value,
  };
}
