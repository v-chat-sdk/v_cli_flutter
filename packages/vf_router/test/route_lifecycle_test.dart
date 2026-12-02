// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/vf_flutter.dart' show VfScopeBinding;
import 'package:vf_router/vf_router.dart';

import 'support/route_test_frames.dart';

void main() {
  testWidgets(
    'same-URI scopes survive cover and close after native pop detaches',
    (tester) async {
      final runtime = await VfRuntime.start();
      final scopes = <VfScope>[];
      final closed = <String>[];
      final adapter = VfGoRouterAdapter(
        parent: runtime.root,
        routes: [
          VfRouteDefinition(
            path: '/',
            name: 'home',
            builder: (_, _) => const Text('Home'),
          ),
          VfGoRoute(
            path: '/details',
            name: 'details',
            builder: (context, route) {
              final scope = VfScopeBinding.of(context);
              if (!scopes.contains(scope)) {
                scopes.add(scope);
                scope.own(Object(), dispose: (_) => closed.add(scope.id));
              }
              return Text('Detail ${scopes.indexOf(scope)}');
            },
          ),
        ],
      );
      final events = <VfNavigationEvent>[];
      final subscription = adapter.events.listen(events.add);
      await tester.pumpWidget(
        CupertinoApp.router(routerConfig: adapter.native),
      );
      const details = VfRoute(name: 'details');
      final first = adapter.push<String>(details);
      await tester.pumpAndSettle();
      final second = adapter.push<String>(details);
      await tester.pumpAndSettle();
      expect(scopes, hasLength(2));
      expect(scopes.every((scope) => scope.isOpen), isTrue);
      final entered = events
          .where(
            (event) =>
                event.phase == VfNavigationPhase.entered &&
                event.route.name == 'details',
          )
          .toList();
      expect(entered.map((event) => event.instanceId).toSet(), hasLength(2));

      final navigator = Navigator.of(tester.element(find.text('Detail 1')));
      final gesture = await tester.startGesture(const Offset(1, 300));
      await gesture.moveBy(const Offset(48, 0));
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(navigator.userGestureInProgress, isTrue);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(scopes.last.cancellation.isCancelled, isFalse);
      expect(scopes.last.isOpen, isTrue);
      expect(
        events.where((event) => event.phase == VfNavigationPhase.removed),
        isEmpty,
      );

      navigator.pop('native-result');
      await tester.pump();
      expect(await completeWithFrames(tester, second), 'native-result');
      expect(scopes.last.cancellation.isCancelled, isTrue);
      expect(scopes.last.isOpen, isFalse);
      expect(closed, isEmpty);
      expect(
        events
            .where((event) => event.phase == VfNavigationPhase.removed)
            .single
            .result,
        'native-result',
      );

      await tester.pumpAndSettle();
      expect(scopes.first.isOpen, isTrue);
      expect(scopes.last.isOpen, isFalse);
      expect(closed, [scopes.last.id]);
      final go = adapter.go(const VfRoute(name: 'home'));
      await tester.pumpAndSettle();
      await completeWithFrames(tester, go);
      expect(await completeWithFrames(tester, first), isNull);
      expect(closed, [scopes.last.id, scopes.first.id]);

      final third = adapter.push<Object?>(details);
      await tester.pumpAndSettle();
      final back = await tester.startGesture(const Offset(1, 300));
      await back.moveBy(const Offset(48, 0));
      await back.moveBy(const Offset(620, 0));
      await tester.pump();
      await back.up();
      await tester.pumpAndSettle();
      expect(await completeWithFrames(tester, third), isNull);
      expect(scopes, hasLength(3));
      expect(scopes.last.isOpen, isFalse);
      expect(closed.toSet(), scopes.map((scope) => scope.id).toSet());
      expect(closed, hasLength(3));

      await completeWithFrames(tester, subscription.cancel());
      await disposeRouter(tester, adapter, runtime);
    },
  );
}
