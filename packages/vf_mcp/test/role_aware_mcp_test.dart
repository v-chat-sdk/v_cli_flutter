import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_mcp/vf_mcp.dart';

const _project = 'fixture.project';
const _fixtureFlag = 'VF_MCP_ROLE_FIXTURE';
const _identity = VfDiagnosticIdentity(
  appId: 'fixture.app',
  environment: 'dev',
  instanceId: 'fixture-one',
  sessionId: 'session-one',
  role: VfDiagnosticRole.development,
  buildMode: VfDiagnosticBuildMode.debug,
);
const _secondIdentity = VfDiagnosticIdentity(
  appId: 'fixture.app',
  environment: 'preview',
  instanceId: 'fixture-two',
  sessionId: 'session-two',
  role: VfDiagnosticRole.staging,
  buildMode: VfDiagnosticBuildMode.debug,
);
final _time = DateTime.utc(2026, 11, 27);

void main() {
  if (Platform.environment[_fixtureFlag] case final mode?) {
    unawaited(_serveFixture(mode));
    return;
  }

  test(
    'bound STDIO advertises only targeted reads and follows typed cursors',
    () async {
      final reader = _FixtureReader();
      final wire = _memory(bound: _binding(reader));
      addTearDown(() => _finish(wire));

      final tools = await _initialize(
        wire,
        expectedTools: ['vf_snapshot', 'vf_events'],
      );
      final snapshotProperties = _object(
        _object(tools.first['inputSchema'])['properties'],
      );
      expect(
        snapshotProperties.keys,
        unorderedEquals([
          'sessionId',
          'namespace',
          'ownerId',
          'cursor',
          'limit',
        ]),
      );

      final first = await _call(wire, 3, 'vf_snapshot', {
        'namespace': 'vf.test',
        'ownerId': 'owner-one',
        'limit': 1,
      });
      expect(first['version'], 2);
      expect(first['identity'], _identity.toJson());
      expect(first['status'], 'current');
      expect(first['oversized'], false);
      expect(jsonEncode(first), isNot(contains('private-test-token')));
      final second = await _call(wire, 4, 'vf_snapshot', {
        'cursor': first['nextCursor'],
      });
      expect(second['sections'], isEmpty);
      expect(reader.lastSnapshotFilter, (
        namespace: 'vf.test',
        ownerId: 'owner-one',
      ));

      final events = await _call(wire, 5, 'vf_events', {
        'limit': 1,
        'filter': {'traceId': 'trace-one'},
      });
      expect(events['gap'], {'first': 1, 'last': 2});
      expect(events['status'], 'retentionGap');
      final next = await _call(wire, 6, 'vf_events', {
        'cursor': events['nextCursor'],
      });
      expect(next['events'], isEmpty);
      expect(reader.lastEventFilter?.traceId, 'trace-one');
      expect(next['identity'], _identity.toJson());
      expect(reader.reads, 4);
    },
  );

  test('discovery uses raw JSON-RPC over subprocess STDIO', () async {
    final (process, wire) = await _startFixture('discovery');
    final stderr = process.stderr.transform(utf8.decoder).join();
    await _initialize(
      wire,
      expectedTools: ['vf_snapshot', 'vf_events', 'vf_sessions'],
    );
    final listed = await _call(wire, 3, 'vf_sessions', {});
    expect(listed['sessions'], [_identity.toJson(), _secondIdentity.toJson()]);
    expect(listed['truncated'], false);
    await _call(wire, 4, 'vf_events', {}, error: 'invalid_arguments');
    final empty = await _call(wire, 5, 'vf_events', {
      'sessionId': _secondIdentity.sessionId,
      'after': 3,
    });
    expect(empty['identity'], _secondIdentity.toJson());
    expect(empty['events'], isEmpty);
    await _finish(wire);
    expect(await process.exitCode, 0);
    expect(await stderr.timeout(const Duration(seconds: 5)), isEmpty);
  });
  test('rejects a raw STDIO batch before dispatch or aggregate output', () async {
    final (process, wire) = await _startFixture('batch');
    final stderr = process.stderr.transform(utf8.decoder).join();
    await _initialize(
      wire,
      expectedTools: ['vf_snapshot', 'vf_events', 'vf_sessions'],
    );
    final batch = [
      for (var id = 3; id < 27; id++)
        {
          'jsonrpc': '2.0',
          'id': id,
          'method': 'tools/call',
          'params': {'name': 'vf_sessions'},
        },
    ];
    final encoded = utf8.encode(' \t${jsonEncode(batch)}\n');
    expect(encoded.length, lessThan(vfMcpDefaultMaxIncomingFrameBytes));
    wire.input.add(encoded);
    await process.stdin.flush();

    // Wait before closing our stdin, so a normal peer EOF cannot hide dispatch.
    final hasReply = await wire.lines.moveNext().timeout(
      const Duration(seconds: 5),
    );
    expect(
      hasReply,
      false,
      reason: hasReply
          ? 'Batch emitted ${utf8.encode(wire.lines.current).length} bytes.'
          : null,
    );
    await wire.input.close();
    expect(await process.exitCode.timeout(const Duration(seconds: 5)), 0);
    expect(await stderr.timeout(const Duration(seconds: 5)), isEmpty);
  });

  test('a native input stream error cancels active work and exits without raw stderr', () async {
    final (process, wire) = await _startFixture('input-error');
    final stderr = _lines(process.stderr);
    await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
    _send(wire, 'tools/call', id: 3, params: {'name': 'vf_events'});
    expect(await stderr.moveNext().timeout(const Duration(seconds: 5)), isTrue);
    expect(stderr.current, 'fixture reader entered');
    wire.input.add([0]);
    await process.stdin.flush();

    final diagnostics = <String>[];
    while (await stderr.moveNext().timeout(const Duration(seconds: 5))) {
      diagnostics.add(stderr.current);
    }
    expect(diagnostics, ['fixture reader cancelled']);
    expect(
      await wire.lines.moveNext().timeout(const Duration(seconds: 5)),
      isFalse,
    );
    await wire.input.close();
    expect(await process.exitCode.timeout(const Duration(seconds: 5)), 0);
  });

  test(
    'optional role-aware logs include only output frame byte counts',
    () async {
      final logs = StreamController<String>();
      final observed = logs.stream.toList();
      final wire = _memory(bound: _binding(_FixtureReader()), log: logs.sink);
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
      const privateCorrelation = 'fixture-private-correlation-id';
      _send(wire, 'ping', id: privateCorrelation);
      await _receive(wire, privateCorrelation);
      await _finish(wire);
      await logs.close();
      final entries = await observed;
      expect(entries, hasLength(3));
      expect(
        entries,
        everyElement(matches(r'^>>> JSON-RPC frame \(\d+ bytes\)\n$')),
      );
      expect(entries.join(), isNot(contains(privateCorrelation)));
    },
  );

  test('closes on present non-object tool arguments before any read', () async {
    final reader = _FixtureReader();
    for (final arguments in [null, [], 'fixture-input']) {
      final wire = _memory(bound: _binding(reader));
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
      _send(
        wire,
        'tools/call',
        id: 3,
        params: {'name': 'vf_events', 'arguments': arguments},
      );
      expect(
        await wire.lines.moveNext().timeout(const Duration(seconds: 5)),
        isFalse,
      );
      await wire.input.close();
      await wire.done.timeout(const Duration(seconds: 5));
      expect(reader.reads, 0);
    }
  });

  test(
    'rejects malformed selectors and nested cursor fields before reading',
    () async {
      final reader = _FixtureReader();
      final wire = _memory(bound: _binding(reader));
      addTearDown(() => _finish(wire));
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
      final cursor = {
        'identity': _identity.toJson(),
        'filter': {'traceId': 'trace-one'},
        'after': 0,
      };
      final invalid = [
        {'limit': 1.0},
        {'limit': 101},
        {'after': 0.0},
        {'after': vfMcpMaxAfterSequence + 1},
        {'sessionId': null},
        {
          'filter': {'endpoint': 'fixture.invalid'},
        },
        {
          'filter': {'traceId': 'trace/unsafe'},
        },
        {'cursor': cursor, 'after': 0},
        {
          'cursor': {...cursor, 'extra': true},
        },
        {
          'cursor': {
            ...cursor,
            'identity': {..._identity.toJson(), 'extra': true},
          },
        },
        {
          'cursor': {
            ...cursor,
            'identity': {..._identity.toJson()}..remove('role'),
          },
        },
      ];
      var id = 3;
      for (final args in invalid) {
        await _call(wire, id++, 'vf_events', args, error: 'invalid_arguments');
      }
      await _call(wire, id++, 'vf_events', {
        'cursor': cursor,
        'filter': {'traceId': 'trace-other'},
      }, error: 'stale_cursor');
      await _call(wire, id++, 'vf_events', {
        'cursor': {...cursor, 'identity': _secondIdentity.toJson()},
      }, error: 'stale_cursor');
      await _call(wire, id++, 'vf_snapshot', {
        'sessionId': _secondIdentity.sessionId,
      }, error: 'stale_session');
      await _call(wire, id++, 'vf_snapshot', {
        'namespace': 'VF.TEST',
      }, error: 'invalid_arguments');
      await _call(wire, id++, 'vf_sessions', {}, error: 'unknown_tool');
      await _call(wire, id++, 'vf_mutate', {
        'secret': 'fixture-value',
      }, error: 'unknown_tool');
      expect(reader.reads, 0);
    },
  );

  test(
    'discovery rejects unsafe bindings and re-resolves before every read',
    () async {
      const production = VfDiagnosticIdentity(
        appId: 'fixture.app',
        environment: 'renamed-production',
        instanceId: 'fixture-prod',
        sessionId: 'session-prod',
        role: VfDiagnosticRole.production,
        buildMode: VfDiagnosticBuildMode.debug,
      );
      final reader = _FixtureReader();
      VfMcpSessionBinding active = _binding(reader);
      var resolutions = 0;
      final wire = _memory(
        resolve: (selection) {
          resolutions++;
          return selection == production.sessionId
              ? _binding(reader, production)
              : active;
        },
        discover: () => (identities: [_identity, production], truncated: false),
      );
      addTearDown(() => _finish(wire));
      await _initialize(
        wire,
        expectedTools: ['vf_snapshot', 'vf_events', 'vf_sessions'],
      );
      await _call(wire, 3, 'vf_sessions', {}, error: 'mcp_denied');
      await _call(wire, 4, 'vf_events', {
        'sessionId': production.sessionId,
        'after': 3,
      }, error: 'mcp_denied');
      await _call(wire, 5, 'vf_snapshot', {
        'sessionId': _secondIdentity.sessionId,
      }, error: 'stale_session');
      expect(reader.reads, 0);

      final query = {'sessionId': _identity.sessionId, 'after': 3};
      final first = await _call(wire, 6, 'vf_events', query);
      expect(first['events'], isEmpty);
      active = (
        projectId: 'different.project',
        identity: _identity,
        reader: reader,
      );
      await _call(wire, 7, 'vf_events', query, error: 'stale_session');
      expect(reader.reads, 1);

      active = _binding(reader);
      reader.pageIdentity = _secondIdentity;
      await _call(wire, 8, 'vf_events', query, error: 'stale_session');
      reader.pageIdentity = production;
      await _call(wire, 9, 'vf_events', query, error: 'mcp_denied');
      expect(reader.reads, 3);
      expect(resolutions, 6);
    },
  );

  test(
    'rejects incomplete and non-debug bound identities before opening STDIO',
    () async {
      final reader = _FixtureReader();
      for (final (role, mode) in [
        (null, null),
        (VfDiagnosticRole.production, VfDiagnosticBuildMode.debug),
        (VfDiagnosticRole.development, VfDiagnosticBuildMode.profile),
        (VfDiagnosticRole.development, VfDiagnosticBuildMode.release),
      ]) {
        final identity = VfDiagnosticIdentity(
          appId: _identity.appId,
          environment: _identity.environment,
          instanceId: _identity.instanceId,
          sessionId: _identity.sessionId,
          role: role,
          buildMode: mode,
        );
        await expectLater(
          VfMcpServer.serveRoleAwareStdio(
            projectId: _project,
            boundSession: _binding(reader, identity),
          ),
          throwsArgumentError,
        );
      }
      await expectLater(
        VfMcpServer.serveRoleAwareStdio(
          projectId: 'different.project',
          boundSession: _binding(reader),
        ),
        throwsArgumentError,
      );
      await expectLater(
        VfMcpServer.serveRoleAwareStdio(
          projectId: _project,
          boundSession: _binding(reader),
          discoverSessions: () => (identities: [_identity], truncated: false),
        ),
        throwsArgumentError,
      );
      expect(reader.reads, 0);
    },
  );

  test(
    'checks event rows, gap, and cursor progress before exporting',
    () async {
      final reader = _FixtureReader();
      final wire = _memory(bound: _binding(reader));
      addTearDown(() => _finish(wire));
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);

      reader.rowIdentity = _secondIdentity;
      await _call(wire, 3, 'vf_events', {}, error: 'protocol_error');
      reader.rowIdentity = null;
      await _call(wire, 4, 'vf_events', {
        'filter': {'traceId': 'trace-other'},
      }, error: 'protocol_error');

      reader.nextAfter = 2;
      await _call(wire, 5, 'vf_events', {}, error: 'protocol_error');
      reader.nextAfter = null;
      reader.oversized = true;
      final page = await _call(wire, 6, 'vf_events', {});
      expect(page['gap'], {'first': 1, 'last': 2});
      expect(page['events'], isEmpty);
      expect(page['oversized'], true);
      expect(_object(page['nextCursor'])['after'], 0);
    },
  );

  test(
    'rejects a snapshot page with a mismatched selector or revision',
    () async {
      final reader = _FixtureReader();
      final wire = _memory(bound: _binding(reader));
      addTearDown(() => _finish(wire));
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
      await _call(wire, 3, 'vf_snapshot', {
        'namespace': 'vf.other',
      }, error: 'protocol_error');
      final initial = await _call(wire, 4, 'vf_snapshot', {});
      final cursor = _object(initial['nextCursor']);
      await _call(wire, 5, 'vf_snapshot', {
        'cursor': {...cursor, 'revision': 2},
      }, error: 'protocol_error');
      reader.pageIdentity = _secondIdentity;
      await _call(wire, 6, 'vf_snapshot', {
        'cursor': cursor,
      }, error: 'stale_session');
    },
  );

  test(
    'bounds request bytes, discovery lists, and serialized MCP responses',
    () async {
      final reader = _FixtureReader();
      const maximumBytes = 400;
      final wire = _memory(
        resolve: (_) => _binding(reader),
        discover: () =>
            (identities: [_identity, _secondIdentity], truncated: false),
        config: const VfMcpServerConfig(
          maxRequestBytes: 80,
          maxResponseBytes: maximumBytes,
        ),
      );
      addTearDown(() => _finish(wire));
      await _initialize(
        wire,
        expectedTools: ['vf_snapshot', 'vf_events', 'vf_sessions'],
      );
      final listed = await _call(
        wire,
        3,
        'vf_sessions',
        {},
        maximumBytes: maximumBytes,
      );
      expect(listed['sessions'], [_identity.toJson()]);
      expect(listed['truncated'], true);
      await _call(
        wire,
        4,
        'vf_events',
        {
          'sessionId': _identity.sessionId,
          'filter': {'traceId': 't' * 100},
        },
        error: 'invalid_arguments',
        maximumBytes: maximumBytes,
      );
      expect(reader.reads, 0);
      await _call(
        wire,
        5,
        'vf_events',
        {'sessionId': _identity.sessionId},
        error: 'response_too_large',
        maximumBytes: maximumBytes,
      );
      expect(reader.lastBudget, lessThan(maximumBytes ~/ 2));
    },
  );

  test(
    'sanitizes SDK errors and reader failures without stdout noise',
    () async {
      final reader = _FixtureReader()
        ..beforeRead = (_) async =>
            throw StateError('/fixture/private/project');
      final wire = _memory(
        bound: _binding(reader),
        config: VfMcpServerConfig(
          errorMapper: (_) => const VfMcpToolError(
            code: 'authorization_denied',
            message: '/fixture/private/project ws://localhost:1234/token/ws',
          ),
        ),
      );
      addTearDown(() => _finish(wire));
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
      final payload = await _call(
        wire,
        3,
        'vf_events',
        {},
        error: 'authorization_denied',
      );
      expect(jsonEncode(payload), isNot(contains('fixture/private')));
      _send(wire, 'tools/call', id: 4, params: ['fixture-private-input']);
      final frame = await _receiveFrame(wire, 4);
      expect(
        _object(frame['error']).keys,
        unorderedEquals(['code', 'message']),
      );
      expect(jsonEncode(frame), isNot(contains('fixture-private-input')));
      expect(jsonEncode(frame), isNot(contains('stack')));
      _send(wire, 'ping', id: 5);
      await _receive(wire, 5);
    },
  );

  test('times out cooperatively and keeps each abandoned concurrency slot until settlement', () async {
    final signals = <VfCancellationSignal>[];
    final unsettled = [Completer<void>(), Completer<void>()];
    final reader = _FixtureReader()
      ..beforeRead = (signal) {
        signals.add(signal);
        return signals.length <= unsettled.length
            ? unsettled[signals.length - 1].future
            : Future.value();
      };
    final wire = _memory(
      bound: _binding(reader),
      config: const VfMcpServerConfig(toolTimeout: Duration(milliseconds: 150)),
    );
    addTearDown(() => _finish(wire));
    await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
    await _call(wire, 3, 'vf_events', {}, error: 'timeout');
    await _call(wire, 4, 'vf_events', {}, error: 'timeout');
    expect(signals, hasLength(2));
    expect(signals.every((signal) => signal.isCancelled), isTrue);
    await _call(wire, 5, 'vf_events', {}, error: 'busy');
    expect(reader.reads, 2);
    unsettled[0].complete();
    await Future<void>.delayed(Duration.zero);
    await _call(wire, 6, 'vf_events', {});
    expect(reader.reads, 3);
    unsettled[1].complete();
  });

  test(
    'EOF cancels an active reader and a late resolver cannot start a read',
    () async {
      final pendingRead = Completer<void>();
      final entered = Completer<VfCancellationSignal>();
      final reader = _FixtureReader()
        ..beforeRead = (signal) {
          entered.complete(signal);
          return pendingRead.future;
        };
      final wire = _memory(bound: _binding(reader));
      await _initialize(wire, expectedTools: ['vf_snapshot', 'vf_events']);
      _send(wire, 'tools/call', id: 3, params: {'name': 'vf_events'});
      final signal = await entered.future.timeout(const Duration(seconds: 5));
      await _finish(wire);
      expect(signal.isCancelled, isTrue);
      pendingRead.complete();

      final selected = Completer<VfMcpSessionBinding>();
      final resolving = Completer<void>();
      final discovery = _memory(
        resolve: (_) {
          resolving.complete();
          return selected.future;
        },
        discover: () => (identities: [_identity], truncated: false),
      );
      await _initialize(
        discovery,
        expectedTools: ['vf_snapshot', 'vf_events', 'vf_sessions'],
      );
      _send(
        discovery,
        'tools/call',
        id: 3,
        params: {
          'name': 'vf_events',
          'arguments': {'sessionId': _identity.sessionId},
        },
      );
      await resolving.future.timeout(const Duration(seconds: 5));
      await _finish(discovery);
      selected.complete(_binding(reader));
      await Future<void>.delayed(Duration.zero);
      expect(reader.reads, 1);
    },
  );

  test(
    'closes on an oversize or invalid UTF-8 STDIO line without reading',
    () async {
      final reader = _FixtureReader();
      for (final bytes in <List<int>>[
        [...List.filled(65, 0x20), 0x0a],
        [0xff, 0x0a],
      ]) {
        final wire = _memory(
          bound: _binding(reader),
          config: const VfMcpServerConfig(maxIncomingFrameBytes: 64),
        );
        wire.input.add(bytes);
        expect(
          await wire.lines.moveNext().timeout(const Duration(seconds: 5)),
          false,
        );
        await wire.input.close();
        await wire.done.timeout(const Duration(seconds: 5));
        expect(reader.reads, 0);
      }
    },
  );
}

