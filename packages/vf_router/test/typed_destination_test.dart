import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart' as contracts;
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_flutter/navigation_adapter.dart' as navigation;

typedef _ItemUrl = ({String id, List<String> labels});

const _controllerKey = VfKey<String>(qualifier: 'item-controller');
const _routerKey = VfKey<navigation.VfRouter>(qualifier: 'replacement');
const _mountKey = VfKey<navigation.VfFlutterRouterMount>(
  qualifier: 'replacement',
);

final navigation.VfRouteUrlCodec<_ItemUrl> _urlCodec = (
  encode: (value) => Uri(
    pathSegments: ['', 'items', value.id],
    queryParameters: value.labels.isEmpty ? null : {'label': value.labels},
  ),
  decode: (uri) {
    final segments = uri.pathSegments;
    if (segments.length != 2 ||
        segments.first != 'items' ||
        segments.last.isEmpty) {
      throw const FormatException('Expected an item ID.');
    }
    return (
      id: segments.last,
      labels: uri.queryParametersAll['label'] ?? const [],
    );
  },
);

final navigation.VfRouteMemoryCodec<String?> _memoryCodec = (
  encode: (value) => value,
  decode: (value) => value as String?,
  fromUrl: () => null,
);

extension type _ItemDestination._(navigation.VfRoute<int> _route)
    implements navigation.VfRoute<int> {
  factory _ItemDestination(_ItemUrl url, {String? draft}) => _ItemDestination._(
    navigation.VfRoute<int>(
      name: 'item',
      uri: _urlCodec.encode(url),
      arguments: _memoryCodec.encode(draft),
    ),
  );
}

Matcher _failure(String code) =>
    isA<contracts.VfFailure>().having((failure) => failure.code, 'code', code);

navigation.VfRouteDefinition _definition({
  navigation.VfRouteUrlCodec<_ItemUrl>? urlCodec,
  void Function()? onBind,
  void Function()? onBuild,
  void Function(navigation.VfRouteHandle<int>)? onHandle,
}) => navigation.VfRouteDefinition.typed<_ItemUrl, String?, int>(
  path: '/items/:id',
  name: 'item',
  urlCodec: urlCodec ?? _urlCodec,
  memoryCodec: _memoryCodec,
  decodeResult: (value) => value as int,
  registrations: (url, draft) {
    onBind?.call();
    return [
      VfRegistration<String>.lazy(
        _controllerKey,
        (_) => '${url.id}:${draft ?? 'public'}',
      ),
    ];
  },
  builder: (context, scope, url, draft, route) {
    onBuild?.call();
    onHandle?.call(route);
    return GestureDetector(
      onTap: () => unawaited(route.close(42)),
      child: Text('${scope.find(_controllerKey)}:${url.labels.join(',')}'),
    );
  },
);

