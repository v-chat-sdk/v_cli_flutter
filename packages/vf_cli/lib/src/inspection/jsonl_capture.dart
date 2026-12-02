import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:vf_contracts/vf_contracts.dart';

import 'inspection_exception.dart';
import 'private_host_storage.dart';
import 'session_manifest.dart';
import 'session_protocol.dart';
import 'session_summary.dart';

export 'session_manifest.dart';

typedef JsonlEventsReader = FutureOr<VfDiagnosticEventPage> Function(
  int after,
  int limit,
);

/// One launch-owned collector. The callback must perform an authenticated,
/// automatic-capture-authorized read on the connection returning its page.
final class JsonlCapture {
  JsonlCapture({
    required this._session,
    required this.projectId,
    this.maxSegmentBytes = 1024 * 1024,
    this.maxSegments = 5,
    this.maxSegmentAge = const Duration(hours: 1),
    this.maxProjectBytes = 128 * 1024 * 1024,
    this.maxProjectCaptures = 64,
    DateTime Function()? clock,
    this.onStateChanged,
  }) : _clock = clock ?? DateTime.now {
    RangeError.checkValueInInterval(
      maxSegmentBytes,
      1,
      1024 * 1024,
      'maxSegmentBytes',
    );
    RangeError.checkValueInInterval(maxSegments, 1, 64, 'maxSegments');
    RangeError.checkValueInInterval(
      maxProjectBytes,
      2 * 64 * 1024,
      128 * 1024 * 1024,
      'maxProjectBytes',
    );
    RangeError.checkValueInInterval(
      maxProjectCaptures,
      1,
      64,
      'maxProjectCaptures',
    );
    RangeError.checkValueInInterval(
      maxSegmentAge.inMicroseconds,
      const Duration(seconds: 1).inMicroseconds,
      const Duration(days: 7).inMicroseconds,
      'maxSegmentAge',
    );
  }
  final SessionSummary _session;
  final String projectId;
  final int maxSegmentBytes;
  final int maxSegments;
  final Duration maxSegmentAge;
  final int maxProjectBytes;
  final int maxProjectCaptures;
  final DateTime Function() _clock;
  final void Function(JsonlCaptureState)? onStateChanged;
  final DateTime _startedAt = DateTime.now().toUtc();
  final List<JsonlSegment> _segments = [];
  DateTime? _segmentCreatedAt;
  JsonlCaptureState _state = JsonlCaptureState.disconnected;
  JsonlCaptureFailure? _failure;
  JsonlCaptureFailure? _lastInterruption;
  JsonlCaptureFailure? _reportedFailure;
  int _interruptionCount = 0;
  JsonlGap? _lastGap;
  int _gapCount = 0;
  int _cursor = 0;
  int? _lastPersistedSequence;
  int? _evictedThroughSequence;
  PrivateHostStorage? _storage;
  void Function()? _release;
  Uint8List? _manifestBytes;
  Future<void>? _pollTask;
  Future<void>? _closeTask;
  Future<void> _writes = Future<void>.value();
  int _generation = 0;
  bool _closed = false;
  bool _writerFailed = false;
  List<String> get _dir => ['.vf', 'logs', _session.identity.sessionId];
  List<String> get _lock => [..._dir, '.writer.lock'];
  static const _budgetLock = ['.vf', 'logs', '.budget.lock'];
  static const _manifestHeadroom = 64 * 1024;
  JsonlCaptureState get state => _state;
  JsonlCaptureFailure? get failure => _failure;

  Future<void> poll(JsonlEventsReader readEvents) {
    if (_closed ||
        _writerFailed ||
        (_failure != null && _failure != JsonlCaptureFailure.transport)) {
      return Future.value();
    }
    return _pollTask ??= _poll(readEvents).whenComplete(() => _pollTask = null);
  }

  Future<void> interrupt() {
    if (_closed || _writerFailed) return Future.value();
    _generation++;
    return _enqueue(() => _setInterrupted(JsonlCaptureFailure.transport));
  }

