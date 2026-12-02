import 'package:vf_contracts/vf_contracts.dart';

import 'inspection_error.dart';
import 'inspection_protocol.dart';
import 'session_handshake.dart';
import 'session_target.dart';

/// Visible connection and session lifecycle states in the DevTools UI.
enum VfInspectionStatus {
  disconnected,
  unavailable,
  awaitingTarget,
  loading,
  connected,
  stale,
  error,
  demo,
}

/// Immutable UI snapshot for [VfInspectionController].
final class VfInspectionState {
  VfInspectionState({
    this.status = VfInspectionStatus.disconnected,
    this.isHostConnected = false,
    this.hasVfExtension = false,
    this.isDemoMode = false,
    this.isBusy = false,
    this.target,
    this.handshake,
    this.snapshot,
    List<VfDiagnosticEvent> events = const <VfDiagnosticEvent>[],
    this.cursorStatus,
    this.retentionGap,
    this.eventOversized = false,
    this.nextSequence,
    this.eventsDroppedLocally = 0,
    this.errorCode,
    this.errorMessage,
    this.selectedNamespace,
    this.eventCategoryFilter,
    this.eventSeverityFilter,
    this.eventSearchQuery = '',
  }) : events = List<VfDiagnosticEvent>.unmodifiable(events);

  static const Object _unset = Object();

  final VfInspectionStatus status;
  final bool isHostConnected;
  final bool hasVfExtension;
  final bool isDemoMode;
  final bool isBusy;
  final VfSessionTarget? target;
  final VfSessionHandshake? handshake;
  final VfDiagnosticSnapshot? snapshot;
  final List<VfDiagnosticEvent> events;
  final VfCursorStatus? cursorStatus;
  final VfDiagnosticGap? retentionGap;
  final bool eventOversized;
  final int? nextSequence;
  final int eventsDroppedLocally;
  final VfDevtoolsErrorCode? errorCode;
  final String? errorMessage;
  final String? selectedNamespace;
  final String? eventCategoryFilter;
  final String? eventSeverityFilter;
  final String eventSearchQuery;

  List<String> get sortedNamespaces {
    final sections = snapshot?.sections;
    if (sections == null || sections.isEmpty) {
      return const <String>[];
    }
    return sortSnapshotNamespaces(sections.keys);
  }

  List<String> get availableEventCategories {
    final categories = <String>{for (final event in events) event.category};
    final list = categories.toList(growable: false)..sort();
    return list;
  }

  List<String> get availableEventSeverities {
    final severities = <String>{for (final event in events) event.severity};
    final list = severities.toList(growable: false)..sort();
    return list;
  }

  List<VfDiagnosticEvent> get filteredEvents {
    final query = eventSearchQuery.trim().toLowerCase();
    return events
        .where((event) {
          if (eventCategoryFilter != null &&
              event.category != eventCategoryFilter) {
            return false;
          }
          if (eventSeverityFilter != null &&
              event.severity != eventSeverityFilter) {
            return false;
          }
          if (query.isEmpty) return true;
          return event.category.toLowerCase().contains(query) ||
              event.operation.toLowerCase().contains(query) ||
              event.severity.toLowerCase().contains(query) ||
              (event.scopeId?.toLowerCase().contains(query) ?? false) ||
              (event.moduleId?.toLowerCase().contains(query) ?? false) ||
              (event.traceId?.toLowerCase().contains(query) ?? false);
        })
        .toList(growable: false);
  }

  VfInspectionState copyWith({
    VfInspectionStatus? status,
    bool? isHostConnected,
    bool? hasVfExtension,
    bool? isDemoMode,
    bool? isBusy,
    Object? target = _unset,
    Object? handshake = _unset,
    Object? snapshot = _unset,
    List<VfDiagnosticEvent>? events,
    Object? cursorStatus = _unset,
    Object? retentionGap = _unset,
    bool? eventOversized,
    Object? nextSequence = _unset,
    int? eventsDroppedLocally,
    Object? errorCode = _unset,
    Object? errorMessage = _unset,
    Object? selectedNamespace = _unset,
    Object? eventCategoryFilter = _unset,
    Object? eventSeverityFilter = _unset,
    String? eventSearchQuery,
  }) => VfInspectionState(
    status: status ?? this.status,
    isHostConnected: isHostConnected ?? this.isHostConnected,
    hasVfExtension: hasVfExtension ?? this.hasVfExtension,
    isDemoMode: isDemoMode ?? this.isDemoMode,
    isBusy: isBusy ?? this.isBusy,
    target: identical(target, _unset)
        ? this.target
        : target as VfSessionTarget?,
    handshake: identical(handshake, _unset)
        ? this.handshake
        : handshake as VfSessionHandshake?,
    snapshot: identical(snapshot, _unset)
        ? this.snapshot
        : snapshot as VfDiagnosticSnapshot?,
    events: events ?? this.events,
    cursorStatus: identical(cursorStatus, _unset)
        ? this.cursorStatus
        : cursorStatus as VfCursorStatus?,
    retentionGap: identical(retentionGap, _unset)
        ? this.retentionGap
        : retentionGap as VfDiagnosticGap?,
    eventOversized: eventOversized ?? this.eventOversized,
    nextSequence: identical(nextSequence, _unset)
        ? this.nextSequence
        : nextSequence as int?,
    eventsDroppedLocally: eventsDroppedLocally ?? this.eventsDroppedLocally,
    errorCode: identical(errorCode, _unset)
        ? this.errorCode
        : errorCode as VfDevtoolsErrorCode?,
    errorMessage: identical(errorMessage, _unset)
        ? this.errorMessage
        : errorMessage as String?,
    selectedNamespace: identical(selectedNamespace, _unset)
        ? this.selectedNamespace
        : selectedNamespace as String?,
    eventCategoryFilter: identical(eventCategoryFilter, _unset)
        ? this.eventCategoryFilter
        : eventCategoryFilter as String?,
    eventSeverityFilter: identical(eventSeverityFilter, _unset)
        ? this.eventSeverityFilter
        : eventSeverityFilter as String?,
    eventSearchQuery: eventSearchQuery ?? this.eventSearchQuery,
  );
}
