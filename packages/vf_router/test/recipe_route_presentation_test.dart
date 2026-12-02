// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart'
    show CustomTransitionPage, NoTransitionPage;
import 'package:vf_contracts/vf_contracts.dart' show VfFailure;
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_router/vf_router.dart';

import 'support/route_test_frames.dart';

typedef _Entry = ({VfScope scope, VfRouteHandle<String> handle});

VfRouteDefinition _route(
  String name,
  String path,
  Map<String, _Entry> entries,
) => VfRouteDefinition.typed<Uri, Object?, String>(
  path: path,
  name: name,
  urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
  memoryCodec: (
    encode: (value) => value,
    decode: (value) => value,
    fromUrl: () => null,
  ),
  decodeResult: (value) => value as String,
  builder: (context, scope, uri, memory, handle) {
    entries[name] = (scope: scope, handle: handle);
    return Text(name);
  },
);

void main() {
  test('validates presented parents before activation', () {
    final entries = <String, _Entry>{};
    final parent = _route('parent', '/account', entries);
    for (final invalid in [
      _route(
        'child',
        '/account/item',
        entries,
      ).withPresentation(parentName: 'missing'),
      _route(
        'child',
        '/accounting/item',
        entries,
      ).withPresentation(parentName: 'parent'),
      _route(
        'child',
        '/account',
        entries,
      ).withPresentation(parentName: 'parent'),
      _route(
        'child',
        '/account/item',
        entries,
      ).withPresentation(parentName: 'child'),
    ]) {
      expect(
        () => VfRouterModule.declare(routes: [parent, invalid]),
        throwsA(isA<VfFailure>()),
      );
    }
    final malformed = _route('bad', '/account//bad', entries);
    expect(
      () => VfRouterModule.declare(
        routes: [
          malformed,
          _route(
            'item',
            '/account//bad/item',
            entries,
          ).withPresentation(parentName: 'bad'),
        ],
      ),
      throwsA(isA<VfFailure>()),
    );
    expect(
      () => VfRouterModule.declare(
        routes: [
          _route('a', '/a', entries).withPresentation(parentName: 'b'),
          _route('b', '/a/b', entries).withPresentation(parentName: 'a'),
        ],
      ),
      throwsA(isA<VfFailure>()),
    );
    expect(
      () => VfRouterModule.declare(
        routes: [
          _route('root', '/', entries),
          _route(
            'level1',
            '/account',
            entries,
          ).withPresentation(parentName: 'root'),
          _route(
            'level2',
            '/account/item',
            entries,
          ).withPresentation(parentName: 'level1'),
        ],
      ),
      returnsNormally,
    );
    expect(
      () => VfRouterModule.declare(
        routes: [
          parent,
          _route(
            'child',
            '/account/item/',
            entries,
          ).withPresentation(parentName: 'parent'),
        ],
      ),
      throwsA(isA<VfFailure>()),
    );
  });

  for (final transition in VfRouteTransition.values) {
    testWidgets('uses the requested $transition page', (tester) async {
      final entries = <String, _Entry>{};
      final definition = _route(
        'home',
        '/',
        entries,
      ).withPresentation(transition: transition);
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          VfRouterModule.declare(routes: [definition]),
        ],
      );
      try {
        final mount = await completeWithFrames(
          tester,
          runtime.require(VfFlutterCapabilities.routerMount),
        );
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: mount.routerConfig),
        );
        await tester.pumpAndSettle();
        final pages = tester
            .widgetList<Navigator>(find.byType(Navigator))
            .expand((navigator) => navigator.pages)
            .toList();
        expect(pages, hasLength(1));
        switch (transition) {
          case VfRouteTransition.platform:
            expect(pages.single, isA<MaterialPage<Object?>>());
          case VfRouteTransition.fade:
            expect(pages.single, isA<CustomTransitionPage<Object?>>());
          case VfRouteTransition.none:
            expect(pages.single, isA<NoTransitionPage<Object?>>());
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await completeWithFrames(tester, runtime.close());
      }
    });
  }

  testWidgets(
    'official module admits and owns the real chain on deep link and typed push',
    (tester) async {
      final entries = <String, _Entry>{};
      final guarded = <VfRoute>[];
      var denyParent = false;
      final parent = _route('parent', '/account/:id', entries);
      final child = _route('child', '/account/:id/item/:item', entries)
          .withPresentation(
            parentName: 'parent',
            transition: VfRouteTransition.fade,
          );
      expect(child.path, '/account/:id/item/:item');
      expect(child.name, 'child');
      expect(parent.transition, VfRouteTransition.platform);
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          VfRouterModule.declare(
            routes: [parent, child],
            initialLocation: '/account/amy/item/42',
            guard: (route) {
              guarded.add(route);
              return (
                action: denyParent && route.name == 'parent'
                    ? VfGuardAction.deny
                    : VfGuardAction.allow,
                to: null,
              );
            },
          ),
        ],
      );
      try {
        final mount = await completeWithFrames(
          tester,
          runtime.require(VfFlutterCapabilities.routerMount),
        );
        final router = await completeWithFrames(
          tester,
          runtime.require(VfFlutterCapabilities.router),
        );
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: mount.routerConfig),
        );
        await tester.pumpAndSettle();
        expect(find.text('child'), findsOneWidget);
        expect(
          guarded.map((route) => route.name),
          containsAllInOrder(['parent', 'child']),
        );
        expect(guarded.first.pathParameters, {'id': 'amy'});
        expect(guarded.last.pathParameters, {'id': 'amy', 'item': '42'});
        final parentEntry = entries['parent']!;
        final childEntry = entries['child']!;
        expect(childEntry.scope.parent, same(parentEntry.scope));
        expect(childEntry.handle.entry.parentId, parentEntry.handle.entry.id);
        await completeWithFrames(tester, childEntry.handle.close());
        await tester.pumpAndSettle();
        denyParent = true;
        final denied = router.pushTyped<String>(
          VfRoute<String>(uri: Uri.parse('/account/amy/item/99')),
        );
        expect(await completeWithFrames(tester, denied), isNull);
        expect(entries['child'], same(childEntry));
        denyParent = false;
        final push = router.pushTyped<String>(
          VfRoute<String>(uri: Uri.parse('/account/amy/item/43')),
        );
        await tester.pumpAndSettle();
        expect(entries['child']!.scope.parent, same(parentEntry.scope));
        expect(
          entries['child']!.handle.entry.parentId,
          parentEntry.handle.entry.id,
        );
        await completeWithFrames(
          tester,
          entries['child']!.handle.close('done'),
        );
        expect(await completeWithFrames(tester, push), 'done');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await completeWithFrames(tester, runtime.close());
      }
    },
  );
}