  Future<void> close({bool interrupted = false}) {
    if (_closed) return _closeTask!;
    _closed = true;
    _generation++;
    return _closeTask = _enqueue(() async {
      try {
        if (_state == JsonlCaptureState.interrupted || _writerFailed) {
          // Preserve the committed interruption and its reason on app exit.
        } else if (interrupted) {
          await _setInterrupted(JsonlCaptureFailure.transport);
        } else if (_storage != null && _release != null) {
          final void Function()? budget;
          try {
            budget = await _tryBudgetForStop();
          } on Object {
            _failure = _lastInterruption =
                JsonlCaptureFailure.storageUnavailable;
            _publish(JsonlCaptureState.interrupted);
            return;
          }
          if (budget == null) {
            _failure = _lastInterruption =
                JsonlCaptureFailure.storageUnavailable;
            _publish(JsonlCaptureState.interrupted);
          } else {
            try {
              final snapshot = _scanProjectBudget();
              if (snapshot.bytes + _manifestHeadroom > maxProjectBytes ||
                  snapshot.directories > maxProjectCaptures) {
                _failure = _lastInterruption = JsonlCaptureFailure.storageLimit;
                _publish(JsonlCaptureState.interrupted);
              } else {
                _writeManifest(JsonlCaptureState.closed);
                _failure = null;
                _publish(JsonlCaptureState.closed);
              }
            } on Object {
              _failure = _lastInterruption =
                  JsonlCaptureFailure.storageUnavailable;
              _publish(JsonlCaptureState.interrupted);
            } finally {
              budget();
            }
          }
        }
      } finally {
        _releaseStorage();
      }
    }, evenIfFailed: true);
  }

  Future<void> _poll(JsonlEventsReader readEvents) async {
    final generation = _generation;
    final after = _cursor;
    if (!_admissibleIdentity(_session.identity, projectId)) {
      await _enqueue(() => _setInterrupted(JsonlCaptureFailure.invalidPage));
      return;
    }
    final VfDiagnosticEventPage page;
    try {
      page = await readEvents(after, vfDiagnosticDefaultPageSize);
    } on InspectionException catch (error) {
      await _enqueue(() async {
        if (generation != _generation) return;
        await _setInterrupted(switch (error.code) {
          InspectionErrorCode.staleSession => JsonlCaptureFailure.staleSession,
          InspectionErrorCode.authorizationDenied =>
            JsonlCaptureFailure.authorizationDenied,
          InspectionErrorCode.protocolError => JsonlCaptureFailure.invalidPage,
          _ => JsonlCaptureFailure.transport,
        });
      });
      return;
    } on Object {
      await _enqueue(() async {
        if (generation == _generation) {
          await _setInterrupted(JsonlCaptureFailure.transport);
        }
      });
      return;
    }
    await _enqueue(() async {
      if (generation != _generation) return;
      if (page.identity != _session.identity ||
          page.status == VfDiagnosticPageStatus.staleCursor) {
        await _setInterrupted(JsonlCaptureFailure.staleSession);
        return;
      }
      if (!_validPage(page, after)) {
        await _setInterrupted(JsonlCaptureFailure.invalidPage);
        return;
      }
      final projected = <List<int>?>[];
      try {
        for (final event in page.events) {
          projected.add(_encodeEvent(event, maxSegmentBytes));
        }
      } on Object {
        await _setInterrupted(JsonlCaptureFailure.invalidPage);
        return;
      }
      final next = page.nextCursor!.after;
      if (_release != null &&
          _state == JsonlCaptureState.connected &&
          page.events.isEmpty &&
          page.gap == null &&
          next == after) {
        try {
          if (!_storage!.writerActive(_lock)) {
            throw StateError('Capture writer is no longer active.');
          }
        } on Object {
          _failure = _lastInterruption = JsonlCaptureFailure.storageUnavailable;
          _interruptionCount++;
          _publish(JsonlCaptureState.interrupted);
          _releaseStorage();
        }
        return;
      }
      final void Function()? budget;
      try {
        _prepareStorage();
        budget = _storage!.tryAcquireWriter(_budgetLock);
      } on Object {
        await _stopForBudget(
          JsonlCaptureFailure.storageUnavailable,
          canPersist: false,
        );
        return;
      }
      if (budget == null) return; // Keep the cursor for a later poll.
      try {
        final ({int bytes, int directories, bool sessionExists}) snapshot;
        try {
          snapshot = _scanProjectBudget();
        } on Object {
          await _stopForBudget(
            JsonlCaptureFailure.storageUnavailable,
            canPersist: false,
          );
          return;
        }
        var growth = 0;
        for (final bytes in projected) {
          growth += bytes?.length ?? 0;
        }
        final initial = _release == null;
        // Reserve a full staged manifest and preserve one full future close update.
        final reservation = growth + 2 * _manifestHeadroom;
        if (snapshot.directories > maxProjectCaptures ||
            (initial &&
                !snapshot.sessionExists &&
                snapshot.directories >= maxProjectCaptures) ||
            snapshot.bytes + reservation > maxProjectBytes) {
          await _stopForBudget(
            JsonlCaptureFailure.storageLimit,
            canPersist: snapshot.bytes + _manifestHeadroom <= maxProjectBytes,
          );
          return;
        }
        if (initial) {
          _open();
          // Commit the authenticated empty prefix before any segment write.
          _writeManifest(JsonlCaptureState.connected);
        }
        if (page.gap case final gap?) {
          _skipThrough(gap.last, JsonlGapReason.runtimeRetention);
        }
        for (var index = 0; index < page.events.length; index++) {
          final event = page.events[index];
          _skipThrough(
            event.sequence - 1,
            JsonlGapReason.sequenceDiscontinuity,
          );
          final bytes = projected[index];
          if (bytes == null) {
            _skipThrough(event.sequence, JsonlGapReason.recordTooLarge);
          } else {
            _append(event.sequence, bytes);
            _cursor = event.sequence;
            _lastPersistedSequence = event.sequence;
          }
        }
        _skipThrough(next, JsonlGapReason.sequenceDiscontinuity);
        final retired = <JsonlSegment>[];
        while (_segments.length > maxSegments) {
          final old = _segments.removeAt(0);
          retired.add(old);
          _evictedThroughSequence = old.lastSequence;
        }
        _writeManifest(JsonlCaptureState.connected);
        for (final old in retired) {
          if (!_storage!.removeFile([..._dir, old.file])) {
            throw StateError('Could not retire committed segment.');
          }
        }
        _failure = null;
        _publish(JsonlCaptureState.connected);
      } finally {
        budget();
      }
    });
  }

