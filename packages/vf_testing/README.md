# vf_testing

**Status:** Portable P2.6 utilities and navigation conformance implemented. The minimal Flutter consumer fixture (`compatibility_tests/minimal_flutter`) awaits P2.5 merge.

Classification: Development/test tooling (pure Dart library, no engine or `package:test` runtime dependency).

## Responsibility

Provide isolated `VfRuntime` test helpers, explicit override helpers, deterministic async and clock fixtures, scope leak assertions, and reusable portable `VfRouter` and `VfHttpClient` conformance suites for official and community adapters.

## Dependency boundary

- Runtime dependencies: `vf_contracts`, `vf_core`.
- Dev dependencies: `lints`, `test`.
- `lib/` does not import `package:test` or Flutter/engine packages; all checks use behavior-neutral `Future`s, structured reports, and `AssertionError`.

## Public API

- `VfTestRuntime` (`lib/src/test_runtime.dart`): starts and closes isolated `VfRuntime` instances with optional explicit child `overrides`, plus `vfOverrideValue`, `vfOverrideSingleton`, and `vfOverrideFactory`.
- `ControlledCompletion<T>` (`lib/src/controlled_completion.dart`): deterministic async gate (`started`, `start()`, `complete()`, `completeError()`) for controlling acquisition, disposal, and cancellation races without arbitrary delays.
- `TestClock` (`lib/src/test_clock.dart`): manually advanced fake clock (`now`, `call()`, `advance()`, `set()`, `delay()`, `schedule()`).
- Scope assertions (`lib/src/scope_assertions.dart`): `assertScopeOpen`, `assertScopeClosed`, `assertScopeClean`, `assertScopeActiveResources`, `assertScopeDisposals`, `expectVfFailure`, and `assertScopeRejectsAfterClose`.
- Navigation conformance (`lib/src/navigation_conformance.dart`, `lib/src/navigation_conformance_report.dart`): `VfNavigationConformanceSuite` and `VfNavigationConformanceReport` exercise portable `VfRouter` operations (`go`, `push`, `pop`, `replace`), route data, bounded settlement during repeated same-URI replacement, distinct per-instance IDs, single committed removal, visibility transitions, and `VfScope` route-instance ownership.
- `VfTestEventCollector` (`lib/src/test_event_collector.dart`) receives admitted events for one test run and case. Run the case with `collector.begin().run(...)` and supply `collector.record` to the app's event sink. The bounded report can require operation names and exact counts of expected failure codes. It includes matching safe events, unexpected failures, missing evidence and loss counters. Unit and widget tests can use it in process.

## Usage

```dart
final suite = VfNavigationConformanceSuite(
  createRouter: MyRouterAdapter.new,
  disposeRouter: (router) => (router as MyRouterAdapter).dispose(),
);
await suite.verify();
```

## Verification

Run from `packages/vf_testing/`:

```sh
dart fix --apply
dart format .
dart analyze
dart test test/isolated_runtime_test.dart test/navigation_conformance_test.dart
```

## HTTP conformance

Import `package:vf_testing/http_loopback.dart` in host-side tests and call
`verifyVfHttpClientConformance` with a fresh-client factory and its disposer.
The fixture runs real loopback requests and checks portable JSON and text,
status/header mapping, redaction, malformed responses, and caller and owner
cancellation. Both the Dio and community HTTP adapters run this suite. Test
engine-specific capabilities separately on the targets where they are
advertised.
