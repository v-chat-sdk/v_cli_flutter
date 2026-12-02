import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/vf_flutter.dart';

const _publicColor = Color(0xff102030);
const _neutralColor = Color(0xff204060);
const _privatePageColor = Color(0xffba1050);
const _privateModalColor = Color(0xff21b014);
const _longExit = Duration(days: 1);

void main() {
  testWidgets(
    'withdraws private pixels, semantics, focus and hits in one frame',
    (tester) async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final publicScope = runtime.root.openChild();
      final events = <String>[];
      final backend = _SessionBackend(events);
      final hosts = <String, VfSessionVisibilityHost>{};
      final authority = backend.authority(runtime, (account, generation) {
        hosts[account] = VfSessionVisibilityHost(generation);
        generation.scope.own(
          Object(),
          dispose: (_) => events.add('dispose:$account'),
        );
      });
      final generation = await authority.switchTo('a');
      final host = hosts['a']!;
      expect(host.generation, generation.id);

      final navigator = GlobalKey<NavigatorState>();
      final capture = GlobalKey();
      final privateFocus = FocusNode();
      addTearDown(privateFocus.dispose);
      final selected = ValueNotifier(host);
      addTearDown(selected.dispose);
      var publicBuilds = 0;
      var privateTaps = 0;
      var publicTaps = 0;

      await tester.pumpWidget(
        VfApp.runtime(
          runtime: runtime,
          builder: (_) => WidgetsApp(
            color: _publicColor,
            builder: (_, _) => RepaintBoundary(
              key: capture,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  VfScopeBinding.child(
                    parent: publicScope,
                    child: Builder(
                      builder: (context) {
                        publicBuilds++;
                        return _target(
                          _publicColor,
                          'Public sibling',
                          () => publicTaps++,
                          height: 80,
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: ValueListenableBuilder(
                      valueListenable: selected,
                      builder: (_, selectedHost, _) =>
                          selectedHost.bind((context) {
                            expect(
                              VfScopeBinding.of(context),
                              same(
                                selectedHost == host
                                    ? generation.scope
                                    : authority.current!.scope,
                              ),
                            );
                            return Navigator(
                              key: navigator,
                              onGenerateRoute: (_) => PageRouteBuilder<void>(
                                pageBuilder: (_, _, _) => _target(
                                  _privatePageColor,
                                  'Private page',
                                  () => privateTaps++,
                                ),
                              ),
                            );
                          }, fallback: const ColoredBox(color: _neutralColor)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(await _pixel(tester, capture, 20, 120), _privatePageColor);
      expect(find.semantics.byLabel('Private page'), findsOne);

      final modal = RawDialogRoute<String>(
        barrierColor: const Color(0xff404040),
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => Center(
          child: SizedBox(
            width: 200,
            child: Focus(
              focusNode: privateFocus,
              child: _target(
                _privateModalColor,
                'Private modal',
                () => privateTaps++,
                height: 160,
              ),
            ),
          ),
        ),
      );
      final deliveries = <String?>[];
      final result = host.present(() => navigator.currentState!.push(modal));
      unawaited(result.then(deliveries.add));
      final discardedWork = Completer<String?>();
      final discardedResult = host.present(() => discardedWork.future);
      final discardedDeliveries = <String?>[];
      unawaited(discardedResult.then(discardedDeliveries.add));
      await tester.pump();
      privateFocus.requestFocus();
      await tester.pump();
      expect(privateFocus.hasFocus, isTrue);
      expect(find.semantics.byLabel('Private modal'), findsOne);
      expect(await _pixel(tester, capture, 400, 340), _privateModalColor);
      expect(await _pixel(tester, capture, 20, 120), const Color(0xff404040));
      expect(await _pixel(tester, capture, 20, 20), _publicColor);
      await tester.tapAt(const Offset(400, 340));
      expect(privateTaps, 1);

      // The first frame is withdrawn even while durable retirement is held.
      final retirement = backend.holdRetirement = Completer<void>();
      // A completed native result can still be queued for delivery when the
      // generation retires. It must not prevent other results from settling.
      final concurrent = Completer<String?>();
      final completedResult = host.present(() => concurrent.future);
      concurrent.complete('already returned');
      late Future<VfSessionGeneration> replacement;
      await Future<void>.microtask(() {
        replacement = authority.switchTo('b');
        expect(generation.scope.isOpen, isFalse);
        expect(authority.current, isNull);
      });
      expect(generation.scope.isOpen, isFalse);
      expect(authority.current, isNull);
      expect(publicScope.isOpen, isTrue);
      expect(navigator.currentState, isNotNull);
      expect(
        () => host.present<String>(() async => 'stale'),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            'session_generation_inactive',
          ),
        ),
      );
      await tester.pump();
      expect(await result, isNull);
      expect(await discardedResult, isNull);
      expect(await completedResult, 'already returned');
      expect(navigator.currentState, isNull);
      expect(await _pixel(tester, capture, 400, 340), _neutralColor);
      expect(await _pixel(tester, capture, 20, 120), _neutralColor);
      expect(await _pixel(tester, capture, 20, 20), _publicColor);
      expect(
        find.semantics.byLabel(RegExp('Private page|Private modal')),
        findsNothing,
      );
      expect(find.semantics.byLabel('Public sibling'), findsOne);
      expect(privateFocus.hasFocus, isFalse);
      await tester.tapAt(const Offset(400, 340));
      await tester.tapAt(const Offset(20, 20));
      expect(privateTaps, 1);
      expect(publicTaps, 1);
      expect(publicBuilds, 1);
      expect(events, isEmpty);

      retirement.complete();
      final next = await replacement;
      expect(events, ['purge-credentials', 'purge-store', 'dispose:a']);
      expect(next.id, isNot(generation.id));
      selected.value = hosts['b']!;
      await tester.pump();
      discardedWork.complete('late A');
      await tester.pump();
      expect(await host.detach(), VfDetachResult.detached);
      expect(deliveries, [null]);
      expect(discardedDeliveries, [null]);
      expect(navigator.currentState, isNotNull);
      expect(await _pixel(tester, capture, 20, 120), _privatePageColor);
      expect(authority.current, same(next));
      expect(publicScope.isOpen, isTrue);

      final borrowedMount = hosts['b']!;
      final interrupted = borrowedMount.present(
        () => navigator.currentState!.push(
          PageRouteBuilder<String>(
            pageBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(await interrupted, isNull);
      expect(authority.current, same(next));
      await authority.signOut();
    },
  );

  for (final modal in [false, true]) {
    testWidgets(
      'detaches a stalled ${modal ? 'modal' : 'page'} exit before purge',
      (tester) async {
        final runtime = await VfRuntime.start();
        addTearDown(runtime.close);
        final events = <String>[];
        final backend = _SessionBackend(events);
        late VfSessionVisibilityHost host;
        final authority = backend.authority(runtime, (_, generation) {
          host = VfSessionVisibilityHost(generation);
          generation.scope.own(
            Object(),
            dispose: (_) => events.add('dispose-owner'),
          );
        });
        await authority.switchTo('a');

        final navigator = GlobalKey<NavigatorState>();
        final capture = GlobalKey();
        await tester.pumpWidget(
          VfApp.runtime(
            runtime: runtime,
            builder: (_) => WidgetsApp(
              color: _publicColor,
              builder: (_, _) => RepaintBoundary(
                key: capture,
                child: host.bind(
                  (_) => Navigator(
                    key: navigator,
                    onGenerateRoute: (_) => PageRouteBuilder<void>(
                      pageBuilder: (_, _, _) =>
                          const ColoredBox(color: _publicColor),
                    ),
                  ),
                  fallback: const ColoredBox(color: _neutralColor),
                ),
              ),
            ),
          ),
        );
        final TransitionRoute<String> route = modal
            ? RawDialogRoute<String>(
                pageBuilder: (_, _, _) =>
                    const ColoredBox(color: _privateModalColor),
                transitionDuration: _longExit,
              )
            : PageRouteBuilder<String>(
                pageBuilder: (_, _, _) =>
                    const ColoredBox(color: _privatePageColor),
                reverseTransitionDuration: _longExit,
              );
        final result = host.present(() => navigator.currentState!.push(route));
        await tester.pump();
        await tester.pump(
          modal ? _longExit : const Duration(milliseconds: 300),
        );
        expect(
          await _pixel(tester, capture, 20, 20),
          modal ? _privateModalColor : _privatePageColor,
        );
        final statuses = <AnimationStatus>[];
        route.animation!.addStatusListener(statuses.add);
        var nativeDetachments = 0;
        unawaited(
          route.completed.then((_) {
            nativeDetachments++;
            events.add('detached-route');
          }),
        );

        navigator.currentState!.pop('returned');
        await tester.pump();
        expect(await result, 'returned');
        expect(route.animation!.status, AnimationStatus.reverse);
        expect(nativeDetachments, 0);

        final signingOut = authority.signOut();
        // Let the authority commit retirement and ask for an acknowledgement
        // while the private Navigator is still physically mounted.
        await tester.idle();
        final ack = host.detach();
        var confirmed = false;
        unawaited(ack.then((_) => confirmed = true));
        await tester.idle();
        expect(confirmed, isFalse);
        expect(events, isEmpty);
        expect(navigator.currentState, isNotNull);

        await tester.pump();
        expect(await ack, VfDetachResult.detached);
        await signingOut;
        expect(await _pixel(tester, capture, 20, 20), _neutralColor);
        expect(navigator.currentState, isNull);
        expect(statuses, [AnimationStatus.reverse]);
        expect(nativeDetachments, 1);
        expect(events, [
          'detached-route',
          'purge-credentials',
          'purge-store',
          'dispose-owner',
        ]);
      },
    );
  }
  testWidgets('withdrawal during a build schedules the next frame', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    addTearDown(runtime.close);
    final backend = _SessionBackend([]);
    late VfSessionVisibilityHost host;
    final authority = backend.authority(runtime, (_, generation) {
      host = VfSessionVisibilityHost(generation);
    });
    await authority.switchTo('a');

    final retire = ValueNotifier(false);
    addTearDown(retire.dispose);
    const privateMarker = ValueKey('private surface');
    await tester.pumpWidget(
      VfApp.runtime(
        runtime: runtime,
        builder: (_) => host.bind(
          (_) => ValueListenableBuilder<bool>(
            valueListenable: retire,
            builder: (_, pending, _) {
              if (pending) host.withdraw();
              return const SizedBox(key: privateMarker);
            },
          ),
        ),
      ),
    );
    expect(find.byKey(privateMarker), findsOneWidget);
    retire.value = true;
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.byKey(privateMarker), findsNothing);
    expect(await host.detach(), VfDetachResult.detached);
    await authority.signOut();
  });

  testWidgets('an unavailable frame leaves cleanup pending until detach', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    addTearDown(runtime.close);
    final events = <String>[];
    final backend = _SessionBackend(events);
    const detachDeadline = Duration(milliseconds: 5);
    late VfSessionVisibilityHost host;
    final authority = backend.authority(runtime, (_, generation) {
      host = VfSessionVisibilityHost(
        generation,
        detachDeadline: detachDeadline,
      );
    });
    await authority.switchTo('a');

    const privateMarker = ValueKey('private surface');
    await tester.pumpWidget(
      VfApp.runtime(
        runtime: runtime,
        builder: (_) => host.bind((_) => const SizedBox(key: privateMarker)),
      ),
    );
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    try {
      final failed = expectLater(
        authority.signOut(),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            'cleanup_pending',
          ),
        ),
      );
      await tester.idle();
      final acknowledgement = host.detach();
      await tester.pump(detachDeadline);
      expect(await acknowledgement, VfDetachResult.pending);
      await failed;
      expect(events, isEmpty);
      expect(authority.current, isNull);
      expect(find.byKey(privateMarker), findsOneWidget);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pump();
    expect(find.byKey(privateMarker), findsNothing);
    expect(await host.detach(), VfDetachResult.detached);
    await authority.signOut();
    expect(events, ['purge-credentials', 'purge-store']);
  });
}

Widget _target(
  Color color,
  String label,
  VoidCallback onTap, {
  double? height,
}) => Semantics(
  label: label,
  child: GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      width: double.infinity,
      height: height ?? double.infinity,
      child: ColoredBox(color: color),
    ),
  ),
);

Future<Color> _pixel(
  WidgetTester tester,
  GlobalKey capture,
  int x,
  int y,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(capture),
  );
  final image = boundary.toImageSync();
  try {
    final data = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    final offset = (y * image.width + x) * 4;
    final rgba = data.getUint32(offset, Endian.big);
    return Color((rgba >> 8) | ((rgba & 0xff) << 24));
  } finally {
    image.dispose();
  }
}

final class _SessionBackend implements VfFencedStore, VfSessionCredentials {
  _SessionBackend(this.events);

  final List<String> events;
  VfControlRecord _record = const VfControlRecord(
    revision: 0,
    lastAppliedTransitionId: null,
    state: VfControlState.idle(),
  );
  VfWriterLease? _writer;
  Completer<void>? holdRetirement;

  VfSessionAuthority<String> authority(
    VfRuntime runtime,
    VfSessionPrepare<String> prepare,
  ) => VfSessionAuthority(
    runtime: runtime,
    storeId: (appId: 'fixture', environmentId: 'test'),
    store: this,
    credentials: this,
    prepare: prepare,
  );

  @override
  Future<VfWriterClaim> claimWriter(VfSessionStoreId store) async {
    final writer = _writer = (store: store, epoch: 1);
    return VfWriterClaim.acquired(writer);
  }

  @override
  Future<void> releaseWriter(VfWriterLease writer) async => _writer = null;

  @override
  Future<VfControlRecord> readControl(VfWriterLease writer) async {
    expectSync(writer, _writer);
    return _record;
  }

  @override
  Future<VfControlCommit> commitControl(
    VfWriterLease writer,
    int expectedRevision,
    String transitionId,
    VfControlState next,
  ) async {
    expectSync(writer, _writer);
    expectSync(_record.revision, expectedRevision);
    if (next.phase == VfControlPhase.retiredCleanupPending) {
      await holdRetirement?.future;
    }
    _record = VfControlRecord(
      revision: expectedRevision + 1,
      lastAppliedTransitionId: transitionId,
      state: next,
    );
    return VfControlCommit.committed(_record.revision);
  }

  @override
  void closeAdmission(VfGenerationId generation) {}

  @override
  Future<VfFenceProof> proveStoreFence(
    VfWriterLease writer,
    VfGenerationId generation,
    Duration deadline,
  ) async =>
      VfFenceProof.fenced(generation, VfFenceParticipant.store, Object());

  @override
  Future<VfFenceProof> proveDrainOrFence(
    VfGenerationId generation,
    Duration deadline,
  ) async => VfFenceProof.drained(
    generation,
    VfFenceParticipant.credentials,
    Object(),
  );

  @override
  Future<VfPurgeResult> purge(
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    expectSync(
      proof.matches(generation, VfFenceParticipant.credentials),
      isTrue,
    );
    events.add('purge-credentials');
    return VfPurgeResult.purged;
  }

  @override
  Future<VfPurgeResult> purgeStore(
    VfWriterLease writer,
    VfGenerationId generation,
    VfFenceProof proof,
  ) async {
    expectSync(proof.matches(generation, VfFenceParticipant.store), isTrue);
    events.add('purge-store');
    return VfPurgeResult.purged;
  }

  @override
  Future<VfBatchCommit> transact(
    VfWriterLease writer,
    VfGenerationId generation,
    VfSessionBatch batch,
  ) => throw UnsupportedError('The fixture has no session writes.');

  @override
  Future<Set<VfCredentialKey>> readCredentialKeys(
    VfWriterLease writer,
    VfGenerationId generation,
  ) => throw UnsupportedError('The fixture has no credentials.');

  @override
  Future<VfBatchCommit> reserveCredentialKey(
    VfWriterLease writer,
    VfGenerationId generation,
    VfCredentialKey key,
  ) => throw UnsupportedError('The fixture has no credentials.');
}
