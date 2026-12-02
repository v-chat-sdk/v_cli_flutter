import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dart_mcp/server.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'mcp_config.dart';
import 'mcp_sanitizer.dart';
import 'mcp_tool_error.dart';

/// Bounded, strictly read-only MCP inspection tools backed by an injected
/// [VfDiagnosticReader].
final class VfInspectionTools {
  /// Creates inspection tool definitions and handlers for [_reader].
  VfInspectionTools({
    required this._reader,
    this._config = const VfMcpServerConfig(),
  }) : _sanitizer = const VfMcpSanitizer(),
       _roleAware = null {
    _config.validate();
  }

  VfInspectionTools.roleAware({
    required String projectId,
    required VfMcpServerConfig config,
    VfMcpSessionBinding? boundSession,
    FutureOr<VfMcpSessionBinding> Function(String sessionId)? resolveSession,
    FutureOr<VfMcpSessionList> Function()? discoverSessions,
  }) : _reader = null,
       _config = config,
       _sanitizer = const VfMcpSanitizer(),
       _roleAware = (
         projectId: projectId,
         boundSession: boundSession,
         resolveSession: resolveSession,
         discoverSessions: discoverSessions,
       ) {
    config.validate();
    final validMode = boundSession == null
        ? resolveSession != null &&
              discoverSessions != null &&
              config.sessionId == null
        : resolveSession == null &&
              discoverSessions == null &&
              (config.sessionId == null ||
                  config.sessionId == boundSession.identity.sessionId);
    if (!isVfDiagnosticId(projectId) || !validMode) {
      throw ArgumentError('Invalid project or role-aware MCP session mode.');
    }
    if (boundSession != null &&
        _bindingError(boundSession, boundSession.identity.sessionId) != null) {
      throw ArgumentError('Invalid role-aware MCP session binding.');
    }
    if (config.maxResponseBytes < _mcpResultBytes(_emptyRoleError)) {
      throw ArgumentError('MCP response budget cannot fit an error result.');
    }
  }

  final VfDiagnosticReader? _reader;
  final VfMcpServerConfig _config;
  final VfMcpSanitizer _sanitizer;
  final ({
    String projectId,
    VfMcpSessionBinding? boundSession,
    FutureOr<VfMcpSessionBinding> Function(String sessionId)? resolveSession,
    FutureOr<VfMcpSessionList> Function()? discoverSessions,
  })?
  _roleAware;
  final _activeReads = <VfCancellationSignal>{};
  bool _closed = false;

  bool get isRoleAware => _roleAware != null;
  bool get _discovery => _roleAware?.discoverSessions != null;

  /// Tool definition for `vf_snapshot`.
  Tool get snapshotTool => isRoleAware
      ? _roleTool(vfMcpSnapshotToolName, 'Read VF diagnostic snapshot', {
          'namespace': _namespaceSchema,
          'ownerId': _idSchema,
          'cursor': _cursorSchema(snapshot: true),
        })
      : _legacySnapshotTool;

  Tool get _legacySnapshotTool => Tool(
    name: vfMcpSnapshotToolName,
    title: 'Read VF diagnostic snapshot',
    description:
        'Reads one bounded, sanitized diagnostic snapshot from the selected '
        'authorized VF debug session.',
    inputSchema: ObjectSchema(
      description: 'No arguments accepted.',
      properties: const <String, Schema>{},
      additionalProperties: false,
    ),
    annotations: ToolAnnotations(
      title: 'Read VF diagnostic snapshot',
      readOnlyHint: true,
      destructiveHint: false,
      idempotentHint: true,
      openWorldHint: false,
    ),
  );

  /// Tool definition for `vf_events`.
  Tool get eventsTool => isRoleAware
      ? _roleTool(vfMcpEventsToolName, 'Read VF diagnostic events', {
          'after': _positionSchema,
          'filter': _filterSchema(snapshot: false),
          'cursor': _cursorSchema(snapshot: false),
        })
      : _legacyEventsTool;

  Tool get _legacyEventsTool => Tool(
    name: vfMcpEventsToolName,
    title: 'Read VF diagnostic events',
    description:
        'Reads one bounded, sanitized page of diagnostic events from the '
        'selected authorized VF debug session.',
    inputSchema: ObjectSchema(
      description: 'Bounded cursor query for diagnostic events.',
      properties: <String, Schema>{
        'sessionId': Schema.string(
          description:
              'Diagnostic session ID (optional when bound at server startup; '
              'must match the bound session if supplied).',
          minLength: 1,
          maxLength: vfMcpMaxSessionIdLength,
        ),
        'after': Schema.int(
          description:
              'Return events strictly after this monotonic sequence '
              '(default: $vfMcpDefaultEventsAfter).',
          minimum: 0,
          maximum: vfMcpMaxAfterSequence,
        ),
        'limit': Schema.int(
          description:
              'Maximum number of events to return '
              '(1..${_config.maxEventsLimit}, '
              'default: ${_config.defaultEventsLimit}).',
          minimum: 1,
          maximum: _config.maxEventsLimit,
        ),
      },
      required: _config.sessionId == null ? const <String>['sessionId'] : null,
      additionalProperties: false,
    ),
    annotations: ToolAnnotations(
      title: 'Read VF diagnostic events',
      readOnlyHint: true,
      destructiveHint: false,
      idempotentHint: true,
      openWorldHint: false,
    ),
  );

