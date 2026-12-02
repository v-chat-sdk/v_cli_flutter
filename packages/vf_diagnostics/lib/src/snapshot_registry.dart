import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:vf_contracts/vf_contracts.dart';

import 'redaction_policy.dart';

part 'inspector_registration.dart';

/// Callback returning allowlisted diagnostic state for a single namespace.
typedef VfSnapshotInspector = FutureOr<Map<String, Object?>> Function();

/// A bounded projection of already observed state. Providers must avoid
/// resolving dependencies and observe cancellation at safe boundaries.
typedef VfCancellableSnapshotInspector =
    FutureOr<Map<String, Object?>> Function(VfCancellationSignal cancellation);

typedef _InspectorEntry = ({
  VfInspectorRegistration registration,
  VfCancellableSnapshotInspector inspector,
  Set<String> allowedKeys,
  VfDiagnosticFieldPolicy? fieldPolicy,
  String? pageRowsField,
});

typedef _InspectorWork = ({
  String? Function() stoppedReason,
  void Function(String? reason) stop,
});

typedef _Observation = ({
  List<VfDiagnosticSnapshotSection> sections,
  bool busy,
});

typedef _Projection = ({Map<String, Object?> data, bool truncated});

typedef _SnapshotRead = ({
  VfDiagnosticIdentity identity,
  VfDiagnosticSnapshotFilter filter,
  int revision,
  int sequence,
  DateTime time,
  List<VfDiagnosticSnapshotSection> sections,
});

/// Bounded registry of allowlisted, owner-scoped snapshot inspectors.
final class VfSnapshotRegistry {
  VfSnapshotRegistry({
    this.maxInspectors = defaultMaxInspectors,
    this.inspectorTimeout = defaultInspectorTimeout,
    this.maxConcurrentReads = defaultMaxConcurrentReads,
    Set<String>? allowedNamespaces,
    VfRedactionPolicy? retentionPolicy,
    VfRedactionPolicy? exportPolicy,
  }) : _allowedNamespaces = allowedNamespaces == null
           ? null
           : Set<String>.unmodifiable(allowedNamespaces),
       _retentionPolicy = retentionPolicy ?? VfRedactionPolicy(),
       _exportPolicy = exportPolicy ?? retentionPolicy ?? VfRedactionPolicy() {
    RangeError.checkValueInInterval(
      maxInspectors,
      1,
      0x7fffffff,
      'maxInspectors',
    );
    RangeError.checkValueInInterval(
      maxConcurrentReads,
      1,
      vfDiagnosticMaxPageSize,
      'maxConcurrentReads',
    );
    if (inspectorTimeout <= Duration.zero) {
      throw ArgumentError('Inspector timeout must be positive.');
    }
  }

  static const int defaultMaxInspectors = 32;
  static const int defaultMaxConcurrentReads = 2;
  static const Duration defaultInspectorTimeout = Duration(milliseconds: 250);

  static const _admissionNamespace = 'vf.diagnostics.admission';
  static const _busy = 'inspector_busy';
  static const _capacity = 'inspector_capacity';
  static const _duplicate = 'inspector_duplicate';
  static const _error = 'inspector_error';
  static const _excluded = 'inspector_excluded';
  static const _interrupted = 'inspector_interrupted';
  static const _projectionLimit = 'inspector_projection_limit';
  static const _timeout = 'inspector_timeout';
  static const _unsupported = 'inspector_unsupported';
  static final _namespacePattern = RegExp(r'^[a-z][a-z0-9._-]{0,63}$');

  /// Bounds admitted inspectors, retained omission details, and unsettled
  /// provider jobs, including cancelled jobs that have yet to settle.
  final int maxInspectors;

  /// Bounds concurrent captures, active provider reads, and resumable views.
  final int maxConcurrentReads;
  final Duration inspectorTimeout;
  final Set<String>? _allowedNamespaces;
  final VfRedactionPolicy _retentionPolicy;
  final VfRedactionPolicy _exportPolicy;

  final _entries = <String, _InspectorEntry>{};
  final _omissions = <(String, String), VfDiagnosticSnapshotSection>{};
  final _outstanding = <String, _InspectorWork>{};
  final _savedReads = <int, _SnapshotRead>{};
  int _droppedOmissions = 0;
  int _activeReads = 0;
  int _activeProviders = 0;
  int _membershipRevision = 0;
  int _readRevision = 0;

  int get inspectorCount => _entries.length;

