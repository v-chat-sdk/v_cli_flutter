import 'package:counter/features/tally/tally_page.dart';
import 'package:counter/framework/vf.dart';
import 'package:counter/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a tally tracks actions and closes when its VF route leaves', (
    tester,
  ) async {
    final events = <VfDiagnosticEvent>[];
    final defaults = VfStarterConfig.fromEnvironment();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    await tester.pumpWidget(
      createApp(
        settings: VfStarterConfig(
          environment: defaults.environment,
          role: defaults.role,
          appName: defaults.appName,
          apiUrl: defaults.apiUrl,
          webOrigin: defaults.webOrigin,
          storageNamespace: defaults.storageNamespace,
          logLevel: defaults.logLevel,
          inspectionEnabled: defaults.inspectionEnabled,
          consoleLogging: false,
          eventExportEnabled: true,
        ),
        eventSinks: [VfEventSink(events.add)],
      ),
    );
    await tester.pumpAndSettle();

    final open = find.text('Open tally');
    expect(open, findsOneWidget);
    await tester.tap(open);
    await tester.pumpAndSettle();

    final page = find.byType(TallyPage);
    final owner = tester.widget<TallyPage>(page).controller;
    final firstScope = owner.scope!;
    expect(firstScope.isOpen, isTrue);
    expect(find.text('0'), findsOneWidget);

    final increment = find.widgetWithText(FilledButton, 'Increment');
    final unchangedControl = tester.widget<FilledButton>(increment);
    await tester.tap(increment);
    await tester.pump();
    await tester.tap(increment);
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    expect(tester.widget<FilledButton>(increment), same(unchangedControl));

    await tester.tap(find.text('Decrement'));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.text('Reset tally'));
    await tester.pump();
    expect(find.text('0'), findsOneWidget);
    await tester.tap(increment);
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(firstScope.isOpen, isFalse);
    expect(owner.lifecycle, VfControllerLifecycle.disposed);
    owner.increment();
    await tester.pump();

    await tester.tap(open);
    await tester.pumpAndSettle();
    final reopened = tester.widget<TallyPage>(page).controller;
    expect(reopened, isNot(same(owner)));
    expect(reopened.scope!.isOpen, isTrue);
    expect(find.text('0'), findsOneWidget);
    expect(
      events
          .where((event) => event.category == 'counter')
          .map((event) => event.data['operationId']),
      [
        'tally.increment',
        'tally.increment',
        'tally.decrement',
        'tally.reset',
        'tally.increment',
      ],
    );
  });
}
