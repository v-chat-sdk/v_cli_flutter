import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';

const _legacyIdentity = VfDiagnosticIdentity(
  appId: 'app',
  environment: 'dev',
  instanceId: 'instance-1',
  sessionId: 'session-1',
);

const _identity = VfDiagnosticIdentity(
  appId: 'app',
  environment: 'blue',
  instanceId: 'instance-1',
  sessionId: 'session-1',
  role: VfDiagnosticRole.production,
  buildMode: VfDiagnosticBuildMode.debug,
);
const _fixtureSecret = 'fixtureSecret-e18';
const _fixturePrivatePayload = 'fixturePrivatePayload-e18';
const _fixtureEndpoint =
    'https://private.example.invalid/profile?token=fixtureSecret-e18';
const _fixture = <String, Object?>{
  'count': 12,
  'reason': 'offline',
  'APIKey': _fixtureSecret,
  'password': _fixtureSecret,
  'message': _fixturePrivatePayload,
  'endpoint': _fixtureEndpoint,
  'unknown': _fixtureSecret,
};

void main() {
  test(
    'a timed-out inspector is not invoked while its work is outstanding',
    () async {
      final provider = Completer<Map<String, Object?>>();
      final registry = VfSnapshotRegistry(
        inspectorTimeout: const Duration(milliseconds: 10),
      );
      var calls = 0;
      registry.registerInspector(
        namespace: 'test.slow',
        ownerId: 'scope-1',
        inspector: () {
          calls++;
          return provider.future;
        },
      );

      Future<VfDiagnosticSnapshot> capture() => registry.capture(
        identity: _legacyIdentity,
        sequence: 1,
        time: DateTime.utc(2026),
      );

      try {
        expect((await capture()).partial, isTrue);
        expect((await capture()).partial, isTrue);
        expect(calls, 1);
      } finally {
        provider.complete(const {});
        registry.clear();
      }
    },
  );
  test('handshake authorization fails closed on the verified connection', () {
    final handshake = VfDiagnosticHandshake(
      projectId: 'project-1',
      identity: _identity,
      inspectionEnabled: true,
      mcpEnabled: true,
      automaticCaptureEnabled: true,
    );
    final wire = handshake.toJson();
    final verified = VfDiagnosticHandshake.fromJson(wire);
    expect(verified.identity, _identity);
    expect(wire['version'], 2);
    expect(
      () => VfDiagnosticHandshake.fromJson({...wire, 'version': 1}),
      throwsFormatException,
    );
    expect(
      () => VfDiagnosticHandshake.fromJson({
        ...wire,
        'identity': {..._identity.toJson(), 'role': 'unknown'},
      }),
      throwsFormatException,
    );
    expect(
      () => VfDiagnosticHandshake.fromJson({
        ...wire,
        'identity': {..._identity.toJson()}..remove('role'),
      }),
      throwsFormatException,
    );
    expect(
      () => VfDiagnosticHandshake.fromJson(
        {...wire}..remove('automaticCaptureEnabled'),
      ),
      throwsFormatException,
    );
    VfDiagnosticDenial? read(
      VfDiagnosticClient client, {
      bool optIn = false,
      bool verifiedLocal = true,
      String project = 'project-1',
      VfDiagnosticIdentity selected = _identity,
      Set<VfDiagnosticClient> allowed = const {
        VfDiagnosticClient.cli,
        VfDiagnosticClient.devtools,
        VfDiagnosticClient.mcp,
        VfDiagnosticClient.automaticCapture,
      },
      VfDiagnosticHandshake? candidate,
    }) => (candidate ?? verified).denialFor(
      client: client,
      authenticatedLocalConnection: verifiedLocal,
      expectedProjectId: project,
      expectedIdentity: selected,
      allowedClients: allowed,
      allowProductionDebug: optIn,
    );

    expect(read(VfDiagnosticClient.cli), VfDiagnosticDenial.productionDenied);
    expect(read(VfDiagnosticClient.cli, optIn: true), isNull);
    expect(read(VfDiagnosticClient.devtools, optIn: true), isNull);
    expect(
      read(VfDiagnosticClient.mcp, optIn: true),
      VfDiagnosticDenial.productionDenied,
    );
    expect(
      read(VfDiagnosticClient.automaticCapture, optIn: true),
      VfDiagnosticDenial.productionDenied,
    );
    expect(
      read(VfDiagnosticClient.cli, optIn: true, verifiedLocal: false),
      VfDiagnosticDenial.unverifiedConnection,
    );
    expect(
      read(VfDiagnosticClient.cli, optIn: true, project: 'other-project'),
      VfDiagnosticDenial.identityMismatch,
    );
    expect(
      read(VfDiagnosticClient.cli, optIn: true, selected: _legacyIdentity),
      VfDiagnosticDenial.identityMismatch,
    );
    expect(
      read(VfDiagnosticClient.cli, optIn: true, allowed: const {}),
      VfDiagnosticDenial.clientDisabled,
    );
    final profile = VfDiagnosticHandshake.fromJson({
      ...wire,
      'identity': {..._identity.toJson(), 'buildMode': 'profile'},
    });
    expect(
      read(
        VfDiagnosticClient.devtools,
        optIn: true,
        selected: profile.identity,
        candidate: profile,
      ),
      VfDiagnosticDenial.nonDebug,
    );
  });

  test(
    'portable grammar protects admission, event export and snapshots',
    () async {
      final ring = VfEventBuffer(
        identity: _identity,
        allowedDataKeys: _fixture.keys.toSet(),
      );
      final event = ring.record(
        category: 'catalog',
        severity: 'info',
        operation: 'catalog.loaded',
        data: _fixture,
      );
      final page = ring.readEventPage(identity: _identity);
      final registry = VfSnapshotRegistry();
      registry.registerInspector(
        namespace: 'test.fixture',
        ownerId: 'scope-1',
        allowedKeys: _fixture.keys.toSet(),
        inspector: () => _fixture,
      );
      final snapshot = await registry.capture(
        identity: _identity,
        sequence: 1,
        time: DateTime.utc(2026),
      );
      const expected = {'count': 12, 'reason': 'offline'};
      expect(sanitizeVfDiagnosticFields(_fixture), expected);
      expect(event.data, expected);
      expect(page.events.single.data, expected);
      expect(snapshot.sections['test.fixture'], expected);
      for (final json in [
        jsonEncode(event.toJson()),
        jsonEncode(vfDiagnosticEventPageToJson(page)),
        jsonEncode(snapshot.toJson()),
      ]) {
        expect(json, isNot(contains(_fixtureSecret)));
        expect(json, isNot(contains(_fixturePrivatePayload)));
        expect(json, isNot(contains('private.example.invalid')));
      }
      expect(
        normalizeVfDiagnosticFieldName('API-Key'),
        normalizeVfDiagnosticFieldName('api_key'),
      );
      expect(sanitizeVfDiagnosticFields({'request_id': 'request-1'}), {
        'requestId': 'request-1',
      });
      expect(
        sanitizeVfDiagnosticFields({
          'request_id': 'request-1',
          'requestId': 'request-2',
        }),
        isEmpty,
      );
      expect(
        () => VfDiagnosticFieldPolicy({
          'apiKey': VfDiagnosticFieldPolicy.rule(
            VfDiagnosticFieldKind.identifier,
          ),
        }),
        throwsArgumentError,
      );
    },
  );

  test('safe structured projections cap entries, depth, strings and bytes', () {
    final row = VfDiagnosticFieldPolicy({
      'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
      'requestId': VfDiagnosticFieldPolicy.rule(
        VfDiagnosticFieldKind.identifier,
      ),
    });
    final schema = VfDiagnosticFieldPolicy({
      'items': VfDiagnosticFieldPolicy.rule(
        VfDiagnosticFieldKind.rows,
        fields: row,
      ),
      'ready': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.boolean),
    });
    final input = {
      'items': List.generate(
        100,
        (index) => {
          'count': index,
          'requestId': List.filled(200, 'x').join(),
          'message': _fixturePrivatePayload,
        },
      ),
      'ready': true,
    };
    final projection = sanitizeVfDiagnosticFields(
      input,
      policy: schema,
      maxBytes: 80,
      maxEntries: 2,
      maxStringLength: 32,
    );
    expect(projection, {
      'items': [
        {'count': 0},
        {'count': 1},
      ],
      'ready': true,
    });
    expect(utf8.encode(jsonEncode(projection)).length, lessThanOrEqualTo(80));
    expect(sanitizeVfDiagnosticFields(input, policy: schema, maxDepth: 2), {
      'ready': true,
    });
    expect(
      sanitizeVfDiagnosticFields({'count': -1, 'hits': 9007199254740992}),
      isEmpty,
    );
    final rows = projection['items'] as List<Map<String, Object?>>;
    expect(
      () => rows.first['message'] = _fixturePrivatePayload,
      throwsUnsupportedError,
    );
  });

  test(
    'gap reports skipped sequence range and cursor advances over nonmatches',
    () {
      final ring = VfEventBuffer(identity: _identity, maxEvents: 3);
      for (var i = 1; i <= 5; i++) {
        ring.record(
          category: i.isOdd ? 'catalog' : 'background',
          severity: 'info',
          operation: 'observed',
        );
      }

      const filter = VfDiagnosticEventFilter(category: 'catalog');
      final first = ring.readEventPage(
        identity: _identity,
        filter: filter,
        limit: 1,
      );
      expect(first.status, VfDiagnosticPageStatus.retentionGap);
      expect(first.gap, (first: 1, last: 2));
      expect(first.droppedCount, 2);
      expect(first.events.map((event) => event.sequence), [3]);
      expect(first.nextCursor?.after, 4);
      final wire = vfDiagnosticEventPageToJson(first);
      final cursor = vfDiagnosticEventCursorFromJson(
        wire['nextCursor'] as Map<String, Object?>,
      );
      expect(cursor, first.nextCursor);
      expect(
        () => VfDiagnosticEventFilter.fromJson({'owner': 'invalid-key'}),
        throwsFormatException,
      );

      final second = ring.readEventPage(
        identity: _identity,
        filter: filter,
        cursor: first.nextCursor,
      );
      expect(second.status, VfDiagnosticPageStatus.current);
      expect(second.events.map((event) => event.sequence), [5]);
      expect(second.nextCursor?.after, 5);
      expect(second.gap, isNull);

      final stale = ring.readEventPage(
        identity: _identity,
        filter: const VfDiagnosticEventFilter(category: 'background'),
        cursor: first.nextCursor,
      );
      expect(stale.status, VfDiagnosticPageStatus.staleCursor);
      expect(stale.events, isEmpty);
      expect(stale.nextCursor, isNull);
      final differentRole = VfDiagnosticIdentity.fromJson({
        ..._identity.toJson(),
        'role': 'staging',
      });
      expect(
        ring.readEventPage(identity: differentRole, filter: filter).status,
        VfDiagnosticPageStatus.staleCursor,
      );
    },
  );

  test('oversized first matching row leaves scan cursor unchanged', () {
    final now = DateTime.utc(2026);
    final ring = VfEventBuffer(identity: _identity, clock: () => now);
    ring.record(category: 'first', severity: 'info', operation: 'observed');
    ring.record(category: 'second', severity: 'info', operation: 'observed');
    const filter = VfDiagnosticEventFilter(category: 'second');
    final fitted = ring.readEventPage(identity: _identity, filter: filter);
    final wire = vfDiagnosticEventPageToJson(fitted)..['events'] = const [];
    final metadataBytes = utf8.encode(jsonEncode(wire)).length;
    final oversized = ring.readEventPage(
      identity: _identity,
      filter: filter,
      maxBytes: metadataBytes,
    );
    expect(oversized.oversized, isTrue);
    expect(oversized.events, isEmpty);
    expect(oversized.nextCursor?.after, 0);
    expect(
      utf8.encode(jsonEncode(vfDiagnosticEventPageToJson(oversized))).length,
      lessThanOrEqualTo(metadataBytes),
    );
    final retried = ring.readEventPage(
      identity: _identity,
      filter: filter,
      cursor: oversized.nextCursor,
    );
    expect(retried.events.single.sequence, 2);
  });

  test(
    'optional registration skips overflow without invoking a provider',
    () async {
      final registry = VfSnapshotRegistry(maxInspectors: 1);
      var calls = 0;
      registry.registerInspector(
        namespace: 'test.active',
        ownerId: 'scope-1',
        inspector: () => const {},
      );
      final omitted = registry.registerInspector(
        namespace: 'test.omitted',
        ownerId: 'scope-2',
        optional: true,
        inspector: () {
          calls++;
          return const {};
        },
      );
      expect(omitted.isDisposed, isTrue);
      expect(calls, 0);
      final snapshot = await registry.capture(
        identity: _identity,
        sequence: 1,
        time: DateTime.utc(2026),
      );
      expect(snapshot.partial, isTrue);
      expect(snapshot.sections['test.omitted'], {
        'status': 'unavailable',
        'reason': 'inspector_capacity',
      });
      expect(calls, 0);
    },
  );
  test(
    'declared snapshot rows resume a stable revision until membership changes',
    () async {
      final registry = VfSnapshotRegistry();
      var calls = 0;
      final row = VfDiagnosticFieldPolicy({
        'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
      });
      final schema = VfDiagnosticFieldPolicy({
        'items': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.rows,
          fields: row,
        ),
      });
      registry.registerProvider(
        namespace: 'test.rows',
        ownerId: 'scope-1',
        fieldPolicy: schema,
        pageRowsField: 'items',
        inspector: (_) {
          calls++;
          return {
            'items': [
              {'count': 1},
              {'count': 2},
            ],
          };
        },
      );
      expect(calls, 0);
      const filter = (namespace: 'test.rows', ownerId: 'scope-1');
      final now = DateTime.utc(2026);
      final first = await registry.capturePage(
        identity: _identity,
        sequence: 2,
        time: now,
        filter: filter,
        limit: 1,
      );
      expect(first.status, VfDiagnosticPageStatus.current);
      expect(first.sections.single.data, {
        'items': [
          {'count': 1},
        ],
      });
      expect(first.nextCursor?.after, 1);
      final next = await registry.capturePage(
        identity: _identity,
        sequence: 3,
        time: now.add(const Duration(seconds: 1)),
        filter: filter,
        cursor: first.nextCursor,
      );
      expect(next.sections.single.data, {
        'items': [
          {'count': 2},
        ],
      });
      expect(next.time, now);
      expect(next.sequence, 2);
      final wireCursor = vfDiagnosticSnapshotPageToJson(first)['nextCursor'];
      expect(
        vfDiagnosticSnapshotCursorFromJson(wireCursor as Map<String, Object?>),
        first.nextCursor,
      );
      expect(next.revision, first.revision);
      expect(next.nextCursor, isNull);
      expect(calls, 1);

      final full = await registry.capturePage(
        identity: _identity,
        sequence: 3,
        time: now,
        filter: filter,
      );
      final terminalBudget = utf8
          .encode(jsonEncode(vfDiagnosticSnapshotPageToJson(full)))
          .length;
      final terminal = await registry.capturePage(
        identity: _identity,
        sequence: 3,
        time: now,
        filter: filter,
        maxBytes: terminalBudget,
      );
      expect(terminal.sections, hasLength(2));
      expect(terminal.nextCursor, isNull);
      expect(terminal.oversized, isFalse);

      final freshest = await registry.capturePage(
        identity: _identity,
        sequence: 3,
        time: now,
        filter: filter,
        limit: 1,
      );
      registry.unregisterOwner('scope-1');
      final stale = await registry.capturePage(
        identity: _identity,
        sequence: 4,
        time: now,
        filter: filter,
        cursor: freshest.nextCursor,
      );
      expect(stale.status, VfDiagnosticPageStatus.staleCursor);
      expect(stale.sections, isEmpty);
    },
  );

  test('cancelling a snapshot cooperatively stops the provider', () async {
    final registry = VfSnapshotRegistry();
    final caller = VfCancellationSignal();
    final started = Completer<VfCancellationSignal>();
    final stopped = Completer<void>();
    registry.registerProvider(
      namespace: 'test.cancellable',
      ownerId: 'scope-1',
      fieldPolicy: VfDiagnosticFieldPolicy({}),
      inspector: (signal) async {
        started.complete(signal);
        await signal.cancelled;
        stopped.complete();
        return const {};
      },
    );
    final pending = registry.capturePage(
      identity: _identity,
      sequence: 0,
      time: DateTime.utc(2026),
      cancellation: caller,
    );
    final provider = await started.future;
    caller.cancel();
    final interrupted = await pending;
    await stopped.future;
    expect(provider.isCancelled, isTrue);
    expect(interrupted.status, VfDiagnosticPageStatus.interrupted);
    expect(interrupted.sections, isEmpty);
    expect(interrupted.nextCursor, isNull);
  });

  test('unsafe declaration families and conflicting aliases fail closed', () {
    for (final field in [
      'rawPayload',
      'cachedContent',
      'accountUuid',
      'tokens',
      'ghp_example',
      'reason',
    ]) {
      expect(
        () => VfDiagnosticFieldPolicy({
          field: VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.identifier),
        }),
        throwsArgumentError,
        reason: field,
      );
    }
    expect(
      sanitizeVfDiagnosticFields({
        'requestId': 'first',
        for (var i = 0; i < 128; i++) 'filler$i': false,
        'request_id': 'conflicting',
      }),
      isEmpty,
    );
  });
  test(
    'a busy concurrent read cannot supersede a healthy observation',
    () async {
      final registry = VfSnapshotRegistry();
      final started = Completer<void>();
      final data = Completer<Map<String, Object?>>();
      registry.registerProvider(
        namespace: 'test.concurrent',
        ownerId: 'scope-1',
        fieldPolicy: VfDiagnosticFieldPolicy({
          'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
        }),
        inspector: (_) {
          started.complete();
          return data.future;
        },
      );
      Future<VfDiagnosticSnapshotPage> observe(int sequence) =>
          registry.capturePage(
            identity: _identity,
            sequence: sequence,
            time: DateTime.utc(2026),
          );
      final pending = observe(1);
      await started.future;
      final busy = await observe(2);
      data.complete({'count': 1});
      final observed = await pending;
      expect(
        busy.sections.single.status,
        VfDiagnosticSectionStatus.unavailable,
      );
      expect(busy.sections.single.reason, 'inspector_busy');
      expect(observed.status, VfDiagnosticPageStatus.current);
      expect(observed.sections.single.data, {'count': 1});
      expect(observed.sequence, 1);
      expect(observed.revision, greaterThan(busy.revision));
    },
  );
  test(
    'credential and payment aliases cannot export synthetic identifiers',
    () async {
      const safeFields = {'count': 12, 'requestId': 'request-e18'};
      const compactCredentials = {
        'REFRESHTOKEN': 'fixtureRefresh-e18',
        'REFRESHtoken': 'fixtureRefreshMixed-e18',
        'ACCESSTOKEN': 'fixtureAccess-e18',
        'ACCESS_token': 'fixtureAccessSeparated-e18',
        'CLIENTSECRET': 'fixtureClient-e18',
        'cLiEnTsEcReT': 'fixtureClientMixed-e18',
        'SESSIONTOKEN': 'fixtureSession-e18',
        'SESSIONtoken': 'fixtureSessionMixed-e18',
        'IDTOKEN': 'fixtureId-e18',
        'aPiKeY': 'fixtureKey-e18',
        'ACCESSKEY': 'fixtureAccessKey-e18',
      };
      const fixture = {
        ...safeFields,
        ...compactCredentials,
        'auth': 'fixtureAuth-e18',
        'AUTHID': 'fixtureAuth-e18',
        'AUTHORIZATIONHEADER': 'fixtureAuth-e18',
        'creditCard': 'fixtureCard-e18',
        'credit_card': 'fixtureCard-e18',
      };
      for (final name in [
        ...compactCredentials.keys,
        'auth',
        'Auth',
        'AUTH',
        'authId',
        'AUTHID',
        'AUTHORIZATIONHEADER',
        'creditCard',
        'credit_card',
        'CreditCard',
        'CREDIT_CARD',
        'CREDITCARD',
        'billingCreditCard',
      ]) {
        expect(
          () => VfDiagnosticFieldPolicy({
            name: VfDiagnosticFieldPolicy.rule(
              VfDiagnosticFieldKind.identifier,
            ),
          }),
          throwsArgumentError,
          reason: name,
        );
      }
      final safeSchema = VfDiagnosticFieldPolicy({
        'requestId': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.identifier,
        ),
        'refreshPolicyId': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.identifier,
        ),
        'accessKeyCount': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.counter,
        ),
      });
      const safeDeclaration = {
        'requestId': 'request-e18',
        'refreshPolicyId': 'policy-e18',
        'accessKeyCount': 4,
      };
      expect(
        sanitizeVfDiagnosticFields(safeDeclaration, policy: safeSchema),
        safeDeclaration,
      );
      final ring = VfEventBuffer(
        identity: _identity,
        allowedDataKeys: fixture.keys.toSet(),
      );
      final registry = VfSnapshotRegistry();
      registry.registerInspector(
        namespace: 'test.aliases',
        ownerId: 'scope-1',
        allowedKeys: fixture.keys.toSet(),
        inspector: () => fixture,
      );
      final event = ring.record(
        category: 'catalog',
        severity: 'info',
        operation: 'observed',
        data: fixture,
      );
      final page = await registry.capturePage(
        identity: _identity,
        sequence: 1,
        time: DateTime.utc(2026),
      );
      expect(event.data, safeFields);
      expect(page.sections.single.data, safeFields);
      expect(VfRedactionPolicy().sanitize(fixture), {
        ...safeFields,
        for (final key in fixture.keys.where(
          (key) => !safeFields.containsKey(key),
        ))
          key: VfRedactionPolicy.redactedPlaceholder,
      });
      for (final output in [
        jsonEncode(vfDiagnosticSnapshotPageToJson(page)),
        jsonEncode(
          vfDiagnosticEventPageToJson(ring.readEventPage(identity: _identity)),
        ),
      ]) {
        expect(output, isNot(contains('fixtureAuth-e18')));
        expect(output, isNot(contains('fixtureCard-e18')));
        for (final value in compactCredentials.values) {
          expect(output, isNot(contains(value)));
        }
      }
    },
  );

  test(
    'a frozen continuation reports the bounded section row omission',
    () async {
      final rows = _BoundedFixtureRows();
      final registry = VfSnapshotRegistry();
      var calls = 0;
      final row = VfDiagnosticFieldPolicy({
        'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
      });
      registry.registerProvider(
        namespace: 'test.bounded',
        ownerId: 'scope-1',
        pageRowsField: 'items',
        fieldPolicy: VfDiagnosticFieldPolicy({
          'items': VfDiagnosticFieldPolicy.rule(
            VfDiagnosticFieldKind.rows,
            fields: row,
          ),
        }),
        inspector: (_) {
          calls++;
          return {'items': rows};
        },
      );
      final now = DateTime.utc(2026);
      final first = await registry.capturePage(
        identity: _identity,
        sequence: 20,
        time: now,
        limit: 31,
      );
      expect(first.sections, hasLength(31));
      expect(rows.reads, 32);
      final terminal = await registry.capturePage(
        identity: _identity,
        sequence: 21,
        time: now,
        cursor: first.nextCursor,
      );
      expect(terminal.sections.single.data, {
        'items': [
          {'count': 32},
        ],
      });
      expect(terminal.nextCursor, isNull);
      expect(terminal.revision, first.revision);
      expect(calls, 1);
      expect(rows.reads, 32);
      for (final page in [first, terminal]) {
        final wire = vfDiagnosticSnapshotPageToJson(page);
        final sections = wire['sections']! as List<Map<String, Object?>>;
        expect(
          sections.map((section) => section['truncated']),
          everyElement(true),
        );
      }
    },
  );

  for (final sameFilter in [true, false]) {
    test(
      'a busy ${sameFilter ? 'same' : 'different'}-filter read preserves a healthy cursor',
      () async {
        final registry = VfSnapshotRegistry(
          maxConcurrentReads: sameFilter ? 2 : 1,
          inspectorTimeout: const Duration(seconds: 3),
        );
        final started = Completer<void>();
        final held = Completer<Map<String, Object?>>();
        final rowPolicy = VfDiagnosticFieldPolicy({
          'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
        });
        final fieldPolicy = VfDiagnosticFieldPolicy({
          'items': VfDiagnosticFieldPolicy.rule(
            VfDiagnosticFieldKind.rows,
            fields: rowPolicy,
          ),
        });
        const rows = {
          'items': [
            {'count': 1},
            {'count': 2},
          ],
        };
        var holds = false;
        Map<String, Object?> readyRows() => rows;
        Future<Map<String, Object?>> hold() {
          started.complete();
          return held.future;
        }

        registry.registerProvider(
          namespace: 'test.healthy',
          ownerId: 'scope-1',
          fieldPolicy: fieldPolicy,
          pageRowsField: 'items',
          inspector: (_) => sameFilter && holds ? hold() : readyRows(),
        );
        if (!sameFilter) {
          registry.registerProvider(
            namespace: 'test.held',
            ownerId: 'scope-1',
            fieldPolicy: fieldPolicy,
            inspector: (_) => hold(),
          );
          registry.registerProvider(
            namespace: 'test.saturated',
            ownerId: 'scope-1',
            fieldPolicy: fieldPolicy,
            inspector: (_) => readyRows(),
          );
        }

        const healthyFilter = (namespace: 'test.healthy', ownerId: 'scope-1');
        Future<VfDiagnosticSnapshotPage> read(
          VfDiagnosticSnapshotFilter filter, {
          VfDiagnosticSnapshotCursor? cursor,
        }) => registry.capturePage(
          identity: _identity,
          sequence: 1,
          time: DateTime.utc(2026),
          limit: 1,
          filter: filter,
          cursor: cursor,
        );
        final first = await read(healthyFilter);
        expect(first.nextCursor, isNotNull);
        holds = true;
        final pending = read(
          sameFilter
              ? healthyFilter
              : (namespace: 'test.held', ownerId: 'scope-1'),
        );
        try {
          await started.future;
          final busy = await read(
            sameFilter
                ? healthyFilter
                : (namespace: 'test.saturated', ownerId: 'scope-1'),
          );
          expect(busy.sections.single.reason, 'inspector_busy');
          expect(busy.status, VfDiagnosticPageStatus.busy);
          expect(busy.revision, first.revision);
          expect(busy.nextCursor, isNull);
          if (!sameFilter) {
            final noMatch = await read((
              namespace: 'test.missing',
              ownerId: null,
            ));
            expect(noMatch.status, VfDiagnosticPageStatus.busy);
            expect(noMatch.sections, isEmpty);
            expect(noMatch.nextCursor, isNull);
          }
          final resumed = await read(healthyFilter, cursor: first.nextCursor);
          expect(resumed.status, VfDiagnosticPageStatus.current);
          expect(resumed.revision, first.revision);
          expect(resumed.sections.single.data, {
            'items': [
              {'count': 2},
            ],
          });
        } finally {
          held.complete(rows);
          await pending;
        }
      },
    );
  }
  test(
    'an outstanding timed-out provider cannot invalidate a healthy cursor',
    () async {
      final registry = VfSnapshotRegistry(
        inspectorTimeout: const Duration(milliseconds: 50),
      );
      final held = Completer<Map<String, Object?>>();
      final rowPolicy = VfDiagnosticFieldPolicy({
        'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
      });
      const rows = {
        'items': [
          {'count': 1},
          {'count': 2},
        ],
      };
      var block = false;
      registry.registerProvider(
        namespace: 'test.timeout',
        ownerId: 'scope-1',
        pageRowsField: 'items',
        fieldPolicy: VfDiagnosticFieldPolicy({
          'items': VfDiagnosticFieldPolicy.rule(
            VfDiagnosticFieldKind.rows,
            fields: rowPolicy,
          ),
        }),
        inspector: (_) => block ? held.future : rows,
      );
      const healthyFilter = (namespace: 'test.timeout', ownerId: 'scope-1');
      Future<VfDiagnosticSnapshotPage> observe(
        VfDiagnosticSnapshotFilter filter, {
        VfDiagnosticSnapshotCursor? cursor,
      }) => registry.capturePage(
        identity: _identity,
        sequence: 2,
        time: DateTime.utc(2026),
        filter: filter,
        cursor: cursor,
        limit: 1,
      );
      final healthy = await observe(healthyFilter);
      expect(healthy.nextCursor, isNotNull);
      block = true;
      try {
        final timeout = await observe((
          namespace: 'test.timeout',
          ownerId: null,
        ));
        expect(timeout.sections.single.reason, 'inspector_timeout');
        final blocked = await observe(healthyFilter);
        expect(blocked.sections.single.reason, 'inspector_timeout');
        final resumed = await observe(
          healthyFilter,
          cursor: healthy.nextCursor,
        );
        expect(resumed.status, VfDiagnosticPageStatus.current);
        expect(resumed.sections.single.data, {
          'items': [
            {'count': 2},
          ],
        });
        expect(blocked.status, VfDiagnosticPageStatus.busy);
      } finally {
        held.complete(rows);
      }
    },
  );

  test(
    'byte omission retains a safe row prefix and distinguishes empty data',
    () async {
      final rowPolicy = VfDiagnosticFieldPolicy({
        'count': VfDiagnosticFieldPolicy.rule(VfDiagnosticFieldKind.counter),
      });
      final schema = VfDiagnosticFieldPolicy({
        'items': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.rows,
          fields: rowPolicy,
        ),
        'truncated': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.boolean,
        ),
      });
      final prefix = projectVfDiagnosticFields(
        {
          'items': [
            {'count': 1},
            {'count': 2},
          ],
        },
        policy: schema,
        maxBytes: 28,
      );
      expect(prefix.data, {
        'items': [
          {'count': 1},
        ],
      });
      expect(prefix.truncated, isTrue);
      final registry = VfSnapshotRegistry(
        exportPolicy: VfRedactionPolicy(maxBytes: 8),
      );
      var rows = <Map<String, Object?>>[
        {'count': 1},
      ];
      registry.registerProvider(
        namespace: 'test.bytes',
        ownerId: 'scope-1',
        pageRowsField: 'items',
        fieldPolicy: schema,
        inspector: (_) => {'items': rows, 'truncated': false},
      );
      Future<VfDiagnosticSnapshotSection> observe() async {
        final page = await registry.capturePage(
          identity: _identity,
          sequence: 3,
          time: DateTime.utc(2026),
        );
        return page.sections.single;
      }

      final capped = await observe();
      expect(capped.truncated, isTrue);
      expect(capped.status, VfDiagnosticSectionStatus.unavailable);
      expect(capped.reason, 'inspector_projection_limit');
      rows = [];
      expect(
        projectVfDiagnosticFields({'items': rows}, policy: schema).truncated,
        isFalse,
      );
    },
  );
}

final class _BoundedFixtureRows extends ListBase<Map<String, Object?>> {
  int reads = 0;

  @override
  int get length => 33;

  @override
  set length(int value) => throw UnsupportedError('read-only fixture');

  @override
  Map<String, Object?> operator [](int index) {
    if (index >= 32) throw StateError('The omitted row must not be read.');
    reads++;
    return {'count': index + 1};
  }

  @override
  void operator []=(int index, Map<String, Object?> value) =>
      throw UnsupportedError('read-only fixture');
}