  /// Registers a namespaced inspector scoped to [ownerId] with explicit
  /// [allowedKeys] projection (empty by default).
  ///
  /// Optional admission returns a disposed handle and records bounded coverage
  /// if a valid inspector cannot be admitted.
  VfInspectorRegistration registerInspector({
    required String namespace,
    required String ownerId,
    required VfSnapshotInspector inspector,
    Set<String> allowedKeys = const <String>{},
    bool optional = false,
  }) => _register(
    namespace: namespace,
    ownerId: ownerId,
    inspector: (_) => inspector(),
    allowedKeys: allowedKeys,
    optional: optional,
  );

  /// Registers a cooperative provider whose declared field types constrain
  /// both admission and export. [pageRowsField] selects a declared rows field
  /// for record-level pagination. Registration never invokes the provider.
  VfInspectorRegistration registerProvider({
    required String namespace,
    required String ownerId,
    required VfCancellableSnapshotInspector inspector,
    required VfDiagnosticFieldPolicy fieldPolicy,
    String? pageRowsField,
    bool optional = true,
  }) {
    if (!isVfDiagnosticId(ownerId)) {
      throw ArgumentError('Invalid diagnostic inspector owner.');
    }
    String? declaredRowsField;
    if (pageRowsField != null) {
      if (!isVfDiagnosticFieldName(pageRowsField) ||
          !fieldPolicy.declaresRows(pageRowsField)) {
        throw ArgumentError('A declared diagnostic rows field is required.');
      }
      final normalized = normalizeVfDiagnosticFieldName(pageRowsField);
      declaredRowsField = fieldPolicy.fieldNames.firstWhere(
        (name) => normalizeVfDiagnosticFieldName(name) == normalized,
      );
    }
    return _register(
      namespace: namespace,
      ownerId: ownerId,
      inspector: inspector,
      allowedKeys: fieldPolicy.fieldNames,
      fieldPolicy: fieldPolicy,
      pageRowsField: declaredRowsField,
      optional: optional,
    );
  }

  VfInspectorRegistration _register({
    required String namespace,
    required String ownerId,
    required VfCancellableSnapshotInspector inspector,
    required Set<String> allowedKeys,
    required bool optional,
    VfDiagnosticFieldPolicy? fieldPolicy,
    String? pageRowsField,
  }) {
    if (!_isNamespace(namespace) || namespace == _admissionNamespace) {
      throw ArgumentError('Invalid diagnostic inspector namespace.');
    }
    if (ownerId.isEmpty) {
      throw ArgumentError('Diagnostic inspector owner must not be empty.');
    }

    final key = (namespace, ownerId);
    final rejection = switch (_admissionFailure(namespace)) {
      _excluded when !optional => throw ArgumentError(
        'Inspector namespace is excluded.',
      ),
      _duplicate when !optional => throw StateError(
        'Inspector namespace is already registered.',
      ),
      _capacity when !optional => throw StateError('Inspector limit reached.'),
      final reason => reason,
    };
    if (rejection != null) {
      if (isVfDiagnosticId(ownerId)) {
        _recordOmission(namespace, ownerId, rejection);
      }
      return VfInspectorRegistration.noop(
        namespace: namespace,
        ownerId: ownerId,
      );
    }

    late final VfInspectorRegistration registration;
    registration = VfInspectorRegistration._(
      namespace: namespace,
      ownerId: ownerId,
      onDispose: () => _removeEntry(registration),
    );
    _entries[namespace] = (
      registration: registration,
      inspector: inspector,
      allowedKeys: Set<String>.unmodifiable(allowedKeys),
      fieldPolicy: fieldPolicy,
      pageRowsField: pageRowsField,
    );
    _omissions.remove(key);
    _membershipChanged();
    return registration;
  }

  String? _admissionFailure(String namespace) {
    if (_allowedNamespaces?.contains(namespace) == false) return _excluded;
    if (_entries.containsKey(namespace)) return _duplicate;
    if (_entries.length >= maxInspectors) return _capacity;
    return null;
  }

  void _recordOmission(String namespace, String ownerId, String reason) {
    final key = (namespace, ownerId);
    if (_omissions.containsKey(key) || _omissions.length < maxInspectors) {
      if (_omissions[key]?.reason == reason) return;
      _omissions[key] = _coverage(
        namespace: namespace,
        ownerId: ownerId,
        status: reason == _excluded
            ? VfDiagnosticSectionStatus.excluded
            : VfDiagnosticSectionStatus.unavailable,
        reason: reason,
      );
    } else {
      if (_droppedOmissions == 0x7fffffff) return;
      _droppedOmissions++;
    }
    _membershipChanged();
  }

