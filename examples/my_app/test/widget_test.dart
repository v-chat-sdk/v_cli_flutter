import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app_test_harness.dart';

void main() {
  testWidgets('Starts the generated app', (tester) async {
    await withTestApp(tester, (scope) async {
      expect(scope.isOpen, isTrue);
      expect(find.byType(MaterialApp), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
    }, ready: find.byIcon(Icons.add));
  });
}