Future<void> _serveFixture(String mode) async {
  final reader = _FixtureReader();
  if (mode == 'input-error') {
    reader.beforeRead = (signal) async {
      stderr.writeln('fixture reader entered');
      await signal.cancelled;
      stderr.writeln('fixture reader cancelled');
    };
    await VfMcpServer.serveRoleAwareStdio(
      projectId: _project,
      boundSession: _binding(reader),
      input: stdin.map((chunk) {
        if (chunk.contains(0)) {
          throw StateError('synthetic upstream input error');
        }
        return chunk;
      }),
    );
    return;
  }

  final recordDispatch = mode == 'batch';
  await VfMcpServer.serveRoleAwareStdio(
    projectId: _project,
    config: recordDispatch
        ? const VfMcpServerConfig(maxResponseBytes: 800)
        : const VfMcpServerConfig(),
    resolveSession: (id) {
      if (recordDispatch) stderr.writeln('fixture resolver reached');
      return _binding(
        reader,
        id == _identity.sessionId ? _identity : _secondIdentity,
      );
    },
    discoverSessions: () {
      if (recordDispatch) stderr.writeln('fixture discovery reached');
      return (identities: [_identity, _secondIdentity], truncated: false);
    },
  );
}

Future<(Process, _Wire)> _startFixture(String mode) async {
  final packageConfig = File.fromUri((await Isolate.packageConfig)!);
  final process = await Process.start(
    Platform.resolvedExecutable,
    [
      '--packages=${packageConfig.path}',
      File('test/role_aware_mcp_test.dart').absolute.path,
    ],
    environment: {_fixtureFlag: mode},
  );
  addTearDown(() => process.kill());
  return (
    process,
    (
      input: process.stdin,
      lines: _lines(process.stdout),
      done: process.exitCode.then<void>((_) {}),
    ),
  );
}

