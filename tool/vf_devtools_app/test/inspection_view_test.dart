import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:devtools_shared/devtools_extensions.dart';
import 'package:vf_devtools_app/src/devtools_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_devtools_app/inspection_view.dart';
import 'package:vm_service/vm_service.dart';
import 'package:yaml/yaml.dart';

const VfDiagnosticIdentity _liveIdentity = VfDiagnosticIdentity(
  appId: 'com.example.vf_acceptance',
  environment: 'dev',
  instanceId: 'inst-live-01',
  sessionId: 'sess-live-01',
);

const VfSessionHandshake _liveHandshake = VfSessionHandshake(
  identity: _liveIdentity,
  mcpAllowed: true,
  isolateId: 'isolates/main',
);

VfDiagnosticSnapshot _liveSnapshot({bool partial = false}) =>
    VfDiagnosticSnapshot(
      identity: _liveIdentity,
      sequence: 7,
      time: DateTime.utc(2026, 11, 25, 18, 30, 0),
      partial: partial,
      sections: <String, Object?>{
        'vf.flutter': <String, Object?>{
          'schemaVersion': 1,
          'environmentRole': 'development',
          'buildMode': 'debug',
          'effectiveInspectionEnabled': true,
          'effectiveMcpEnabled': true,
          'scopeId': 'scope-root',
          'scopeState': 'open',
          'activeResourceCount': 2,
          'pendingCreations': 0,
        },
        'vf.scopes': <String, Object?>{
          'activeCount': 2,
          'scopes': <Object?>['scope-root', 'scope-home'],
        },
        'vf.dependencies': <String, Object?>{
          'bindingCount': 1,
          'bindings': <Object?>['counter_controller'],
        },
        'vf.controllers': <String, Object?>{
          'activeCount': 1,
          'controllers': <Object?>['counter_controller'],
        },
        'vf.state': <String, Object?>{
          'signalCount': 1,
          'signals': <Object?>['counter'],
        },
        'vf.custom': <String, Object?>{
          'deep': <String, Object?>{
            'l1': <String, Object?>{
              'l2': <String, Object?>{
                'l3': <String, Object?>{'l4': 'hidden-by-depth-cap'},
              },
            },
          },
          'longText': 'a' * 300,
        },
        if (partial)
          'vf.timeout': const <String, Object?>{
            'status': 'unavailable',
            'reason': 'inspector_timeout',
          },
      },
    );

VfEventsPage _liveEventsPage({
  VfCursorStatus status = VfCursorStatus.retentionGap,
  int? nextSequence = 12,
  List<VfDiagnosticEvent>? events,
}) => VfEventsPage(
  identity: _liveIdentity,
  status: status,
  nextSequence: nextSequence,
  events:
      events ??
      <VfDiagnosticEvent>[
        VfDiagnosticEvent(
          identity: _liveIdentity,
          sequence: 10,
          time: DateTime.utc(2026, 11, 25, 18, 30, 1),
          category: 'scope',
          severity: 'info',
          operation: 'scope.open',
          scopeId: 'scope-root',
          data: const <String, Object?>{'state': 'open'},
        ),
        VfDiagnosticEvent(
          identity: _liveIdentity,
          sequence: 11,
          time: DateTime.utc(2026, 11, 25, 18, 30, 2),
          category: 'probe',
          severity: 'debug',
          operation: 'marker',
          moduleId: 'vf_flutter',
          data: const <String, Object?>{'marker': 'inst-live-01'},
        ),
      ],
);

final class _FakeGateway implements VfInspectionGateway {
  _FakeGateway({
    this.extensionAvailable = true,
    this.snapshotHandler,
    this.eventsHandler,
  }) : handshakeHandler = null;

  bool extensionAvailable;
  Future<VfSessionHandshake> Function(String appId, String environment)?
  handshakeHandler;
  Future<VfDiagnosticSnapshot> Function(
    VfDiagnosticIdentity identity,
    String isolateId,
  )?
  snapshotHandler;
  Future<VfEventsPage> Function(
    VfDiagnosticIdentity identity,
    String isolateId,
    int after,
    int limit,
  )?
  eventsHandler;

  final List<int> requestedAfterCursors = <int>[];

