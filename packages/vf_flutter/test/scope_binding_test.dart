import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/navigation_adapter.dart' as navigation;
import 'package:vf_flutter/vf_flutter.dart';

void main() {
  testWidgets(
    'native navigation can resolve an explicit nested feature scope',
    (tester) async {
      const service = VfKey<String>();
      final runtime = await VfRuntime.start(
        registrations: [const VfRegistration.value(service, 'root')],
      );
      addTearDown(runtime.close);
      final navigator = GlobalKey<NavigatorState>();
      final found = <String, VfScope>{};

      await tester.pumpWidget(
        VfApp.runtime(
          runtime: runtime,
          builder: (_) => WidgetsApp(
            color: const Color(0xff000000),
            pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, _, _) => builder(context),
            ),
            navigatorKey: navigator,
            home: Builder(
              builder: (context) {
                found['home'] = VfScopeBinding.of(context);
                return const Text('Home');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(found['home'], same(runtime.root));
      var disposed = 0;
      navigator.currentState!.push<void>(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => VfScopeBinding.child(
            registrations: [
              const VfRegistration.value(
                service,
                'feature',
                overrideInherited: true,
              ),
            ],
            child: Builder(
              builder: (context) {
                final scope = VfScopeBinding.of(context);
                found['route'] = scope;
                if (scope.snapshot().activeResourceCount == 0) {
                  scope.own(Object(), dispose: (_) => disposed++);
                }
                return const Text('Feature');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final route = found['route']!;
      expect(route.parent, same(runtime.root));
      expect(await route.resolve(service), 'feature');
      expect(await runtime.root.resolve(service), 'root');
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(route.isOpen, isFalse);
      expect(disposed, 1);
      expect(runtime.root.isOpen, isTrue);
    },
  );

  testWidgets(
    'route instance owners stay independent of borrowed widget lifetimes',
    (tester) async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final first = navigation.VfRouteScopeBinding(
        instanceId: 'route-1',
        parent: runtime.root,
      );
      final second = navigation.VfRouteScopeBinding(
        instanceId: 'route-2',
        parent: runtime.root,
      );
      expect(first.instanceId, isNot(second.instanceId));
      final seen = <VfScope>[];
      final disposed = <String>[];
      first.scope.own(Object(), dispose: (_) => disposed.add('first'));
      second.scope.own(Object(), dispose: (_) => disposed.add('second'));
      Widget probe() => Builder(
        builder: (context) {
          seen.add(VfScopeBinding.of(context));
          return const SizedBox();
        },
      );

      await tester.pumpWidget(
        Row(
          textDirection: TextDirection.ltr,
          children: [first.bind(probe()), second.bind(probe())],
        ),
      );
      expect(seen, [first.scope, second.scope]);
      await tester.pumpWidget(second.bind(probe()));
      expect(first.scope.isOpen, isTrue);
      expect(disposed, isEmpty);

      await first.close();
      expect(first.scope.isOpen, isFalse);
      expect(second.scope.isOpen, isTrue);
      await tester.pumpWidget(const SizedBox());
      await second.close();
      expect(disposed, ['first', 'second']);
    },
  );
}