typedef _Wire = ({
  StreamSink<List<int>> input,
  StreamIterator<String> lines,
  Future<void> done,
});

VfMcpSessionBinding _binding(
  _FixtureReader reader, [
  VfDiagnosticIdentity identity = _identity,
]) => (projectId: _project, identity: identity, reader: reader);

_Wire _memory({
  VfMcpSessionBinding? bound,
  FutureOr<VfMcpSessionBinding> Function(String)? resolve,
  FutureOr<VfMcpSessionList> Function()? discover,
  VfMcpServerConfig config = const VfMcpServerConfig(),
  Sink<String>? log,
}) {
  final input = StreamController<List<int>>();
  final output = StreamController<List<int>>();
  return (
    input: input.sink,
    lines: _lines(output.stream),
    done: VfMcpServer.serveRoleAwareStdio(
      projectId: _project,
      boundSession: bound,
      resolveSession: resolve,
      discoverSessions: discover,
      config: config,
      input: input.stream,
      output: output.sink,
      protocolLogSink: log,
    ),
  );
}

StreamIterator<String> _lines(Stream<List<int>> bytes) => StreamIterator(
  bytes.transform(utf8.decoder).transform(const LineSplitter()),
);

Future<void> _finish(_Wire wire) async {
  await wire.input.close();
  expect(
    await wire.lines.moveNext().timeout(const Duration(seconds: 5)),
    false,
  );
  await wire.lines.cancel();
  await wire.done.timeout(const Duration(seconds: 5));
}

