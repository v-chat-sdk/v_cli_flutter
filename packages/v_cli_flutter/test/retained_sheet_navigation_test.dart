import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';
import 'package:vf_contracts/vf_contracts.dart'
    show VfNavigationOutcome, VfNavigationReason, VfRouteEntryId;

import '../../vf_router/test/support/route_test_frames.dart';

void main() {
  testWidgets(
    'a page reopened over a retained sheet owns only its own results',
    (tester) async {
      final runtime = await VfRuntime.start();
      final sheetOwner = runtime.root.openChild();
      final hostKey = GlobalKey<VfPresentationHostState>();
      final target = VfPresentationHost.target(hostKey);
      final entries = <VfRouteEntryId, VfScope>{};
      final pageOutcomes = <VfNavigationOutcome<String>>[];
      final dialogOutcomes = <String?>[];
      final sheetOutcomes = <String?>[];
      final disposedPages = <String>[];
      var disposedDialogs = 0;
      var disposedSheets = 0;
      final detail = VfRouteDefinition.typed<Uri, Null, String>(
        path: '/detail',
        name: 'detail',
        urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
        memoryCodec: (
          encode: (_) => null,
          decode: (_) => null,
          fromUrl: () => null,
        ),
        decodeResult: (value) => value as String,
        builder: (context, scope, _, _, handle) {
          entries.putIfAbsent(handle.entry.id, () {
            scope.own(scope.id, dispose: disposedPages.add);
            return scope;
          });
          return Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () {
                    final presentation = VfScopedPresentation(
                      owner: scope,
                      target: target,
                    );
                    late final VfModalHandle<String> dialog;
                    dialog = presentation.dialog.open<String>(
                      (_) => AlertDialog(
                        title: const Text('Detail dialog'),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                unawaited(dialog.dismiss('dialog confirmed')),
                            child: const Text('Close detail dialog'),
                          ),
                        ],
                      ),
                      onDispose: () => disposedDialogs++,
                    );
                    unawaited(dialog.result.then(dialogOutcomes.add));
                  },
                  child: const Text('Open detail dialog'),
                ),
                TextButton(
                  onPressed: () => unawaited(handle.close(scope.id)),
                  child: const Text('Close detail page'),
                ),
              ],
            ),
          );
        },
      );
      final router = VfGoRouterAdapter(
        parent: runtime.root,
        routes: [
          VfRouteDefinition(
            path: '/',
            name: 'home',
            builder: (_, _) => const Scaffold(body: Text('Home')),
          ),
          detail,
        ],
      );
      try {
        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router.routerConfig,
            builder: (_, child) => VfPresentationHost(
              key: hostKey,
              id: 'retained-sheet',
              owner: runtime.root,
              navigatorKey: router.native.routerDelegate.navigatorKey,
              child: child!,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final presentation = VfScopedPresentation(
          owner: sheetOwner,
          target: target,
        );
        late final VfModalHandle<String> sheet;
        sheet = presentation.sheet.open<String>(
          (_) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => unawaited(
                    router
                        .pushOutcome(const VfRoute<String>(name: 'detail'))
                        .then(pageOutcomes.add),
                  ),
                  child: const Text('Open detail from sheet'),
                ),
                TextButton(
                  onPressed: () => unawaited(sheet.dismiss('sheet confirmed')),
                  child: const Text('Close sheet'),
                ),
              ],
            ),
          ),
          onDispose: () => disposedSheets++,
        );
        unawaited(sheet.result.then(sheetOutcomes.add));
        await tester.pumpAndSettle();
        final openDetail = find.text('Open detail from sheet');
        final originalSheetElement = tester.element(openDetail);

        for (var opening = 0; opening < 2; opening++) {
          await tester.tap(openDetail);
          await tester.pumpAndSettle();
          expect(router.current?.name, 'detail');
          expect(entries, hasLength(opening + 1));
          final pageId = entries.keys.last;
          final scope = entries[pageId]!;
          expect(scope.isOpen, isTrue);
          expect(pageOutcomes, hasLength(opening));
          expect(sheetOutcomes, isEmpty);

          if (opening == 0) {
            await tester.tap(find.text('Open detail dialog'));
            await tester.pumpAndSettle();
            expect(find.text('Detail dialog'), findsOneWidget);
            await tester.tap(find.text('Close detail dialog'));
            await tester.pumpAndSettle();
            expect(dialogOutcomes, ['dialog confirmed']);
            expect(disposedDialogs, 1);
            expect(scope.isOpen, isTrue);
            expect(pageOutcomes, isEmpty);
            expect(sheetOutcomes, isEmpty);
          }

          await tester.tap(find.text('Close detail page'));
          await tester.pumpAndSettle();
          expect(router.current?.name, 'home');
          expect(scope.isOpen, isFalse);
          expect(pageOutcomes, hasLength(opening + 1));
          expect(pageOutcomes.last.entryId, pageId);
          expect(pageOutcomes.last.reason, VfNavigationReason.returned);
          expect(pageOutcomes.last.value, scope.id);
          expect(tester.element(openDetail), same(originalSheetElement));
          expect(sheetOwner.isOpen, isTrue);
          expect(sheetOutcomes, isEmpty);
          expect(disposedSheets, 0);
        }

        expect(entries.values.map((scope) => scope.id).toSet(), hasLength(2));
        expect(disposedPages, entries.values.map((scope) => scope.id).toList());
        await tester.tap(find.text('Close sheet'));
        await tester.pumpAndSettle();
        expect(sheetOutcomes, ['sheet confirmed']);
        expect(disposedSheets, 1);
        expect(pageOutcomes, hasLength(2));
        expect(dialogOutcomes, ['dialog confirmed']);
        expect(find.text('Home'), findsOneWidget);
      } finally {
        await disposeRouter(tester, router, runtime);
      }
    },
  );
}
