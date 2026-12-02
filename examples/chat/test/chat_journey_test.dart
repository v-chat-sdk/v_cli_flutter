import 'package:chat/features/chat_room/chat_room_page.dart';
import 'package:chat/main.dart' as app;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'local sends, ordered incoming bursts, unread counts and logout',
    (tester) async {
      await tester.pumpWidget(app.createApp());

      try {
        await tester.pumpAndSettle();
        expect(find.text('Team chat'), findsOneWidget);

        await tester.tap(find.text('Simulate incoming messages'));
        await tester.pumpAndSettle();
        expect(find.text('3 unread'), findsOneWidget);
        expect(find.text('1 unread'), findsOneWidget);

        await tester.tap(find.text('Studio'));
        await tester.pumpAndSettle();
        final initialController = tester
            .widget<ChatRoomPage>(find.byType(ChatRoomPage))
            .controller;
        final first = find.text('Maya shared the revised brief.');
        final last = find.text('Maya confirmed the launch checklist.');
        expect(first, findsOneWidget);
        expect(last, findsOneWidget);
        expect(
          tester.getTopLeft(first).dy,
          lessThan(tester.getTopLeft(last).dy),
        );

        final composer = find.byType(TextField);
        final send = find.widgetWithText(FilledButton, 'Send');
        await tester.enterText(composer, '   ');
        await tester.pump();
        expect(tester.widget<FilledButton>(send).onPressed, isNull);

        await tester.enterText(composer, '  This works offline.  ');
        await tester.pump();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(find.text('This works offline.'), findsOneWidget);
        expect(tester.widget<TextField>(composer).controller?.text, isEmpty);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(initialController.isDisposed, isTrue);
        expect(find.text('3 unread'), findsNothing);
        expect(find.text('1 unread'), findsOneWidget);

        await tester.tap(find.text('Field notes'));
        await tester.pumpAndSettle();
        expect(
          find.text('Maya dropped a note from the field.'),
          findsOneWidget,
        );
        expect(find.text('This works offline.'), findsNothing);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Studio'));
        await tester.pumpAndSettle();
        expect(find.text('This works offline.'), findsOneWidget);
        final reopenedController = tester
            .widget<ChatRoomPage>(find.byType(ChatRoomPage))
            .controller;
        expect(identical(initialController, reopenedController), isFalse);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Sign out'));
        await tester.pumpAndSettle();
        expect(find.text('Start demo'), findsOneWidget);
        await tester.tap(find.text('Start demo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Studio'));
        await tester.pumpAndSettle();
        expect(find.text('This works offline.'), findsNothing);
        expect(find.text('Welcome to the studio.'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );
}
