// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

import '../../vf_router/test/support/route_test_frames.dart';

void main() {
  testWidgets('reopening during exit keeps the new controller independent', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    const key = VfKey<_RouteController>();
    const detail = VfRoute<void>(name: 'detail');
    final controllers = <_RouteController>[];
    final scopes = <VfScope>[];
    final route = VfRouteDefinition.typed<Uri, Null, void>(
      path: '/detail',
      name: 'detail',
      urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
      memoryCodec: (
        encode: (_) => null,
        decode: (_) => null,
        fromUrl: () => null,
      ),
      decodeResult: (_) {},
      registrations: (_, _) => [
        VfController.registration<_RouteController>(key, (resolution) {
          scopes.add(resolution.scope);
          final controller = _RouteController();
          controllers.add(controller);
          return controller;
        }, bindingId: 'reentry.controller'),
      ],
      builder: (context, scope, _, _, _) => VfWatch.owned(
        scope: scope,
        controllerKey: key,
        visibility: VfRouteVisibility.of(context),
        loading: (_) => const SizedBox.shrink(),
        error: (_, error) => ErrorWidget(error),
        builder: (_, controller) => VfWatch(
          builder: (_) => TextButton(
            onPressed: controller.increment,
            child: Text('Counter ${controller.count.value}'),
          ),
        ),
      ),
    );
    final router = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [
        VfRouteDefinition(
          path: '/',
          name: 'home',
          builder: (_, _) => const Text('Home'),
        ),
        route.withPresentation(transition: VfRouteTransition.fade),
      ],
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: router.routerConfig),
      );
      await tester.pumpAndSettle();
      final first = router.pushOutcome(detail);
      await tester.pumpAndSettle();
      final old = controllers.single;
      await tester.tap(find.text('Counter 0'));
      await tester.pump();
      expect(find.text('Counter 1'), findsOneWidget);

      final pop = router.pop<void>();
      await tester.pump(const Duration(milliseconds: 16));
      expect(old.disposals, 0);
      final second = router.pushOutcome(detail);
      await tester.pumpAndSettle();
      expect(await completeWithFrames(tester, pop), isTrue);
      final oldResult = await completeWithFrames(tester, first);
      final current = controllers.last;
      expect(controllers, hasLength(2));
      expect(current, isNot(same(old)));
      expect(scopes.last.id, isNot(scopes.first.id));
      expect(old.disposals, 1);
      expect(current.disposals, 0);
      expect(current.isActive, isTrue);
      expect(find.text('Counter 0'), findsOneWidget);
      await tester.tap(find.text('Counter 0'));
      await tester.pump();
      expect(find.text('Counter 1'), findsOneWidget);
      final popSecond = router.pop<void>();
      await tester.pumpAndSettle();
      expect(await completeWithFrames(tester, popSecond), isTrue);
      expect(
        (await completeWithFrames(tester, second)).entryId,
        isNot(oldResult.entryId),
      );
      expect(current.disposals, 1);
      expect(old.disposals, 1);
    } finally {
      await disposeRouter(tester, router, runtime);
    }
  });

  testWidgets('focused route retires once while keyboard insets change', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    const key = VfKey<_RouteController>();
    const edit = VfRoute<void>(name: 'edit');
    final controllers = <_RouteController>[];
    final scopes = <VfScope>[];
    final observedInsets = <String, List<double>>{};
    final pixelRatio = tester.view.devicePixelRatio;
    final editRoute = VfRouteDefinition.typed<Uri, Null, void>(
      path: '/edit',
      name: 'edit',
      urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
      memoryCodec: (
        encode: (_) => null,
        decode: (_) => null,
        fromUrl: () => null,
      ),
      decodeResult: (_) {},
      registrations: (_, _) => [
        VfController.registration<_RouteController>(key, (resolution) {
          scopes.add(resolution.scope);
          final controller = _RouteController();
          controllers.add(controller);
          return controller;
        }, bindingId: 'edit.controller'),
      ],
      builder: (context, scope, _, _, _) => Builder(
        builder: (context) {
          final inset = MediaQuery.viewInsetsOf(context).bottom;
          (observedInsets[scope.id] ??= []).add(inset);
          return Scaffold(
            appBar: AppBar(title: const Text('Edit')),
            body: VfWatch.owned(
              scope: scope,
              controllerKey: key,
              visibility: VfRouteVisibility.of(context),
              loading: (_) => const SizedBox.shrink(),
              error: (_, error) => ErrorWidget(error),
              builder: (_, _) => const TextField(autofocus: true),
            ),
          );
        },
      ),
    );
    final router = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [
        VfRouteDefinition(
          path: '/',
          name: 'home',
          builder: (_, _) => const Text('Home'),
        ),
        editRoute.withPresentation(transition: VfRouteTransition.fade),
      ],
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: router.routerConfig),
      );
      await tester.pumpAndSettle();
      for (var opening = 0; opening < 2; opening++) {
        final result = router.pushOutcome(edit);
        await tester.pumpAndSettle();
        expect(controllers, hasLength(opening + 1));
        final owner = scopes.last;
        final controller = controllers.last;
        final field = tester.widget<EditableText>(find.byType(EditableText));
        expect(field.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(controller.isActive, isTrue);

        tester.view.viewInsets = FakeViewPadding(bottom: 300 * pixelRatio);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(BackButton));
        await tester.pump();
        expect(owner.cancellation.isCancelled, isTrue);
        expect(controller.disposals, 0);

        tester.view.viewInsets = FakeViewPadding(bottom: 140 * pixelRatio);
        await tester.pump(const Duration(milliseconds: 16));
        tester.view.resetViewInsets();
        await tester.pump(const Duration(milliseconds: 16));
        expect(observedInsets[owner.id], containsAllInOrder([300, 140, 0]));
        expect(controllers, hasLength(opening + 1));
        expect(controller.disposals, 0);

        await tester.pumpAndSettle();
        await completeWithFrames(tester, result);
        expect(controller.disposals, 1);
        expect(find.text('Home'), findsOneWidget);
      }
      expect(scopes.map((scope) => scope.id).toSet(), hasLength(2));
      expect(identical(controllers.first, controllers.last), isFalse);
      expect(controllers.map((controller) => controller.disposals), [1, 1]);
    } finally {
      tester.view.resetViewInsets();
      await disposeRouter(tester, router, runtime);
    }
  });
}

final class _RouteController extends VfController {
  _RouteController() {
    count = ownSignal(0.obs);
  }

  late final FlutterSignal<int> count;
  int disposals = 0;

  void increment() => updateIfActive(count, (value) => value + 1);

  @override
  void onDispose() => disposals++;
}