void main() {
  test(
    'validates URL, memory and declared result type before wiring a page',
    () {
      var bindings = 0;
      var builds = 0;
      final definition = _definition(
        onBind: () => bindings++,
        onBuild: () => builds++,
      );
      final invalidUri = navigation.VfRoute(uri: Uri.parse('/items/'));
      final invalidMemory = navigation.VfRoute(
        uri: Uri.parse('/items/valid'),
        arguments: 7,
      );
      final invalidResult = navigation.VfRoute<String>(
        name: 'item',
        uri: Uri.parse('/items/valid'),
      );
      expect(
        () => definition.prepare(invalidUri),
        throwsA(_failure('invalid_route_url')),
      );
      expect(
        () => definition.prepare(invalidMemory),
        throwsA(_failure('invalid_route_memory')),
      );
      expect(
        () => definition.prepare(invalidResult),
        throwsA(_failure('invalid_route_result')),
      );
      expect(
        () => definition.prepare(
          navigation.VfRoute(name: 'item', uri: Uri.parse('/items/valid')),
          resultType: String,
        ),
        throwsA(_failure('invalid_route_result')),
      );
      expect(
        () => definition.prepare(
          navigation.VfRoute(
            name: 'item',
            uri: Uri.parse('/items/valid?label=current'),
            pathParameters: const {'id': 'other'},
          ),
          matchedPathParameters: const {'id': 'valid'},
        ),
        throwsA(_failure('invalid_route_url')),
      );
      expect(
        () => definition.prepare(
          navigation.VfRoute(
            name: 'item',
            uri: Uri.parse('/items/valid?label=current'),
            queryParameters: const {'label': 'other'},
          ),
        ),
        throwsA(_failure('invalid_route_url')),
      );
      expect(bindings, 0);
      expect(builds, 0);

      final destination = _ItemDestination((
        id: 'a/b%2F',
        labels: ['one', 'two', 'one'],
      ), draft: 'local');
      expect(
        destination.uri.toString(),
        '/items/a%2Fb%252F?label=one&label=two&label=one',
      );
      final prepared = definition.prepare(
        destination,
        matchedPathParameters: const {'id': 'a/b%2F'},
      );
      expect(prepared.route.pathParameters['id'], 'a/b%2F');
      expect((prepared.url as _ItemUrl).id, 'a/b%2F');
      expect((prepared.url as _ItemUrl).labels, ['one', 'two', 'one']);
      expect(prepared.route.queryParametersAll['label'], ['one', 'two', 'one']);
      expect(prepared.memory, 'local');
      final external = definition.prepare(destination, fromUrl: true);
      expect((external.url as _ItemUrl).id, 'a/b%2F');
      expect(external.memory, isNull);
      expect(external.route.arguments, isNull);
      expect(bindings, 0);
      expect(builds, 0);

      final requiresMemory =
          navigation.VfRouteDefinition.typed<_ItemUrl, String, void>(
            path: '/items/:id',
            name: 'item',
            urlCodec: _urlCodec,
            memoryCodec: (
              encode: (value) => value,
              decode: (value) => value as String,
              fromUrl: null,
            ),
            decodeResult: (_) =>
                throw const FormatException('No result expected.'),
            builder: (_, _, _, _, _) =>
                throw StateError('Built before validation.'),
          );
      expect(
        () => requiresMemory.prepare(
          navigation.VfRoute(uri: destination.uri),
          fromUrl: true,
        ),
        throwsA(_failure('invalid_route_memory')),
      );
    },
  );

  test('canonicalizes the query and rejects changes to the matched path', () {
    final matched = navigation.VfRoute(
      name: 'item',
      uri: Uri.parse('/items/original?label=default'),
      pathParameters: const {'id': 'original'},
    );
    const match = {'id': 'original'};
    var bindings = 0;
    var builds = 0;
    final canonicalDefinition = _definition(
      urlCodec: (
        encode: (value) => _urlCodec.encode((
          id: value.id,
          labels: value.labels.where((label) => label != 'default').toList(),
        )),
        decode: _urlCodec.decode,
      ),
      onBind: () => bindings++,
      onBuild: () => builds++,
    );
    final canonical = canonicalDefinition.prepare(
      matched,
      matchedPathParameters: match,
    );
    expect(canonical.route.uri, Uri.parse('/items/original'));
    expect(canonical.route.pathParameters, match);

    for (final path in ['/items/other', '/other/original']) {
      final retargetedDefinition = _definition(
        urlCodec: (encode: (_) => Uri.parse(path), decode: _urlCodec.decode),
        onBind: () => bindings++,
        onBuild: () => builds++,
      );
      expect(
        () =>
            retargetedDefinition.prepare(matched, matchedPathParameters: match),
        throwsA(_failure('invalid_route_url')),
      );
    }
    expect(bindings, 0);
    expect(builds, 0);
  });

  test(
    'snapshots an async guard chain and distinguishes route identities',
    () async {
      const intentId = navigation.VfNavigationIntentId('intent-1');
      const replacementId = navigation.VfNavigationIntentId('intent-2');
      const parentId = navigation.VfRouteEntryId('entry-1');
      const childId = navigation.VfRouteEntryId('entry-2');
      final cancellation = contracts.VfCancellationSignal();
      final query = {'label': 'initial'};
      final chain = [
        const navigation.VfRoute(name: 'root'),
        navigation.VfRoute(name: 'item', queryParameters: query),
      ];
      final request = navigation.VfGuardRequest(
        id: intentId,
        navigatorId: 'primary',
        chain: chain,
        cancellation: cancellation,
      );
      final release = Completer<void>();
      FutureOr<contracts.VfGuardDecision> guard(
        contracts.VfGuardRequest request,
      ) async {
        await release.future;
        expect(request.id, intentId);
        expect(request.id, isNot(replacementId));
        expect(request.navigatorId, 'primary');
        expect(request.chain.map((route) => route.name), ['root', 'item']);
        expect(request.chain.last.queryParameters, {'label': 'initial'});
        return request.cancellation.isCancelled
            ? const navigation.VfGuardDecision.deny()
            : navigation.VfGuardDecision.redirect(
                const navigation.VfRoute(name: 'sign-in'),
              );
      }

      final pending = guard(request);
      query['label'] = 'changed';
      chain.clear();
      cancellation.cancel();
      release.complete();
      expect((await pending).action, navigation.VfGuardAction.deny);
      final redirect = navigation.VfGuardDecision.redirect(
        const navigation.VfRoute(name: 'sign-in'),
      );
      expect(redirect.to?.name, 'sign-in');
      expect(redirect.preservesResult, isFalse);
      const navigation.VfRouteEntry entry = (
        id: childId,
        parentId: parentId,
        navigatorId: 'primary',
        generation: null,
      );
      expect(entry.id, isNot(entry.parentId));
    },
  );

  test(
    'one settlement reports validated values, explicit reasons and failure',
    () async {
      const intent = navigation.VfNavigationIntentId('push');
      const entry = navigation.VfRouteEntryId('committed');
      const foreign = navigation.VfRouteEntryId('foreign');
      final returned = navigation.VfNavigationSettlement<int>(
        intentId: intent,
        decodeResult: (value) => value as int,
      );
      final nullable = returned.result;
      expect(returned.commit(entry), isTrue);
      expect(returned.commit(foreign), isFalse);
      expect(
        returned.settle(navigation.VfNavigationReason.denied, entryId: entry),
        isFalse,
      );
      expect(
        returned.settle(
          navigation.VfNavigationReason.returned,
          entryId: foreign,
          value: 5,
        ),
        isFalse,
      );
      expect(
        returned.settle(
          navigation.VfNavigationReason.returned,
          entryId: entry,
          value: 42,
        ),
        isTrue,
      );
      expect(
        returned.settle(navigation.VfNavigationReason.superseded),
        isFalse,
      );
      expect(await nullable, 42);
      final outcome = await returned.outcome;
      expect(outcome.reason, navigation.VfNavigationReason.returned);
      expect(outcome.intentId, intent);
      expect(outcome.entryId, entry);

      for (final (reason, committed) in [
        (navigation.VfNavigationReason.closed, true),
        (navigation.VfNavigationReason.cancelled, false),
        (navigation.VfNavigationReason.denied, false),
        (navigation.VfNavigationReason.superseded, false),
        (navigation.VfNavigationReason.redirected, false),
        (navigation.VfNavigationReason.replaced, true),
        (navigation.VfNavigationReason.reset, true),
        (navigation.VfNavigationReason.historyRemoved, true),
        (navigation.VfNavigationReason.scopeClosed, false),
        (navigation.VfNavigationReason.routerClosed, true),
      ]) {
        final resultless = navigation.VfNavigationSettlement<int>(
          intentId: intent,
          decodeResult: (value) => value as int,
        );
        if (committed) {
          expect(resultless.commit(entry), isTrue);
        }
        expect(
          resultless.settle(reason, entryId: committed ? entry : null),
          isTrue,
        );
        expect((await resultless.outcome).reason, reason);
        expect(await resultless.result, isNull);
      }

      final rejected = navigation.VfNavigationSettlement<int>(
        intentId: intent,
        decodeResult: (value) => value as int,
      );
      const rejection = contracts.VfFailure(
        code: 'navigation_engine_rejected',
        operation: 'push',
        message: 'The selected router did not commit the route.',
      );
      final engineError = expectLater(
        rejected.result,
        throwsA(same(rejection)),
      );
      expect(
        rejected.settle(
          navigation.VfNavigationReason.failed,
          failure: rejection,
        ),
        isTrue,
      );
      expect(rejected.commit(entry), isFalse);
      await engineError;

      final malformed = navigation.VfNavigationSettlement<int>(
        intentId: intent,
        decodeResult: (value) => value as int,
      );
      expect(malformed.commit(entry), isTrue);
      final checkedResult = expectLater(
        malformed.result,
        throwsA(_failure('invalid_route_result')),
      );
      expect(
        malformed.settle(
          navigation.VfNavigationReason.returned,
          entryId: entry,
          value: 'private data',
        ),
        isTrue,
      );
      expect(
        malformed.settle(
          navigation.VfNavigationReason.returned,
          entryId: entry,
          value: 7,
        ),
        isFalse,
      );
      final failure = await malformed.outcome;
      expect(failure.reason, navigation.VfNavigationReason.failed);
      expect(failure.failure.toString(), isNot(contains('private data')));
      await checkedResult;
    },
  );

  testWidgets(
    'a selected replacement wires a controller and closes its typed entry',
    (tester) async {
      final handles = <navigation.VfRouteHandle<int>>[];
      var binds = 0;
      final provider = _Replacement(
        _definition(onHandle: handles.add, onBind: () => binds++),
      );
      final decoy = _Replacement(_definition());
      addTearDown(provider.dispose);
      addTearDown(decoy.dispose);
      final started = await VfFlutterBootstrap.start(
        config: VfAppConfig(
          appId: 'dev.example.typed',
          selectedEnvironment: 'dev',
          buildMode: VfBuildMode.debug,
          environments: {
            'dev': VfEnvironmentConfig(
              name: 'dev',
              apiBaseUrl: Uri.parse('https://example.test'),
            ),
          },
        ),
        requireRouterMount: true,
        modules: [
          VfModule(
            'replacement',
            providedCapabilities: {
              navigation.VfFlutterCapabilities.router: _routerKey,
              navigation.VfFlutterCapabilities.routerMount: _mountKey,
            },
            registrations: [
              VfRegistration<navigation.VfRouter>.value(
                _routerKey,
                provider,
                bindingId: 'fixture.router',
              ),
              VfRegistration<navigation.VfFlutterRouterMount>.value(
                _mountKey,
                provider,
                bindingId: 'fixture.mount',
              ),
            ],
          ),
        ],
        register: (bind) => bind.value<navigation.VfFlutterRouterMount>(decoy),
      );
      addTearDown(started.close);
      provider.parent = started.runtime.root;
      final router = await started.runtime.require(
        navigation.VfFlutterCapabilities.router,
      );
      final mount = await started.runtime.require(
        navigation.VfFlutterCapabilities.routerMount,
      );
      expect(mount, same(provider));
      expect(
        started.runtime.root.find(
          const VfKey<navigation.VfFlutterRouterMount>(),
        ),
        same(decoy),
      );
      await tester.pumpWidget(
        WidgetsApp.router(
          color: const Color(0xff000000),
          routerConfig: mount.routerConfig,
        ),
      );

      final navigation.VfRoute legacy = navigation.VfRoute(
        name: 'item',
        uri: Uri.parse('/items/legacy'),
      );
      await expectLater(
        router.push<String>(legacy),
        throwsA(_failure('invalid_route_result')),
      );
      expect(binds, 0);
      expect(handles, isEmpty);
      final legacyResult = router.push<int>(legacy);
      await tester.pump();
      expect(find.text('legacy:public:'), findsOneWidget);
      expect(await router.pop(21), isTrue);
      expect(await legacyResult, 21);

      final destination = _ItemDestination((
        id: 'a/b%2F',
        labels: ['one', 'two'],
      ), draft: 'local');
      final typed = router.pushTyped(destination);
      final Future<int?> result = typed;
      await tester.pump();
      expect(find.text('a/b%2F:local:one,two'), findsOneWidget);
      final oldHandle = handles.last;
      await tester.tap(find.text('a/b%2F:local:one,two'));
      await tester.pump();
      expect(await result, 42);
      expect(provider.current, isNull);

      final Future<num?> reopened = router.pushTyped<num>(destination);
      final reopenedValue = expectLater(reopened, completion(99));
      await tester.pump();
      final newHandle = handles.last;
      expect(newHandle.entry.id, isNot(oldHandle.entry.id));
      expect(await oldHandle.close(33), isFalse);
      expect(await newHandle.close(99), isTrue);
      await reopenedValue;
      expect(binds, 3);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

/// Small replacement exercising only the public Flutter and portable seams.
final class _Replacement extends RouterDelegate<Object>
    with ChangeNotifier
    implements navigation.VfRouter, navigation.VfFlutterRouterMount {
  _Replacement(this.definition);

  final navigation.VfRouteDefinition definition;
  late final VfScope parent;
  @override
  late final routerConfig = RouterConfig<Object>(routerDelegate: this);
  navigation.VfPreparedRoute? _prepared;
  navigation.VfRouteScopeBinding? _binding;
  navigation.VfRouteEntry? _entry;
  navigation.VfCloseRouteEntry? _close;
  int _nextEntry = 0;

  @override
  navigation.VfRoute? get current => _prepared?.route;

  @override
  Stream<navigation.VfNavigationEvent> get events => const Stream.empty();

  @override
  Future<T?> push<T>(navigation.VfRoute to) async {
    final prepared = definition.prepare(to, resultType: T);
    final sequence = ++_nextEntry;
    final settlement = navigation.VfNavigationSettlement<T>(
      intentId: navigation.VfNavigationIntentId('push-$sequence'),
      decodeResult: prepared.decodeResult,
    );
    final id = navigation.VfRouteEntryId('entry-$sequence');
    final binding = navigation.VfRouteScopeBinding(
      instanceId: id.value,
      parent: parent,
      registrations: prepared.registrations(),
    );
    _prepared = prepared;
    _binding = binding;
    _entry = (id: id, parentId: null, navigatorId: 'fixture', generation: null);
    settlement.commit(id);
    _close = (id, value) async {
      if (_entry?.id != id) return false;
      _prepared = null;
      _binding = null;
      _entry = null;
      _close = null;
      settlement.settle(
        value == null
            ? navigation.VfNavigationReason.closed
            : navigation.VfNavigationReason.returned,
        entryId: id,
        value: value,
      );
      notifyListeners();
      await binding.close();
      return true;
    };
    notifyListeners();
    return settlement.result;
  }

  @override
  Future<bool> pop<T>([T? result]) async =>
      await _close?.call(_entry!.id, result) ?? false;

  @override
  Future<bool> popRoute() => pop<void>();

  @override
  Future<void> go(navigation.VfRoute to) async =>
      throw UnsupportedError('Fixture push only.');

  @override
  Future<void> replace(navigation.VfRoute to) async =>
      throw UnsupportedError('Fixture push only.');

  @override
  Future<void> setNewRoutePath(Object configuration) async {}

  @override
  Widget build(BuildContext context) {
    final prepared = _prepared;
    final binding = _binding;
    if (prepared == null || binding == null) return const SizedBox();
    return binding.bind(
      prepared.build(context, binding.scope, _entry!, _close!),
    );
  }
}
