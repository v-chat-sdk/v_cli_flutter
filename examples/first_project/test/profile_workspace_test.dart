import 'package:first_project/main.dart';
import 'package:first_project/framework/vf.dart';
import 'package:first_project/features/startup/splash_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/memory_demo_storage.dart';

void main() {
  testWidgets('creates, uses and edits a profile across three workspace tabs', (
    tester,
  ) async {
    final storage = MemoryDemoStorage();
    await _openLogin(tester, storage);
    await _tap(tester, 'Create a demo profile');

    await _tap(tester, 'Create profile');
    expect(find.text('Enter your name.'), findsOneWidget);
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Enter your city.'), findsOneWidget);

    await _enterProfile(tester);
    storage.failNextWrite = true;
    await _submit(tester, 'Create profile');
    expect(find.text('Could not save the profile. Try again.'), findsOneWidget);
    await _submit(tester, 'Create profile');
    expect(find.text('Welcome, Taylor Reed'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    await _tap(tester, 'Add a check-in');
    expect(find.text('1'), findsOneWidget);

    await _tap(tester, 'Chats');
    expect(find.text('Sample conversations'), findsOneWidget);
    await _tap(tester, 'Maya');
    expect(find.text('Welcome to the demo workspace!'), findsOneWidget);
    await _tap(tester, 'Home');
    expect(find.text('1'), findsOneWidget);

    await _tap(tester, 'Settings');
    expect(find.text('taylor@example.test'), findsOneWidget);
    expect(find.text('Cairo'), findsOneWidget);
    await _tap(tester, 'Dark appearance');
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await _tap(tester, 'Edit demo profile');
    expect(find.text('Taylor Reed'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(2), 'Port Said');
    await _submit(tester, 'Open workspace');
    expect(find.text('Port Said'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _openLogin(tester, storage);
    expect(find.text('Port Said'), findsOneWidget);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await _submit(tester, 'Open workspace');
    await _tap(tester, 'Settings');
    expect(find.text('Port Said'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

Future<void> _openLogin(WidgetTester tester, MemoryDemoStorage storage) async {
  await tester.pumpWidget(createApp(additionalModules: [storage.module()]));
  for (
    var frame = 0;
    frame < 20 && find.text('Opening your workspace').evaluate().isEmpty;
    frame++
  ) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(find.text('Opening your workspace'), findsOneWidget);
  final splash = tester.element(find.byType(SplashPage));
  expect(
    VfRouteVisibility.of(splash).value,
    isTrue,
    reason: 'Splash route should be visible',
  );
  final login = find.text('Open workspace');
  for (var frame = 0; frame < 40 && login.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(login, findsOneWidget);
  await tester.pumpAndSettle();
}

Future<void> _enterProfile(WidgetTester tester) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), 'Taylor Reed');
  await tester.enterText(fields.at(1), 'taylor@example.test');
  await tester.enterText(fields.at(2), 'Cairo');
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pump();
  expect(find.text('Saving profile…'), findsOneWidget);
  final saving = find.text('Saving profile…');
  for (var frame = 0; frame < 20 && saving.evaluate().isNotEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(saving, findsNothing);
  await tester.pumpAndSettle();
}