  bool _validPage(VfDiagnosticEventPage page, int after) {
    final next = page.nextCursor;
    if ((page.status != VfDiagnosticPageStatus.current &&
            page.status != VfDiagnosticPageStatus.retentionGap) ||
        page.oversized ||
        next == null ||
        next.identity != _session.identity ||
        next.filter != const VfDiagnosticEventFilter() ||
        next.after < after ||
        next.after > 9007199254740991 ||
        page.droppedCount < 0 ||
        page.droppedCount > 9007199254740991 ||
        page.events.length > vfDiagnosticDefaultPageSize) {
      return false;
    }
    final gap = page.gap;
    if ((page.status == VfDiagnosticPageStatus.retentionGap) != (gap != null) ||
        (gap != null &&
            (gap.first != after + 1 ||
                gap.last < gap.first ||
                gap.last > next.after ||
                page.droppedCount < gap.last - gap.first + 1))) {
      return false;
    }
    var previous = gap?.last ?? after;
    for (final event in page.events) {
      if (event.identity != _session.identity ||
          event.sequence != previous + 1 ||
          event.sequence > next.after) {
        return false;
      }
      previous = event.sequence;
    }
    return next.after == previous;
  }

  void _skipThrough(int through, JsonlGapReason reason) {
    if (through <= _cursor) return;
    _gapCount++;
    _lastGap = (after: _cursor, through: through, reason: reason);
    _cursor = through;
  }

