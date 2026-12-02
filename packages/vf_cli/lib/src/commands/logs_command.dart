import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/jsonl_capture.dart';
import '../inspection/session_selector.dart';
import 'inspect_command.dart';

/// Reads the protected retained capture selected by exact identity.
final class LogsCommand extends Command<CommandResult> {
  LogsCommand(
    this._context, {
    this._pollInterval = const Duration(seconds: 1),
  }) {
    addDiagnosticSelectionOptions(argParser);
    argParser
      ..addOption('after', help: 'Read after this event sequence.')
      ..addOption('limit', help: 'Page size from 1 to 100.')
      ..addFlag(
        'follow',
        negatable: false,
        help: 'Follow the selected capture.',
      )
      ..addFlag('json', negatable: false, help: 'Print one finite JSON result.')
      ..addFlag('jsonl', negatable: false, help: 'Print streaming JSON Lines.')
      ..addFlag(
        'event-jsonl',
        negatable: false,
        help:
            'Write individual events for --session to stdout. Add --follow '
            'for a live capture. Cannot be combined with --json or --jsonl.',
      );
  }
  final CommandContext _context;
  final Duration _pollInterval;
  @override
  String get name => 'logs';
  @override
  String get description => 'Read a retained diagnostic capture.';
  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = diagnosticJson(args, globalResults);
    final jsonl = args.flag('jsonl') || (globalResults?.flag('jsonl') ?? false);
    final export = args.flag('event-jsonl');
    final follow = args.flag('follow');
    final interruptions = StreamController<void>.broadcast(sync: true);
    var interrupted = false;
    StreamSubscription<ProcessSignal>? signals;
    try {
      if (args.rest.isNotEmpty ||
          (follow && json) ||
          (!follow && jsonl) ||
          (json && jsonl) ||
          (export && (json || jsonl))) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Use --json for a finite read or --follow --jsonl for a stream.',
        );
      }
      final filter = diagnosticFilter(args);
      if (export && filter.sessionId == null) {
        return const CommandResult.usageError(
          'Event export requires --session <id>.',
        );
      }
      final query = diagnosticQuery(args);
      if (follow) {
        signals = ProcessSignal.sigint.watch().listen((_) {
          if (!interrupted) {
            interrupted = true;
            interruptions.add(null);
          }
        });
      }
      ({SessionManifest manifest, VfDiagnosticEventPage page})? initial;
      final List<SessionManifest> matches;
      if (filter.sessionId case final sessionId?) {
        initial = await _cancelRead(
          readRetainedCapture(
            projectRoot: _context.workingDirectory,
            sessionId: sessionId,
            after: query.after,
            limit: query.limit,
          ),
          interruptions.stream,
        );
        if (initial == null || interrupted) return _followCancelled;
        matches = _matches(filter, initial.manifest) ? [initial.manifest] : [];
      } else {
        final captures = await _cancelRead(
          listRetainedCaptures(projectRoot: _context.workingDirectory),
          interruptions.stream,
        );
        if (captures == null || interrupted) return _followCancelled;
        matches = captures.where((m) => _matches(filter, m)).toList();
      }
      if (matches.isEmpty) {
        throw const InspectionException(
          InspectionErrorCode.sessionNotFound,
          'No retained capture matched the selection.',
        );
      }
      if (matches.length != 1) {
        throw const InspectionException(
          InspectionErrorCode.ambiguousSession,
          'Multiple retained captures matched; specify --session.',
        );
      }
      final id = matches.single.identity.sessionId;
      final selectedIdentity = jsonEncode(matches.single.identity.toJson());
      var after = query.after;
      String? lastState;
      var incomplete = false;
      while (true) {
        if (interrupted) return _followCancelled;
        final read =
            initial ??
            await _cancelRead(
              readRetainedCapture(
                projectRoot: _context.workingDirectory,
                sessionId: id,
                after: after,
                limit: query.limit,
              ),
              interruptions.stream,
            );
        initial = null;
        if (read == null || interrupted) return _followCancelled;
        final page = read.page;
        if (jsonEncode(read.manifest.identity.toJson()) != selectedIdentity ||
            jsonEncode(page.identity.toJson()) != selectedIdentity) {
          throw const InspectionException(
            InspectionErrorCode.staleSession,
            'The retained capture identity changed.',
          );
        }
        final state = read.manifest.state.name;
        final incompletePage =
            page.status != VfDiagnosticPageStatus.current ||
            page.gap != null ||
            page.droppedCount > 0 ||
            page.oversized;
        incomplete = incomplete || incompletePage;
        if (export) {
          if (incompletePage || state == 'interrupted') {
            return const CommandResult.failure(
              'Event export stopped because the capture is incomplete.',
            );
          }
          if (!follow && state != 'closed') {
            return const CommandResult.failure(
              'Event export requires a closed capture. Add --follow to stream it.',
            );
          }
          for (final event in page.events) {
            _context.writeOut(jsonEncode(event.toJson()));
          }
        } else if (!follow) {
          return diagnosticResult({
            ...vfDiagnosticEventPageToJson(page),
            'captureState': state,
          }, json: json);
        } else if (lastState != state ||
            page.events.isNotEmpty ||
            page.status != VfDiagnosticPageStatus.current) {
          _context.writeOut(
            diagnosticResult({
              if (jsonl) ...{
                'schemaVersion': 1,
                'type': 'event',
                'operation': 'logs',
                'event': 'page',
              },
              ...vfDiagnosticEventPageToJson(page),
              'captureState': state,
            }, json: jsonl).stdout!,
          );
        }
        lastState = state;
        if (page.status == VfDiagnosticPageStatus.staleCursor ||
            page.oversized) {
          final code = page.oversized ? 'oversized_record' : 'stale_cursor';
          final message = page.oversized
              ? 'The next capture record exceeds the output bound.'
              : 'The capture cursor is no longer available.';
          final result = diagnosticResult({
            'error': {'code': code, 'message': message},
          }, json: jsonl);
          return CommandResult(
            exitCode: 1,
            stdout: jsonl ? result.stdout : null,
            stderr: jsonl ? null : message,
          );
        }
        final next =
            page.nextCursor?.after ??
            (page.events.isEmpty ? after : page.events.last.sequence);
        if (next < after ||
            (next == after &&
                (page.events.isNotEmpty ||
                    page.status == VfDiagnosticPageStatus.retentionGap))) {
          return diagnosticFailure(
            const InspectionException(
              InspectionErrorCode.protocolError,
              'Capture has a gap without a usable continuation.',
            ),
            json: jsonl,
          );
        }
        final progressed = next > after;
        after = next;
        if ((state == 'closed' || state == 'interrupted') &&
            (page.nextCursor == null || !progressed)) {
          if (export) return const CommandResult(exitCode: 0);
          return diagnosticResult({
            'captureState': state,
            'identity': page.identity.toJson(),
            'after': after,
            'complete': state == 'closed' && !incomplete,
          }, json: jsonl);
        }
        if (page.nextCursor == null || !progressed) {
          if (interrupted) return _followCancelled;
          await _waitForPoll(_pollInterval, interruptions.stream);
        }
      }
    } on InspectionException catch (error) {
      if (interrupted) return _followCancelled;
      return diagnosticFailure(error, json: json || jsonl);
    } on FileSystemException {
      if (interrupted) return _followCancelled;
      return diagnosticFailure(
        const InspectionException(
          InspectionErrorCode.transportFailed,
          'Could not read the retained capture.',
        ),
        json: json || jsonl,
      );
    } finally {
      await signals?.cancel();
      await interruptions.close();
    }
  }
}

