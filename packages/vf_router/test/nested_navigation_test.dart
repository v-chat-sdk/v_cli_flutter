import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart' show VfFailure, VfOwnership;
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_router/vf_router.dart';

import 'support/route_test_frames.dart';

typedef _MountedEntry = ({
  VfRouteHandle<String> handle,
  VfScope scope,
  ValueListenable<bool> visibility,
});

const _home = VfRoute(name: 'home');
const _account = VfKey<String>(qualifier: 'account');

VfGoRoute _publicHome() => VfGoRoute(
  path: '/',
  name: 'home',
  builder: (_, _) => const Text('Public home'),
);

VfGoRoute _track(
  String name,
  String path, {
  List<String>? bindings,
  List<String>? releases,
  Map<String, _MountedEntry>? entries,
  VfRegistration<Object>? extraRegistration,
}) => VfRouteDefinition.typed<Uri, Object?, String>(
  path: path,
  name: name,
  urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
  memoryCodec: (
    encode: (memo) => memo,
    decode: (memo) => memo,
    fromUrl: () => null,
  ),
  decodeResult: (value) => value as String,
  registrations: (uri, _) {
    bindings?.add(name);
    return [
      VfRegistration<String>.value(
        name == 'account' ? _account : VfKey<String>(qualifier: name),
        uri.path,
        ownership: VfOwnership.scope,
        dispose: (_) {
          releases?.add(name);
        },
      ),
      ?extraRegistration,
    ];
  },
  builder: (context, scope, uri, memory, handle) {
    entries?[name] = (
      handle: handle,
      scope: scope,
      visibility: VfRouteVisibility.of(context),
    );
    return Text('$name ${uri.path}');
  },
);

