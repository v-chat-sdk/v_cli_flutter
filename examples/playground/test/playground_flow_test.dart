import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playground/main.dart';

void main() {
  testWidgets('runs a synthetic batch and filters real VF activity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(createApp());
    await tester.pumpAndSettle();
    expect(find.text('Run fixture'), findsOneWidget);
    expect(find.text('No fixture run yet'), findsOneWidget);

    await tester.tap(find.text('Run fixture'));
    await tester.pumpAndSettle();
    expect(find.text('3 accepted · 0 rejected'), findsOneWidget);

    await tester.tap(find.text('Mixed batch'));
    await tester.tap(find.text('Run fixture'));
    await tester.pumpAndSettle();
    expect(find.text('2 accepted · 1 rejected'), findsOneWidget);

    await tester.tap(find.text('Inspect activity'));
    await tester.pumpAndSettle();
    expect(find.text('Activity timeline'), findsOneWidget);
    expect(find.text('Clean batch'), findsOneWidget);
    expect(find.text('Mixed batch'), findsOneWidget);

    await tester.tap(find.text('Warnings'));
    await tester.pumpAndSettle();
    expect(find.text('Clean batch'), findsNothing);
    expect(find.text('Mixed batch'), findsOneWidget);
    expect(find.text('2 accepted · 1 rejected'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('2 accepted · 1 rejected'), findsOneWidget);
  });
}