  /// Immutable list of all read-only tools exposed by this server.
  List<Tool> get tools => List<Tool>.unmodifiable([
    snapshotTool,
    eventsTool,
    if (_discovery) _sessionsTool,
  ]);

  /// Returns true when [name] matches one of the registered read-only tools.
  bool hasTool(String name) =>
      name == vfMcpSnapshotToolName ||
      name == vfMcpEventsToolName ||
      (_discovery && name == _sessionsToolName);

  /// Handles a `vf_snapshot` tool invocation.
  Future<CallToolResult> callSnapshot(Map<String, Object?>? arguments) async {
    if (isRoleAware) {
      return _callRoleTool(snapshotTool, arguments, _readRoleSnapshot);
    }
    final normalizedArgs = arguments ?? const <String, Object?>{};
    final argsError = _validateRequestBounds(normalizedArgs, snapshotTool);
    if (argsError != null) {
      return argsError;
    }
    try {
      final snapshot = await _runWithTimeout(() => _reader!.snapshot());
      return _encodeSnapshot(snapshot);
    } catch (error) {
      return mapUnexpectedError(error);
    }
  }

  /// Handles a `vf_events` tool invocation.
  Future<CallToolResult> callEvents(Map<String, Object?>? arguments) async {
    if (isRoleAware) {
      return _callRoleTool(eventsTool, arguments, _readRoleEvents);
    }
    final normalizedArgs = arguments ?? const <String, Object?>{};
    final argsError = _validateRequestBounds(normalizedArgs, eventsTool);
    if (argsError != null) {
      return argsError;
    }
    final parsed = _parseEventsArgs(normalizedArgs);
    if (parsed.error != null) {
      return parsed.error!;
    }
    try {
      final page = await _runWithTimeout(
        () => _reader!.readEvents(
          sessionId: parsed.sessionId!,
          after: parsed.after,
          limit: parsed.limit,
        ),
      );
      return _encodeEventsPage(
        page,
        sessionId: parsed.sessionId!,
        after: parsed.after,
        limit: parsed.limit,
      );
    } catch (error) {
      return mapUnexpectedError(error);
    }
  }

  /// Formats a sanitized error result for an unknown or disallowed tool name.
  CallToolResult unknownToolError() => isRoleAware
      ? _roleError('unknown_tool')
      : _errorResult(
          code: 'unknown_tool',
          message:
              'Requested tool is not available on this read-only MCP server.',
        );

  /// Maps any caught exception into a sanitized MCP tool error result.
  CallToolResult mapUnexpectedError(Object error) {
    if (isRoleAware) return _roleUnexpectedError(error);
    final mapped = mapVfMcpError(error, customMapper: _config.errorMapper);
    return _errorResult(code: mapped.code, message: mapped.message);
  }

  Tool _roleTool(String name, String title, Map<String, Schema> selectors) =>
      _readOnlyTool(
        name,
        title,
        ObjectSchema(
          properties: {
            'sessionId': _idSchema,
            'limit': Schema.int(minimum: 1, maximum: _config.maxEventsLimit),
            ...selectors,
          },
          required: _discovery ? const ['sessionId'] : null,
          additionalProperties: false,
        ),
      );

  Tool get _sessionsTool => _readOnlyTool(
    _sessionsToolName,
    'List authorized VF diagnostic sessions',
    ObjectSchema(additionalProperties: false),
  );

  /// Handles the discovery-only tool invocation.
  Future<CallToolResult> callSessions(Map<String, Object?>? arguments) {
    if (!_discovery) return Future.value(unknownToolError());
    return _callRoleTool(_sessionsTool, arguments, (_, _, cancellation) async {
      final sessions = await _roleAware!.discoverSessions!();
      if (cancellation.isCancelled) return _roleError('interrupted');

      final identities = <Map<String, Object?>>[];
      final seen = <String>{};
      final count = math.min(
        sessions.identities.length,
        vfDiagnosticMaxPageSize,
      );
      for (var index = 0; index < count; index++) {
        final identity = sessions.identities[index];
        final error = _identityError(identity);
        if (error != null) return _roleError(error);
        if (!seen.add(identity.sessionId)) return _roleError('protocol_error');
        identities.add(identity.toJson());
      }
      // Shortening a discovery list exposes only a prefix of the verified rows.
      while (true) {
        final result = _roleResult({
          'version': vfDiagnosticHandshakeVersion,
          'sessions': identities,
          'truncated':
              sessions.truncated ||
              identities.length < sessions.identities.length,
        });
        if (_mcpResultBytes(result) <= _config.maxResponseBytes) return result;
        if (identities.isEmpty) return _roleError('response_too_large');
        identities.removeLast();
      }
    });
  }

