# reference_router

Engine-free community reference router fixture for P4.8.

## What it proves

- Implements `VfRouter` using only public VF ports (`package:vf_flutter/navigation_adapter.dart`, `package:vf_flutter/vf_flutter.dart`, and `package:flutter/widgets.dart`).
- Uses an in-memory route stack, `VfRouteDefinition`, per-instance `VfRouteScopeBinding`, and a simple `ValueListenableBuilder` widget (`ReferenceRouterView`) without introducing a second production router engine.
- A stack reset or incoming URL is applied through `go`. Each displaced push settles with `null` when its entry leaves the logical stack, even while scope cleanup remains pending. Closing the adapter settles every remaining result and waits for its owned scopes to finish cleanup.
- Passes the exact shared `VfNavigationConformanceSuite` from `vf_testing`, plus route-scope isolation, guard deny/redirect/cancellation/loop, sanitized diagnostics, and typed `VfModule` readiness and route ownership checks.
- Resolves and compiles independently outside the workspace with **no** `vf_router`, **no** `go_router`, and **no** host/CLI/DevTools/MCP packages in its runtime closure.

Applications declare the adapter with `ReferenceRouterAdapter.declare(routes: ...)` and pass the module to startup. Readiness callbacks can require the typed `VfFlutterCapabilities.router` capability to hydrate a route from its URI. VF owns the singleton and closes its route scopes with the runtime.

## Outside-workspace verification

Stage local unpublished VF packages into a disposable parent outside the workspace using `compatibility_tests/standalone_cli/stage_local_sources.dart`:

```sh
dart run compatibility_tests/standalone_cli/stage_local_sources.dart <outside-workspace-parent> vf_flutter vf_testing
```

Copy `compatibility_tests/reference_router` into the staged directory without its local `pubspec_overrides.yaml`, lockfile, or `.dart_tool`. Rewrite `vf_flutter` and `vf_testing` to `../vf_flutter` and `../vf_testing` in the disposable copy only, then run:

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/navigation_conformance_test.dart
flutter pub deps --no-dev
```
