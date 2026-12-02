import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:vf_cli_demo/features/products/products_controller.dart';
import 'package:vf_cli_demo/features/products/products_page.dart';

void main() {
  testWidgets('renders results, retries failures and refreshes an empty list', (
    tester,
  ) async {
    final initial = Completer<List<String>>();
    final retried = Completer<List<String>>();
    final search = Completer<List<String>>();
    final requests = [initial, retried, search].iterator;
    final controller = ProductsController(
      loader: (_, _) => requests.moveNext()
          ? requests.current.future
          : Future.value(['Refreshed']),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(
      MaterialApp(home: ProductsPage(controller: controller)),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    initial.completeError(StateError('Load failed.'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load items.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    retried.complete(['Beta']);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Beta'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump();
    expect(find.widgetWithText(ListTile, 'Beta'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    search.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('No items found.'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.widgetWithText(ListTile, 'Refreshed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
