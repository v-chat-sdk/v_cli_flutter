import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart'
    show VfDiagnosticWriter, VfFailure, VfProviderDescriptor, VfTarget;
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart' show VfFlutterCapabilities;
import 'package:vf_router/vf_router.dart';

import 'support/route_test_frames.dart';

void main() {
  test(
    'routing projects both capability bindings and only explicit route names',
    () {
      final module = VfRouterModule.declare(
        routes: [
          VfRouteDefinition(path: '/', name: 'home', builder: _page),
          VfRouteDefinition(path: '/guest', builder: _page),
          VfRouteDefinition(path: '/detail', name: 'detail', builder: _page),
        ],
      );
      final projected = module.projectDescriptor();
      final inert = VfProviderDescriptor.fromJson(projected.toJson());
      expect(inert.providerId, 'router');
      expect(inert.targets, unorderedEquals(VfTarget.values));
      expect(inert.provides, [
        (id: 'navigation', bindingId: 'router.navigation'),
        (id: 'navigation.flutter_mount', bindingId: 'router.flutter_mount'),
      ]);
      expect(inert.routeIds, ['detail', 'home']);
      expect(module.providedCapabilities, {
        VfFlutterCapabilities.router: VfRouterModule.routerKey,
        VfFlutterCapabilities.routerMount: VfRouterModule.mountKey,
      });
      expect(VfRouterModule.routerKey, const VfKey<VfRouter>());
      expect(inert.toJson(), projected.toJson());
    },
  );

  test('routing rejects duplicate route names before activation', () {
    expect(
      () => VfRouterModule.declare(
        routes: [
          VfRouteDefinition(path: '/', name: 'detail', builder: _page),
          VfRouteDefinition(path: '/detail', name: 'detail', builder: _page),
        ],
      ).projectDescriptor(),
      throwsA(
        isA<VfFailure>().having(
          (failure) => failure.code,
          'code',
          'provider_descriptor_invalid',
        ),
      ),
    );
  });

  testWidgets(
    'the mount borrows the sole owned router and uses supplied options',
    (tester) async {
      final routes = [
        VfRouteDefinition(path: '/', name: 'home', builder: _page),
        VfRouteDefinition(path: '/detail', name: 'detail', builder: _page),
      ];
      final guarded = <String?>[];
      final diagnostics = _NavigationDiagnostics();
      final module = VfRouterModule.declare(
        routes: routes,
        initialLocation: '/detail',
        guard: (route) {
          guarded.add(route.name);
          return (action: VfGuardAction.allow, to: null);
        },
        diagnostics: diagnostics,
      );
      routes.clear();

      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [module],
        sameOwnerCapabilities: const [
          (
            trigger: VfFlutterCapabilities.routerMount,
            companion: VfFlutterCapabilities.router,
          ),
        ],
      );
      late final Future<void> eventsDone;
      try {
        expect(runtime.root.snapshot().activeResourceCount, 0);
        final mount = await completeWithFrames(
          tester,
          runtime.require(VfFlutterCapabilities.routerMount),
        );
        final router = await completeWithFrames(
          tester,
          runtime.require(VfFlutterCapabilities.router),
        );
        expect(router, isA<VfGoRouterAdapter>());
        expect(
          mount.routerConfig,
          same((router as VfGoRouterAdapter).routerConfig),
        );
        expect(
          await runtime.root.resolve(const VfKey<VfRouter>()),
          same(router),
        );
        expect(
          await runtime.root.resolve(VfRouterModule.mountKey),
          same(mount),
        );
        expect(runtime.root.snapshot().activeResourceCount, 1);
        eventsDone = router.events.drain<void>();

        await tester.pumpWidget(
          WidgetsApp.router(
            color: const Color(0xff000000),
            routerConfig: mount.routerConfig,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('detail'), findsOneWidget);
        expect(router.current?.name, 'detail');
        final go = router.go(const VfRoute(name: 'home'));
        await completeWithFrames(tester, go);
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
        expect(guarded, containsAll(['detail', 'home']));
        expect(diagnostics.operations, contains(('navigation', 'entered')));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await completeWithFrames(tester, runtime.close());
      }
      await completeWithFrames(tester, eventsDone);
      expect(runtime.root.snapshot().activeResourceCount, 0);
      expect(runtime.root.snapshot().disposals, 1);
    },
  );
}

Widget _page(BuildContext context, VfRoute route) =>
    Text(route.name ?? 'guest');

final class _NavigationDiagnostics implements VfDiagnosticWriter {
  final operations = <(String, String)>[];

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    operations.add((category, operation));
  }
}
