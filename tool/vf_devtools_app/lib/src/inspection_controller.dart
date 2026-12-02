import 'package:flutter/foundation.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'demo_fixture.dart';
import 'events_page.dart';
import 'inspection_error.dart';
import 'inspection_gateway.dart';
import 'inspection_protocol.dart';
import 'inspection_state.dart';
import 'session_handshake.dart';
import 'session_target.dart';

/// Coordinates read-only VF session attachment, bounded reads, and UI state.
final class VfInspectionController extends ChangeNotifier {
  VfInspectionController({VfSessionTarget? initialTarget})
    : _state = VfInspectionState(target: initialTarget);

  VfInspectionState _state;
  VfInspectionGateway? _gateway;
  int _generation = 0;
  bool _disposed = false;

  VfInspectionState get state => _state;

  /// Binds a DevTools-authorized gateway and probes for `ext.vf.session`.
  Future<void> onHostConnected(VfInspectionGateway gateway) async {
    final generation = ++_generation;
    _gateway = gateway;
    _emit(
      _state.copyWith(
        status: VfInspectionStatus.loading,
        isHostConnected: true,
        hasVfExtension: false,
        isDemoMode: false,
        isBusy: true,
        handshake: null,
        snapshot: null,
        events: const <VfDiagnosticEvent>[],
        cursorStatus: null,
        nextSequence: null,
        eventsDroppedLocally: 0,
        errorCode: null,
        errorMessage: null,
      ),
    );
    try {
      final available = await gateway.hasVfInspectionExtension();
      if (!_isCurrent(generation)) return;
      if (!available) {
        _emit(
          _state.copyWith(
            status: VfInspectionStatus.unavailable,
            hasVfExtension: false,
            isBusy: false,
            errorCode: VfDevtoolsErrorCode.unavailable,
            errorMessage:
                'No VF debug inspection extension (ext.vf.session) is '
                'registered on the connected Flutter app. Release builds, '
                'production defaults, and disabled inspection omit VF debug '
                'endpoints.',
          ),
        );
        return;
      }
      _emit(
        _state.copyWith(
          status: VfInspectionStatus.awaitingTarget,
          hasVfExtension: true,
          isBusy: false,
          errorCode: null,
          errorMessage: null,
        ),
      );
      final target = _state.target;
      if (target != null && target.isValid) {
        await attachTarget(target);
      }
    } on VfDevtoolsException catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(error);
    } catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(
        VfDevtoolsException(
          VfDevtoolsErrorCode.transportFailed,
          sanitizeInspectionMessage(error.toString()),
        ),
      );
    }
  }

  /// Clears live transport bindings when DevTools disconnects from the app.
  void onHostDisconnected() {
    _generation++;
    _gateway = null;
    if (_state.isDemoMode) {
      _emit(_state.copyWith(isHostConnected: false, hasVfExtension: false));
      return;
    }
    _emit(
      VfInspectionState(
        status: VfInspectionStatus.disconnected,
        isHostConnected: false,
        hasVfExtension: false,
        target: _state.target,
      ),
    );
  }

  /// Marks an active session stale when the isolate restarts or changes.
  void onIsolateChanged(String? newIsolateId) {
    final current = _state.handshake;
    if (_state.isDemoMode || current == null || newIsolateId == null) {
      return;
    }
    if (newIsolateId != current.isolateId) {
      _emit(
        _state.copyWith(
          status: VfInspectionStatus.stale,
          isBusy: false,
          cursorStatus: VfCursorStatus.staleSession,
          errorCode: VfDevtoolsErrorCode.staleSession,
          errorMessage:
              'The connected Flutter isolate changed (for example after hot '
              'restart). Re-attach to inspect the new VF session.',
        ),
      );
    }
  }

  /// Attaches to the authorized VF runtime matching [target] and reads initial
  /// snapshot and bounded events.
  Future<void> attachTarget(VfSessionTarget target) async {
    if (!target.isValid) {
      _emitError(
        const VfDevtoolsException(
          VfDevtoolsErrorCode.invalidArguments,
          'Enter both App ID and Environment to attach to a VF session.',
        ),
        target: target,
      );
      return;
    }
    final gateway = _gateway;
    if (gateway == null) {
      _emit(
        _state.copyWith(
          status: VfInspectionStatus.disconnected,
          isDemoMode: false,
          isBusy: false,
          target: target,
          errorCode: VfDevtoolsErrorCode.transportFailed,
          errorMessage:
              'Waiting for an authorized Flutter DevTools connection.',
        ),
      );
      return;
    }
    final generation = ++_generation;
    _emit(
      _state.copyWith(
        status: VfInspectionStatus.loading,
        isDemoMode: false,
        isBusy: true,
        target: target,
        errorCode: null,
        errorMessage: null,
      ),
    );
    try {
      final handshake = await gateway.handshake(
        appId: target.appId.trim(),
        environment: target.environment.trim(),
      );
      if (!_isCurrent(generation)) return;
      if (!_matchesOptionalExpectations(target, handshake)) {
        _emit(
          _state.copyWith(
            status: VfInspectionStatus.stale,
            isBusy: false,
            handshake: null,
            snapshot: null,
            events: const <VfDiagnosticEvent>[],
            cursorStatus: VfCursorStatus.staleSession,
            nextSequence: null,
            errorCode: VfDevtoolsErrorCode.staleSession,
            errorMessage:
                'The live VF runtime identity did not match the requested '
                'instance or session ID.',
          ),
        );
        return;
      }
      final snapshot = await gateway.readSnapshot(
        identity: handshake.identity,
        isolateId: handshake.isolateId,
      );
      if (!_isCurrent(generation)) return;
      final eventsPage = await gateway.readEvents(
        identity: handshake.identity,
        isolateId: handshake.isolateId,
        after: 0,
        limit: vfDefaultEventsLimit,
      );
      if (!_isCurrent(generation)) return;
      _applyInitialReads(
        handshake: handshake,
        snapshot: snapshot,
        page: eventsPage,
      );
    } on VfDevtoolsException catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(error);
    } catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(
        VfDevtoolsException(
          VfDevtoolsErrorCode.transportFailed,
          sanitizeInspectionMessage(error.toString()),
        ),
      );
    }
  }

  /// Refreshes the snapshot and fetches newer bounded events for the active
  /// session.
  Future<void> refresh() async {
    if (_state.isDemoMode) return;
    final gateway = _gateway;
    final handshake = _state.handshake;
    if (gateway == null) {
      onHostDisconnected();
      return;
    }
    if (handshake == null) {
      final target = _state.target;
      if (target != null && target.isValid) {
        await attachTarget(target);
      }
      return;
    }
    final generation = ++_generation;
    _emit(_state.copyWith(isBusy: true, errorCode: null, errorMessage: null));
    try {
      final snapshot = await gateway.readSnapshot(
        identity: handshake.identity,
        isolateId: handshake.isolateId,
      );
      if (!_isCurrent(generation)) return;
      final after = _state.nextSequence ?? 0;
      final page = await gateway.readEvents(
        identity: handshake.identity,
        isolateId: handshake.isolateId,
        after: after,
        limit: vfDefaultEventsLimit,
      );
      if (!_isCurrent(generation)) return;
      _mergeReads(snapshot: snapshot, page: page);
    } on VfDevtoolsException catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(error, preserveLiveData: true);
    } catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(
        VfDevtoolsException(
          VfDevtoolsErrorCode.transportFailed,
          sanitizeInspectionMessage(error.toString()),
        ),
        preserveLiveData: true,
      );
    }
  }

  /// Fetches the next bounded page of events after the current cursor.
  Future<void> loadMoreEvents({int limit = vfDefaultEventsLimit}) async {
    if (_state.isDemoMode) return;
    final gateway = _gateway;
    final handshake = _state.handshake;
    if (gateway == null || handshake == null) return;
    final boundedLimit = limit.clamp(1, vfMaxEventsLimit);
    final generation = ++_generation;
    _emit(_state.copyWith(isBusy: true));
    try {
      final page = await gateway.readEvents(
        identity: handshake.identity,
        isolateId: handshake.isolateId,
        after: _state.nextSequence ?? 0,
        limit: boundedLimit,
      );
      if (!_isCurrent(generation)) return;
      _mergeReads(snapshot: _state.snapshot, page: page);
    } on VfDevtoolsException catch (error) {
      if (!_isCurrent(generation)) return;
      _emitError(error, preserveLiveData: true);
    }
  }

  /// Selects a namespace section for focused inspection.
  void selectNamespace(String? namespace) {
    _emit(_state.copyWith(selectedNamespace: namespace));
  }

  /// Updates client-side read-only event filters.
  void setEventFilters({
    String? category,
    bool clearCategory = false,
    String? severity,
    bool clearSeverity = false,
    String? searchQuery,
  }) {
    _emit(
      _state.copyWith(
        eventCategoryFilter: clearCategory
            ? null
            : (category ?? _state.eventCategoryFilter),
        eventSeverityFilter: clearSeverity
            ? null
            : (severity ?? _state.eventSeverityFilter),
        eventSearchQuery: searchQuery ?? _state.eventSearchQuery,
      ),
    );
  }

  /// Explicitly loads the clearly labeled static demo fixture.
  void loadDemoFixture() {
    _generation++;
    final snapshot = VfDemoFixture.snapshot();
    final page = VfDemoFixture.eventsPage();
    final sorted = sortSnapshotNamespaces(snapshot.sections.keys);
    _emit(
      _state.copyWith(
        status: VfInspectionStatus.demo,
        isDemoMode: true,
        isBusy: false,
        handshake: VfDemoFixture.handshake,
        snapshot: snapshot,
        events: page.events,
        cursorStatus: page.status,
        retentionGap: page.gap,
        eventOversized: page.oversized,
        nextSequence: page.nextSequence,
        eventsDroppedLocally: 0,
        errorCode: null,
        errorMessage: null,
        selectedNamespace: sorted.isEmpty ? null : sorted.first,
      ),
    );
  }

  /// Exits demo mode and restores the real host connection state.
  void exitDemoFixture() {
    _generation++;
    final hasGateway = _gateway != null;
    _emit(
      VfInspectionState(
        status: hasGateway
            ? (_state.hasVfExtension
                  ? VfInspectionStatus.awaitingTarget
                  : VfInspectionStatus.unavailable)
            : VfInspectionStatus.disconnected,
        isHostConnected: hasGateway,
        hasVfExtension: _state.hasVfExtension,
        target: _state.target,
      ),
    );
  }

  void _applyInitialReads({
    required VfSessionHandshake handshake,
    required VfDiagnosticSnapshot snapshot,
    required VfEventsPage page,
  }) {
    final sorted = sortSnapshotNamespaces(snapshot.sections.keys);
    final nextSelected =
        _state.selectedNamespace != null &&
            snapshot.sections.containsKey(_state.selectedNamespace)
        ? _state.selectedNamespace
        : (sorted.isEmpty ? null : sorted.first);
    final isStale = page.status == VfCursorStatus.staleSession;
    _emit(
      _state.copyWith(
        status: isStale
            ? VfInspectionStatus.stale
            : VfInspectionStatus.connected,
        hasVfExtension: true,
        isDemoMode: false,
        isBusy: false,
        handshake: handshake,
        snapshot: snapshot,
        events: page.events,
        cursorStatus: page.status,
        retentionGap: page.gap ?? _state.retentionGap,
        eventOversized: page.oversized,
        nextSequence: page.nextSequence,
        eventsDroppedLocally: 0,
        errorCode: isStale ? VfDevtoolsErrorCode.staleSession : null,
        errorMessage: isStale
            ? 'The runtime reported a stale event cursor. Re-attach to start a '
                  'fresh session read.'
            : null,
        selectedNamespace: nextSelected,
      ),
    );
  }

  void _mergeReads({
    required VfDiagnosticSnapshot? snapshot,
    required VfEventsPage page,
  }) {
    final merged = <VfDiagnosticEvent>[..._state.events];
    final seenSequences = <int>{for (final event in merged) event.sequence};
    for (final event in page.events) {
      if (seenSequences.add(event.sequence)) {
        merged.add(event);
      }
    }
    var dropped = _state.eventsDroppedLocally;
    if (merged.length > vfMaxRetainedEvents) {
      final excess = merged.length - vfMaxRetainedEvents;
      merged.removeRange(0, excess);
      dropped += excess;
    }
    final sorted = snapshot == null
        ? const <String>[]
        : sortSnapshotNamespaces(snapshot.sections.keys);
    final nextSelected =
        _state.selectedNamespace != null &&
            (snapshot?.sections.containsKey(_state.selectedNamespace) ?? false)
        ? _state.selectedNamespace
        : (sorted.isEmpty ? null : sorted.first);
    final isStale = page.status == VfCursorStatus.staleSession;
    _emit(
      _state.copyWith(
        status: isStale
            ? VfInspectionStatus.stale
            : VfInspectionStatus.connected,
        isBusy: false,
        snapshot: snapshot,
        events: merged,
        cursorStatus: page.status,
        nextSequence: page.nextSequence ?? _state.nextSequence,
        eventsDroppedLocally: dropped,
        errorCode: isStale ? VfDevtoolsErrorCode.staleSession : null,
        errorMessage: isStale
            ? 'The runtime reported a stale session cursor. Re-attach to '
                  'inspect the current session.'
            : null,
        selectedNamespace: nextSelected,
      ),
    );
  }

  bool _matchesOptionalExpectations(
    VfSessionTarget target,
    VfSessionHandshake handshake,
  ) {
    if (target.expectedInstanceId != null &&
        handshake.identity.instanceId != target.expectedInstanceId) {
      return false;
    }
    if (target.expectedSessionId != null &&
        handshake.identity.sessionId != target.expectedSessionId) {
      return false;
    }
    return true;
  }

  void _emitError(
    VfDevtoolsException error, {
    VfSessionTarget? target,
    bool preserveLiveData = false,
  }) {
    final nextStatus = switch (error.code) {
      VfDevtoolsErrorCode.unavailable => VfInspectionStatus.unavailable,
      VfDevtoolsErrorCode.staleSession => VfInspectionStatus.stale,
      VfDevtoolsErrorCode.sessionNotFound when preserveLiveData =>
        VfInspectionStatus.stale,
      _ => VfInspectionStatus.error,
    };
    _emit(
      _state.copyWith(
        status: nextStatus,
        isBusy: false,
        target: target ?? _state.target,
        handshake: preserveLiveData ? _state.handshake : null,
        snapshot: preserveLiveData ? _state.snapshot : null,
        events: preserveLiveData ? _state.events : const <VfDiagnosticEvent>[],
        cursorStatus: nextStatus == VfInspectionStatus.stale
            ? VfCursorStatus.staleSession
            : _state.cursorStatus,
        errorCode: error.code,
        errorMessage: sanitizeInspectionMessage(error.message),
      ),
    );
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  void _emit(VfInspectionState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _gateway = null;
    super.dispose();
  }
}