  Future<void> _enqueue(
    Future<void> Function() operation, {
    bool evenIfFailed = false,
  }) => _writes = _writes.then((_) async {
    if (_writerFailed && !evenIfFailed) return;
    try {
      await operation();
    } on Object {
      _writerFailed = true;
      _failure = _lastInterruption = JsonlCaptureFailure.writer;
      _publish(JsonlCaptureState.interrupted);
      _releaseStorage();
    }
  });
  Future<void> _setInterrupted(JsonlCaptureFailure failure) async {
    if (_failure == failure && _state == JsonlCaptureState.interrupted) return;
    _failure = failure;
    if (_state != JsonlCaptureState.interrupted) _interruptionCount++;
    _lastInterruption = failure;
    if (_storage == null || _release == null) {
      _publish(JsonlCaptureState.interrupted);
      return;
    }
    final void Function()? budget;
    try {
      budget = await _tryBudgetForStop();
    } on Object {
      _markLostInterruptionStorage(failure);
      _publish(JsonlCaptureState.interrupted);
      return;
    }
    if (budget == null) {
      // Only a retryable transport interruption may keep its session lease.
      if (failure != JsonlCaptureFailure.transport) {
        _markLostInterruptionStorage(failure);
      }
      _publish(JsonlCaptureState.interrupted);
      return;
    }
    try {
      final snapshot = _scanProjectBudget();
      if (snapshot.bytes + _manifestHeadroom <= maxProjectBytes &&
          snapshot.directories <= maxProjectCaptures) {
        _writeManifest(JsonlCaptureState.interrupted);
      } else {
        _markLostInterruptionStorage(failure);
      }
    } on Object {
      // Preserve authorization failures even when storage cannot be updated.
      _markLostInterruptionStorage(failure);
    } finally {
      budget();
    }
    _publish(JsonlCaptureState.interrupted);
  }

  void _markLostInterruptionStorage(JsonlCaptureFailure failure) {
    if (failure == JsonlCaptureFailure.transport) {
      _failure = _lastInterruption = JsonlCaptureFailure.storageUnavailable;
    }
    _releaseStorage();
  }