void _send(_Wire wire, String method, {Object? id, Object? params}) {
  wire.input.add(
    utf8.encode(
      '${jsonEncode({'jsonrpc': '2.0', 'id': ?id, 'method': method, 'params': ?params})}\n',
    ),
  );
}

Map<String, Object?> _object(Object? value) =>
    (value as Map).cast<String, Object?>();

Future<Map<String, Object?>> _receiveFrame(_Wire wire, Object id) async {
  expect(await wire.lines.moveNext().timeout(const Duration(seconds: 5)), true);
  final frame = _object(jsonDecode(wire.lines.current));
  expect(frame['jsonrpc'], '2.0');
  expect(frame['id'], id);
  return frame;
}

Future<Map<String, Object?>> _receive(_Wire wire, Object id) async {
  final frame = await _receiveFrame(wire, id);
  expect(frame, isNot(contains('error')));
  return _object(frame['result']);
}

Future<List<Map<String, Object?>>> _initialize(
  _Wire wire, {
  required List<String> expectedTools,
}) async {
  _send(
    wire,
    'initialize',
    id: 1,
    params: {
      'protocolVersion': '2025-11-25',
      'capabilities': {},
      'clientInfo': {'name': 'fixture', 'version': '1'},
    },
  );
  final initialized = await _receive(wire, 1);
  expect(_object(initialized['serverInfo'])['name'], 'vf_mcp');
  _send(wire, 'notifications/initialized');
  _send(wire, 'tools/list', id: 2);
  final tools = (_object(await _receive(wire, 2))['tools'] as List)
      .map(_object)
      .toList();
  expect(tools.map((tool) => tool['name']), expectedTools);
  for (final tool in tools) {
    expect(_object(tool['inputSchema'])['additionalProperties'], false);
    expect(_object(tool['annotations']), containsPair('readOnlyHint', true));
  }
  return tools;
}