  Future<CallToolResult> _callRoleTool(
    Tool tool,
    Map<String, Object?>? arguments,
    Future<CallToolResult> Function(
      Map<String, Object?> args,
      int limit,
      VfCancellationSignal cancellation,
    )
    read,
  ) async {
    final args = arguments ?? const <String, Object?>{};
    final requested = args['sessionId'];
    try {
      if (utf8.encode(jsonEncode(args)).length > _config.maxRequestBytes ||
          tool.inputSchema.validate(args).isNotEmpty ||
          (args.containsKey('limit') && args['limit'] is! int) ||
          (args.containsKey('after') && args['after'] is! int) ||
          (args.containsKey('after') && args.containsKey('cursor')) ||
          (requested is String && !isVfDiagnosticId(requested))) {
        return _roleError('invalid_arguments');
      }
    } on Object {
      return _roleError('invalid_arguments');
    }
    final limit = (args['limit'] as int?) ?? _config.defaultEventsLimit;
    return _runRoleRead((cancellation) => read(args, limit, cancellation));
  }

  Future<CallToolResult> _readRoleSnapshot(
    Map<String, Object?> args,
    int limit,
    VfCancellationSignal cancellation,
  ) async {
    final VfDiagnosticSnapshotCursor? cursor;
    final VfDiagnosticSnapshotFilter filter;
    try {
      cursor = args.containsKey('cursor')
          ? vfDiagnosticSnapshotCursorFromJson(
              args['cursor'] as Map<String, Object?>,
            )
          : null;
      filter = vfDiagnosticSnapshotFilterFromJson({
        'namespace': ?(args['namespace'] ?? cursor?.filter.namespace),
        'ownerId': ?(args['ownerId'] ?? cursor?.filter.ownerId),
      });
    } on FormatException {
      return _roleError('invalid_arguments');
    }

    final (binding, error) = await _selectSession(args['sessionId'] as String?);
    if (cancellation.isCancelled) return _roleError('interrupted');
    if (binding == null) return _roleError(error!);
    if (cursor != null &&
        (cursor.identity != binding.identity || cursor.filter != filter)) {
      return _roleError('stale_cursor');
    }
    final page = await binding.reader.readSnapshotPage(
      identity: binding.identity,
      filter: filter,
      cursor: cursor,
      limit: limit,
      maxBytes: _readerBudget,
      cancellation: cancellation,
    );
    if (cancellation.isCancelled) return _roleError('interrupted');
    final identityError = _pageIdentityError(page.identity, binding.identity);
    if (identityError != null) return _roleError(identityError);

    final projected = _projectSnapshotPage(page, filter, cursor, limit);
    return _boundedRoleResult(vfDiagnosticSnapshotPageToJson(projected));
  }

  Future<CallToolResult> _readRoleEvents(
    Map<String, Object?> args,
    int limit,
    VfCancellationSignal cancellation,
  ) async {
    final VfDiagnosticCursor? suppliedCursor;
    final VfDiagnosticEventFilter filter;
    try {
      suppliedCursor = args.containsKey('cursor')
          ? vfDiagnosticEventCursorFromJson(
              args['cursor'] as Map<String, Object?>,
            )
          : null;
      filter = args.containsKey('filter')
          ? VfDiagnosticEventFilter.fromJson(
              args['filter'] as Map<String, Object?>,
            )
          : suppliedCursor?.filter ?? const VfDiagnosticEventFilter();
    } on FormatException {
      return _roleError('invalid_arguments');
    }

    final (binding, error) = await _selectSession(args['sessionId'] as String?);
    if (cancellation.isCancelled) return _roleError('interrupted');
    if (binding == null) return _roleError(error!);
    if (suppliedCursor != null &&
        (suppliedCursor.identity != binding.identity ||
            suppliedCursor.filter != filter)) {
      return _roleError('stale_cursor');
    }
    final after = suppliedCursor?.after ?? (args['after'] as int?) ?? 0;
    final page = await binding.reader.readEventPage(
      identity: binding.identity,
      filter: filter,
      cursor: (identity: binding.identity, filter: filter, after: after),
      limit: limit,
      maxBytes: _readerBudget,
      cancellation: cancellation,
    );
    if (cancellation.isCancelled) return _roleError('interrupted');
    final identityError = _pageIdentityError(page.identity, binding.identity);
    if (identityError != null) return _roleError(identityError);

    final projected = _projectEventPage(page, filter, after, limit);
    return _boundedRoleResult(vfDiagnosticEventPageToJson(projected));
  }