  Future<void Function()?> _tryBudgetForStop() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final budget = _storage!.tryAcquireWriter(_budgetLock);
      if (budget != null) return budget;
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    return null;
  }

  Future<void> _stopForBudget(
    JsonlCaptureFailure failure, {
    required bool canPersist,
  }) async {
    _failure = _lastInterruption = failure;
    if (_state != JsonlCaptureState.interrupted) _interruptionCount++;
    if (canPersist && _manifestBytes != null) {
      _writeManifest(JsonlCaptureState.interrupted);
    }
    _publish(JsonlCaptureState.interrupted);
    _releaseStorage();
  }

  void _publish(JsonlCaptureState state) {
    if (state == _state &&
        (state != JsonlCaptureState.interrupted ||
            _reportedFailure == _failure)) {
      return;
    }
    _state = state;
    _reportedFailure = state == JsonlCaptureState.interrupted ? _failure : null;
    try {
      onStateChanged?.call(state);
    } on Object {
      /* reporting cannot terminate the app */
    }
  }

  void _prepareStorage() {
    _storage ??= PrivateHostStorage.open(_session.projectRoot);
    _storage!.ensurePrivateDirectory(['.vf', 'logs']);
  }

  void _open() {
    final storage = _storage!;
    storage.ensurePrivateDirectory(_dir);
    _release = storage.acquireWriter(_lock);
    if (storage.readFile([
              ..._dir,
              'manifest.json',
            ], maxBytes: _manifestHeadroom) !=
            null ||
        storage.listNames(_dir).any((name) => name.startsWith('events-'))) {
      throw StateError('Capture already exists.');
    }
  }

  ({int bytes, int directories, bool sessionExists}) _scanProjectBudget() {
    final storage = _storage!;
    const root = ['.vf', 'logs'];
    final names = storage.listNames(root, maxEntries: 128)..sort();
    var total = 0;
    var directories = 0;
    var sessionExists = false;
    int checked(List<String> path, {bool staged = false}) {
      final length = storage.checkedFileLength(path, includeStaged: staged);
      if (length == null || length < 0) {
        throw StateError('Capture budget scan changed.');
      }
      total += length;
      if (total > 9007199254740991) {
        throw StateError('Capture budget overflow.');
      }
      return length;
    }

    for (final name in names) {
      if (name == '.budget.lock' || _stagedFile.hasMatch(name)) {
        checked([...root, name], staged: _stagedFile.hasMatch(name));
        continue;
      }
      if (!_sessionId.hasMatch(name)) {
        throw StateError('Unknown capture directory.');
      }
      directories++;
      if (name == _session.identity.sessionId) sessionExists = true;
      final dir = [...root, name];
      final leaves = storage.listNames(dir, maxEntries: 256)..sort();
      final lengths = <String, int>{};
      for (final leaf in leaves) {
        final staged = _stagedFile.hasMatch(leaf);
        if (leaf != '.writer.lock' &&
            leaf != 'manifest.json' &&
            !_eventFile.hasMatch(leaf) &&
            !staged) {
          throw StateError('Unknown capture file.');
        }
        lengths[leaf] = checked([...dir, leaf], staged: staged);
      }
      if (leaves.contains('manifest.json')) {
        final manifest = _readManifest(storage, name, projectId);
        for (final segment in manifest.segments) {
          final length = lengths[segment.file];
          if (length == null || length < segment.bytes) {
            throw StateError(
              'Committed capture segment is missing or truncated.',
            );
          }
        }
      }
      final again = storage.listNames(dir, maxEntries: 256)..sort();
      if (!_sameNames(leaves, again)) {
        throw StateError('Capture budget scan changed.');
      }
    }
    final again = storage.listNames(root, maxEntries: 128)..sort();
    if (!_sameNames(names, again)) {
      throw StateError('Capture budget scan changed.');
    }
    return (
      bytes: total,
      directories: directories,
      sessionExists: sessionExists,
    );
  }

  void _append(int sequence, List<int> bytes) {
    final current = _segments.lastOrNull;
    final now = _clock().toUtc();
    final created = _segmentCreatedAt;
    final withinAge =
        created != null &&
        !now.isBefore(created) &&
        now.difference(created) < maxSegmentAge;
    if (current != null &&
        withinAge &&
        current.bytes + bytes.length <= maxSegmentBytes) {
      _storage!.appendFile(
        [..._dir, current.file],
        bytes,
        expectedLength: current.bytes,
      );
      _segments[_segments.length - 1] = (
        file: current.file,
        bytes: current.bytes + bytes.length,
        firstSequence: current.firstSequence,
        lastSequence: sequence,
      );
    } else {
      final name = 'events-${sequence.toString().padLeft(19, '0')}.jsonl';
      _storage!.createFile([..._dir, name], bytes);
      _segmentCreatedAt = now;
      _segments.add((
        file: name,
        bytes: bytes.length,
        firstSequence: sequence,
        lastSequence: sequence,
      ));
    }
  }

  void _writeManifest(JsonlCaptureState state) {
    final manifest = SessionManifest(
      projectId: projectId,
      automaticCaptureEligible: true,
      identity: _session.identity,
      target: _session.target,
      state: state,
      startedAt: _startedAt,
      updatedAt: DateTime.now().toUtc(),
      cursor: _cursor,
      lastPersistedSequence: _lastPersistedSequence,
      evictedThroughSequence: _evictedThroughSequence,
      gapCount: _gapCount,
      lastGap: _lastGap,
      interruptionCount: _interruptionCount,
      lastInterruption: _lastInterruption,
      segments: _segments,
    );
    final bytes = Uint8List.fromList(
      utf8.encode('${jsonEncode(manifest.toJson())}\n'),
    );
    if (bytes.length > 64 * 1024) {
      throw StateError('Capture manifest too large.');
    }
    _storage!.replaceFile(
      [..._dir, 'manifest.json'],
      bytes,
      expectedBytes: _manifestBytes,
    );
    _manifestBytes = bytes;
  }

  void _releaseStorage() {
    try {
      _release?.call();
    } on Object {
      /* best effort */
    }
    _release = null;
    try {
      _storage?.close();
    } on Object {
      /* best effort */
    }
    _storage = null;
  }
}

bool _admissibleIdentity(VfDiagnosticIdentity identity, String projectId) =>
    projectId == identity.appId &&
    _safeIdentity(identity) &&
    identity.hasSafeIdentifiers &&
    identity.isRoleAware &&
    identity.role != VfDiagnosticRole.production &&
    identity.buildMode == VfDiagnosticBuildMode.debug;

final _stagedFile = RegExp(r'^\.tmp-vf-[0-9a-f]{32}$');
final _eventFile = RegExp(r'^events-[0-9]{19}\.jsonl$');
bool _sameNames(List<String> first, List<String> second) =>
    first.length == second.length &&
    List.generate(
      first.length,
      (index) => first[index] == second[index],
    ).every((same) => same);

