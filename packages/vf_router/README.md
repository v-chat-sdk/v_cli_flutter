# vf_router

The official GoRouter adapter implements the portable `VfRouter` contract for Flutter pages. `VfRouterModule.declare` provides the typed router and Flutter mount capabilities. [Replaceable engine contracts](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/rfcs/0004-replaceable-engine-contracts.md)

## Use the adapter

Create one adapter per mounted Flutter Router. Supply the parent VF scope and route definitions, then pass the adapter's `routerConfig` to `MaterialApp.router`. The official `VfFlutterRouterMount` uses this configuration.

```dart
final router = VfGoRouterAdapter(
  parent: runtime.root,
  routes: [
    VfGoRoute(path: '/', name: 'home', builder: (_, _) => const HomePage()),
    VfGoRoute(
      path: '/items/:id',
      name: 'item',
      builder: (context, route) {
        final scope = VfScopeBinding.of(context);
        return ItemPage(scope: scope, id: route.pathParameters['id']!);
      },
    ),
  ],
);

final app = MaterialApp.router(routerConfig: router.routerConfig);

// Call from the mounted app.
final result = await router.push<String>(
  const VfRoute(
    name: 'item',
    pathParameters: {'id': '42'},
    queryParameters: {'tab': 'info'},
    arguments: 'Opened from the catalog',
  ),
);
```

Route builders receive a resolved `VfRoute` inside the page's scope. Use `VfScopeBinding.of` from `vf_flutter` to resolve dependencies and register owned resources. Unmount the Flutter Router, await `router.dispose()`, then close its parent scope. In a typed route builder, `VfRouteVisibility.of(context)` from `package:vf_flutter/navigation_adapter.dart` provides the entry's borrowed visibility listenable for the lifetime of that entry.

For official startup, pass `VfRouterModule.declare` the complete list of definitions. A child definition can call `withPresentation(parentName: 'catalog', transition: VfRouteTransition.fade)`. Its public path includes the parent's full pattern, for example `/catalog/items/:id` beneath `/catalog`. The adapter mounts it under the exact named parent. Deep links prepare and authorize the ancestor chain before opening its scopes. Transition choices are `platform` (the default), `fade`, and `none`.

### Pass typed data to a nested route

Register this definition alongside a parent named `catalog`. Use the URL
for the item ID and the memory codec for an entry label. Each pushed page
receives its own decoded label. A direct URL uses the explicit fallback.

```dart
import 'package:flutter/widgets.dart';
import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_router/vf_router.dart';

final catalogItem = VfRouteDefinition.typed<Uri, String, void>(
  path: '/catalog/items/:id',
  name: 'catalog-item',
  urlCodec: (encode: (uri) => uri, decode: (uri) => uri),
  memoryCodec: (
    encode: (label) => label,
    decode: (payload) => payload as String,
    fromUrl: () => 'Opened from a link',
  ),
  decodeResult: (_) {},
  builder: (_, _, uri, label, _) => Text('${uri.pathSegments.last}: $label'),
).withPresentation(parentName: 'catalog');

Future<void> openCatalogItem(VfRouter router, String label) =>
    router.push<void>(
      VfRoute<void>(
        name: 'catalog-item',
        pathParameters: const {'id': '42'},
        arguments: label,
      ),
    );
```

Open item 42 with “Favorites” and open another entry for item 42 with
“Search”. Back reveals the first entry with “Favorites”. A page can pass
its decoded label into a route-owned controller constructor.

## Navigation and ownership

- `go` replaces the declarative stack and reuses an unchanged addressable entry. `resetTo` opens a fresh entry even at the same URI. `replace` creates a new top instance and preserves the entries beneath it. `push` adds an instance and resolves with its typed result when popped. Replacement, reset, incoming history, and adapter close settle affected pushes with `null` at logical removal. Denial or supersession before dispatch also completes a push with `null`.
- `pop` returns whether Flutter committed removal of the top VF page. A root page, a covered VF page, and a pop veto return `false`. A named destination accepts path and query parameters, and an app URI can carry its own parameters. The adapter returns a `VfFailure` for an invalid or contradictory destination.
- The optional async guard receives the resolved destination and may allow, deny, or redirect it. A newer unresolved request supersedes an older guard. A portable redirect preserves the requested operation and uses the returned destination's arguments. Redirect loops fail before dispatch. Incoming lookup through GoRouter also runs the guard, and its redirect starts a declarative navigation.
- Covering a page keeps its scope alive. Committed removal immediately leaves the logical stack and signals the scope's cancellation token. Flutter's transition completion releases the scope after the outgoing page detaches. An abandoned back gesture leaves the page and scope active.
- The optional diagnostic writer receives safe lifecycle and guard metadata. `diagnosticSnapshot()` contains opaque instance and scope IDs, visibility, and a route count with up to 64 active entries. In-process navigation events and route builders carry the full route data. Portable arguments and results are process-local.