  /// Unregisters inspectors owned by [ownerId] and cancels their active reads.
  int unregisterOwner(String ownerId) {
    final registrations = _entries.values
        .map((entry) => entry.registration)
        .where((registration) => registration.ownerId == ownerId)
        .toList(growable: false);
    for (final registration in registrations) {
      registration.dispose();
    }
    final count = _omissions.length;
    _omissions.removeWhere((key, _) => key.$2 == ownerId);
    if (_omissions.length != count) _membershipChanged();
    return registrations.length;
  }

  /// Unregisters all inspectors and cancels active projections.
  void clear() {
    for (final entry in _entries.values) {
      entry.registration._markDisposed();
      _outstanding[entry.registration.namespace]?.stop(null);
    }
    _entries.clear();
    _omissions.clear();
    _droppedOmissions = 0;
    _membershipChanged();
  }

  /// Captures the existing map-shaped view, optionally targeted to one owner
  /// or namespace. For resumable reads use [capturePage].
  Future<VfDiagnosticSnapshot> capture({
    required VfDiagnosticIdentity identity,
    required int sequence,
    required DateTime time,
    String? namespace,
    String? ownerId,
  }) async {
    final filter = (namespace: namespace, ownerId: ownerId);
    _validateFilter(filter);
    _validateIdentity(identity);
    final observation = await _observe(filter, strict: identity.isRoleAware);
    final sections = <String, Object?>{};
    var partial = observation.busy;
    for (final section in observation.sections) {
      final reason = section.reason;
      if (reason != null || section.truncated) {
        sections[section.namespace] = Map<String, Object?>.unmodifiable({
          ...section.data,
          if (reason != null) ...{
            'status': section.status.name,
            'reason': reason,
          },
          if (section.truncated) 'truncated': true,
        });
        partial = true;
      } else {
        sections[section.namespace] = section.data;
      }
    }
    return VfDiagnosticSnapshot(
      identity: identity,
      sequence: sequence,
      time: time.toUtc(),
      partial: partial,
      sections: sections,
    );
  }