  Future<(VfMcpSessionBinding?, String?)> _selectSession(
    String? requested,
  ) async {
    final mode = _roleAware!;
    final bound = mode.boundSession;
    final selected = requested ?? bound?.identity.sessionId;
    if (selected == null) return (null, 'invalid_arguments');
    final binding = bound ?? await mode.resolveSession!(selected);
    final error = _bindingError(binding, selected);
    return error == null ? (binding, null) : (null, error);
  }

  String? _bindingError(VfMcpSessionBinding binding, String selected) {
    if (binding.projectId != _roleAware!.projectId ||
        binding.identity.sessionId != selected) {
      return 'stale_session';
    }
    return _identityError(binding.identity);
  }

  Future<CallToolResult> _runRoleRead(
    Future<CallToolResult> Function(VfCancellationSignal) read,
  ) async {
    if (_closed) return _roleError('interrupted');
    if (_activeReads.length >= _roleMaxConcurrentReads) {
      return _roleError('busy');
    }

    final signal = VfCancellationSignal();
    _activeReads.add(signal);
    final response = Completer<CallToolResult>();
    final deadline = Timer(_config.toolTimeout, () {
      if (response.isCompleted) return;
      response.complete(_roleError('timeout'));
      signal.cancel();
    });
    final cancellation = signal.onCancel(() {
      if (!response.isCompleted) response.complete(_roleError('interrupted'));
    });

    // Only the actual operation releases the slot. Its client-facing response
    // can finish earlier on timeout or closure.
    unawaited(
      Future.sync(() => read(signal)).then<void>(
        (result) {
          _activeReads.remove(signal);
          if (!response.isCompleted) response.complete(result);
        },
        onError: (Object error, StackTrace _) {
          _activeReads.remove(signal);
          if (!response.isCompleted) {
            response.complete(_roleUnexpectedError(error));
          }
        },
      ),
    );
    try {
      return await response.future;
    } finally {
      deadline.cancel();
      await cancellation.cancel();
    }
  }

  /// Cancels pending role-aware readers when their STDIO connection closes.
  void close() {
    _closed = true;
    for (final read in _activeReads) {
      read.cancel();
    }
  }

  /// Safe reply for role-aware calls made before the initialized handshake.
  CallToolResult notReadyError() => _roleError('not_initialized');

  // Nested text serialization can at most double the bytes of a JSON page.
  // Give that budget to the reader so its own cursors remain authoritative.
  int get _readerBudget => math.max(
    1,
    math.min(
      vfDiagnosticMaxPageBytes,
      (_config.maxResponseBytes -
              _mcpResultBytes(
                CallToolResult(content: [Content.text(text: '')]),
              )) ~/
          2,
    ),
  );

  CallToolResult _boundedRoleResult(Map<String, Object?> payload) {
    final result = _roleResult(payload);
    return _mcpResultBytes(result) <= _config.maxResponseBytes
        ? result
        : _roleError('response_too_large');
  }

  CallToolResult _roleUnexpectedError(Object error) {
    // A host may classify an error, but its arbitrary text never enters STDIO.
    try {
      final mapped = mapVfMcpError(error, customMapper: _config.errorMapper);
      return _roleError(mapped.code);
    } on Object {
      return _roleError('inspection_failed');
    }
  }

  CallToolResult _roleError(String code) {
    final message = _roleErrorMessages[code];
    final safeCode = message == null ? 'inspection_failed' : code;
    final result = _roleResult({
      'version': vfDiagnosticHandshakeVersion,
      'error': safeCode,
      'message': message ?? _roleErrorMessages[safeCode],
    }, isError: true);
    if (_mcpResultBytes(result) <= _config.maxResponseBytes) return result;
    final compact = _roleResult({
      'version': vfDiagnosticHandshakeVersion,
      'error': safeCode,
    }, isError: true);
    return _mcpResultBytes(compact) <= _config.maxResponseBytes
        ? compact
        : _emptyRoleError;
  }

  CallToolResult? _validateRequestBounds(
    Map<String, Object?> arguments,
    Tool tool,
  ) {
    final String encoded;
    try {
      encoded = jsonEncode(arguments);
    } catch (_) {
      return _errorResult(
        code: 'invalid_arguments',
        message: 'Tool arguments must be valid JSON.',
      );
    }
    if (utf8.encode(encoded).length > _config.maxRequestBytes) {
      return _errorResult(
        code: 'invalid_arguments',
        message:
            'Tool arguments exceed the ${_config.maxRequestBytes}-byte limit.',
      );
    }
    final validationErrors = tool.inputSchema.validate(arguments);
    if (validationErrors.isNotEmpty) {
      return _errorResult(
        code: 'invalid_arguments',
        message: 'Tool arguments failed schema validation for ${tool.name}.',
      );
    }
    return null;
  }