final _identifier = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');
final _sessionId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
bool _safeIdentity(VfDiagnosticIdentity identity) =>
    isValidLogicalAppId(identity.appId) &&
    _safeIdentifier(identity.appId) &&
    _safeIdentifier(identity.environment) &&
    _safeIdentifier(identity.instanceId) &&
    _sessionId.hasMatch(identity.sessionId) &&
    _safeIdentifier(identity.sessionId);

bool _safeIdentifier(String value) =>
    _identifier.hasMatch(value) && isVfDiagnosticId(value);

List<int>? _encodeEvent(VfDiagnosticEvent event, int maxBytes) {
  final sanitized = projectInspectionEvent(event);
  final bytes = utf8.encode('${jsonEncode(sanitized.toJson())}\n');
  return bytes.length <= maxBytes ? bytes : null;
}

/// Lists only v2 captures bound to this project's independently loaded ID.
Future<List<SessionManifest>> listRetainedCaptures({
  required String projectRoot,
}) async {
  final projectId = await loadProjectAppId(projectRoot);
  final storage = PrivateHostStorage.open(projectRoot);
  try {
    final result = <SessionManifest>[];
    for (final name in storage.listNames(['.vf', 'logs'])) {
      if (!_sessionId.hasMatch(name)) continue;
      try {
        result.add(_readManifest(storage, name, projectId));
      } on FormatException {
        /* old or invalid evidence cannot grant access */
      } on InspectionException catch (error) {
        if (error.code != InspectionErrorCode.sessionNotFound) rethrow;
      }
    }
    result.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return List.unmodifiable(result);
  } finally {
    storage.close();
  }
}

/// Reads one exact retained session and reports at most the first missing range.
Future<({SessionManifest manifest, VfDiagnosticEventPage page})>
readRetainedCapture({
  required String projectRoot,
  required String sessionId,
  int after = 0,
  int limit = 50,
}) async {
  try {
    return await _readRetainedCaptureOnce(
      projectRoot: projectRoot,
      sessionId: sessionId,
      after: after,
      limit: limit,
    );
  } on InspectionException catch (error) {
    if (error.code != InspectionErrorCode.protocolError) rethrow;
    // A concurrent rotation may have retired a segment after our first index
    // read. Retry the entire checked snapshot once; persistent damage fails.
    return _readRetainedCaptureOnce(
      projectRoot: projectRoot,
      sessionId: sessionId,
      after: after,
      limit: limit,
    );
  }
}