  /// Takes a bounded observation or continues a previously observed revision
  /// for the same identity and filter without invoking any inspector again.
  ///
  /// A busy response reports available coverage without publishing a revision.
  /// The caller must authorize its connection before requesting a page.
  Future<VfDiagnosticSnapshotPage> capturePage({
    required VfDiagnosticIdentity identity,
    required int sequence,
    required DateTime time,
    VfDiagnosticSnapshotFilter filter = vfDiagnosticAllSnapshotSections,
    VfDiagnosticSnapshotCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) async {
    if (!identity.isRoleAware || !identity.hasSafeIdentifiers) {
      throw ArgumentError(
        'A safe, role-aware diagnostic identity is required.',
      );
    }
    _validateFilter(filter);
    RangeError.checkValueInInterval(limit, 1, vfDiagnosticMaxPageSize, 'limit');
    RangeError.checkValueInInterval(
      maxBytes,
      1,
      vfDiagnosticMaxPageBytes,
      'maxBytes',
    );
    RangeError.checkNotNegative(sequence, 'sequence');

    VfDiagnosticSnapshotPage empty(VfDiagnosticPageStatus status) =>
        _boundedPage((
          identity: identity,
          revision: _readRevision,
          sequence: sequence,
          time: time.toUtc(),
          sections: const [],
          status: status,
          nextCursor: null,
          oversized: false,
        ), maxBytes);

    if (cancellation?.isCancelled == true) {
      return empty(VfDiagnosticPageStatus.interrupted);
    }
    if (cursor != null) {
      final read = _savedReads[cursor.revision];
      if (read == null ||
          cursor.identity != identity ||
          read.identity != identity ||
          cursor.filter != filter ||
          read.filter != filter ||
          cursor.after < 0 ||
          cursor.after >= read.sections.length) {
        return empty(VfDiagnosticPageStatus.staleCursor);
      }
      return _page(read, after: cursor.after, limit: limit, maxBytes: maxBytes);
    }

    empty(VfDiagnosticPageStatus.current);
    final membership = _membershipRevision;
    final observation = await _observe(
      filter,
      strict: true,
      cancellation: cancellation,
    );
    if (cancellation?.isCancelled == true) {
      return empty(VfDiagnosticPageStatus.interrupted);
    }
    if (membership != _membershipRevision) {
      return empty(VfDiagnosticPageStatus.staleCursor);
    }

    final revision = observation.busy ? _readRevision : _readRevision + 1;
    final namespace = filter.namespace;
    final read = (
      identity: identity,
      filter: filter,
      revision: revision,
      sequence: sequence,
      time: time.toUtc(),
      sections:
          observation.sections.isEmpty && namespace != null && !observation.busy
          ? <VfDiagnosticSnapshotSection>[
              _coverage(
                namespace: namespace,
                ownerId: filter.ownerId,
                status: _allowedNamespaces?.contains(namespace) == false
                    ? VfDiagnosticSectionStatus.excluded
                    : VfDiagnosticSectionStatus.unsupported,
                reason: _allowedNamespaces?.contains(namespace) == false
                    ? _excluded
                    : _unsupported,
              ),
            ]
          : [for (final section in observation.sections) ..._pageRows(section)],
    );
    final page = _page(
      read,
      after: 0,
      limit: limit,
      maxBytes: maxBytes,
      busy: observation.busy,
    );
    if (observation.busy) return page;

    _readRevision = revision;
    _savedReads.removeWhere(
      (_, prior) => prior.identity == identity && prior.filter == filter,
    );
    _savedReads[revision] = read;
    if (_savedReads.length > maxConcurrentReads) {
      _savedReads.remove(_savedReads.keys.first);
    }
    return page;
  }

  Iterable<VfDiagnosticSnapshotSection> _pageRows(
    VfDiagnosticSnapshotSection section,
  ) sync* {
    final pageRowsField = _entries[section.namespace]?.pageRowsField;
    final fields = pageRowsField == null
        ? const ['items', 'routes']
        : [pageRowsField];
    for (final field in fields) {
      final rows = section.data[field];
      if (rows is! List<Map<String, Object?>>) continue;
      if (rows.isEmpty) {
        yield _coverage(
          namespace: section.namespace,
          ownerId: section.ownerId,
          status: section.truncated
              ? VfDiagnosticSectionStatus.unavailable
              : VfDiagnosticSectionStatus.empty,
          reason: section.truncated ? _projectionLimit : null,
          data: section.data,
          truncated: section.truncated,
        );
      } else {
        for (final row in rows) {
          yield _coverage(
            namespace: section.namespace,
            ownerId: section.ownerId,
            status: section.status,
            data: Map<String, Object?>.unmodifiable({
              ...section.data,
              field: List<Map<String, Object?>>.unmodifiable([row]),
            }),
            truncated: section.truncated,
          );
        }
      }
      return;
    }
    yield section;
  }

  VfDiagnosticSnapshotPage _page(
    _SnapshotRead read, {
    required int after,
    required int limit,
    required int maxBytes,
    bool busy = false,
  }) {
    VfDiagnosticSnapshotPage result(
      List<VfDiagnosticSnapshotSection> sections, {
      bool oversized = false,
    }) {
      final next = after + sections.length;
      return (
        identity: read.identity,
        time: read.time,
        revision: read.revision,
        sequence: read.sequence,
        sections: List<VfDiagnosticSnapshotSection>.unmodifiable(sections),
        status: busy
            ? VfDiagnosticPageStatus.busy
            : VfDiagnosticPageStatus.current,
        nextCursor: !busy && next < read.sections.length
            ? (
                identity: read.identity,
                filter: read.filter,
                revision: read.revision,
                after: next,
              )
            : null,
        oversized: oversized,
      );
    }

    final end = min(read.sections.length, after + limit);
    if (end == read.sections.length) {
      final terminal = result(read.sections.sublist(after, end));
      if (_wireBytes(terminal) <= maxBytes) return terminal;
    }
    final rows = <VfDiagnosticSnapshotSection>[];
    var lastFit = result(rows);
    for (var i = after; i < end; i++) {
      rows.add(read.sections[i]);
      final candidate = result(rows);
      if (_wireBytes(candidate) > maxBytes) {
        return rows.length == 1
            ? _boundedPage(result(const [], oversized: true), maxBytes)
            : lastFit;
      }
      lastFit = candidate;
    }
    return _boundedPage(lastFit, maxBytes);
  }

  static VfDiagnosticSnapshotPage _boundedPage(
    VfDiagnosticSnapshotPage page,
    int maxBytes,
  ) {
    if (_wireBytes(page) > maxBytes) {
      throw ArgumentError(
        'Byte limit cannot fit the diagnostic page envelope.',
      );
    }
    return page;
  }

  static int _wireBytes(VfDiagnosticSnapshotPage page) =>
      utf8.encode(jsonEncode(vfDiagnosticSnapshotPageToJson(page))).length;

  Future<_Observation> _observe(
    VfDiagnosticSnapshotFilter filter, {
    required bool strict,
    VfCancellationSignal? cancellation,
  }) async {
    final entries = [
      for (final entry in _entries.values)
        if (_matchesFilter(
              filter,
              entry.registration.namespace,
              entry.registration.ownerId,
            ) &&
            (!strict || isVfDiagnosticId(entry.registration.ownerId)))
          entry,
    ];
    final result = List<VfDiagnosticSnapshotSection?>.filled(
      entries.length,
      null,
    );
    var busy = _activeReads >= maxConcurrentReads;
    void markBusy() {
      busy = true;
    }

    if (busy) {
      for (var i = 0; i < entries.length; i++) {
        result[i] = _unavailable(entries[i], _busy);
      }
    } else {
      _activeReads++;
      try {
        var next = 0;
        Future<void> observeNext() async {
          while (next < entries.length && cancellation?.isCancelled != true) {
            final index = next++;
            result[index] = await _runInspector(
              entries[index],
              strict: strict,
              onBusy: markBusy,
              cancellation: cancellation,
            );
          }
        }

        await Future.wait([
          for (var i = 0; i < min(entries.length, maxConcurrentReads); i++)
            observeNext(),
        ]);
      } finally {
        _activeReads--;
      }
    }

    final sections = <String, VfDiagnosticSnapshotSection>{};
    for (var i = 0; i < entries.length; i++) {
      final row = result[i];
      if (row != null && !entries[i].registration.isDisposed) {
        sections[row.namespace] = row;
      }
    }
    for (final row in _omissions.values) {
      if (_matchesFilter(filter, row.namespace, row.ownerId)) {
        sections.putIfAbsent(row.namespace, () => row);
      }
    }
    if (_droppedOmissions > 0 &&
        filter.ownerId == null &&
        (filter.namespace == null || filter.namespace == _admissionNamespace)) {
      sections[_admissionNamespace] = _coverage(
        namespace: _admissionNamespace,
        status: VfDiagnosticSectionStatus.unavailable,
        reason: _capacity,
        data: Map<String, Object?>.unmodifiable({'count': _droppedOmissions}),
        truncated: true,
      );
    }
    return (sections: sections.values.toList(growable: false), busy: busy);
  }

  Future<VfDiagnosticSnapshotSection?> _runInspector(
    _InspectorEntry entry, {
    required bool strict,
    required void Function() onBusy,
    VfCancellationSignal? cancellation,
  }) async {
    final registration = entry.registration;
    final namespace = registration.namespace;
    if (registration.isDisposed || cancellation?.isCancelled == true) {
      return null;
    }

    final existing = _outstanding[namespace];
    if (existing != null) {
      onBusy();
      return existing.stoppedReason() == _timeout
          ? _unavailable(entry, _timeout)
          : _unavailable(entry, _busy);
    }
    if (_activeProviders >= maxConcurrentReads ||
        _outstanding.length >= maxInspectors) {
      onBusy();
      return _unavailable(entry, _busy);
    }

    _activeProviders++;
    final completion = Completer<VfDiagnosticSnapshotSection?>();
    final signal = VfCancellationSignal();
    final elapsed = Stopwatch()..start();
    late final Timer deadline;
    String? stoppedReason;
    var slotReleased = false;
    void releaseSlot() {
      if (!slotReleased) {
        _activeProviders--;
        slotReleased = true;
      }
    }

    // Cancellation frees the read slot, but this namespace stays fenced until
    // the application's future actually settles.
    void stop(String? reason) {
      if (!completion.isCompleted) {
        stoppedReason = reason;
        deadline.cancel();
        signal.cancel();
        releaseSlot();
        completion.complete(
          reason == null ? null : _unavailable(entry, reason),
        );
      }
    }

    deadline = Timer(inspectorTimeout, () => stop(_timeout));
    final listener = cancellation?.onCancel(() => stop(_interrupted));
    final work = (stoppedReason: () => stoppedReason, stop: stop);
    _outstanding[namespace] = work;
    unawaited(
      Future<void>.microtask(() async {
        try {
          if (signal.isCancelled || cancellation?.isCancelled == true) return;
          final raw = await entry.inspector(signal);
          if (signal.isCancelled || cancellation?.isCancelled == true) return;
          if (elapsed.elapsed >= inspectorTimeout) {
            stop(_timeout);
            return;
          }
          final projection = _project(
            entry,
            raw,
            strict: strict || entry.fieldPolicy != null,
          );
          if (!completion.isCompleted) {
            final (:data, :truncated) = projection;
            completion.complete(
              _coverage(
                namespace: namespace,
                ownerId: _safeOwner(registration.ownerId),
                status: switch ((data.isEmpty, truncated)) {
                  (false, _) => VfDiagnosticSectionStatus.populated,
                  (true, true) => VfDiagnosticSectionStatus.unavailable,
                  (true, false) => VfDiagnosticSectionStatus.empty,
                },
                reason: data.isEmpty && truncated ? _projectionLimit : null,
                data: data,
                truncated: truncated,
              ),
            );
          }
        } on TimeoutException {
          stop(_timeout);
        } catch (_) {
          if (!completion.isCompleted) {
            completion.complete(_unavailable(entry, _error));
          }
        } finally {
          if (cancellation?.isCancelled == true) stop(_interrupted);
          deadline.cancel();
          releaseSlot();
          _outstanding.remove(namespace);
        }
      }),
    );
    try {
      return await completion.future;
    } finally {
      await listener?.cancel();
    }
  }

  _Projection _project(
    _InspectorEntry entry,
    Map<String, Object?> raw, {
    required bool strict,
  }) {
    if (!strict) {
      final retained = _retentionPolicy.sanitize(
        raw,
        allowedKeys: entry.allowedKeys,
      );
      final exported = _exportPolicy.sanitize(
        retained,
        allowedKeys: entry.allowedKeys,
      );
      return (
        data: exported,
        truncated:
            retained['truncated'] == true ||
            retained['_truncated'] == true ||
            exported['_truncated'] == true,
      );
    }
    final retained = _retentionPolicy.projectFields(
      raw,
      allowedKeys: entry.allowedKeys,
      fieldPolicy: entry.fieldPolicy,
    );
    final exported = _exportPolicy.projectFields(
      retained.data,
      allowedKeys: entry.allowedKeys,
      fieldPolicy: entry.fieldPolicy,
    );
    return (
      data: exported.data,
      truncated:
          retained.truncated ||
          exported.truncated ||
          retained.data['truncated'] == true,
    );
  }

  void _removeEntry(VfInspectorRegistration registration) {
    final namespace = registration.namespace;
    if (identical(_entries[namespace]?.registration, registration)) {
      _entries.remove(namespace);
      _outstanding[namespace]?.stop(null);
      _membershipChanged();
    }
  }

  void _membershipChanged() {
    _membershipRevision++;
    _savedReads.clear();
  }

  static VfDiagnosticSnapshotSection _unavailable(
    _InspectorEntry entry,
    String reason,
  ) => _coverage(
    namespace: entry.registration.namespace,
    ownerId: _safeOwner(entry.registration.ownerId),
    status: VfDiagnosticSectionStatus.unavailable,
    reason: reason,
  );

  static VfDiagnosticSnapshotSection _coverage({
    required String namespace,
    String? ownerId,
    required VfDiagnosticSectionStatus status,
    String? reason,
    Map<String, Object?> data = const {},
    bool truncated = false,
  }) => (
    namespace: namespace,
    ownerId: ownerId,
    status: status,
    reason: reason,
    data: data,
    truncated: truncated,
  );

  static String? _safeOwner(String ownerId) =>
      isVfDiagnosticId(ownerId) ? ownerId : null;

  static bool _isNamespace(String value) =>
      _namespacePattern.hasMatch(value) && isVfDiagnosticId(value);

  static bool _matchesFilter(
    VfDiagnosticSnapshotFilter filter,
    String namespace,
    String? ownerId,
  ) =>
      (filter.namespace == null || filter.namespace == namespace) &&
      (filter.ownerId == null || filter.ownerId == ownerId);

  static void _validateFilter(VfDiagnosticSnapshotFilter filter) {
    final (:namespace, :ownerId) = filter;
    if ((namespace != null && !_isNamespace(namespace)) ||
        (ownerId != null && !isVfDiagnosticId(ownerId))) {
      throw ArgumentError('Invalid diagnostic snapshot filter.');
    }
  }

  static void _validateIdentity(VfDiagnosticIdentity identity) {
    if (identity.isRoleAware && !identity.hasSafeIdentifiers) {
      throw ArgumentError('Invalid diagnostic identity.');
    }
  }
}