  ({String? sessionId, int after, int limit, CallToolResult? error})
  _parseEventsArgs(Map<String, Object?> arguments) {
    const allowedKeys = {'sessionId', 'after', 'limit'};
    for (final key in arguments.keys) {
      if (!allowedKeys.contains(key)) {
        return (
          sessionId: null,
          after: vfMcpDefaultEventsAfter,
          limit: _config.defaultEventsLimit,
          error: _errorResult(
            code: 'invalid_arguments',
            message: 'Unexpected argument for $vfMcpEventsToolName.',
          ),
        );
      }
    }
    final rawSessionId = arguments['sessionId'];
    final String? resolvedSessionId;
    if (rawSessionId != null) {
      if (rawSessionId is! String || !isValidVfMcpSessionId(rawSessionId)) {
        return (
          sessionId: null,
          after: vfMcpDefaultEventsAfter,
          limit: _config.defaultEventsLimit,
          error: _errorResult(
            code: 'invalid_arguments',
            message:
                'sessionId must be a valid non-empty diagnostic session ID.',
          ),
        );
      }
      if (_config.sessionId != null && rawSessionId != _config.sessionId) {
        return (
          sessionId: null,
          after: vfMcpDefaultEventsAfter,
          limit: _config.defaultEventsLimit,
          error: _errorResult(
            code: 'stale_session',
            message: 'Requested sessionId does not match the bound session.',
          ),
        );
      }
      resolvedSessionId = rawSessionId;
    } else if (_config.sessionId != null) {
      resolvedSessionId = _config.sessionId;
    } else {
      return (
        sessionId: null,
        after: vfMcpDefaultEventsAfter,
        limit: _config.defaultEventsLimit,
        error: _errorResult(
          code: 'invalid_arguments',
          message: 'sessionId is required when no session was bound at server start.',
        ),
      );
    }
    final rawAfter = arguments['after'];
    final int after;
    if (rawAfter == null) {
      after = vfMcpDefaultEventsAfter;
    } else if (rawAfter is int &&
        rawAfter >= 0 &&
        rawAfter <= vfMcpMaxAfterSequence) {
      after = rawAfter;
    } else {
      return (
        sessionId: null,
        after: vfMcpDefaultEventsAfter,
        limit: _config.defaultEventsLimit,
        error: _errorResult(
          code: 'invalid_arguments',
          message:
              'after must be an integer between 0 and $vfMcpMaxAfterSequence.',
        ),
      );
    }
    final rawLimit = arguments['limit'];
    final int limit;
    if (rawLimit == null) {
      limit = _config.defaultEventsLimit;
    } else if (rawLimit is int &&
        rawLimit >= 1 &&
        rawLimit <= _config.maxEventsLimit) {
      limit = rawLimit;
    } else {
      return (
        sessionId: null,
        after: vfMcpDefaultEventsAfter,
        limit: _config.defaultEventsLimit,
        error: _errorResult(
          code: 'invalid_arguments',
          message:
              'limit must be an integer between 1 and ${_config.maxEventsLimit}.',
        ),
      );
    }
    return (
      sessionId: resolvedSessionId,
      after: after,
      limit: limit,
      error: null,
    );
  }

  Future<T> _runWithTimeout<T>(FutureOr<T> Function() action) {
    final future = Future<T>.sync(action);
    unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    return future.timeout(_config.toolTimeout);
  }

  CallToolResult _encodeSnapshot(VfDiagnosticSnapshot snapshot) {
    if (_sanitizer.isProductionEnvironment(snapshot.identity.environment)) {
      return _errorResult(
        code: 'mcp_denied',
        message: 'MCP inspection is denied for production environments.',
      );
    }
    if (_config.sessionId != null &&
        snapshot.identity.sessionId != _config.sessionId) {
      return _errorResult(
        code: 'stale_session',
        message: 'Snapshot session identity does not match the bound session.',
      );
    }
    final sanitizedSnapshot = VfDiagnosticSnapshot(
      identity: _sanitizer.sanitizeIdentity(snapshot.identity),
      sequence: snapshot.sequence,
      time: snapshot.time.toUtc(),
      partial: snapshot.partial,
      sections: _sanitizer.sanitizeMap(snapshot.sections),
    );
    final fullPayload = sanitizedSnapshot.toJson();
    final fullText = jsonEncode(fullPayload);
    if (utf8.encode(fullText).length <= _config.maxResponseBytes) {
      return CallToolResult(content: <Content>[Content.text(text: fullText)]);
    }
    final keptSections = <String, Object?>{};
    for (final entry in sanitizedSnapshot.sections.entries) {
      final candidate = _boundedSnapshotJson(
        sanitizedSnapshot,
        <String, Object?>{...keptSections, entry.key: entry.value},
      );
      if (utf8.encode(jsonEncode(candidate)).length <=
          _config.maxResponseBytes) {
        keptSections[entry.key] = entry.value;
      } else {
        break;
      }
    }
    final trimmedText = jsonEncode(
      _boundedSnapshotJson(sanitizedSnapshot, keptSections),
    );
    if (utf8.encode(trimmedText).length <= _config.maxResponseBytes) {
      return CallToolResult(
        content: <Content>[Content.text(text: trimmedText)],
      );
    }
    return _errorResult(
      code: 'response_too_large',
      message:
          'Diagnostic snapshot exceeds the ${_config.maxResponseBytes}-byte '
          'response limit.',
    );
  }