Future<({SessionManifest manifest, VfDiagnosticEventPage page})>
_readRetainedCaptureOnce({
  required String projectRoot,
  required String sessionId,
  int after = 0,
  int limit = 50,
}) async {
  if (!_sessionId.hasMatch(sessionId) ||
      after < 0 ||
      limit < 1 ||
      limit > vfDiagnosticMaxPageSize) {
    throw const InspectionException(
      InspectionErrorCode.invalidArguments,
      'Invalid retained capture selection or bounds.',
    );
  }
  final projectId = await loadProjectAppId(projectRoot);
  final storage = PrivateHostStorage.open(projectRoot);
  try {
    final manifest = _readManifest(storage, sessionId, projectId);
    final records = <VfDiagnosticEvent>[];
    var preceding = manifest.evictedThroughSequence ?? 0;
    for (var i = 0; i < manifest.segments.length; i++) {
      final segment = manifest.segments[i];
      final bytes = storage.readFile([
        '.vf',
        'logs',
        sessionId,
        segment.file,
      ], maxBytes: 1024 * 1024);
      if (bytes == null ||
          bytes.length < segment.bytes ||
          (bytes.length > segment.bytes &&
              (i != manifest.segments.length - 1 ||
                  (!manifest.isWriterActive &&
                      manifest.state != JsonlCaptureState.interrupted)))) {
        throw const FormatException(
          'Capture segment does not match committed index.',
        );
      }
      final prefix = bytes.sublist(0, segment.bytes);
      if (prefix.last != 10) {
        throw const FormatException('Incomplete committed record.');
      }
      final lines = const LineSplitter().convert(utf8.decode(prefix));
      if (lines.isEmpty) {
        throw const FormatException('Empty committed segment.');
      }
      var first = 0;
      for (final line in lines) {
        final raw = jsonDecode(line);
        if (raw is! Map || !raw.keys.every((key) => key is String)) {
          throw const FormatException('Invalid retained event.');
        }
        final event = VfDiagnosticEvent.fromJson(
          Map<String, Object?>.from(raw),
        );
        if (event.identity != manifest.identity ||
            event.sequence <= preceding ||
            event.sequence > segment.lastSequence) {
          throw const FormatException(
            'Invalid retained event identity or ordering.',
          );
        }
        if (first == 0) first = event.sequence;
        preceding = event.sequence;
        records.add(projectInspectionEvent(event));
      }
      if (first != segment.firstSequence || preceding != segment.lastSequence) {
        throw const FormatException('Invalid retained segment bounds.');
      }
    }
    final filter = const VfDiagnosticEventFilter();
    VfDiagnosticCursor cursor(int position) =>
        (identity: manifest.identity, filter: filter, after: position);
    if (after > manifest.cursor) {
      return (
        manifest: manifest,
        page: (
          identity: manifest.identity,
          time: manifest.updatedAt,
          events: const <VfDiagnosticEvent>[],
          status: VfDiagnosticPageStatus.staleCursor,
          gap: null,
          nextCursor: null,
          oversized: false,
          droppedCount: manifest.cursor - records.length,
        ),
      );
    }
    var scanned = after;
    VfDiagnosticGap? gap;
    final selected = <VfDiagnosticEvent>[];
    var usedBytes = 0;
    var oversized = false;
    for (final event in records.where((event) => event.sequence > after)) {
      if (event.sequence > scanned + 1) {
        if (selected.isNotEmpty || gap != null) break;
        gap = (first: scanned + 1, last: event.sequence - 1);
        scanned = gap.last;
      }
      final size = utf8.encode(jsonEncode(event.toJson())).length;
      if (selected.length == limit ||
          usedBytes + size > vfDiagnosticMaxPageBytes - 4096) {
        oversized = selected.isEmpty && size > vfDiagnosticMaxPageBytes - 4096;
        break;
      }
      selected.add(event);
      usedBytes += size;
      scanned = event.sequence;
    }
    if (selected.isEmpty &&
        gap == null &&
        !oversized &&
        scanned < manifest.cursor) {
      gap = (first: scanned + 1, last: manifest.cursor);
      scanned = manifest.cursor;
    }
    return (
      manifest: manifest,
      page: (
        identity: manifest.identity,
        time: manifest.updatedAt,
        events: List<VfDiagnosticEvent>.unmodifiable(selected),
        status: gap == null
            ? VfDiagnosticPageStatus.current
            : VfDiagnosticPageStatus.retentionGap,
        gap: gap,
        nextCursor: cursor(scanned),
        oversized: oversized,
        droppedCount: manifest.cursor - records.length,
      ),
    );
  } on FormatException {
    throw const InspectionException(
      InspectionErrorCode.protocolError,
      'Retained capture has invalid committed data.',
    );
  } finally {
    storage.close();
  }
}

SessionManifest _readManifest(
  PrivateHostStorage storage,
  String sessionId,
  String projectId,
) {
  final dir = ['.vf', 'logs', sessionId];
  final bytes = storage.readFile([
    ...dir,
    'manifest.json',
  ], maxBytes: 64 * 1024);
  if (bytes == null) {
    throw const InspectionException(
      InspectionErrorCode.sessionNotFound,
      'Retained capture was not found.',
    );
  }
  final decoded = jsonDecode(utf8.decode(bytes));
  if (decoded is! Map || !decoded.keys.every((key) => key is String)) {
    throw const FormatException('Invalid manifest.');
  }
  final SessionManifest manifest;
  try {
    manifest = SessionManifest.fromJson(Map<String, Object?>.from(decoded));
  } on Object {
    throw const FormatException('Invalid capture manifest.');
  }
  if (manifest.projectId != projectId ||
      manifest.identity.sessionId != sessionId) {
    throw const FormatException('Capture project or session mismatch.');
  }
  return manifest.withWriterActivity(
    storage.writerActive([...dir, '.writer.lock']),
  );
}
