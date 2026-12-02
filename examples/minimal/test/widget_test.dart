import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:minimal/framework/vf.dart';
import 'package:minimal/main.dart';

void main() {
  testWidgets('a pause counts only after confirmation and resets on remount', (
    tester,
  ) async {
    await tester.pumpWidget(createApp());
    await tester.pumpAndSettle();

    final openPause = find.text('Take a pause');
    expect(find.text('Ready to pause'), findsOneWidget);
    final root = VfScopeBinding.of(tester.element(openPause));
    final config = root.find(const VfKey<VfValidatedConfig>());
    final diagnostics = root.find(const VfKey<VfDiagnostics>());
    expect(config.appConfig.selectedEnvironment, 'dev');
    expect(diagnostics.isEnabled, isTrue);
    final before = await diagnostics.snapshot();

    await tester.tap(openPause);
    await tester.pumpAndSettle();

    expect(find.text('Look away and take one slow breath.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Ready to pause'), findsOneWidget);

    await tester.tap(openPause);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark complete'));
    await tester.pumpAndSettle();
    expect(find.text('Pause complete'), findsOneWidget);
    expect(openPause, findsNothing);
    final page = await diagnostics.readEvents(
      sessionId: diagnostics.identity.sessionId,
      after: before.sequence,
    );
    expect(
      page.events.where(
        (event) =>
            event.category == 'app.pause' &&
            event.operation == 'log' &&
            event.severity == 'info' &&
            event.data['operationId'] == 'pause.complete' &&
            event.data['outcome'] == 'ok',
      ),
      hasLength(1),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(root.isOpen, isFalse);
    await tester.pumpWidget(createApp());
    await tester.pumpAndSettle();
    expect(find.text('Ready to pause'), findsOneWidget);
    expect(openPause, findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
