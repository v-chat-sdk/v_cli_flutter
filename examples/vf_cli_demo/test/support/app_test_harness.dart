import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vf_cli_demo/framework/vf.dart';
import 'package:vf_cli_demo/main.dart';

/// Mounts the generated app and closes it even if an assertion fails.
Future<void> withTestApp(
  WidgetTester tester,
  Future<void> Function(VfScope scope) body, {
  Iterable<VfModule> additionalModules = const [],
  VfStarterConfig? settings,
  bool persistPreferences = false,
  Finder? ready,
}) async {
  try {
    await tester.pumpWidget(
      createApp(
        settings: settings,
        additionalModules: additionalModules,
        persistPreferences: persistPreferences,
      ),
    );
    final app = find.byType(MaterialApp);
    final startup = ready ?? app;
    for (var frame = 0; frame < 60 && startup.evaluate().isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(app, findsOneWidget, reason: 'The VF app did not finish starting.');
    if (ready != null) {
      expect(
        ready,
        findsWidgets,
        reason: 'The requested VF screen did not mount.',
      );
    }
    await body(VfScopeBinding.of(tester.element(app)));
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
}