  Map<String, Object?> _boundedSnapshotJson(
    VfDiagnosticSnapshot snapshot,
    Map<String, Object?> sections,
  ) => <String, Object?>{
    'version': vfDiagnosticProtocolVersion,
    'identity': snapshot.identity.toJson(),
    'sequence': snapshot.sequence,
    'time': snapshot.time.toUtc().toIso8601String(),
    'partial': true,
    'truncated': true,
    'sections': sections,
  };

  CallToolResult _encodeEventsPage(
    VfDiagnosticPage page, {
    required String sessionId,
    required int after,
    required int limit,
  }) {
    var truncated = page.events.length > limit;
    final boundedSource = truncated
        ? page.events.sublist(0, limit)
        : page.events;
    final sanitizedEvents = <VfDiagnosticEvent>[];
    for (final event in boundedSource) {
      if (_sanitizer.isProductionEnvironment(event.identity.environment)) {
        return _errorResult(
          code: 'mcp_denied',
          message: 'MCP inspection is denied for production environments.',
        );
      }
      if (event.identity.sessionId != sessionId) {
        return _errorResult(
          code: 'stale_session',
          message:
              'Diagnostic event identity does not match the selected session.',
        );
      }
      sanitizedEvents.add(_sanitizer.sanitizeEvent(event));
    }
    final initialNextSequence = truncated
        ? (sanitizedEvents.isNotEmpty ? sanitizedEvents.last.sequence : after)
        : page.nextSequence;
    final fullPayload = _eventsPayloadJson(
      sessionId: sessionId,
      status: page.status,
      nextSequence: initialNextSequence,
      after: after,
      limit: limit,
      events: sanitizedEvents,
      truncated: truncated,
    );
    final fullText = jsonEncode(fullPayload);
    if (utf8.encode(fullText).length <= _config.maxResponseBytes) {
      return CallToolResult(content: <Content>[Content.text(text: fullText)]);
    }
    final keptEvents = <VfDiagnosticEvent>[];
    for (final event in sanitizedEvents) {
      final candidateEvents = <VfDiagnosticEvent>[...keptEvents, event];
      final candidatePayload = _eventsPayloadJson(
        sessionId: sessionId,
        status: page.status,
        nextSequence: event.sequence,
        after: after,
        limit: limit,
        events: candidateEvents,
        truncated: true,
      );
      if (utf8.encode(jsonEncode(candidatePayload)).length <=
          _config.maxResponseBytes) {
        keptEvents.add(event);
      } else {
        break;
      }
    }
    if (keptEvents.isNotEmpty) {
      final trimmedPayload = _eventsPayloadJson(
        sessionId: sessionId,
        status: page.status,
        nextSequence: keptEvents.last.sequence,
        after: after,
        limit: limit,
        events: keptEvents,
        truncated: true,
      );
      final trimmedText = jsonEncode(trimmedPayload);
      if (utf8.encode(trimmedText).length <= _config.maxResponseBytes) {
        return CallToolResult(
          content: <Content>[Content.text(text: trimmedText)],
        );
      }
    }
    return _errorResult(
      code: 'response_too_large',
      message:
          'Diagnostic events response exceeds the '
          '${_config.maxResponseBytes}-byte limit.',
    );
  }

  Map<String, Object?> _eventsPayloadJson({
    required String sessionId,
    required VfCursorStatus status,
    required int? nextSequence,
    required int after,
    required int limit,
    required List<VfDiagnosticEvent> events,
    required bool truncated,
  }) => <String, Object?>{
    'version': vfDiagnosticProtocolVersion,
    'sessionId': sessionId,
    if (events.isNotEmpty) 'identity': events.first.identity.toJson(),
    'status': status.name,
    'nextSequence': nextSequence,
    'after': after,
    'limit': limit,
    if (truncated) 'truncated': true,
    'events': <Map<String, Object?>>[
      for (final event in events) event.toJson(),
    ],
  };

  CallToolResult _errorResult({required String code, required String message}) {
    final safeCode = _sanitizer.sanitizeErrorCode(code);
    final safeMessage = _sanitizer.sanitizeErrorMessage(message);
    var text = jsonEncode(<String, Object?>{
      'version': vfDiagnosticProtocolVersion,
      'error': safeCode,
      'message': safeMessage,
    });
    if (utf8.encode(text).length > _config.maxResponseBytes) {
      text = jsonEncode(<String, Object?>{
        'version': vfDiagnosticProtocolVersion,
        'error': safeCode,
      });
    }
    return CallToolResult(
      isError: true,
      content: <Content>[Content.text(text: text)],
    );
  }
}

