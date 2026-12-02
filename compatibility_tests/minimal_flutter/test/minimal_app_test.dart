import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/navigation_adapter.dart' as navigation;
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_testing/vf_testing.dart';

import 'package:minimal_flutter/main.dart';

void main() {
  testWidgets(
    'engine-free VfApp bootstraps, isolates inherited feature scopes, and disposes on native Navigator pop and unmount',
    (tester) async {
      VfFlutterBootstrap? bootstrap;
      VfScope? rootScope;
      VfScope? featureScope;
      var featureDisposals = 0;

      await tester.pumpWidget(
        MinimalVfApp(
          start: () async {
            bootstrap = await startMinimalBootstrap();
            return bootstrap!;
          },
          onRootScopeBound: (scope) => rootScope = scope,
          onFeatureScopeBound: (scope) => featureScope = scope,
          onFeatureResourceDisposed: () => featureDisposals++,
        ),
      );
      await tester.pumpAndSettle();

      expect(bootstrap, isNotNull);
      expect(rootScope, same(bootstrap!.runtime.root));
      assertScopeOpen(rootScope!);
      expect(bootstrap!.config.appConfig.appId, 'dev.example.minimal_flutter');
      expect(bootstrap!.diagnostics.isEnabled, isTrue);
      expect(
        await rootScope!.resolve(const VfKey<VfValidatedConfig>()),
        same(bootstrap!.config),
      );
      expect(
        await rootScope!.resolve(const VfKey<VfLogger>()),
        same(bootstrap!.logger),
      );
      expect(find.text('Banner: Root Scope Banner'), findsOneWidget);
      expect(find.text('Env: dev'), findsOneWidget);

      await tester.tap(find.byKey(const Key('open_feature_button')));
      await tester.pumpAndSettle();

      expect(featureScope, isNotNull);
      expect(featureScope!.parent, same(rootScope));
      assertScopeOpen(featureScope!);
      assertScopeActiveResources(featureScope!, expected: 1);
      expect(find.text('Feature Banner: Feature Scope Banner'), findsOneWidget);
      expect(find.text('Feature Tag: feature-detail'), findsOneWidget);
      expect(
        await featureScope!.resolve(minimalBannerKey),
        'Feature Scope Banner',
      );
      expect(await rootScope!.resolve(minimalBannerKey), 'Root Scope Banner');

      await tester.tap(find.byKey(const Key('close_feature_button')));
      await tester.pumpAndSettle();

      expect(find.text('Banner: Root Scope Banner'), findsOneWidget);
      expect(featureDisposals, 1);
      assertScopeClean(featureScope!);
      assertScopeDisposals(featureScope!, expected: 1);
      await assertScopeRejectsAfterClose(featureScope!, minimalBannerKey);
      assertScopeOpen(rootScope!);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      assertScopeClean(rootScope!);
    },
  );

  testWidgets(
    'custom route scope binding operates under engine-free VfApp without vf_router',
    (tester) async {
      VfFlutterBootstrap? bootstrap;
      navigation.VfRouteScopeBinding? firstRoute;
      navigation.VfRouteScopeBinding? secondRoute;
      final disposed = <String>[];
      var showFirst = true;
      late StateSetter updateRoutes;

      await tester.pumpWidget(
        VfApp(
          start: () async {
            bootstrap = await startMinimalBootstrap();
            return bootstrap!;
          },
          builder: (context) {
            final root = VfScopeBinding.of(context);
            firstRoute ??=
                navigation.VfRouteScopeBinding(
                    instanceId: 'custom-route-1',
                    parent: root,
                    registrations: const [
                      VfRegistration<String>.value(
                        minimalBannerKey,
                        'Custom Route 1',
                        overrideInherited: true,
                      ),
                    ],
                  )
                  ..scope.own(
                    Object(),
                    dispose: (_) => disposed.add('custom-route-1'),
                  );
            secondRoute ??=
                navigation.VfRouteScopeBinding(
                    instanceId: 'custom-route-2',
                    parent: root,
                    registrations: const [
                      VfRegistration<String>.value(
                        minimalBannerKey,
                        'Custom Route 2',
                        overrideInherited: true,
                      ),
                    ],
                  )
                  ..scope.own(
                    Object(),
                    dispose: (_) => disposed.add('custom-route-2'),
                  );
            return Directionality(
              textDirection: TextDirection.ltr,
              child: StatefulBuilder(
                builder: (context, setState) {
                  updateRoutes = setState;
                  final active = showFirst ? firstRoute! : secondRoute!;
                  return active.bind(
                    Builder(
                      builder: (context) {
                        final scope = VfScopeBinding.of(context);
                        return FutureBuilder<String>(
                          future: scope.resolve(minimalBannerKey),
                          builder: (_, snapshot) => Text(snapshot.data ?? ''),
                        );
                      },
                    ),
                  );
                },
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Custom Route 1'), findsOneWidget);
      assertScopeOpen(firstRoute!.scope);
      assertScopeOpen(secondRoute!.scope);

      updateRoutes(() => showFirst = false);
      await tester.pumpAndSettle();

      expect(find.text('Custom Route 2'), findsOneWidget);
      assertScopeOpen(firstRoute!.scope);
      expect(disposed, isEmpty);

      await firstRoute!.close();
      assertScopeClean(firstRoute!.scope);
      assertScopeOpen(secondRoute!.scope);
      expect(disposed, ['custom-route-1']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      assertScopeClean(secondRoute!.scope);
      assertScopeClean(bootstrap!.runtime.root);
      expect(disposed, ['custom-route-1', 'custom-route-2']);
    },
  );
}