const _followCancelled = CommandResult(
  exitCode: 130,
  stderr: 'Log follow cancelled.',
);

Future<T?> _cancelRead<T extends Object>(
  Future<T> read,
  Stream<void> interruptions,
) async {
  final result = Completer<T?>();
  final subscription = interruptions.listen((_) {
    if (!result.isCompleted) result.complete(null);
  });
  unawaited(
    read.then<void>(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    ),
  );
  try {
    return await result.future;
  } finally {
    await subscription.cancel();
  }
}

Future<void> _waitForPoll(Duration interval, Stream<void> interruptions) async {
  final elapsed = Completer<void>();
  final subscription = interruptions.listen((_) {
    if (!elapsed.isCompleted) elapsed.complete();
  });
  final timer = Timer(interval, () {
    if (!elapsed.isCompleted) elapsed.complete();
  });
  try {
    await elapsed.future;
  } finally {
    timer.cancel();
    await subscription.cancel();
  }
}

bool _matches(SessionFilter filter, SessionManifest manifest) {
  final id = manifest.identity;
  return (filter.appId == null || filter.appId == id.appId) &&
      (filter.environment == null || filter.environment == id.environment) &&
      (filter.instanceId == null || filter.instanceId == id.instanceId) &&
      (filter.sessionId == null || filter.sessionId == id.sessionId);
}
