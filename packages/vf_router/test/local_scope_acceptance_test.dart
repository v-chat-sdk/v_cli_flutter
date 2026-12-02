// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_router/vf_router.dart';

import 'support/route_test_frames.dart';

void main() {
  testWidgets('reset retires every old scope once and mounts a usable Home', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final ids = <String, List<String>>{};
    final disposed = <String>[];
    final taps = <String>[];
    VfGoRoute page(String name, String path) =>
        VfRouteDefinition.typed<Uri, Null, void>(
          name: name,
          path: path,
          urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
          memoryCodec: (
            encode: (_) => null,
            decode: (_) => null,
            fromUrl: () => null,
          ),
          decodeResult: (_) {},
          builder: (_, scope, _, _, _) {
            final seen = ids.putIfAbsent(name, () => []);
            if (!seen.contains(scope.id)) {
              seen.add(scope.id);
              scope.own(Object(), dispose: (_) => disposed.add(scope.id));
            }
            return TextButton(
              onPressed: () => taps.add(scope.id),
              child: Text(name),
            );
          },
        );
    final router = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [page('Home', '/'), page('Detail', '/detail')],
    );
    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: router.routerConfig),
      );
      await tester.pumpAndSettle();
      final original = ids['Home']!.single;
      final result = router.push<void>(const VfRoute<void>(name: 'Detail'));
      await tester.pumpAndSettle();
      final detail = ids['Detail']!.single;
      await completeWithFrames(
        tester,
        router.resetTo(const VfRoute<void>(name: 'Home')),
      );
      await completeWithFrames(tester, result);
      await tester.pumpAndSettle();
      final current = ids['Home']!.last;
      expect({original, detail, current}, hasLength(3));
      expect(disposed, unorderedEquals([original, detail]));
      await tester.tap(find.widgetWithText(TextButton, 'Home'));
      expect(taps, [current]);
    } finally {
      await disposeRouter(tester, router, runtime);
    }
    expect(disposed, unorderedEquals([...ids['Home']!, ...ids['Detail']!]));
  });

  testWidgets('sibling widgets resolve their own provider through disposal', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    const key = VfKey<String>();
    final owners = <String, VfScope>{};
    Widget scoped(String label) => VfScopeBinding.child(
      key: ValueKey(label),
      registrations: [VfRegistration<String>.value(key, label)],
      child: Builder(
        builder: (context) {
          final scope = VfScopeBinding.of(context);
          owners[label] = scope;
          return Text(scope.find(key));
        },
      ),
    );
    Widget render({required bool left}) => MaterialApp(
      home: VfScopeBinding(
        scope: runtime.root,
        child: Row(children: [if (left) scoped('left'), scoped('right')]),
      ),
    );
    await tester.pumpWidget(render(left: true));
    final left = owners['left']!;
    final right = owners['right']!;
    expect(left.id, isNot(right.id));
    expect(find.text('left'), findsOneWidget);
    expect(find.text('right'), findsOneWidget);
    await tester.pumpWidget(render(left: false));
    await tester.pumpAndSettle();
    expect(left.isOpen, isFalse);
    expect(right.isOpen, isTrue);
    expect(owners['right'], same(right));
    expect(right.find(key), 'right');
    expect(find.text('right'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await runtime.close();
  });
}
