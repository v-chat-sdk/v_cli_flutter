import 'package:flutter_test/flutter_test.dart';
import 'package:light_app/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('reviews the selected items and preserves the editable pack', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 780);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    try {
      await tester.pumpWidget(createApp());
      await tester.pumpAndSettle();

      expect(find.text('0 of 3 packed'), findsOneWidget);
      await tester.tap(find.text('Water bottle'));
      await tester.tap(find.text('Rain layer'));
      await tester.pump();
      expect(find.text('2 of 3 packed'), findsOneWidget);

      await tester.tap(find.text('Review pack'));
      await tester.pumpAndSettle();
      expect(find.text('Packed'), findsOneWidget);
      expect(find.text('Still to pack'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('packed-items')),
          matching: find.text('Water bottle'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('remaining-items')),
          matching: find.text('Trail snack'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Back to checklist'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 3 packed'), findsOneWidget);
      await tester.tap(find.text('Water bottle'));
      await tester.pump();
      expect(find.text('1 of 3 packed'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });
}