const _sessionsToolName = 'vf_sessions';
const _roleMaxConcurrentReads = 2;

final _idSchema = Schema.string(
  minLength: 1,
  maxLength: vfMcpMaxSessionIdLength,
  pattern: r'^[A-Za-z0-9][A-Za-z0-9._-]*$',
);
final _namespaceSchema = Schema.string(pattern: r'^[a-z][a-z0-9._-]{0,63}$');
final _positionSchema = Schema.int(minimum: 0, maximum: vfMcpMaxAfterSequence);
const _eventFields = [
  'category',
  'severity',
  'operation',
  'scopeId',
  'moduleId',
  'traceId',
];

ObjectSchema _filterSchema({required bool snapshot}) => ObjectSchema(
  properties: snapshot
      ? {'namespace': _namespaceSchema, 'ownerId': _idSchema}
      : {for (final field in _eventFields) field: _idSchema},
  additionalProperties: false,
);

ObjectSchema _cursorSchema({required bool snapshot}) {
  const identifiers = ['appId', 'environment', 'instanceId', 'sessionId'];
  return ObjectSchema(
    properties: {
      'identity': ObjectSchema(
        properties: {
          for (final field in identifiers) field: _idSchema,
          'role': UntitledSingleSelectEnumSchema(
            values: VfDiagnosticRole.values.map((role) => role.name).toList(),
          ),
          'buildMode': UntitledSingleSelectEnumSchema(
            values: VfDiagnosticBuildMode.values
                .map((mode) => mode.name)
                .toList(),
          ),
        },
        required: [...identifiers, 'role', 'buildMode'],
        additionalProperties: false,
      ),
      'filter': _filterSchema(snapshot: snapshot),
      'after': _positionSchema,
      if (snapshot) 'revision': _positionSchema,
    },
    required: ['identity', 'filter', 'after', if (snapshot) 'revision'],
    additionalProperties: false,
  );
}

Tool _readOnlyTool(String name, String title, ObjectSchema schema) => Tool(
  name: name,
  title: title,
  description: title,
  inputSchema: schema,
  annotations: ToolAnnotations(
    title: title,
    readOnlyHint: true,
    destructiveHint: false,
    idempotentHint: true,
    openWorldHint: false,
  ),
);

String? _identityError(VfDiagnosticIdentity identity) {
  if (!identity.isRoleAware || !identity.hasSafeIdentifiers) {
    return 'stale_session';
  }
  if (identity.role == VfDiagnosticRole.production) return 'mcp_denied';
  if (identity.buildMode != VfDiagnosticBuildMode.debug) return 'mcp_denied';
  return null;
}

String? _pageIdentityError(
  VfDiagnosticIdentity actual,
  VfDiagnosticIdentity selected,
) => _identityError(actual) ?? (actual == selected ? null : 'stale_session');

bool _safePosition(int value) => value >= 0 && value <= vfMcpMaxAfterSequence;

bool _terminal(VfDiagnosticPageStatus status) =>
    status == VfDiagnosticPageStatus.staleCursor ||
    status == VfDiagnosticPageStatus.interrupted;

VfDiagnosticEventPage _projectEventPage(
  VfDiagnosticEventPage page,
  VfDiagnosticEventFilter filter,
  int after,
  int limit,
) {
  final next = page.nextCursor;
  final gap = page.gap;
  if (page.events.length > limit ||
      !_safePosition(page.droppedCount) ||
      (next != null &&
          (next.identity != page.identity ||
              next.filter != filter ||
              !_safePosition(next.after) ||
              next.after < after)) ||
      ((page.status == VfDiagnosticPageStatus.retentionGap) != (gap != null)) ||
      (gap != null &&
          (gap.first != after + 1 ||
              !_safePosition(gap.last) ||
              gap.last < gap.first ||
              next == null ||
              (next.after < gap.last && !page.oversized))) ||
      ((_terminal(page.status) || page.status == VfDiagnosticPageStatus.busy) &&
          (page.events.isNotEmpty || next != null || page.oversized)) ||
      (page.oversized &&
          (page.events.isNotEmpty || next == null || next.after != after))) {
    throw const FormatException('Invalid diagnostic event page.');
  }

  var previous = gap?.last ?? after;
  final events = <VfDiagnosticEvent>[];
  for (final event in page.events) {
    if (event.identity != page.identity ||
        !_safePosition(event.sequence) ||
        event.sequence <= previous ||
        (next != null && event.sequence > next.after) ||
        !filter.matches(event) ||
        ![
          event.category,
          event.severity,
          event.operation,
          event.scopeId,
          event.moduleId,
          event.traceId,
        ].whereType<String>().every(isVfDiagnosticId)) {
      throw const FormatException('Invalid diagnostic event row.');
    }
    previous = event.sequence;
    events.add(
      VfDiagnosticEvent(
        identity: event.identity,
        time: event.time,
        sequence: event.sequence,
        category: event.category,
        severity: event.severity,
        operation: event.operation,
        scopeId: event.scopeId,
        moduleId: event.moduleId,
        traceId: event.traceId,
        data: sanitizeVfDiagnosticFields(event.data),
      ),
    );
  }
  return (
    identity: page.identity,
    time: page.time,
    events: events,
    status: page.status,
    gap: gap,
    nextCursor: next,
    oversized: page.oversized,
    droppedCount: page.droppedCount,
  );
}