### Protect unsaved edits on page pop

Wrap a `void` result form route in Flutter's `PopScope`. Keep the draft dirty
while asking for confirmation. When the user discards it, clear the dirty
flag, let the form rebuild, then issue the page pop again. Keep an in-page
leave action for cases where a blocked swipe delivers no callback.

```dart
import 'package:flutter/widgets.dart';

Widget protectDraft({
  required bool hasUnsavedEdits,
  required VoidCallback requestDiscardConfirmation,
  required Widget form,
}) => PopScope<void>(
  canPop: !hasUnsavedEdits,
  onPopInvokedWithResult: (didPop, _) {
    if (!didPop && hasUnsavedEdits) requestDiscardConfirmation();
  },
  child: form,
);
```

Apply your draft policy before app actions that call `go`, `replace`, or
`resetTo`. Evaluate browser history and full-document exits separately.
A browser controls leaving the document. Persist important drafts through
the app's storage policy.

## Native access and verification

The `native` getter exposes the underlying `GoRouter` for engine-specific calls. Keep the adapter's `routerConfig` mounted so VF can validate the committed owner chain and keep browser history URL-only. This mount supports both portable navigation and native GoRouter calls. Mounting the bare GoRouter directly bypasses VF's final commit veto and browser history policy.

Use `adapter.native.push<String>('/root-action')` for a declared root
page above the active tab. Closing that page with its typed handle returns
the result to the native push and reveals the retained detail and tab.

VF 1.0 host tests cover native Navigator pop, nested and tab ownership, late guards, result settlement, and Flutter's platform Back dispatch. The Chrome fixture exercises URL history, Back and Forward, reload, protected cold links, and private entry retirement with explicit focus traversal order. The default Flutter Web debug focus traversal assertions remain unisolated. Physical Android and iOS navigation qualification is tracked separately. [VF 1.0 verification matrix](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/vf-1.0-verification-matrix.md)

### Serve path-based browser links

With Flutter's `PathUrlStrategy`, configure the Web host to serve the app
entry point for navigation paths. Keep asset files and API routes on their
intended handlers. Supply the adapter's public `fallback` widget to handle
unmatched application paths.

The Chrome development fixture received the Flutter entry point for both a
valid deep link and an unknown path. The valid path activated the account
and item owners. The unknown path kept its URL, rendered the fallback, and
opened zero route owners. An action on the fallback then opened the known
item normally.

For overlapping sibling paths, declare the more specific literal path
first, such as `items/add` before `items/:itemId`. Pass the original text as
a named route parameter. The path-based Chrome fixture matched percent-encoded
cold input to named navigation and verified final route inputs after a
guard redirect. [Path input evidence](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/research/getx-community-analysis.md#ranked-vf-open-checks-at-halfway)

Completion acceptance includes scope identity and result settlement during replace and rapid reopen, ancestor activation on direct nested Web links, parent retention during child disposal, and protected cold links that wait for session readiness before mounting. Use the same public conformance cases for GoRouter and a reference adapter. [GetX-inspired coverage](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/regression_tests/getx/README.md)

Run from `packages/vf_router` with the workspace resolved offline.

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/nested_navigation_test.dart test/navigation_settlement_test.dart
```

A retained tab can own its text and scroll controllers through its route
scope. The host test enters a draft and scrolls the list, opens two nested
routes, then switches away and returns. It verifies that the original shell,
draft and scroll position survive and that the controllers dispose when the
tab's owner retires. [Retained tab test](test/nested_navigation_test.dart#L1373)