Future<Map<String, Object?>> _call(
  _Wire wire,
  int id,
  String name,
  Object? arguments, {
  String? error,
  int? maximumBytes,
}) async {
  _send(
    wire,
    'tools/call',
    id: id,
    params: {'name': name, 'arguments': arguments},
  );
  final result = await _receive(wire, id);
  if (maximumBytes != null) {
    expect(
      utf8.encode(jsonEncode(result)).length,
      lessThanOrEqualTo(maximumBytes),
    );
  }
  expect(result['isError'], error == null ? isNot(true) : true);
  final text = _object((result['content'] as List).single)['text'] as String;
  final payload = _object(jsonDecode(text));
  expect(payload['error'], error);
  return payload;
}

final class _FixtureReader implements VfRoleAwareDiagnosticReader {
  int reads = 0;
  int? lastBudget;
  int? nextAfter;
  bool oversized = false;
  VfDiagnosticIdentity? pageIdentity;
  VfDiagnosticIdentity? rowIdentity;
  Future<void> Function(VfCancellationSignal)? beforeRead;
  VfDiagnosticSnapshotFilter? lastSnapshotFilter;
  VfDiagnosticEventFilter? lastEventFilter;

  @override
  FutureOr<VfDiagnosticSnapshotPage> readSnapshotPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticSnapshotFilter filter = vfDiagnosticAllSnapshotSections,
    VfDiagnosticSnapshotCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) {
    reads++;
    lastSnapshotFilter = filter;
    return (
      identity: pageIdentity ?? identity,
      time: _time,
      revision: 1,
      sequence: 3,
      status: VfDiagnosticPageStatus.current,
      oversized: false,
      sections: cursor == null
          ? <VfDiagnosticSnapshotSection>[
              (
                namespace: 'vf.test',
                ownerId: 'owner-one',
                status: VfDiagnosticSectionStatus.populated,
                reason: null,
                data: {'count': 1, 'token': 'private-test-token'},
                truncated: false,
              ),
            ]
          : const <VfDiagnosticSnapshotSection>[],
      nextCursor: cursor == null
          ? (identity: identity, filter: filter, revision: 1, after: 1)
          : null,
    );
  }

  @override
  Future<VfDiagnosticEventPage> readEventPage({
    required VfDiagnosticIdentity identity,
    VfDiagnosticEventFilter filter = const VfDiagnosticEventFilter(),
    VfDiagnosticCursor? cursor,
    int limit = vfDiagnosticDefaultPageSize,
    int maxBytes = vfDiagnosticMaxPageBytes,
    VfCancellationSignal? cancellation,
  }) async {
    reads++;
    lastBudget = maxBytes;
    lastEventFilter = filter;
    await beforeRead?.call(cancellation!);
    final after = cursor?.after ?? 0;
    return (
      identity: pageIdentity ?? identity,
      time: _time,
      events: oversized || after >= 3
          ? const <VfDiagnosticEvent>[]
          : <VfDiagnosticEvent>[
              VfDiagnosticEvent(
                identity: rowIdentity ?? identity,
                sequence: 3,
                time: _time,
                category: 'work',
                severity: 'info',
                operation: 'read',
                traceId: 'trace-one',
              ),
            ],
      status: after < 2
          ? VfDiagnosticPageStatus.retentionGap
          : VfDiagnosticPageStatus.current,
      gap: after < 2 ? (first: after + 1, last: 2) : null,
      nextCursor: (
        identity: identity,
        filter: filter,
        after: nextAfter ?? (oversized ? after : 3),
      ),
      oversized: oversized,
      droppedCount: 2,
    );
  }
}
