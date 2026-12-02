import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vf_cli_demo/features/products/products_route.dart';
import 'package:vf_cli_demo/framework/vf.dart';

import 'support/app_test_harness.dart';

void main() {
  testWidgets(
    'opens the generated Products route and filters its sample data',
    (tester) async {
      await withTestApp(tester, (scope) async {
        expect(find.text('Open Products'), findsOneWidget);
        final router = await scope.findAsync(VfRouterModule.routerKey);

        await tester.tap(find.text('Open Products'));
        await tester.pumpAndSettle();
        expect(router.current?.uri?.path, ProductsRoute.routePath);
        expect(find.text('Alpha'), findsOneWidget);
        expect(find.text('Beta'), findsOneWidget);
        expect(find.text('Gamma'), findsOneWidget);

        final searchField = find.byType(TextField);
        await tester.enterText(searchField, 'bet');
        await tester.pumpAndSettle();
        expect(find.text('Beta'), findsOneWidget);
        expect(find.text('Alpha'), findsNothing);

        await tester.enterText(searchField, 'missing');
        await tester.pumpAndSettle();
        expect(find.text('No items found.'), findsOneWidget);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(router.current?.uri?.path, '/');
        expect(find.text('Open Products'), findsOneWidget);
      }, ready: find.byType(Scaffold));
    },
  );
}
