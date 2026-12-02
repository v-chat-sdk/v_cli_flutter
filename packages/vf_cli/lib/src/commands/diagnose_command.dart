import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_contracts/vf_contracts.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_reader.dart';
import 'inspect_command.dart';

/// Reports only ownership and health fields actually supplied by a reader.
final class DiagnoseCommand extends Command<CommandResult> {
  DiagnoseCommand(CommandContext context, {SessionReader? reader})
    : _reader = reader ?? diagnosticSessionReader(context) {
    addDiagnosticSelectionOptions(argParser);
    argParser
      ..addOption('section', help: 'Select one exact diagnostic namespace.')
      ..addFlag('json', negatable: false, help: 'Print one JSON result.');
  }
  final SessionReader _reader;
  @override
  String get name => 'diagnose';
  @override
  String get description => 'Show observed diagnostic health and ownership.';
  @override
  Future<CommandResult> run() async {
    final args = argResults!;
    final json = diagnosticJson(args, globalResults);
    try {
      if (args.rest.isNotEmpty) {
        throw const InspectionException(
          InspectionErrorCode.invalidArguments,
          'Use named options for diagnose.',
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
      final sample =
          section == null ||
              section == 'vf.dependencies' ||
              section == 'vf.sync' ||
              section == 'vf.router'
          ? await selected.reader.readEventPage(
              identity: selected.identity,
              limit: 50,
            )
          : null;
      final findings = [
        ..._observedFindings(page),
        if (sample != null) ..._observedEventFindings(sample, section),
      ];
      final heuristics = _closingScopes(page);
      return diagnosticResult({
        ...vfDiagnosticSnapshotPageToJson(page),
        if (section != null && page.sections.isEmpty)
          'sectionObservation': 'not_observed',
        'interpretation': 'observed_fields_only',
        'findings': findings,
        'heuristics': heuristics,
        if (sample != null)
          'eventCoverage': {
            'count': sample.events.length,
            'status': sample.status.name,
            'continued': sample.nextCursor != null,
            'oversized': sample.oversized,
          },
        'findingsStatus': findings.isEmpty ? 'none_observed' : 'observed',
        'findingsCoverage':
            page.status != VfDiagnosticPageStatus.current ||
                page.nextCursor != null ||
                page.oversized ||
                page.sections.any((row) => row.truncated) ||
                (sample != null &&
                    (sample.status != VfDiagnosticPageStatus.current ||
                        sample.nextCursor != null ||
                        sample.oversized))
            ? 'incomplete'
            : 'observed_page',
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

List<Map<String, Object?>> _observedEventFindings(
  VfDiagnosticEventPage page,
  String? section,
) {
  final rows = <Map<String, Object?>>[];
  final seen = <(String, String?)>{};
  for (final event in page.events.reversed) {
    final mapping = switch ((
      event.category,
      event.operation,
      event.data['state'],
    )) {
      ('runtime', 'registration_missing', _) => (
        namespace: 'vf.dependencies',
        reason: 'registration_missing',
        remedy: 'register_a_visible_binding',
        evidence: 'event.operation',
      ),
      ('sync', 'journal_progress', 'conflict' || 'uncertainDelivery') => (
        namespace: 'vf.sync',
        reason: event.data['state'] as String,
        remedy: 'reconcile_the_authoritative_base',
        evidence: 'event.data.state',
      ),
      ('navigation', 'route_cleanup_failed', _) => (
        namespace: 'vf.router',
        reason: 'route_cleanup_failed',
        remedy: 'inspect_owned_disposers',
        evidence: 'event.operation',
      ),
      ('navigation', 'route_detach_pending', _) => (
        namespace: 'vf.router',
        reason: 'route_detach_pending',
        remedy: 'observe_the_owner_after_visual_detach',
        evidence: 'event.operation',
      ),
      _ => null,
    };
    if (mapping == null ||
        (section != null && section != mapping.namespace) ||
        !seen.add((mapping.reason, event.scopeId))) {
      continue;
    }
    rows.add({
      'namespace': mapping.namespace,
      'ownerId': ?event.scopeId,
      'reason': mapping.reason,
      'remedy': mapping.remedy,
      'evidence': mapping.evidence,
      'sequence': event.sequence,
    });
  }
  return rows;
}

List<Map<String, Object?>> _closingScopes(VfDiagnosticSnapshotPage page) => [
  for (final section in page.sections)
    if (section.namespace == 'vf.scopes' && section.data['items'] is List)
      for (final item in section.data['items'] as List)
        if (item
            case {
              'state': 'closing',
              'scopeId': final String scopeId,
              'activeResourceCount': final int active,
              'pendingCreations': final int pending,
            }
            when active > 0 || pending > 0)
          {
            'namespace': 'vf.scopes',
            'ownerId': scopeId,
            'reason': 'scope_cleanup_in_progress',
            'remedy': 'observe_the_owner_after_cleanup',
            'evidence': 'section.data.items',
            'activeResourceCount': active,
            'pendingCreations': pending,
          },
];

List<Map<String, Object?>> _observedFindings(VfDiagnosticSnapshotPage page) {
  final findings = <Map<String, Object?>>[];
  for (final section in page.sections) {
    final observation = switch ((
      section.status,
      section.reason,
      section.data['reason'],
    )) {
      (VfDiagnosticSectionStatus.unavailable, 'inspector_timeout', _) => (
        reason: 'inspector_timeout',
        remedy: 'retry_inspection',
        evidence: 'section.reason',
      ),
      (VfDiagnosticSectionStatus.populated, _, 'auth_revalidation_required') =>
        (
          reason: 'auth_revalidation_required',
          remedy: 'revalidate_authentication',
          evidence: 'section.data.reason',
        ),
      _ => null,
    };
    if (observation == null) continue;
    findings.add({
      'namespace': section.namespace,
      'ownerId': section.ownerId,
      'reason': observation.reason,
      'remedy': observation.remedy,
      'evidence': observation.evidence,
      if (section.truncated) 'truncated': true,
    });
  }
  return findings;
}