  @override
  Future<bool> hasVfInspectionExtension({
    Duration timeout = const Duration(seconds: 8),
  }) async => extensionAvailable;

  @override
  Future<VfSessionHandshake> handshake({
    required String appId,
    required String environment,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (handshakeHandler != null) {
      return handshakeHandler!(appId, environment);
    }
    return _liveHandshake;
  }

  @override
  Future<VfDiagnosticSnapshot> readSnapshot({
    required VfDiagnosticIdentity identity,
    required String isolateId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (snapshotHandler != null) {
      return snapshotHandler!(identity, isolateId);
    }
    return _liveSnapshot(partial: true);
  }

  @override
  Future<VfEventsPage> readEvents({
    required VfDiagnosticIdentity identity,
    required String isolateId,
    int after = 0,
    int limit = vfDefaultEventsLimit,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    requestedAfterCursors.add(after);
    if (eventsHandler != null) {
      return eventsHandler!(identity, isolateId, after, limit);
    }
    return _liveEventsPage();
  }
}

VmService _createFakeVmService(
  FutureOr<Map<String, Object?>> Function(
    String method,
    Map<String, Object?> params,
  )
  onRequest,
) {
  final incoming = StreamController<Object>();
  late final VmService service;
  service = VmService(
    incoming.stream,
    (String message) {
      final decoded = jsonDecode(message) as Map<String, Object?>;
      final id = decoded['id'];
      final method = decoded['method'] as String;
      final params =
          (decoded['params'] as Map<Object?, Object?>?)
              ?.cast<String, Object?>() ??
          const <String, Object?>{};
      unawaited(
        Future<void>(() async {
          final result = await onRequest(method, params);
          if (!incoming.isClosed) {
            incoming.add(
              jsonEncode(<String, Object?>{
                'jsonrpc': '2.0',
                'id': id,
                'result': result,
              }),
            );
          }
        }),
      );
    },
    disposeHandler: () async {
      await incoming.close();
    },
  );
  return service;
}

Widget _wrapTestApp(VfInspectionController controller) => MaterialApp(
  home: Scaffold(body: VfInspectionView(controller: controller)),
);

void main() {
  group('VF DevTools protocol validation', () {
    test('rejects unsupported protocol versions and mismatched identities', () {
      expect(
        () => parseSessionHandshake(
          <String, Object?>{
            'version': 2,
            'identity': _liveIdentity.toJson(),
            'mcpAllowed': false,
          },
          isolateId: 'isolates/1',
          expectedAppId: _liveIdentity.appId,
          expectedEnvironment: _liveIdentity.environment,
        ),
        throwsA(
          isA<VfDevtoolsException>().having(
            (error) => error.code,
            'code',
            VfDevtoolsErrorCode.protocolError,
          ),
        ),
      );
      expect(
        () => parseSnapshotResponse(
          _liveSnapshot().toJson(),
          expectedIdentity: const VfDiagnosticIdentity(
            appId: 'com.example.vf_acceptance',
            environment: 'dev',
            instanceId: 'other-instance',
            sessionId: 'sess-live-01',
          ),
        ),
        throwsA(
          isA<VfDevtoolsException>().having(
            (error) => error.code,
            'code',
            VfDevtoolsErrorCode.staleSession,
          ),
        ),
      );
      expect(
        () => parseEventsResponse(
          <String, Object?>{
            'version': 1,
            'identity': _liveIdentity.toJson(),
            'status': 'current',
            'nextSequence': 2,
            'events': _liveEventsPage().events
                .map((event) => event.toJson())
                .toList(),
          },
          expectedIdentity: _liveIdentity,
          maxEvents: 1,
        ),
        throwsA(
          isA<VfDevtoolsException>().having(
            (error) => error.code,
            'code',
            VfDevtoolsErrorCode.protocolError,
          ),
        ),
      );
    });

    test('sanitizes transport URIs and ignores raw URI query parameters', () {
      final sanitized = sanitizeInspectionMessage(
        'Failed ws://127.0.0.1:4242/secretToken123=/ws\nerror',
      );
      expect(sanitized, isNot(contains('secretToken123')));
      expect(sanitized, contains('[redacted-uri]'));
      final target = VfSessionTarget.tryFromUri(
        Uri.parse(
          'http://127.0.0.1:9100/?uri=ws://127.0.0.1:9999/tok/ws'
          '&appId=com.example.app&environment=staging&instanceId=inst-9',
        ),
      );
      expect(target, isNotNull);
      expect(target!.appId, 'com.example.app');
      expect(target.environment, 'staging');
      expect(target.expectedInstanceId, 'inst-9');
    });

    test(
      'orders canonical VF namespaces before additional module sections',
      () {
        expect(
          sortSnapshotNamespaces(<String>[
            'vf.router',
            'vf.state',
            'vf.cache',
            'vf.dependencies',
            'vf.flutter',
            'vf.controllers',
            'vf.scopes',
          ]),
          <String>[
            'vf.flutter',
            'vf.scopes',
            'vf.dependencies',
            'vf.controllers',
            'vf.state',
            'vf.cache',
            'vf.router',
          ],
        );
      },
    );
  });

  group('VmServiceInspectionGateway', () {
    test('detects missing ext.vf.session as unavailable', () async {
      final service = _createFakeVmService((method, params) {
        if (method == 'getVM') {
          return <String, Object?>{
            'type': 'VM',
            'isolates': <Object?>[
              <String, Object?>{'type': '@Isolate', 'id': 'isolates/1'},
            ],
          };
        }
        if (method == 'getIsolate') {
          return <String, Object?>{
            'type': 'Isolate',
            'id': 'isolates/1',
            'extensionRPCs': <String>['ext.flutter.reassemble'],
          };
        }
        throw StateError('Unexpected method: $method');
      });
      addTearDown(service.dispose);
      final gateway = VmServiceInspectionGateway(service);
      expect(await gateway.hasVfInspectionExtension(), isFalse);
      await expectLater(
        gateway.handshake(appId: 'com.example.app', environment: 'dev'),
        throwsA(
          isA<VfDevtoolsException>().having(
            (error) => error.code,
            'code',
            VfDevtoolsErrorCode.unavailable,
          ),
        ),
      );
    });

    test(
      'uses the named DevTools client and reads exact bounded v2 pages',
      () async {
        const identity = VfDiagnosticIdentity(
          appId: 'com.example.vf_acceptance',
          environment: 'dev',
          instanceId: 'inst-live-01',
          sessionId: 'sess-live-01',
          role: VfDiagnosticRole.development,
          buildMode: VfDiagnosticBuildMode.debug,
        );
        final seenParams = <String, Map<String, Object?>>{};
        final service = _createFakeVmService((method, params) {
          seenParams[method] = params;
          if (method == 'getVM') {
            return <String, Object?>{
              'type': 'VM',
              'isolates': <Object?>[
                <String, Object?>{'type': '@Isolate', 'id': 'isolates/main'},
              ],
            };
          }
          if (method == 'getIsolate') {
            return <String, Object?>{
              'type': 'Isolate',
              'id': 'isolates/main',
              'extensionRPCs': <String>[
                vfSessionExtension,
                vfSnapshotExtension,
                vfEventsExtension,
              ],
            };
          }
          if (method == vfSessionExtension) {
            return VfDiagnosticHandshake(
              projectId: identity.appId,
              identity: identity,
              inspectionEnabled: true,
              mcpEnabled: false,
              automaticCaptureEnabled: false,
            ).toJson();
          }
          if (method == vfSnapshotExtension) {
            return vfDiagnosticSnapshotPageToJson((
              identity: identity,
              time: DateTime.utc(2026),
              sequence: 12,
              revision: 1,
              sections: [
                (
                  namespace: 'vf.flutter',
                  ownerId: 'scope-root',
                  status: VfDiagnosticSectionStatus.populated,
                  reason: null,
                  data: {'scopeState': 'open', 'fixtureUnknown': 'discard'},
                  truncated: false,
                ),
              ],
              status: VfDiagnosticPageStatus.current,
              nextCursor: null,
              oversized: false,
            ));
          }
          if (method == vfEventsExtension) {
            return vfDiagnosticEventPageToJson((
              identity: identity,
              time: DateTime.utc(2026),
              status: VfDiagnosticPageStatus.retentionGap,
              nextCursor: (
                identity: identity,
                filter: const VfDiagnosticEventFilter(),
                after: 11,
              ),
              events: [
                for (final event in _liveEventsPage().events)
                  VfDiagnosticEvent.fromJson({
                    ...event.toJson(),
                    'identity': identity.toJson(),
                  }),
              ],
              gap: (first: 1, last: 9),
              oversized: false,
              droppedCount: 9,
            ));
          }
          throw StateError('Unexpected RPC: $method');
        });
        addTearDown(service.dispose);
        final gateway = VmServiceInspectionGateway(service);
        expect(await gateway.hasVfInspectionExtension(), isTrue);
        final handshake = await gateway.handshake(
          appId: _liveIdentity.appId,
          environment: _liveIdentity.environment,
        );
        expect(handshake.identity, identity);
        expect(seenParams[vfSessionExtension]?['client'], 'devtools');
        expect(seenParams[vfSessionExtension]?['projectId'], identity.appId);
        final snapshot = await gateway.readSnapshot(
          identity: handshake.identity,
          isolateId: handshake.isolateId,
        );
        expect(snapshot.sections, contains('vf.flutter'));
        expect(snapshot.toJson().toString(), isNot(contains('fixtureUnknown')));
        final events = await gateway.readEvents(
          identity: handshake.identity,
          isolateId: handshake.isolateId,
          after: 0,
          limit: 25,
        );
        expect(events.events, hasLength(2));
        expect(events.gap, (first: 1, last: 9));
        expect(events.nextSequence, 11);
        expect(seenParams[vfEventsExtension]?['limit'], '25');
        await expectLater(
          gateway.readEvents(
            identity: handshake.identity,
            isolateId: handshake.isolateId,
            limit: 101,
          ),
          throwsA(
            isA<VfDevtoolsException>().having(
              (error) => error.code,
              'code',
              VfDevtoolsErrorCode.invalidArguments,
            ),
          ),
        );
      },
    );
  });

  group('VfInspectionView widget UI', () {
    testWidgets('shows disconnected state with no raw VM Service URI input', (
      tester,
    ) async {
      final controller = VfInspectionController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_wrapTestApp(controller));
      expect(find.text('Disconnected'), findsOneWidget);
      expect(
        find.textContaining('never asks for a raw VM Service URI'),
        findsOneWidget,
      );
      expect(find.textContaining('ws://'), findsNothing);
      expect(find.byKey(const Key('vf_app_id_field')), findsOneWidget);
      expect(find.byKey(const Key('vf_environment_field')), findsOneWidget);
    });

    testWidgets('shows explicit unavailable state when ext.vf.session absent', (
      tester,
    ) async {
      final controller = VfInspectionController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_wrapTestApp(controller));
      await controller.onHostConnected(_FakeGateway(extensionAvailable: false));
      await tester.pumpAndSettle();
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.byKey(const Key('vf_error_banner')), findsOneWidget);
    });

    testWidgets(
      'attaches live session, renders bounded namespaces, events, filters, '
      'and stale/disconnect recovery',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        var failNextRefreshWithStale = false;
        final gateway = _FakeGateway(
          snapshotHandler: (_, _) async {
            if (failNextRefreshWithStale) {
              throw const VfDevtoolsException(
                VfDevtoolsErrorCode.sessionNotFound,
                'No active VF diagnostic session matched.',
                remoteErrorCode: 'session_not_found',
              );
            }
            return _liveSnapshot(partial: true);
          },
          eventsHandler: (_, _, after, _) async {
            if (after == 12) {
              return _liveEventsPage(
                status: VfCursorStatus.current,
                nextSequence: 13,
                events: <VfDiagnosticEvent>[
                  VfDiagnosticEvent(
                    identity: _liveIdentity,
                    sequence: 12,
                    time: DateTime.utc(2026, 11, 25, 18, 30, 3),
                    category: 'probe',
                    severity: 'info',
                    operation: 'next.page',
                    data: const <String, Object?>{'marker': 'page-2'},
                  ),
                ],
              );
            }
            return _liveEventsPage();
          },
        );
        final controller = VfInspectionController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(_wrapTestApp(controller));
        await controller.onHostConnected(gateway);
        await tester.pumpAndSettle();
        expect(find.text('Select Target'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('vf_app_id_field')),
          _liveIdentity.appId,
        );
        await tester.enterText(
          find.byKey(const Key('vf_environment_field')),
          _liveIdentity.environment,
        );
        await tester.tap(find.byKey(const Key('vf_attach_button')));
        await tester.pumpAndSettle();

        expect(find.text('Connected'), findsOneWidget);
        expect(
          find.text('Session: ${_liveIdentity.sessionId}'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_partial_snapshot_badge')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.flutter')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.scopes')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.dependencies')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.controllers')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.state')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.custom')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vf_namespace_tile_vf.timeout')),
          findsOneWidget,
        );
        expect(find.text('Scopes'), findsOneWidget);
        expect(find.text('Dependencies'), findsOneWidget);
        expect(find.text('Controllers'), findsOneWidget);
        expect(find.text('State'), findsOneWidget);

        await tester.tap(find.byKey(const Key('vf_namespace_tile_vf.custom')));
        await tester.pumpAndSettle();
        expect(find.text('[max depth reached]'), findsOneWidget);
        expect(find.textContaining('[truncated]'), findsOneWidget);

        await tester.tap(find.byKey(const Key('vf_tab_events')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vf_retention_gap_banner')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vf_event_tile_10')), findsOneWidget);
        expect(find.byKey(const Key('vf_event_tile_11')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vf_load_more_events_button')));
        await tester.pumpAndSettle();
        expect(gateway.requestedAfterCursors, <int>[0, 12]);
        expect(find.byKey(const Key('vf_event_tile_12')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('vf_event_search_field')),
          'next.page',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vf_event_tile_12')), findsOneWidget);
        expect(find.byKey(const Key('vf_event_tile_10')), findsNothing);

        failNextRefreshWithStale = true;
        await tester.tap(find.byKey(const Key('vf_refresh_button')));
        await tester.pumpAndSettle();
        expect(find.text('Stale Session'), findsOneWidget);
        expect(find.text('Re-attach Session'), findsOneWidget);

        controller.onHostDisconnected();
        await tester.pumpAndSettle();
        expect(find.text('Disconnected'), findsOneWidget);
        expect(find.text('Session: ${_liveIdentity.sessionId}'), findsNothing);
      },
    );

    testWidgets(
      'opt-in demo fixture is unmistakably labeled and exits cleanly',
      (tester) async {
        final controller = VfInspectionController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(_wrapTestApp(controller));
        await tester.tap(find.byKey(const Key('vf_demo_toggle_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vf_demo_banner')), findsOneWidget);
        expect(
          find.textContaining('DEMO FIXTURE — NOT LIVE DATA'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('vf_demo_toggle_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vf_demo_banner')), findsNothing);
        expect(find.text('Disconnected'), findsOneWidget);
      },
    );
  });

  group('vf_devtools extension config', () {
    test('packages/vf_devtools/extension/devtools/config.yaml parses via '
        'devtools_shared', () {
      final configFile = File(
        '../../packages/vf_devtools/extension/devtools/config.yaml',
      );
      expect(configFile.existsSync(), isTrue);
      final parsedYaml = loadYaml(configFile.readAsStringSync()) as YamlMap;
      final configMap = <String, Object?>{
        for (final entry in parsedYaml.entries)
          entry.key.toString(): entry.value,
        DevToolsExtensionConfig.extensionAssetsPathKey:
            '/tmp/vf_devtools/build',
        DevToolsExtensionConfig.devtoolsOptionsUriKey:
            'file:///tmp/app/devtools_options.yaml',
        DevToolsExtensionConfig.isPubliclyHostedKey: 'false',
        DevToolsExtensionConfig.detectedFromStaticContextKey: 'false',
      };
      final config = DevToolsExtensionConfig.parse(configMap);
      expect(config.name, 'vf_devtools');
      expect(config.version, '0.1.0-dev.1');
      expect(config.materialIconCodePoint, 0xe86f);
      expect(config.requiresConnection, isTrue);
      expect(config.identifier, 'vf_devtools_0.1.0-dev.1');
    });
  });
}