const _snapshotReasons = {
  'inspector_busy',
  'inspector_capacity',
  'inspector_duplicate',
  'inspector_error',
  'inspector_excluded',
  'inspector_interrupted',
  'inspector_projection_limit',
  'inspector_timeout',
  'inspector_unsupported',
};

VfDiagnosticSnapshotPage _projectSnapshotPage(
  VfDiagnosticSnapshotPage page,
  VfDiagnosticSnapshotFilter filter,
  VfDiagnosticSnapshotCursor? cursor,
  int limit,
) {
  final next = page.nextCursor;
  final after = cursor?.after ?? 0;
  final terminal = _terminal(page.status);
  final busy = page.status == VfDiagnosticPageStatus.busy;
  if (!_safePosition(page.sequence) ||
      !_safePosition(page.revision) ||
      page.sections.length > limit ||
      page.status == VfDiagnosticPageStatus.retentionGap ||
      (next != null &&
          (next.identity != page.identity ||
              next.filter != filter ||
              next.revision != page.revision ||
              !_safePosition(next.after) ||
              next.after != after + page.sections.length ||
              (page.sections.isEmpty && !page.oversized))) ||
      (terminal &&
          (page.sections.isNotEmpty || next != null || page.oversized)) ||
      (cursor != null && !terminal && cursor.revision != page.revision) ||
      (busy && next != null) ||
      (page.oversized &&
          (page.sections.isNotEmpty ||
              !(busy
                  ? cursor == null
                  : next != null && next.after == after)))) {
    throw const FormatException('Invalid diagnostic snapshot page.');
  }

  final sections = <VfDiagnosticSnapshotSection>[];
  for (final section in page.sections) {
    vfDiagnosticSnapshotFilterFromJson({
      'namespace': section.namespace,
      'ownerId': ?section.ownerId,
    });
    if ((filter.namespace != null && section.namespace != filter.namespace) ||
        (filter.ownerId != null && section.ownerId != filter.ownerId)) {
      throw const FormatException('Invalid diagnostic snapshot section.');
    }
    final projected = projectVfDiagnosticFields(section.data);
    sections.add((
      namespace: section.namespace,
      ownerId: section.ownerId,
      status: section.status,
      reason: _snapshotReasons.contains(section.reason) ? section.reason : null,
      data: projected.data,
      truncated: section.truncated || projected.truncated,
    ));
  }
  return (
    identity: page.identity,
    time: page.time,
    sequence: page.sequence,
    revision: page.revision,
    sections: sections,
    status: page.status,
    nextCursor: next,
    oversized: page.oversized,
  );
}

final _emptyRoleError = CallToolResult(content: const [], isError: true);

int _mcpResultBytes(CallToolResult result) =>
    utf8.encode(jsonEncode(result)).length;

CallToolResult _roleResult(Map<String, Object?> payload, {bool? isError}) =>
    CallToolResult(
      isError: isError,
      content: [Content.text(text: jsonEncode(payload))],
    );

const _roleErrorMessages = {
  'ambiguous_session': 'More than one authorized diagnostic session matched.',
  'authorization_denied': 'The session did not authorize MCP inspection.',
  'busy': 'Inspection is busy. Retry when an active read finishes.',
  'inspection_failed': 'Diagnostic inspection failed.',
  'interrupted': 'Diagnostic inspection was interrupted.',
  'invalid_arguments': 'Invalid diagnostic inspection arguments.',
  'mcp_denied': 'MCP requires a non-production debug session.',
  'not_initialized': 'Complete the MCP initialization handshake first.',
  'protocol_error': 'The diagnostic reader returned an invalid page.',
  'response_too_large':
      'The diagnostic response exceeds the byte limit. Narrow the query.',
  'session_not_found': 'No authorized diagnostic session matched.',
  'stale_cursor': 'The cursor does not match the selected identity or filter.',
  'stale_session':
      'The diagnostic identity does not match the selected session.',
  'timeout': 'Diagnostic inspection timed out.',
  'transport_failed': 'The diagnostic connection failed.',
  'unknown_tool': 'The requested read-only tool is unavailable.',
};
