import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

// The pinned SDK still provides Material through this compatibility export.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart'
    show VfFenceParticipant, VfStorage;
import 'package:vf_flutter/vf_flutter.dart';

import 'support/presentation_session_backend.dart';

void main() {
  testWidgets('retiring a covered dialog preserves siblings and both pages', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final retired = runtime.root.openChild();
    final nested = runtime.root.openChild();
    final appNavigator = GlobalKey<NavigatorState>();
    final nestedNavigator = GlobalKey<NavigatorState>();
    final appHost = GlobalKey<VfPresentationHostState>();
    final nestedHost = GlobalKey<VfPresentationHostState>();
    final appTarget = VfPresentationHost.target(appHost);
    final nestedTarget = VfPresentationHost.target(nestedHost);
    final diagnostics = _PresentationDiagnostics();
    final retiredPresentation = VfScopedPresentation(
      owner: retired,
      target: appTarget,
    );
    final app = VfScopedPresentation(owner: runtime.root, target: appTarget);
    final inside = VfScopedPresentation(owner: nested, target: nestedTarget);
    final wrongHost = VfScopedPresentation(
      owner: retired,
      target: nestedTarget,
    );

    expect(
      () => app.dialog.open<void>((_) => const SizedBox()),
      throwsA(_failure('presentation_host_unavailable')),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigator,
        builder: (_, child) => VfPresentationHost(
          key: appHost,
          id: 'app',
          owner: runtime.root,
          navigatorKey: appNavigator,
          diagnostics: diagnostics,
          child: child!,
        ),
        home: Scaffold(
          body: VfPresentationHost(
            key: nestedHost,
            id: 'nested',
            owner: nested,
            navigatorKey: nestedNavigator,
            child: Navigator(
              key: nestedNavigator,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('nested page')),
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      () => wrongHost.dialog.open<void>((_) => const SizedBox()),
      throwsA(_failure('presentation_owner_mismatch')),
    );
    final inner = inside.dialog.open<String>(
      (_) => const Text('nested dialog'),
    );
    await tester.pumpAndSettle();
    expect(find.text('nested dialog'), findsOneWidget);
    expect(appNavigator.currentState!.canPop(), isFalse);
    expect(nestedNavigator.currentState!.canPop(), isTrue);

    final cleanupGate = Completer<void>();
    var cleanups = 0;
    BuildContext? coveredContext;
    bool? mountedDuringCleanup;
    final covered = retiredPresentation.dialog.open<String>(
      (context) {
        coveredContext = context;
        return const Text('private dialog message');
      },
      onDispose: () async {
        mountedDuringCleanup = coveredContext?.mounted;
        cleanups++;
        await cleanupGate.future;
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('private dialog message'), findsOneWidget);
    final sheet = app.sheet.open<String>((_) => const Text('app sheet'));
    await tester.pumpAndSettle();

    var ownerClosed = false;
    final closing = retired.close().then((_) => ownerClosed = true);
    expect(await covered.result, isNull);
    await tester.pumpAndSettle();
    expect(cleanups, 1);
    expect(mountedDuringCleanup, isFalse);
    expect(ownerClosed, isFalse);
    expect(find.text('app sheet'), findsOneWidget);
    expect(nestedNavigator.currentState!.canPop(), isTrue);
    expect(
      () => retiredPresentation.snackbar.show('late'),
      throwsA(_failure('presentation_owner_closed')),
    );
    cleanupGate.complete();
    await closing;
    await covered.dismiss('late result');
    expect(await covered.result, isNull);
    expect(cleanups, 1);
    final matchingEvents = diagnostics.events.where(
      (event) => event.data['overlayId'] == covered.id,
    );
    expect(matchingEvents.map((event) => event.operation), [
      'opened',
      'settled',
      'detached',
    ]);
    expect(
      matchingEvents.every((event) => event.scopeId == retired.id),
      isTrue,
    );
    expect(matchingEvents.last.data['reason'], 'owner_closed');
    expect(
      diagnostics.events.toString(),
      isNot(contains('private dialog message')),
    );

    final dismissSheet = sheet.dismiss('accepted');
    await tester.pumpAndSettle();
    await dismissSheet;
    expect(await sheet.result, 'accepted');
    expect(appNavigator.currentState!.canPop(), isFalse);
    expect(find.text('nested dialog'), findsOneWidget);
    nestedNavigator.currentState!.pop('nested result');
    await tester.pumpAndSettle();
    expect(await inner.result, 'nested result');
    expect(find.text('nested page'), findsOneWidget);
    await runtime.close();
  });

  testWidgets(
    'native Back settles once and host unmount cleans up pending modal',
    (tester) async {
      final runtime = await VfRuntime.start();
      final navigator = GlobalKey<NavigatorState>();
      final host = GlobalKey<VfPresentationHostState>();
      await tester.pumpWidget(_app(runtime.root, navigator, host));
      final owner = runtime.root.openChild();
      final presentation = VfScopedPresentation(
        owner: owner,
        target: VfPresentationHost.target(host),
      );
      var cleanups = 0;
      final dialog = presentation.dialog.open<String>(
        (_) => const AlertDialog(content: Text('Back target')),
        onDispose: () => cleanups++,
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      expect(await dialog.result, isNull);
      final closing = owner.close();
      expect(cleanups, 0);
      await tester.pumpAndSettle();
      await closing;
      expect(cleanups, 1);
      expect(find.text('page'), findsOneWidget);

      final appPresentation = VfScopedPresentation(
        owner: runtime.root,
        target: VfPresentationHost.target(host),
      );
      final sheet = appPresentation.sheet.open<String>(
        (_) => const Text('unmount target'),
        onDispose: () => cleanups++,
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(await sheet.result, isNull);
      await sheet.dismiss();
      expect(cleanups, 2);
      expect(
        () => appPresentation.snackbar.show('unmounted'),
        throwsA(_failure('presentation_host_unavailable')),
      );
      await runtime.close();
    },
  );

  for (final kind in ['dialog', 'sheet']) {
    testWidgets(
      'retirement withdraws an exiting private $kind on the first frame',
      (tester) async {
        final runtime = await VfRuntime.start();
        final backend = PresentationSessionBackend();
        final authority = backend.authority(
          runtime,
          cleanupDeadline: const Duration(milliseconds: 120),
        );
        final session = await authority.switchTo('account');
        final navigator = GlobalKey<NavigatorState>();
        final host = GlobalKey<VfPresentationHostState>();
        final capture = GlobalKey();
        final publicKey = GlobalKey();
        final privateKey = GlobalKey();
        final privateFocus = FocusNode();
        addTearDown(privateFocus.dispose);
        final target = VfPresentationHost.target(host);
        final app = VfScopedPresentation(owner: runtime.root, target: target);
        final private = VfScopedPresentation(
          owner: session.scope,
          target: target,
        );
        const privateColor = Color(0xff21b014);
        const publicColor = Color(0xff2060a0);
        const publicPoint = Offset(20, 20);
        const barrierPoint = Offset(550, 150);
        var privateTaps = 0;
        var publicTaps = 0;
        var pageTaps = 0;

        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: _app(
              runtime.root,
              navigator,
              host,
              page: TextButton(
                onPressed: () => pageTaps++,
                child: const Text('public page'),
              ),
            ),
          ),
        );
        final page = tester.element(find.text('public page'));
        final public = app.dialog.open<String>(
          (_) => Align(
            alignment: Alignment.topLeft,
            child: Semantics(
              label: 'Public neighbor',
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => publicTaps++,
                child: SizedBox(
                  width: 120,
                  height: 80,
                  child: ColoredBox(key: publicKey, color: publicColor),
                ),
              ),
            ),
          ),
          barrierDismissible: false,
        );
        await tester.pumpAndSettle();
        final publicTarget = tester.element(find.byKey(publicKey));
        final publicPixels = await _readPixels(tester, capture, [
          publicPoint,
          barrierPoint,
        ]);
        expect(publicPixels.first, publicColor);
        final barriers = find.byWidgetPredicate(
          (widget) => widget is ModalBarrier && widget.color != null,
          description: 'painted modal barriers',
        );
        expect(barriers, findsOneWidget);
        final publicBarrier = tester.element(barriers);

        late Element privateElement;
        final cleanupMounted = <bool>[];
        final deliveries = <String?>[];
        final modal = (kind == 'dialog' ? private.dialog : private.sheet)
            .open<String>(
              (_) => Center(
                child: Focus(
                  focusNode: privateFocus,
                  child: Semantics(
                    label: 'Private $kind',
                    button: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => privateTaps++,
                      child: SizedBox(
                        width: 200,
                        height: 120,
                        child: ColoredBox(key: privateKey, color: privateColor),
                      ),
                    ),
                  ),
                ),
              ),
              onDispose: () => cleanupMounted.add(privateElement.mounted),
            );
        unawaited(modal.result.then(deliveries.add));
        await tester.pumpAndSettle();
        privateElement = tester.element(find.byKey(privateKey));
        backend.attachmentMounted = () => privateElement.mounted;
        final route = ModalRoute.of<String>(privateElement)!;
        final privatePoint = tester.getCenter(find.byKey(privateKey));
        final samplePoints = [privatePoint, publicPoint, barrierPoint];
        privateFocus.requestFocus();
        await tester.pump();
        expect(privateFocus.hasFocus, isTrue);
        expect(find.semantics.byLabel('Private $kind'), findsOneWidget);
        expect(barriers, findsNWidgets(2));
        final activePixels = await _readPixels(tester, capture, samplePoints);
        expect(activePixels.first, privateColor);
        expect(activePixels[1], isNot(publicColor));
        await tester.tapAt(privatePoint);
        expect(privateTaps, 1);

        await tester.binding.handlePopRoute();
        expect(await modal.result, isNull);
        expect(deliveries, [null]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
        expect(route.animation!.status, AnimationStatus.reverse);
        expect(route.overlayEntries.every((entry) => entry.mounted), isTrue);
        expect(privateElement.mounted, isTrue);
        expect(cleanupMounted, isEmpty);
        final exitingPixels = await _readPixels(tester, capture, samplePoints);
        expect(exitingPixels.first, isNot(publicPixels[1]));
        expect(exitingPixels[1], isNot(publicColor));

        final pendingSignOut = authority.signOut().then<Object?>(
          (_) => null,
          onError: (Object error) => error,
        );
        expect(session.scope.isOpen, isFalse);
        expect(authority.current, isNull);
        // A pump without elapsed time observes the first frame while Flutter
        // still holds the native route in its reverse transition.
        await tester.pump();
        expect(privateElement.mounted, isTrue);
        expect(route.animation!.status, AnimationStatus.reverse);
        expect(route.overlayEntries.every((entry) => entry.mounted), isTrue);
        expect(cleanupMounted, isEmpty);
        expect(backend.purgeCalls, isEmpty);
        final retiredPixels = await _readPixels(tester, capture, samplePoints);
        expect(retiredPixels.first, publicPixels[1]);
        expect(retiredPixels[1], publicColor);
        expect(retiredPixels[2], publicPixels[1]);
        expect(retiredPixels[2], isNot(exitingPixels[2]));
        expect(find.semantics.byLabel('Private $kind'), findsNothing);
        expect(find.byKey(privateKey).hitTestable(), findsNothing);
        expect(privateFocus.canRequestFocus, isFalse);
        expect(privateFocus.hasFocus, isFalse);
        expect(tester.element(barriers), same(publicBarrier));
        expect(tester.element(find.byKey(publicKey)), same(publicTarget));
        await tester.tapAt(privatePoint);
        expect(privateTaps, 1);
        await tester.tapAt(publicPoint);
        expect(publicTaps, 1);
        expect(find.semantics.byLabel('Public neighbor'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 125));
        expect(await pendingSignOut, _failure('cleanup_pending'));
        expect(privateElement.mounted, isTrue);
        expect(route.animation!.status, AnimationStatus.reverse);
        expect(cleanupMounted, isEmpty);
        expect(backend.purgeCalls, isEmpty);
        expect(authority.current, isNull);

        final retry = authority.signOut();
        await tester.pumpAndSettle(const Duration(milliseconds: 10));
        await retry;
        expect(privateElement.mounted, isFalse);
        expect(backend.purgeCalls, _purgesAfterDetach);
        expect(await _readPixels(tester, capture, samplePoints), retiredPixels);
        expect(cleanupMounted, [false]);
        await modal.dismiss('late result');
        expect(await modal.result, isNull);
        expect(deliveries, [null]);
        expect(cleanupMounted, [false]);
        expect(find.semantics.byLabel('Public neighbor'), findsOneWidget);
        final dismissPublic = public.dismiss('public result');
        await tester.pumpAndSettle();
        await dismissPublic;
        expect(await public.result, 'public result');
        expect(tester.element(find.text('public page')), same(page));
        await tester.tap(find.text('public page'));
        expect(pageTaps, 1);
        await runtime.close();
      },
    );
  }

  testWidgets('VF snackbar action receives taps above an active modal', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final navigator = GlobalKey<NavigatorState>();
    final host = GlobalKey<VfPresentationHostState>();
    await tester.pumpWidget(_app(runtime.root, navigator, host));
    final page = tester.element(find.text('page'));
    final app = VfScopedPresentation(
      owner: runtime.root,
      target: VfPresentationHost.target(host),
    );
    final modal = app.dialog.open<String>(
      (_) => const AlertDialog(content: Text('active modal')),
    );
    var modalSettlements = 0;
    unawaited(modal.result.then((_) => modalSettlements++));
    await tester.pumpAndSettle();
    final modalContent = tester.element(find.text('active modal'));
    expect(find.text('page').hitTestable(), findsNothing);

    var actionCalls = 0;
    final snackbar = app.snackbar.show(
      'Notice above the modal',
      action: SnackBarAction(
        label: 'Run action',
        onPressed: () => actionCalls++,
      ),
    );
    await tester.pumpAndSettle();
    final action = find.text('Run action');
    expect(action.hitTestable(), findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(actionCalls, 1);
    expect(await snackbar.result, SnackBarClosedReason.action);
    expect(modalSettlements, 0);
    expect(tester.element(find.text('active modal')), same(modalContent));
    expect(tester.element(find.text('page')), same(page));
    expect(navigator.currentState!.canPop(), isTrue);

    final dismissal = modal.dismiss('still active');
    await tester.pumpAndSettle();
    await dismissal;
    expect(await modal.result, 'still active');
    expect(modalSettlements, 1);
    expect(tester.element(find.text('page')), same(page));
    await runtime.close();
  });

  for (final unmountHost in [false, true]) {
    final ending = unmountHost ? 'host unmount' : 'native removal frame';
    testWidgets('session purge waits for owned snackbar $ending', (
      tester,
    ) async {
      final runtime = await VfRuntime.start();
      final backend = PresentationSessionBackend();
      final authority = backend.authority(runtime);
      final session = await authority.switchTo('account');
      final navigator = GlobalKey<NavigatorState>();
      final host = GlobalKey<VfPresentationHostState>();
      await tester.pumpWidget(_app(runtime.root, navigator, host));
      final page = tester.element(find.text('page'));
      final target = VfPresentationHost.target(host);
      final app = VfScopedPresentation(owner: runtime.root, target: target);
      final private = VfScopedPresentation(
        owner: session.scope,
        target: target,
      );
      final modal = app.dialog.open<String>(
        (_) => const AlertDialog(content: Text('public modal')),
      );
      final nativeRemoved = <SnackBarClosedReason?>[];
      const duration = Duration(minutes: 1);
      final active = private.snackbar.show(
        'private active notice',
        duration: duration,
      );
      unawaited(active.result.then(nativeRemoved.add));
      await tester.pumpAndSettle();

      final activeElement = tester.element(find.text('private active notice'));
      backend.attachmentMounted = () => activeElement.mounted;
      final pending = private.snackbar.show('private queued notice');
      final public = app.snackbar.show(
        'public queued notice',
        duration: duration,
      );
      final publicModal = tester.element(find.text('public modal'));

      if (unmountHost) {
        Future<void>? signOut;
        // Retirement begins during the unmount frame. The scheduled native
        // removal runs after teardown, so it cannot resolve controller.closed.
        await tester.pumpWidget(
          Builder(
            builder: (_) {
              signOut ??= authority.signOut();
              expect(activeElement.mounted, isTrue);
              expect(backend.purgeCalls, isEmpty);
              return const SizedBox.shrink();
            },
          ),
        );
        await signOut!;
        await active.dismiss();
        expect(await public.result, isNull);
        expect(await modal.result, isNull);
      } else {
        final signOut = authority.signOut();
        expect(authority.current, isNull);
        expect(await active.result, isNull);
        // The public handle acknowledges native removal before any frame
        // unmounts the old snackbar element.
        await active.dismiss();
        await tester.idle();
        expect(activeElement.mounted, isTrue);
        expect(backend.purgeCalls, isEmpty);
        expect(find.text('public queued notice'), findsNothing);

        await tester.pump();
        await signOut;
        await tester.pumpAndSettle();
        expect(tester.element(find.text('public modal')), same(publicModal));
        expect(tester.element(find.text('page')), same(page));
        expect(find.text('public queued notice'), findsOneWidget);

        await public.dismiss();
        expect(await public.result, SnackBarClosedReason.remove);
        final dismissModal = modal.dismiss('public result');
        await tester.pumpAndSettle();
        await dismissModal;
        expect(await modal.result, 'public result');
      }

      expect(activeElement.mounted, isFalse);
      expect(backend.purgeCalls, _purgesAfterDetach);
      expect(nativeRemoved, [null]);
      expect(await pending.result, isNull);
      expect(find.text('private queued notice'), findsNothing);
      expect(find.text('private active notice'), findsNothing);
      await runtime.close();
    });
  }

  testWidgets(
    'snackbar dispatch fences queued and active owners independently',
    (tester) async {
      final runtime = await VfRuntime.start();
      final navigator = GlobalKey<NavigatorState>();
      final host = GlobalKey<VfPresentationHostState>();
      final nativeMessenger = GlobalKey<ScaffoldMessengerState>();
      var taps = 0;
      await tester.pumpWidget(
        _app(
          runtime.root,
          navigator,
          host,
          nativeMessenger: nativeMessenger,
          page: TextButton(onPressed: () => taps++, child: const Text('page')),
        ),
      );
      await tester.tap(find.text('page'));
      expect(taps, 1);
      final target = VfPresentationHost.target(host);
      final activeOwner = runtime.root.openChild();
      final cancelledOwner = runtime.root.openChild();
      final active = VfScopedPresentation(owner: activeOwner, target: target);
      final cancelled = VfScopedPresentation(
        owner: cancelledOwner,
        target: target,
      );
      final app = VfScopedPresentation(owner: runtime.root, target: target);
      const duration = Duration(minutes: 1);

      final first = active.snackbar.show('first owned', duration: duration);
      final stale = cancelled.snackbar.show(
        'cancelled pending',
        duration: duration,
      );
      final survivor = app.snackbar.show('next owned', duration: duration);
      nativeMessenger.currentState!.showSnackBar(
        const SnackBar(content: Text('native snackbar'), duration: duration),
      );
      // Cancellation delivery is asynchronous. The frame callback checks the
      // synchronous admission fence before touching the native messenger.
      cancelledOwner.closeAdmission();
      await tester.pumpAndSettle();
      expect(find.text('first owned'), findsOneWidget);
      expect(find.text('native snackbar'), findsOneWidget);
      expect(find.text('cancelled pending'), findsNothing);
      expect(await stale.result, isNull);

      await activeOwner.close();
      await tester.pumpAndSettle();
      expect(await first.result, isNull);
      expect(find.text('first owned'), findsNothing);
      expect(find.text('next owned'), findsOneWidget);
      expect(find.text('native snackbar'), findsOneWidget);

      final dismissed = survivor.dismiss();
      await tester.pumpAndSettle();
      await dismissed;
      expect(await survivor.result, SnackBarClosedReason.remove);
      expect(find.text('native snackbar'), findsOneWidget);
      final immediatelyRetired = app.snackbar.show('do not paint');
      final closing = runtime.close();
      await tester.pumpAndSettle();
      await closing;
      expect(await immediatelyRetired.result, isNull);
      expect(find.text('do not paint'), findsNothing);
    },
  );

  testWidgets(
    'a host rejects an external navigator and fences deferred delivery',
    (tester) async {
      final runtime = await VfRuntime.start();
      final rootNavigator = GlobalKey<NavigatorState>();
      final nestedNavigator = GlobalKey<NavigatorState>();
      final wrongHost = GlobalKey<VfPresentationHostState>();
      final nestedHost = GlobalKey<VfPresentationHostState>();
      final showNested = ValueNotifier(true);
      addTearDown(showNested.dispose);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavigator,
          home: Column(
            children: [
              Expanded(
                child: VfPresentationHost(
                  key: wrongHost,
                  id: 'wrong',
                  owner: runtime.root,
                  navigatorKey: rootNavigator,
                  child: const SizedBox.shrink(),
                ),
              ),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: showNested,
                  builder: (_, visible, _) => VfPresentationHost(
                    key: nestedHost,
                    id: 'nested',
                    owner: runtime.root,
                    navigatorKey: nestedNavigator,
                    child: visible
                        ? Navigator(
                            key: nestedNavigator,
                            onGenerateRoute: (_) => MaterialPageRoute<void>(
                              builder: (_) => const Text('nested page'),
                            ),
                          )
                        : const Text('fallback'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      final outside = VfScopedPresentation(
        owner: runtime.root,
        target: VfPresentationHost.target(wrongHost),
      );
      expect(
        () => outside.sheet.open<void>((_) => const Text('wrong subtree')),
        throwsA(_failure('presentation_host_unavailable')),
      );

      final inside = VfScopedPresentation(
        owner: runtime.root,
        target: VfPresentationHost.target(nestedHost),
      );
      final toast = inside.snackbar.show('stale navigator toast');
      showNested.value = false;
      await tester.pumpAndSettle();
      expect(await toast.result, isNull);
      expect(find.text('stale navigator toast'), findsNothing);
      expect(find.text('fallback'), findsOneWidget);
      await runtime.close();
    },
  );

  testWidgets('the default facade uses only its registered app host', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final host = GlobalKey<VfPresentationHostState>();
    final target = VfPresentationHost.target(host);
    final runtime = await VF.initialize(
      config: _config(),
      register: (bindings) => bindings.value<VfPresentationTarget>(target),
    );
    addTearDown(VF.close);
    await tester.pumpWidget(_app(runtime.root, navigator, host));
    final result = VF.dialog.show<String>((_) => const Text('default dialog'));
    await tester.pumpAndSettle();
    expect(find.text('default dialog'), findsOneWidget);
    navigator.currentState!.pop('native result');
    await tester.pumpAndSettle();
    expect(await result, 'native result');
    final toast = VF.snackbar.show('default notice');
    await tester.pumpAndSettle();
    expect(find.text('default notice'), findsOneWidget);
    await toast.dismiss();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'modal cleanup failure leaves its result stable and reports safely',
    (tester) async {
      final runtime = await VfRuntime.start();
      final navigator = GlobalKey<NavigatorState>();
      final host = GlobalKey<VfPresentationHostState>();
      final owner = runtime.root.openChild();
      final presentation = VfScopedPresentation(
        owner: owner,
        target: VfPresentationHost.target(host),
      );
      await tester.pumpWidget(_app(runtime.root, navigator, host));
      final dialog = presentation.dialog.open<String>(
        (_) => const Text('cleanup failure'),
        onDispose: () => throw StateError('secret cleanup payload'),
      );
      await tester.pumpAndSettle();
      final closing = owner.close();
      await tester.pumpAndSettle();
      await closing;
      expect(await dialog.result, isNull);
      await expectLater(
        dialog.dismiss('late'),
        throwsA(_failure('presentation_cleanup_failed')),
      );
      expect(find.text('page'), findsOneWidget);
      await runtime.close();
    },
  );

  test(
    'replacement presentation targets receive their explicit owner',
    () async {
      final runtime = await VfRuntime.start();
      final owner = runtime.root.openChild();
      VfScope? requestedBy;
      VfModalHandle<T> open<T>(
        VfScope claimedOwner,
        WidgetBuilder builder, {
        required bool barrierDismissible,
        required FutureOr<void> Function()? onDispose,
      }) {
        requestedBy = claimedOwner;
        return (
          id: 'fake-dialog',
          result: Future<T?>.value(),
          dismiss: ([T? value]) async {},
        );
      }

      final presentation = VfScopedPresentation(
        owner: owner,
        target: (
          openDialog: open,
          openSheet: open,
          openSnackbar: (_, _) => throw UnimplementedError(),
        ),
      );
      expect(
        await presentation.dialog.show<String>((_) => const SizedBox()),
        isNull,
      );
      expect(requestedBy, same(owner));
      await owner.close();
      expect(
        () => presentation.dialog.open<void>((_) => const SizedBox()),
        throwsA(_failure('presentation_owner_closed')),
      );
      await runtime.close();
    },
  );

  testWidgets('native typed theme updates an open dialog, sheet and page', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final defaults = _MemoryDefaults();
    final theme = await VfThemePreferences.restore(defaults: defaults);
    final navigator = GlobalKey<NavigatorState>();
    final host = GlobalKey<VfPresentationHostState>();
    final presentation = VfScopedPresentation(
      owner: runtime.root,
      target: VfPresentationHost.target(host),
    );

    Widget readTheme(BuildContext context, String label) =>
        Text('$label ${Theme.of(context).extension<_Accent>()!.name}');
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: theme,
        builder: (_, mode, _) => MaterialApp(
          navigatorKey: navigator,
          themeMode: mode,
          theme: ThemeData(extensions: const [_Accent('light')]),
          darkTheme: ThemeData.dark().copyWith(
            extensions: const [_Accent('dark')],
          ),
          builder: (_, child) => VfPresentationHost(
            key: host,
            id: 'app',
            owner: runtime.root,
            navigatorKey: navigator,
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(body: readTheme(context, 'page')),
          ),
        ),
      ),
    );
    expect(find.text('page light'), findsOneWidget);
    final dialog = presentation.dialog.open<void>(
      (context) => readTheme(context, 'dialog'),
    );
    await tester.pumpAndSettle();
    expect(find.text('dialog light'), findsOneWidget);
    final sheet = presentation.sheet.open<void>(
      (context) => readTheme(context, 'sheet'),
    );
    await tester.pumpAndSettle();
    expect(find.text('sheet light'), findsOneWidget);
    await theme.setMode(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(find.text('sheet dark'), findsOneWidget);
    final dismissSheet = sheet.dismiss();
    await tester.pumpAndSettle();
    await dismissSheet;
    expect(find.text('dialog dark'), findsOneWidget);
    final dismissDialog = dialog.dismiss();
    await tester.pumpAndSettle();
    await dismissDialog;
    expect(find.text('page dark'), findsOneWidget);

    final restored = await VfThemePreferences.restore(defaults: defaults);
    expect(restored.value, ThemeMode.dark);
    await tester.pumpWidget(const SizedBox.shrink());
    theme.dispose();
    restored.dispose();
    await runtime.close();
  });

  test(
    'theme writes preserve invocation order and recover from failure',
    () async {
      final defaults = _MemoryDefaults()..values['themeMode'] = 'unknown-mode';
      final preference = await VfThemePreferences.restore(
        defaults: defaults,
        fallback: ThemeMode.light,
      );
      expect(preference.value, ThemeMode.light);
      defaults.failure = StateError('write failed');
      final failed = preference.setMode(ThemeMode.dark);
      final retry = preference.setMode(ThemeMode.system);
      await expectLater(failed, throwsStateError);
      await retry;
      expect(preference.value, ThemeMode.system);
      final restored = await VfThemePreferences.restore(defaults: defaults);
      expect(restored.value, ThemeMode.system);
      preference.dispose();
      restored.dispose();
    },
  );

  for (final cleanupFails in [false, true]) {
    test(
      'direct root settlement releases the default (failure: $cleanupFails)',
      () async {
        addTearDown(VF.close);
        final gate = Completer<void>();
        var cleanups = 0;
        final defaultRuntime = await VF.initialize(config: _config());
        defaultRuntime.root.own(
          Object(),
          dispose: (_) async {
            cleanups++;
            await expectLater(VF.close(), throwsA(_failure('close_reentrant')));
            await gate.future;
            if (cleanupFails) throw StateError('private failure');
          },
        );

        final closing = defaultRuntime.close();
        final outcome = expectLater(
          closing,
          cleanupFails ? throwsA(_failure('cleanup_failed')) : completes,
        );
        final replacement = defaultRuntime.root.whenClosed.then(
          (_) => VF.initialize(config: _config()),
        );
        expect(() => VF.runtime, throwsA(_failure('default_runtime_closing')));
        await expectLater(
          VF.initialize(config: _config()),
          throwsA(_failure('default_runtime_closing')),
        );
        gate.complete();
        await outcome;
        final next = await replacement;
        expect(next, same(VF.runtime));
        expect(next, isNot(same(defaultRuntime)));
        expect(cleanups, 1);
      },
    );
  }

  testWidgets(
    'dismissing an expired snackbar leaves its successor interactive',
    (tester) async {
      final runtime = await VfRuntime.start(snapshotLimit: 4);
      final navigator = GlobalKey<NavigatorState>();
      final host = GlobalKey<VfPresentationHostState>();
      final diagnostics = _PresentationDiagnostics();
      final firstOwner = runtime.root.openChild();
      await tester.pumpWidget(
        _app(runtime.root, navigator, host, diagnostics: diagnostics),
      );
      final target = VfPresentationHost.target(host);
      final firstPresentation = VfScopedPresentation(
        owner: firstOwner,
        target: target,
      );
      final app = VfScopedPresentation(owner: runtime.root, target: target);
      var taps = 0;
      try {
        final first = firstPresentation.snackbar.show(
          'expires',
          duration: const Duration(seconds: 1),
        );
        final successor = app.snackbar.show(
          'successor',
          duration: const Duration(minutes: 1),
          action: SnackBarAction(
            label: 'Use successor',
            onPressed: () => taps++,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('expires'), findsOneWidget);
        expect(find.text('successor'), findsNothing);
        expect(firstOwner.snapshotTree().scopes, hasLength(2));

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(await first.result, SnackBarClosedReason.timeout);
        expect(find.text('successor'), findsOneWidget);
        expect(firstOwner.snapshotTree().scopes, hasLength(1));

        await first.dismiss();
        await first.dismiss();
        await tester.pumpAndSettle();
        expect(await first.result, SnackBarClosedReason.timeout);
        expect(
          diagnostics.events
              .where((event) => event.data['overlayId'] == first.id)
              .map((event) => event.operation),
          ['queued', 'opened', 'settled', 'detached'],
        );
        expect(find.text('successor'), findsOneWidget);
        await tester.tap(find.text('Use successor'));
        await tester.pumpAndSettle();
        expect(taps, 1);
        expect(await successor.result, SnackBarClosedReason.action);
      } finally {
        final closing = runtime.close();
        await tester.pumpAndSettle();
        await closing;
      }
    },
  );

  testWidgets('dialog Back veto preserves its draft and pending result', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final owner = runtime.root.openChild();
    final navigator = GlobalKey<NavigatorState>();
    final host = GlobalKey<VfPresentationHostState>();
    final canPop = owner.own(
      ValueNotifier(false),
      dispose: (value) {
        value.dispose();
      },
    );
    final results = <String?>[];
    final popAttempts = <bool>[];
    var cleanups = 0;
    var pageTaps = 0;
    try {
      await tester.pumpWidget(
        _app(
          runtime.root,
          navigator,
          host,
          page: VfScopeBinding(
            scope: owner,
            child: TextButton(
              onPressed: () => pageTaps++,
              child: const Text('Page action'),
            ),
          ),
        ),
      );
      final page = tester.element(find.text('Page action'));
      final presentation = VfScopedPresentation(
        owner: owner,
        target: VfPresentationHost.target(host),
      );
      final dialog = presentation.dialog.open<String>(
        (_) => ValueListenableBuilder<bool>(
          valueListenable: canPop,
          builder: (_, allowed, child) => PopScope<String>(
            canPop: allowed,
            onPopInvokedWithResult: (didPop, _) => popAttempts.add(didPop),
            child: child!,
          ),
          child: const AlertDialog(
            title: Text('Edit draft'),
            content: TextField(),
          ),
        ),
        barrierDismissible: false,
        onDispose: () => cleanups++,
      );
      unawaited(dialog.result.then(results.add));
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      await tester.enterText(field, 'unsaved draft');
      await tester.pump();

      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(popAttempts, [false]);
      expect(find.text('Edit draft'), findsOneWidget);
      expect(
        tester.widget<EditableText>(field).controller.text,
        'unsaved draft',
      );
      expect(results, isEmpty);
      expect(cleanups, 0);
      expect(owner.isOpen, isTrue);
      expect(page.mounted, isTrue);

      canPop.value = true;
      await tester.pump();
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(popAttempts, [false, true]);
      expect(await dialog.result, isNull);
      expect(results, [null]);
      expect(cleanups, 1);
      expect(find.text('Edit draft'), findsNothing);
      expect(tester.element(find.text('Page action')), same(page));
      expect(owner.isOpen, isTrue);
      await tester.tap(find.text('Page action'));
      expect(pageTaps, 1);
    } finally {
      final closing = runtime.close();
      await tester.pumpAndSettle();
      await closing;
    }
  });

  testWidgets('VF snackbar action inherits its app theme color', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final navigator = GlobalKey<NavigatorState>();
    final host = GlobalKey<VfPresentationHostState>();
    const actionColor = Color(0xFF166E57);
    var actionCalls = 0;
    try {
      await tester.pumpWidget(
        _app(
          runtime.root,
          navigator,
          host,
          theme: ThemeData(
            snackBarTheme: const SnackBarThemeData(
              actionTextColor: actionColor,
            ),
          ),
        ),
      );
      final presentation = VfScopedPresentation(
        owner: runtime.root,
        target: VfPresentationHost.target(host),
      );
      final snackbar = presentation.snackbar.show(
        'Theme fixture notice',
        action: SnackBarAction(
          label: 'Themed action',
          onPressed: () => actionCalls++,
        ),
      );
      await tester.pumpAndSettle();
      final label = find.descendant(
        of: find.byType(SnackBarAction),
        matching: find.byType(RichText),
      );
      expect(label.hitTestable(), findsOneWidget);
      expect(tester.widget<RichText>(label).text.style?.color, actionColor);

      await tester.tap(find.text('Themed action'));
      await tester.pumpAndSettle();
      expect(actionCalls, 1);
      expect(await snackbar.result, SnackBarClosedReason.action);
    } finally {
      final closing = runtime.close();
      await tester.pumpAndSettle();
      await closing;
    }
  });
}

Widget _app(
  VfScope owner,
  GlobalKey<NavigatorState> navigator,
  GlobalKey<VfPresentationHostState> host, {
  GlobalKey<ScaffoldMessengerState>? nativeMessenger,
  VfDiagnosticWriter? diagnostics,
  ThemeData? theme,
  Widget page = const Text('page'),
}) => MaterialApp(
  navigatorKey: navigator,
  theme: theme,
  builder: (_, child) => VfPresentationHost(
    key: host,
    id: 'app',
    owner: owner,
    navigatorKey: navigator,
    nativeMessengerKey: nativeMessenger,
    diagnostics: diagnostics,
    child: child!,
  ),
  home: Scaffold(body: page),
);

VfAppConfig _config() => VfAppConfig(
  appId: 'owned-presentation',
  selectedEnvironment: 'dev',
  environments: {
    'dev': VfEnvironmentConfig(
      name: 'dev',
      apiBaseUrl: Uri.parse('https://dev.example.com'),
    ),
  },
);

const _purgesAfterDetach = [
  (VfFenceParticipant.credentials, false),
  (VfFenceParticipant.store, false),
];

Matcher _failure(String code) =>
    isA<VfFailure>().having((value) => value.code, 'code', code);

final class _Accent extends ThemeExtension<_Accent> {
  const _Accent(this.name);
  final String name;

  @override
  _Accent copyWith({String? name}) => _Accent(name ?? this.name);

  @override
  _Accent lerp(covariant _Accent? other, double t) =>
      t >= 0.5 && other != null ? other : this;
}

final class _MemoryDefaults implements VfStorage {
  final values = <String, Object?>{};
  Object? failure;

  @override
  Object? read(String key) => values[key];

  @override
  void write(String key, Object? value) {
    if (failure case final error?) {
      failure = null;
      throw error;
    }
    values[key] = value;
  }

  @override
  void remove(String key) => values.remove(key);
}

final class _PresentationDiagnostics implements VfDiagnosticWriter {
  final events =
      <({String operation, String? scopeId, Map<String, Object?> data})>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) => events.add((operation: operation, scopeId: scopeId, data: data));
}

Future<List<Color>> _readPixels(
  WidgetTester tester,
  GlobalKey capture,
  List<Offset> points,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(capture),
  );
  final image = boundary.toImageSync();
  try {
    final data = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    return points.map((point) {
      final offset = (point.dy.toInt() * image.width + point.dx.toInt()) * 4;
      final rgba = data.getUint32(offset, Endian.big);
      return Color((rgba >> 8) | ((rgba & 0xff) << 24));
    }).toList();
  } finally {
    image.dispose();
  }
}