void main() {
  testWidgets(
    'authorizes the full cold chain before binding and keeps the exact parent',
    (tester) async {
      final runtime = await VfRuntime.start();
      final bindings = <String>[];
      final releases = <String>[];
      final entries = <String, _MountedEntry>{};
      final gate = Completer<VfGuardDecision>();
      final requests = <VfGuardRequest>[];
      final parent = _track(
        'account',
        '/accounts/:accountId',
        bindings: bindings,
        releases: releases,
        entries: entries,
      );
      final child = _track(
        'item',
        'items/:itemId',
        bindings: bindings,
        releases: releases,
        entries: entries,
      );
      final adapter = VfGoRouterAdapter(
        parent: runtime.root,
        routes: [_publicHome(), parent],
        children: {
          parent: [child],
        },
        initialLocation: '/accounts/amy/items/42?tag=x&tag=y',
        fallback: const Text('Checking access'),
        admissionGuard: (request) {
          requests.add(request);
          return requests.length == 1
              ? gate.future
              : const VfGuardDecision.allow();
        },
      );

      try {
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: adapter.routerConfig),
        );
        await tester.pump();
        final request = requests.single;
        expect(request.navigatorId, 'root');
        expect(request.chain.map((route) => route.name), ['account', 'item']);
        final account = request.chain.first;
        expect(account.uri, Uri.parse('/accounts/amy'));
        expect(account.pathParameters, {'accountId': 'amy'});
        final item = request.chain.last;
        expect(item.pathParameters, {'accountId': 'amy', 'itemId': '42'});
        expect(item.queryParametersAll['tag'], ['x', 'y']);
        expect(bindings, isEmpty);
        expect(entries, isEmpty);
        expect(find.text('Checking access'), findsOneWidget);
        expect(find.text('item /accounts/amy/items/42'), findsNothing);

        gate.complete(const VfGuardDecision.allow());
        await tester.pumpAndSettle();
        expect(bindings, ['account', 'item']);
        expect(find.text('item /accounts/amy/items/42'), findsOneWidget);
        final firstChild = entries['item']!;
        expect(firstChild.scope.find(_account), '/accounts/amy');
        expect(firstChild.handle.entry.parentId, isNotNull);
        expect(
          firstChild.visibility,
          same(adapter.visibilityFor(firstChild.handle.entry.id)),
        );
        expect(firstChild.visibility.value, isTrue);

        expect(
          await completeWithFrames(tester, firstChild.handle.close()),
          isTrue,
        );
        await tester.pumpAndSettle();
        final mountedParent = entries['account']!;
        final parentId = mountedParent.handle.entry.id;
        expect(parentId, firstChild.handle.entry.parentId);
        expect(mountedParent.scope, same(firstChild.scope.parent));
        expect(mountedParent.scope.isOpen, isTrue);
        expect(firstChild.scope.isOpen, isFalse);
        expect(firstChild.visibility.value, isFalse);
        expect(releases, ['item']);

        final reopened = adapter.pushOutcome(VfRoute<String>(uri: item.uri));
        await tester.pumpAndSettle();
        final secondChild = entries['item']!;
        expect(secondChild.handle.entry.parentId, parentId);
        expect(secondChild.handle.entry.id, isNot(firstChild.handle.entry.id));
        expect(bindings, ['account', 'item', 'item']);
        expect(await firstChild.handle.close(), isFalse);
        expect(await mountedParent.handle.close(), isFalse);

        await completeWithFrames(tester, adapter.go(_home));
        final result = await completeWithFrames(tester, reopened);
        expect(result.entryId, secondChild.handle.entry.id);
        expect(result.value, isNull);
        await tester.pumpAndSettle();
        expect(releases, ['item', 'item', 'account']);
        expect(adapter.visibilityFor(parentId), isNull);
      } finally {
        if (!gate.isCompleted) gate.complete(const VfGuardDecision.deny());
        await disposeRouter(tester, adapter, runtime);
      }
    },
  );

  testWidgets('checks admission again after a reentrant registration', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final bindings = <String>[];
    final entries = <String, _MountedEntry>{};
    late final VfGoRouterAdapter adapter;
    final parent = VfRouteDefinition.typed<Uri, Object?, String>(
      path: '/private',
      name: 'private',
      urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
      memoryCodec: (
        encode: (value) => value,
        decode: (value) => value,
        fromUrl: () => null,
      ),
      decodeResult: (value) => value as String,
      registrations: (_, _) {
        bindings.add('parent-callback');
        adapter.native.go('/');
        return const [];
      },
      builder: (_, _, _, _, _) => const Text('Private parent'),
    );
    final child = _track(
      'child',
      'child',
      bindings: bindings,
      entries: entries,
    );
    adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), parent],
      children: {
        parent: [child],
      },
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      await completeWithFrames(
        tester,
        adapter.go(VfRoute(uri: Uri.parse('/private/child'))),
      );
      await tester.pumpAndSettle();
      expect(bindings, ['parent-callback']);
      expect(entries, isEmpty);
      expect(find.text('Private parent'), findsNothing);
      expect(find.text('Public home'), findsOneWidget);
      expect(adapter.current?.name, 'home');
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('cold denial never binds either private destination', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final bindings = <String>[];
    final entries = <String, _MountedEntry>{};
    final parent = _track(
      'account',
      '/accounts/:accountId',
      bindings: bindings,
      entries: entries,
    );
    final child = _track(
      'item',
      'items/:itemId',
      bindings: bindings,
      entries: entries,
    );
    final gate = Completer<VfGuardDecision>();
    final checkedChains = <List<String?>>[];
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), parent],
      children: {
        parent: [child],
      },
      initialLocation: '/accounts/amy/items/42',
      fallback: const Text('Public waiting surface'),
      admissionGuard: (request) {
        final names = request.chain.map((route) => route.name).toList();
        checkedChains.add(names);
        return names.last == 'item'
            ? gate.future
            : const VfGuardDecision.allow();
      },
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pump();
      expect(checkedChains, [
        ['account', 'item'],
      ]);
      expect(find.text('Public waiting surface'), findsOneWidget);
      expect(bindings, isEmpty);
      expect(entries, isEmpty);

      gate.complete(const VfGuardDecision.deny());
      await tester.pumpAndSettle();
      expect(checkedChains, [
        ['account', 'item'],
        ['home'],
      ]);
      expect(adapter.current?.name, 'home');
      expect(find.text('Public home'), findsOneWidget);
      expect(bindings, isEmpty);
      expect(entries, isEmpty);
    } finally {
      if (!gate.isCompleted) gate.complete(const VfGuardDecision.deny());
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('a late-acquired parent resource survives removing its child', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final entries = <String, _MountedEntry>{};
    final factoryOwner = Completer<VfScope>();
    final release = Completer<void>();
    final disposed = <ValueNotifier<int>>[];
    const resourceKey = VfKey<ValueNotifier<int>>();
    final parent = _track(
      'parent',
      '/parent',
      entries: entries,
      extraRegistration: VfRegistration<ValueNotifier<int>>.lazyAsync(
        resourceKey,
        (resolution) async {
          factoryOwner.complete(resolution.scope);
          await release.future;
          return ValueNotifier(0);
        },
        dispose: (resource) {
          disposed.add(resource);
          resource.dispose();
        },
      ),
    );
    final child = _track('detail', 'detail', entries: entries);
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), parent],
      children: {
        parent: [child],
      },
    );
    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final parentResult = adapter.pushOutcome(
        const VfRoute<String>(name: 'parent'),
      );
      await tester.pumpAndSettle();
      final mountedParent = entries['parent']!;
      final childResult = adapter.pushOutcome(
        const VfRoute<String>(name: 'detail'),
      );
      await tester.pumpAndSettle();
      final mountedChild = entries['detail']!;
      expect(adapter.current?.name, 'detail');
      expect(mountedParent.visibility.value, isFalse);
      expect(mountedParent.scope.isOpen, isTrue);
      expect(factoryOwner.isCompleted, isFalse);

      final acquisition = mountedParent.scope.findAsync(resourceKey);
      expect(
        await completeWithFrames(tester, factoryOwner.future),
        same(mountedParent.scope),
      );
      expect(mountedParent.scope.snapshot().pendingCreations, 1);
      release.complete();
      final resource = await completeWithFrames(tester, acquisition);
      expect(adapter.current?.name, 'detail');
      expect(disposed, isEmpty);

      expect(
        await completeWithFrames(tester, mountedChild.handle.close('child')),
        isTrue,
      );
      final closedChild = await completeWithFrames(tester, childResult);
      expect(closedChild.entryId, mountedChild.handle.entry.id);
      expect(closedChild.value, 'child');
      await tester.pumpAndSettle();
      expect(mountedChild.scope.isOpen, isFalse);
      expect(adapter.current?.name, 'parent');
      expect(entries['parent']!.handle.entry.id, mountedParent.handle.entry.id);
      expect(entries['parent']!.scope, same(mountedParent.scope));
      expect(mountedParent.visibility.value, isTrue);
      expect(
        await completeWithFrames(
          tester,
          mountedParent.scope.findAsync(resourceKey),
        ),
        same(resource),
      );
      var notifications = 0;
      resource.addListener(() => notifications++);
      resource.value++;
      expect(notifications, 1);
      expect(disposed, isEmpty);

      expect(
        await completeWithFrames(tester, mountedParent.handle.close('parent')),
        isTrue,
      );
      final closedParent = await completeWithFrames(tester, parentResult);
      expect(closedParent.entryId, mountedParent.handle.entry.id);
      expect(closedParent.value, 'parent');
      await tester.pumpAndSettle();
      expect(disposed, [resource]);
      expect(adapter.current?.name, 'home');
    } finally {
      if (!release.isCompleted) release.complete();
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('native nested push requires the exact committed parent', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final bindings = <String>[];
    final entries = <String, _MountedEntry>{};
    final checked = <String?>[];
    final parent = _track(
      'account',
      '/accounts/:accountId',
      bindings: bindings,
      entries: entries,
    );
    final child = _track(
      'detail',
      'detail',
      bindings: bindings,
      entries: entries,
    );
    final flat = _track('flat', '/flat', bindings: bindings, entries: entries);
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), parent, flat],
      children: {
        parent: [child],
      },
      admissionGuard: (request) {
        checked.add(request.chain.last.name);
        return const VfGuardDecision.allow();
      },
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final orphan = adapter.native.push<String>('/accounts/amy/detail');
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'home');
      expect(checked, ['home']);
      expect(bindings, isEmpty);
      expect(entries, isEmpty);
      expect(await completeWithFrames(tester, orphan), isNull);

      final validFlat = adapter.native.push<String>('/flat');
      await tester.pumpAndSettle();
      adapter.native.pop('flat-result');
      expect(await completeWithFrames(tester, validFlat), 'flat-result');
      await tester.pumpAndSettle();

      final pushedParent = adapter.native.push<String>('/accounts/amy');
      await tester.pumpAndSettle();
      final liveParent = entries['account']!;
      final allowedBeforeOrphan = List.of(checked);
      final wrongInputs = adapter.native.push<String>('/accounts/other/detail');
      await tester.pumpAndSettle();
      expect(checked, allowedBeforeOrphan);
      expect(await completeWithFrames(tester, wrongInputs), isNull);
      expect(adapter.current?.name, 'account');

      final validChild = adapter.native.push<String>('/accounts/amy/detail');
      await tester.pumpAndSettle();
      final nested = entries['detail']!;
      expect(nested.handle.entry.parentId, liveParent.handle.entry.id);
      expect(nested.scope.parent, same(liveParent.scope));
      expect(nested.scope.find(_account), '/accounts/amy');
      final staleConfiguration = adapter.currentConfiguration;
      adapter.native.pop('child-result');
      expect(await completeWithFrames(tester, validChild), 'child-result');
      await tester.pumpAndSettle();
      adapter.native.restore(staleConfiguration);
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'account');
      expect(adapter.visibilityFor(nested.handle.entry.id), isNull);
      expect(bindings, ['flat', 'account', 'detail']);
      expect(liveParent.scope.isOpen, isTrue);
      adapter.native.pop('parent-result');
      expect(await completeWithFrames(tester, pushedParent), 'parent-result');
      await tester.pumpAndSettle();

      final displaced = adapter.pushOutcome(
        const VfRoute<String>(name: 'flat'),
      );
      await tester.pumpAndSettle();
      final previousFlat = entries['flat']!;
      final staleFlat = adapter.currentConfiguration;
      final replacement = adapter.native.replace<String>('/flat');
      await tester.pumpAndSettle();
      final newFlat = entries['flat']!;
      expect(newFlat.handle.entry.id, isNot(previousFlat.handle.entry.id));
      expect((await completeWithFrames(tester, displaced)).value, isNull);

      adapter.native.restore(staleFlat);
      await tester.pumpAndSettle();
      expect(entries['flat']!.handle.entry.id, newFlat.handle.entry.id);
      adapter.native.pop('replacement-result');
      expect(
        await completeWithFrames(tester, replacement),
        'replacement-result',
      );
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });

  for (final native in [false, true]) {
    final path = native ? 'native' : 'portable';
    testWidgets('$path guard cannot transfer to a same-URI parent after pop', (
      tester,
    ) async {
      final runtime = await VfRuntime.start();
      final gate = Completer<VfGuardDecision>();
      final guarded = Completer<VfGuardRequest>();
      final parents = <String, VfRouteEntry>{};
      final bindings = <String>[];
      final children = <String, _MountedEntry>{};
      final parent = VfRouteDefinition.typed<Uri, String?, String>(
        path: '/accounts/:accountId',
        name: 'account',
        urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
        memoryCodec: (
          encode: (memory) => memory,
          decode: (value) => value as String?,
          fromUrl: () => null,
        ),
        decodeResult: (value) => value as String,
        builder: (_, _, _, memory, handle) {
          parents[memory!] = handle.entry;
          return Text('Parent $memory');
        },
      );
      final child = _track(
        'detail',
        'detail',
        bindings: bindings,
        entries: children,
      );
      final adapter = VfGoRouterAdapter(
        parent: runtime.root,
        routes: [_publicHome(), parent],
        children: {
          parent: [child],
        },
        admissionGuard: (request) {
          if (request.chain.last.name != 'detail') {
            return const VfGuardDecision.allow();
          }
          guarded.complete(request);
          return gate.future;
        },
      );

      try {
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: adapter.routerConfig),
        );
        await tester.pumpAndSettle();
        const parentPath = '/accounts/amy';
        const childPath = '$parentPath/detail';
        unawaited(adapter.native.push<String>(parentPath, extra: 'lower'));
        await tester.pumpAndSettle();
        final upper = adapter.native.push<String>(parentPath, extra: 'upper');
        await tester.pumpAndSettle();
        expect(parents['upper']!.id, isNot(parents['lower']!.id));

        var settlements = 0;
        VfNavigationReason? portableReason;
        VfRouteEntryId? portableEntryId;
        final pending = native
            ? adapter.native.push<String>(childPath)
            : adapter
                  .pushOutcome(VfRoute<String>(uri: Uri.parse(childPath)))
                  .then((outcome) {
                    portableReason = outcome.reason;
                    portableEntryId = outcome.entryId;
                    return outcome.value;
                  });
        final settled = pending.then((value) {
          settlements++;
          return value;
        });
        final request = await completeWithFrames(tester, guarded.future);
        expect(request.chain.first.arguments, 'upper');

        // This goes through the native delegate's committed pop, without a
        // portable operation or GoRouter restore to supersede the held guard.
        Navigator.of(tester.element(find.text('Parent upper')))
            .pop('upper-popped');
        expect(await completeWithFrames(tester, upper), 'upper-popped');
        await tester.pumpAndSettle();
        expect(find.text('Parent lower'), findsOneWidget);
        final settledBeforeAllow = settlements;
        gate.complete(const VfGuardDecision.allow());
        await tester.pumpAndSettle();

        expect(bindings, isEmpty);
        expect(children, isEmpty);
        expect(adapter.current?.arguments, 'lower');
        expect(adapter.visibilityFor(parents['upper']!.id), isNull);
        expect(adapter.visibilityFor(parents['lower']!.id)?.value, isTrue);
        expect(settledBeforeAllow, 1);
        expect(await completeWithFrames(tester, settled), isNull);
        expect(settlements, 1);
        if (!native) {
          expect(portableReason, VfNavigationReason.superseded);
          expect(portableEntryId, isNull);
        }
      } finally {
        if (!gate.isCompleted) gate.complete(const VfGuardDecision.deny());
        await disposeRouter(tester, adapter, runtime);
      }
    });
  }

  testWidgets('platform Back settles a held native guard behind a modal', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final gate = Completer<VfGuardDecision>();
    final guarded = Completer<void>();
    final bindings = <String>[];
    final parent = _track('account', '/parent');
    final child = _track('detail', 'detail', bindings: bindings);
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), parent],
      children: {
        parent: [child],
      },
      initialLocation: '/parent',
      admissionGuard: (request) {
        if (request.chain.last.name != 'detail') {
          return const VfGuardDecision.allow();
        }
        guarded.complete();
        return gate.future;
      },
    );
    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('account /parent')),
          builder: (_) => const AlertDialog(title: Text('Native dialog')),
        ),
      );
      await tester.pumpAndSettle();

      var settlements = 0;
      final pending = adapter.native.push<String>('/parent/detail').then((
        value,
      ) {
        settlements++;
        return value;
      });
      await completeWithFrames(tester, guarded.future);
      await completeWithFrames(tester, tester.binding.handlePopRoute());
      await tester.pumpAndSettle();
      expect(find.text('Native dialog'), findsNothing);
      expect(adapter.current?.name, 'account');
      final settledBeforeAllow = settlements;
      gate.complete(const VfGuardDecision.allow());
      await tester.pumpAndSettle();

      expect(settledBeforeAllow, 1);
      expect(await completeWithFrames(tester, pending), isNull);
      expect(settlements, 1);
      expect(bindings, isEmpty);
      expect(adapter.current?.name, 'account');
    } finally {
      if (!gate.isCompleted) gate.complete(const VfGuardDecision.deny());
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('addressable replacement retains the owner under the top', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final bindings = <String>[];
    final releases = <String>[];
    final entries = <String, _MountedEntry>{};
    final parent = _track(
      'account',
      '/parent',
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    final child = _track(
      'detail',
      'detail',
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    final other = _track(
      'other',
      '/other',
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), parent, other],
      children: {
        parent: [child],
      },
      initialLocation: '/parent/detail',
    );
    final events = <VfNavigationEvent>[];
    final subscription = adapter.events.listen(events.add);

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final lower = entries['account']!;
      final original = entries['detail']!;
      await completeWithFrames(
        tester,
        adapter.replace(const VfRoute(name: 'other')),
      );
      await tester.pumpAndSettle();
      final replacement = entries['other']!;
      expect(adapter.current?.uri, Uri.parse('/other'));
      expect(replacement.handle.entry.id, isNot(original.handle.entry.id));
      expect(lower.scope.isOpen, isTrue);
      expect(releases, ['detail']);
      expect(await original.handle.close('stale'), isFalse);
      expect(
        events.where(
          (event) =>
              event.instanceId == original.handle.entry.id.value &&
              event.phase == VfNavigationPhase.removed,
        ),
        hasLength(1),
      );
      expect(
        await completeWithFrames(tester, replacement.handle.close('done')),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'account');
      expect(entries['account']!.handle.entry.id, lower.handle.entry.id);
      expect(entries['account']!.scope, same(lower.scope));
      await expectLater(
        adapter.replace(const VfRoute(name: 'detail')),
        throwsA(
          isA<VfFailure>().having(
            (failure) => failure.code,
            'code',
            'navigation_parent_missing',
          ),
        ),
      );
      expect(adapter.current?.name, 'account');
      expect(lower.scope.isOpen, isTrue);
      expect(bindings, ['account', 'detail', 'other']);

      final pending = adapter.pushOutcome(
        const VfRoute<String>(name: 'detail'),
      );
      await tester.pumpAndSettle();
      final pushed = entries['detail']!;
      await completeWithFrames(
        tester,
        adapter.replace(const VfRoute(name: 'other')),
      );
      final outcome = await completeWithFrames(tester, pending);
      expect(outcome.entryId, pushed.handle.entry.id);
      expect(outcome.reason, VfNavigationReason.replaced);
      expect(outcome.value, isNull);
      expect(lower.scope.isOpen, isTrue);
    } finally {
      await completeWithFrames(tester, subscription.cancel());
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('retains loaded tabs and publishes exact attached visibility', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final bindings = <String>[];
    final releases = <String>[];
    final entries = <String, _MountedEntry>{};
    final first = _track(
      'first',
      '/first',
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    final detail = _track(
      'detail',
      'detail',
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    final second = _track(
      'second',
      '/second',
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    late VoidCallback selectFirst;
    late VoidCallback selectSecond;
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome()],
      children: {
        first: [detail],
      },
      initialLocation: '/first',
      tabs: [
        (
          id: 'tabs',
          branches: {
            'first': [first],
            'second': [second],
          },
          builder: (_, shell) {
            selectFirst = () => shell.goBranch(0);
            selectSecond = () => shell.goBranch(1);
            return shell;
          },
        ),
      ],
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final firstEntry = entries['first']!;
      final firstId = firstEntry.handle.entry.id;
      final firstVisibility = adapter.visibilityFor(firstId)!;
      expect(firstEntry.handle.entry.navigatorId, 'tabs/first');
      expect(firstVisibility.value, isTrue);
      expect(bindings, ['first']);

      final pushed = adapter.pushOutcome(const VfRoute<String>(name: 'detail'));
      await tester.pumpAndSettle();
      final detailEntry = entries['detail']!;
      final detailId = detailEntry.handle.entry.id;
      final detailVisibility = adapter.visibilityFor(detailId)!;
      expect(detailEntry.handle.entry.parentId, firstId);
      expect(firstVisibility.value, isFalse);
      expect(detailVisibility.value, isTrue);

      selectSecond();
      await tester.pumpAndSettle();
      final secondEntry = entries['second']!;
      final secondId = secondEntry.handle.entry.id;
      final secondVisibility = adapter.visibilityFor(secondId)!;
      expect(secondEntry.handle.entry.navigatorId, 'tabs/second');
      expect(secondVisibility.value, isTrue);
      expect(detailVisibility.value, isFalse);
      expect(firstEntry.scope.isOpen, isTrue);
      expect(detailEntry.scope.isOpen, isTrue);
      expect(releases, isEmpty);

      selectFirst();
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'detail');
      expect(entries['detail']?.handle.entry.id, detailId);
      expect(adapter.visibilityFor(detailId), same(detailVisibility));
      expect(detailVisibility.value, isTrue);
      expect(secondVisibility.value, isFalse);
      expect(bindings, ['first', 'detail', 'second']);

      unawaited(
        showDialog<void>(
          context: tester.element(find.text('detail /first/detail')),
          builder: (_) => const AlertDialog(title: Text('Root dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Root dialog'), findsOneWidget);
      expect(detailVisibility.value, isFalse);
      expect(await detailEntry.handle.close(), isFalse);
      adapter.native.pop();
      await tester.pumpAndSettle();
      expect(detailVisibility.value, isTrue);

      await completeWithFrames(tester, adapter.go(_home));
      final outcome = await completeWithFrames(tester, pushed);
      expect(outcome.entryId, detailId);
      expect(outcome.value, isNull);
      expect(firstVisibility.value, isFalse);
      expect(detailVisibility.value, isFalse);
      expect(secondVisibility.value, isFalse);
      expect(adapter.visibilityFor(detailId), isNull);
      await tester.pumpAndSettle();
      expect(releases, unorderedEquals(['first', 'detail', 'second']));
      expect(releases.indexOf('detail'), lessThan(releases.indexOf('first')));
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('a root push returns to the exact retained tab detail', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final entries = <String, _MountedEntry>{};
    final releases = <String>[];
    final bindings = <String>[];
    final events = <VfNavigationEvent>[];
    final first = _track(
      'first',
      '/first',
      entries: entries,
      bindings: bindings,
      releases: releases,
    );
    final detail = _track(
      'detail',
      'detail',
      entries: entries,
      bindings: bindings,
      releases: releases,
    );
    final second = _track(
      'second',
      '/second',
      entries: entries,
      bindings: bindings,
      releases: releases,
    );
    final root = _track(
      'root-action',
      '/root-action',
      entries: entries,
      bindings: bindings,
      releases: releases,
    );
    late VoidCallback selectFirst;
    late VoidCallback selectSecond;
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), root],
      children: {
        first: [detail],
      },
      initialLocation: '/first',
      tabs: [
        (
          id: 'tabs',
          branches: {
            'first': [first],
            'second': [second],
          },
          builder: (_, shell) {
            selectFirst = () => shell.goBranch(0);
            selectSecond = () => shell.goBranch(1);
            return shell;
          },
        ),
      ],
    );
    final subscription = adapter.events.listen(events.add);

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final originalFirst = entries['first']!;
      var detailSettled = false;
      unawaited(
        adapter
            .pushOutcome(const VfRoute<String>(name: 'detail'))
            .then((_) => detailSettled = true),
      );
      await tester.pumpAndSettle();
      final originalDetail = entries['detail']!;
      expect(originalDetail.handle.entry.navigatorId, 'tabs/first');
      expect(
        originalDetail.handle.entry.parentId,
        originalFirst.handle.entry.id,
      );

      selectSecond();
      await tester.pumpAndSettle();
      final originalSecond = entries['second']!;
      selectFirst();
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'detail');

      final rootResults = <String?>[];
      final result = adapter.native.push<String>('/root-action').then((value) {
        rootResults.add(value);
        return value;
      });
      await tester.pumpAndSettle();
      final rootEntry = entries['root-action']!;
      final rootId = rootEntry.handle.entry.id;
      expect(rootEntry.handle.entry.navigatorId, 'root');
      expect(adapter.current?.name, 'root-action');
      expect(find.text('root-action /root-action'), findsOneWidget);
      expect(originalDetail.visibility.value, isFalse);
      expect(originalSecond.visibility.value, isFalse);
      expect(originalDetail.scope.isOpen, isTrue);
      expect(rootResults, isEmpty);
      expect(releases, isEmpty);

      expect(
        await completeWithFrames(tester, rootEntry.handle.close('root result')),
        isTrue,
      );
      expect(await completeWithFrames(tester, result), 'root result');
      await tester.pumpAndSettle();
      expect(rootResults, ['root result']);
      expect(rootEntry.scope.isOpen, isFalse);
      expect(detailSettled, isFalse);
      expect(adapter.current?.name, 'detail');
      expect(find.text('detail /first/detail'), findsOneWidget);
      expect(entries['first']!.scope, same(originalFirst.scope));
      expect(entries['detail']!.scope, same(originalDetail.scope));
      expect(entries['second']!.scope, same(originalSecond.scope));
      expect(
        entries['detail']!.handle.entry.id,
        originalDetail.handle.entry.id,
      );
      expect(originalFirst.scope.isOpen, isTrue);
      expect(originalDetail.scope.isOpen, isTrue);
      expect(originalSecond.scope.isOpen, isTrue);
      expect(originalDetail.visibility.value, isTrue);
      expect(originalSecond.visibility.value, isFalse);
      expect(bindings, ['first', 'detail', 'second', 'root-action']);
      expect(releases, ['root-action']);

      final rootEvents = events.where(
        (event) => event.instanceId == rootId.value,
      );
      expect(
        rootEvents.where((event) => event.phase == VfNavigationPhase.entered),
        hasLength(1),
      );
      final removal = rootEvents
          .where((event) => event.phase == VfNavigationPhase.removed)
          .single;
      expect(removal.route.name, 'root-action');
      expect(removal.result, 'root result');
      await completeWithFrames(tester, adapter.go(_home));
      await tester.pumpAndSettle();
      expect(detailSettled, isTrue);
      expect(
        releases,
        unorderedEquals(['root-action', 'detail', 'first', 'second']),
      );
    } finally {
      await completeWithFrames(tester, subscription.cancel());
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('a newer tab selection cancels the held branch admission', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final entries = <String, _MountedEntry>{};
    final bindings = <String>[];
    final releases = <String>[];
    final events = <VfNavigationEvent>[];
    final heldDecision = Completer<VfGuardDecision>();
    final heldRequest = Completer<VfGuardRequest>();
    final cancellations = <VfNavigationIntentId>[];
    final detailResults = <VfNavigationOutcome<String>>[];

    VfGoRoute route(String name, String path) => _track(
      name,
      path,
      bindings: bindings,
      releases: releases,
      entries: entries,
    );
    final first = route('first', '/first');
    final detail = route('detail', 'detail');
    final second = route('second', '/second');
    final third = route('third', '/third');
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome()],
      children: {
        first: [detail],
      },
      initialLocation: '/first',
      admissionGuard: (request) {
        if (request.chain.last.name != 'second') {
          return const VfGuardDecision.allow();
        }
        heldRequest.complete(request);
        unawaited(
          request.cancellation.cancelled.then(
            (_) => cancellations.add(request.id),
          ),
        );
        return heldDecision.future;
      },
      tabs: [
        (
          id: 'tabs',
          branches: {
            'first': [first],
            'second': [second],
            'third': [third],
          },
          builder: (_, shell) => Scaffold(
            body: shell,
            bottomNavigationBar: Row(
              children: [
                TextButton(
                  onPressed: () => shell.goBranch(0),
                  child: const Text('Select first'),
                ),
                TextButton(
                  onPressed: () => shell.goBranch(1),
                  child: const Text('Select second'),
                ),
                TextButton(
                  onPressed: () => shell.goBranch(2),
                  child: const Text('Select third'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final subscription = adapter.events.listen(events.add);

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final originalFirst = entries['first']!;
      await tester.tap(find.text('Select third'));
      await tester.pumpAndSettle();
      final originalThird = entries['third']!;
      await tester.tap(find.text('Select first'));
      await tester.pumpAndSettle();

      final detailResult = adapter
          .pushOutcome(const VfRoute<String>(name: 'detail'))
          .then((outcome) {
            detailResults.add(outcome);
            return outcome;
          });
      await tester.pumpAndSettle();
      final originalDetail = entries['detail']!;
      await tester.tap(find.text('Select second'));
      final request = await completeWithFrames(tester, heldRequest.future);
      expect(request.navigatorId, 'tabs/second');
      expect(request.cancellation.isCancelled, isFalse);
      expect(originalDetail.visibility.value, isTrue);
      expect(bindings, ['first', 'third', 'detail']);

      await tester.tap(find.text('Select third'));
      await tester.pumpAndSettle();
      expect(request.cancellation.isCancelled, isTrue);
      expect(cancellations, [request.id]);
      expect(adapter.current?.name, 'third');
      expect(find.text('third /third'), findsOneWidget);
      expect(entries['third']!.handle.entry.id, originalThird.handle.entry.id);
      expect(entries['third']!.scope, same(originalThird.scope));
      expect(originalThird.visibility.value, isTrue);
      expect(originalDetail.visibility.value, isFalse);

      heldDecision.complete(const VfGuardDecision.allow());
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'third');
      expect(cancellations, [request.id]);
      expect(bindings, ['first', 'third', 'detail']);
      expect(events.where((event) => event.route.name == 'second'), isEmpty);
      expect(detailResults, isEmpty);
      expect(releases, isEmpty);

      await tester.tap(find.text('Select first'));
      await tester.pumpAndSettle();
      expect(find.text('detail /first/detail'), findsOneWidget);
      expect(entries['first']!.scope, same(originalFirst.scope));
      expect(entries['detail']!.scope, same(originalDetail.scope));
      expect(
        entries['detail']!.handle.entry.id,
        originalDetail.handle.entry.id,
      );
      expect(originalDetail.visibility.value, isTrue);
      expect(originalThird.scope.isOpen, isTrue);
      expect(originalThird.visibility.value, isFalse);
      expect(
        await completeWithFrames(tester, originalDetail.handle.close('detail')),
        isTrue,
      );
      final outcome = await completeWithFrames(tester, detailResult);
      await tester.pumpAndSettle();
      expect(outcome.entryId, originalDetail.handle.entry.id);
      expect(outcome.reason, VfNavigationReason.returned);
      expect(outcome.value, 'detail');
      expect(detailResults, [outcome]);
      expect(releases, ['detail']);

      await tester.tap(find.text('Select third'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select first'));
      await tester.pumpAndSettle();
      expect(adapter.current?.name, 'first');
      expect(find.text('first /first'), findsOneWidget);
      expect(find.text('detail /first/detail'), findsNothing);
      expect(entries['first']!.scope, same(originalFirst.scope));
      expect(entries['third']!.scope, same(originalThird.scope));
      expect(adapter.visibilityFor(originalDetail.handle.entry.id), isNull);
      expect(bindings, ['first', 'third', 'detail']);
      expect(detailResults, [outcome]);
      expect(releases, ['detail']);
      expect(tester.takeException(), isNull);
    } finally {
      if (!heldDecision.isCompleted) {
        heldDecision.complete(const VfGuardDecision.deny());
      }
      await completeWithFrames(tester, subscription.cancel());
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('same-URI replacement preserves the lower interactive owner', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    const memoKey = VfKey<String>(qualifier: 'route-memo');
    final entries = <String, _MountedEntry>{};
    final releases = <String>[];
    final taps = <String>[];
    final lowerResults = <VfNavigationOutcome<String>>[];
    final upperResults = <VfNavigationOutcome<String>>[];
    final detail = VfRouteDefinition.typed<Uri, String, String>(
      path: '/detail',
      name: 'detail',
      urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
      memoryCodec: (
        encode: (memo) => memo,
        decode: (memo) => memo as String,
        fromUrl: () => 'From URL',
      ),
      registrations: (_, memo) => [
        VfRegistration<String>.value(
          memoKey,
          memo,
          ownership: VfOwnership.scope,
          dispose: (_) => releases.add(memo),
        ),
      ],
      decodeResult: (value) => value as String,
      builder: (context, scope, _, memo, handle) {
        entries[memo] = (
          handle: handle,
          scope: scope,
          visibility: VfRouteVisibility.of(context),
        );
        return TextButton(
          onPressed: () => unawaited(scope.resolve(memoKey).then(taps.add)),
          child: Text(memo),
        );
      },
    );
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome(), detail],
    );
    VfRoute<String> destination(String memo) =>
        VfRoute<String>(name: 'detail', arguments: memo);

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final lowerResult = adapter.pushOutcome(destination('Lower')).then((
        outcome,
      ) {
        lowerResults.add(outcome);
        return outcome;
      });
      await tester.pumpAndSettle();
      final lower = entries['Lower']!;
      await tester.tap(find.text('Lower'));
      await tester.pump();
      expect(taps, ['Lower']);

      final upperResult = adapter.pushOutcome(destination('Upper')).then((
        outcome,
      ) {
        upperResults.add(outcome);
        return outcome;
      });
      await tester.pumpAndSettle();
      final upper = entries['Upper']!;
      await completeWithFrames(
        tester,
        adapter.replace(destination('Replacement')),
      );
      final replaced = await completeWithFrames(tester, upperResult);
      await tester.pumpAndSettle();
      final replacement = entries['Replacement']!;
      expect(adapter.current?.uri, Uri.parse('/detail'));
      expect(replaced.entryId, upper.handle.entry.id);
      expect(replaced.reason, VfNavigationReason.replaced);
      expect(replaced.value, isNull);
      expect(upperResults, [replaced]);
      expect(lowerResults, isEmpty);
      expect({
        lower.handle.entry.id,
        upper.handle.entry.id,
        replacement.handle.entry.id,
      }, hasLength(3));
      expect(lower.scope.isOpen, isTrue);
      expect(upper.scope.isOpen, isFalse);
      expect(releases, ['Upper']);
      expect(await upper.handle.close('stale'), isFalse);
      await tester.tap(find.text('Replacement'));
      await tester.pump();
      expect(taps, ['Lower', 'Replacement']);

      expect(
        await completeWithFrames(tester, replacement.handle.close()),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(entries['Lower']!.scope, same(lower.scope));
      expect(entries['Lower']!.handle.entry.id, lower.handle.entry.id);
      expect(lower.visibility.value, isTrue);
      expect(lowerResults, isEmpty);
      await tester.tap(find.text('Lower'));
      await tester.pump();
      expect(taps, ['Lower', 'Replacement', 'Lower']);
      expect(
        await completeWithFrames(tester, lower.handle.close('lower result')),
        isTrue,
      );
      final outcome = await completeWithFrames(tester, lowerResult);
      await tester.pumpAndSettle();
      expect(outcome.entryId, lower.handle.entry.id);
      expect(outcome.reason, VfNavigationReason.returned);
      expect(outcome.value, 'lower result');
      expect(lowerResults, [outcome]);
      expect(releases, ['Upper', 'Replacement', 'Lower']);
      expect(tester.takeException(), isNull);
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });

  testWidgets('a retained tab keeps its draft, scroll and navigation shell', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final entries = <String, _MountedEntry>{};
    final releases = <String>[];
    const draftKey = VfKey<TextEditingController>();
    const scrollKey = VfKey<ScrollController>();
    const fieldKey = ValueKey('catalog-draft');
    const listKey = ValueKey('catalog-list');
    final catalog = VfRouteDefinition.typed<Uri, Null, String>(
      name: 'catalog',
      path: '/catalog',
      urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
      memoryCodec: (
        encode: (_) => null,
        decode: (_) => null,
        fromUrl: () => null,
      ),
      decodeResult: (value) => value as String,
      registrations: (_, _) => [
        VfRegistration<TextEditingController>.value(
          draftKey,
          TextEditingController(),
          ownership: VfOwnership.scope,
          dispose: (draft) {
            draft.dispose();
            releases.add('draft');
          },
        ),
        VfRegistration<ScrollController>.value(
          scrollKey,
          ScrollController(),
          ownership: VfOwnership.scope,
          dispose: (scroll) {
            scroll.dispose();
            releases.add('scroll');
          },
        ),
      ],
      builder: (context, scope, _, _, handle) {
        entries['catalog'] = (
          handle: handle,
          scope: scope,
          visibility: VfRouteVisibility.of(context),
        );
        return Column(
          children: [
            TextField(
              key: fieldKey,
              controller: scope.find(draftKey),
              decoration: const InputDecoration(labelText: 'Catalog draft'),
            ),
            Expanded(
              child: ListView.builder(
                key: listKey,
                controller: scope.find(scrollKey),
                itemExtent: 44,
                itemCount: 60,
                itemBuilder: (_, index) => Text('Catalog row $index'),
              ),
            ),
          ],
        );
      },
    );
    final item = _track('item', 'item', entries: entries, releases: releases);
    final note = _track('note', 'note', entries: entries, releases: releases);
    final other = _track(
      'other',
      '/other',
      entries: entries,
      releases: releases,
    );
    final adapter = VfGoRouterAdapter(
      parent: runtime.root,
      routes: [_publicHome()],
      children: {
        catalog: [item],
        item: [note],
      },
      initialLocation: '/catalog',
      tabs: [
        (
          id: 'workspace',
          branches: {
            'catalog': [catalog],
            'other': [other],
          },
          builder: (_, shell) => Scaffold(
            appBar: AppBar(title: const Text('Workspace')),
            body: shell,
            bottomNavigationBar: NavigationBar(
              selectedIndex: shell.currentIndex,
              onDestinationSelected: (index) => shell.goBranch(index),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.list_alt),
                  label: 'Catalog tab',
                ),
                NavigationDestination(
                  icon: Icon(Icons.folder_open),
                  label: 'Other tab',
                ),
              ],
            ),
          ),
        ),
      ],
    );

    try {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: adapter.routerConfig),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(fieldKey);
      final list = find.byKey(listKey);
      final bar = find.byType(NavigationBar);
      final originalBar = tester.element(bar);
      final originalHeader = tester.element(find.byType(AppBar));
      final originalField = tester.element(field);
      final originalList = tester.element(list);
      final originalCatalog = entries['catalog']!;
      final draft = originalCatalog.scope.find(draftKey);
      final scroll = originalCatalog.scope.find(scrollKey);
      await tester.enterText(field, 'Unsaved catalog draft');
      await tester.drag(list, const Offset(0, -440));
      await tester.pumpAndSettle();
      final originalOffset = scroll.offset;
      expect(originalOffset, greaterThan(250));
      expect(draft.text, 'Unsaved catalog draft');

      final results = <VfNavigationOutcome<String>>[];
      Future<VfNavigationOutcome<String>> open(String name) =>
          adapter.pushOutcome(VfRoute<String>(name: name)).then((outcome) {
            results.add(outcome);
            return outcome;
          });
      final itemResult = open('item');
      await tester.pumpAndSettle();
      final originalItem = entries['item']!;
      final noteResult = open('note');
      await tester.pumpAndSettle();
      final originalNote = entries['note']!;
      expect(find.text('note /catalog/item/note'), findsOneWidget);
      expect(
        originalItem.handle.entry.parentId,
        originalCatalog.handle.entry.id,
      );
      expect(originalNote.handle.entry.parentId, originalItem.handle.entry.id);
      expect(tester.element(bar), same(originalBar));
      expect(tester.element(find.byType(AppBar)), same(originalHeader));

      await tester.tap(find.text('Other tab'));
      await tester.pumpAndSettle();
      final originalOther = entries['other']!;
      expect(find.text('other /other'), findsOneWidget);
      expect(tester.widget<NavigationBar>(bar).selectedIndex, 1);
      expect(tester.element(bar), same(originalBar));
      expect(tester.element(find.byType(AppBar)), same(originalHeader));
      expect(originalCatalog.scope.isOpen, isTrue);
      expect(originalNote.visibility.value, isFalse);
      expect(results, isEmpty);
      expect(releases, isEmpty);

      await tester.tap(find.text('Catalog tab'));
      await tester.pumpAndSettle();
      expect(find.text('note /catalog/item/note'), findsOneWidget);
      expect(tester.widget<NavigationBar>(bar).selectedIndex, 0);
      expect(tester.element(bar), same(originalBar));
      expect(tester.element(find.byType(AppBar)), same(originalHeader));
      expect(entries['note']!.scope, same(originalNote.scope));
      expect(entries['note']!.handle.entry.id, originalNote.handle.entry.id);
      expect(originalNote.visibility.value, isTrue);
      expect(originalOther.scope.isOpen, isTrue);
      expect(results, isEmpty);
      expect(releases, isEmpty);

      for (final (entry, pending, value) in [
        (originalNote, noteResult, 'note saved'),
        (originalItem, itemResult, 'item closed'),
      ]) {
        final closed = await completeWithFrames(
          tester,
          entry.handle.close(value),
        );
        expect(closed, isTrue);
        final outcome = await completeWithFrames(tester, pending);
        await tester.pumpAndSettle();
        expect(outcome.entryId, entry.handle.entry.id);
        expect(outcome.reason, VfNavigationReason.returned);
        expect(outcome.value, value);
      }
      expect(results.map((outcome) => outcome.value), [
        'note saved',
        'item closed',
      ]);
      expect(releases, ['note', 'item']);
      expect(adapter.current?.name, 'catalog');
      expect(entries['catalog']!.scope, same(originalCatalog.scope));
      expect(
        entries['catalog']!.handle.entry.id,
        originalCatalog.handle.entry.id,
      );
      expect(tester.element(field), same(originalField));
      expect(tester.element(list), same(originalList));
      expect(tester.widget<TextField>(field).controller, same(draft));
      expect(tester.widget<ListView>(list).controller, same(scroll));
      expect(find.text('Unsaved catalog draft'), findsOneWidget);
      expect(scroll.offset, closeTo(originalOffset, 0.01));

      await tester.enterText(field, 'Revised catalog draft');
      await tester.drag(list, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(find.text('Revised catalog draft'), findsOneWidget);
      expect(scroll.offset, lessThan(originalOffset));

      await completeWithFrames(tester, adapter.go(_home));
      await tester.pumpAndSettle();
      expect(originalCatalog.scope.isOpen, isFalse);
      expect(originalOther.scope.isOpen, isFalse);
      expect(
        releases,
        unorderedEquals(['note', 'item', 'draft', 'scroll', 'other']),
      );
      expect(tester.takeException(), isNull);
    } finally {
      await disposeRouter(tester, adapter, runtime);
    }
  });
}
