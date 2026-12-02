# RFC 0004 — Replaceable engine contracts

**Status: Owner direction recorded during EGM requirements clarification.** Proposed API names, exact semantics and capability declarations require prototype validation and conformance tests. The implementation gate remains paused. [Decision D22](../DECISIONS.md#product-scope-decisions-after-phase-0)

## Common contracts and advanced capabilities

Define portable contracts for behavior VF can specify and test across compliant adapters. Application code using only that common surface should work as written when it switches adapters. Keep each contract small enough to implement and test. Use mature defaults and retain native APIs for capabilities whose semantics belong to the engine. Code using an engine's native API is tied to that engine.

Adapters declare advanced capabilities where support varies. Validate an app's required capabilities against the selected adapter and target before initialization. Missing requirements produce a configuration error that identifies the adapter, capability and target. Use a simple declaration backed by the existing capability validation contract. The prototype will establish the shape of the declaration and how target-specific support is determined.

| Module | Proposed portable contract | Official default | Engine-specific access |
|---|---|---|---|
| Navigation | `VfRouter` | GoRouter | Via the adapter |
| HTTP | `VfHttpClient` | Dio | Via the adapter |
| Localization | `VfLocalization` | Slang for the planned typed workflow, with generation-free localization as specified | Via the adapter |
| Storage | `VfStorage` | Official preferences and secure storage adapters | Via the adapter |
| Cache | `VfCache` | VF's default cache implementation | Implementation-specific access |
| Logging | `VfLogSink` | VF's default logger and sinks | Sink-specific access |
| State | VF reactive API | Signals | Via the Signals integration, subject to interoperability limits |
| DI and lifecycle | VF runtime | VF implementation | Fixed runtime with public extension contracts |

VF owns dependency scopes, lifecycle, registered resources and the shared log and diagnostic policy. A replacement log sink still receives events through the approved redaction and correlation policy. State interoperability lets code using other state models participate through appropriate lifecycle and diagnostic hooks. Signals, Bloc and Riverpod retain their own programming models and semantics.

## Navigation contract

Every compliant router adapter provides the following on the targets it supports.

- `push`, `pop`, `replace` and declarative `go` with documented semantics.
- Named routes, basic portable route declarations, and path and query parameters.
- Navigation arguments and results, and current route information.
- Asynchronous guards and redirects.
- Navigation lifecycle events sufficient for VF to own route-instance dependency scopes, controller initialization and disposal, and registered resources.
- Structured logs and bounded, redacted navigation diagnostics through VF's shared protocol. CLI, DevTools and MCP consume that data through the existing inspection architecture. [Inspection RFC](0002-diagnostics-and-host-inspection.md)

Nested navigation, persistent tabs, typed route generation, browser history integration, state restoration, custom transitions and advanced deep links can be declared as advanced capabilities. The official GoRouter adapter targets the full navigation roadmap, with support claimed per capability and platform after integration tests. Alternative routing packages can be supported through community adapters.

D27 requires the official GoRouter MVP to demonstrate Android system Back, iOS committed and cancelled Cupertino back gestures and Web URL synchronization, browser Back/Forward, basic deep links and refresh. Community adapters declare the advanced capabilities they support under the existing portable contract. Verify the public reference adapter without GoRouter and run it and the official adapter against the same portable conformance cases. See P3.2, P4.8 and the generated-app gate in the [MVP execution specification](../docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan). [MVP platform requirements](../docs/decisions/mvp-roadmap.md#mvp-platform-requirements)

The adapter reports actual route changes, including platform-driven back navigation on supported targets. Support for the browser's full URL history workflow is a separate capability. VF uses unique route-instance identity rather than a route name or URL as an ownership key. Two instances of the same route can own different controllers and resources. Distinguish a committed removal from a route becoming hidden. [Ownership RFC](0001-runtime-contracts-and-ownership.md)

Native engine access preserves advanced functionality. A native operation that bypasses the events VF relies on can prevent resource cleanup. Prototypes must establish which native paths remain observable, and adapter documentation must explain the tested automatic scope behavior and when app-owned explicit scopes are needed.

## Composition and community use

Apps can keep GoRouter, select a compliant community adapter, or exclude `vf_router` and use their own navigation. In the last case the app can mount or close explicit widget and feature scopes and continue using VF DI, state, lifecycle and diagnostics. Automatic route scopes and navigation inspection require a compliant adapter. Replacing an adapter in the full installation retains its installed dependency graph. For true exclusion, verify that a custom composition and community adapter can use the portable API without picking up the official engine. Confirm contract placement in the prototype against the existing pure Dart and Flutter boundaries.

Publish router contracts, adapter authoring documentation, reference implementations and reusable `vf_testing` conformance tests. A small independent reference fixture can test the extension contract without maintaining a second official routing engine.

## Acceptance and open design work

- Pass the same portable navigation scenarios with GoRouter and an independent adapter fixture using public APIs. Cover parameters and arguments, results, current route, operation semantics, async guard and redirect races, and clear errors for unsupported required capabilities.
- Prove distinct scopes for repeated routes, correct ownership across replace and declarative navigation, and exactly-once cleanup after committed removal, including platform back. Verify what native engine operations the adapter observes.
- Verify normalized, redacted navigation events and snapshots with the shared diagnostic contract. Validate live CLI, DevTools and MCP parity once the corresponding host integrations are available.
- Verify a custom composition without `vf_router` or GoRouter can use native navigation and explicit VF scopes, and a community adapter can be used from outside the workspace. Report GoRouter's advanced capability results by engine version and platform.
- Use actual prototypes to decide public signatures, result behavior and event order for `replace` and `go`, instance identity mapping, capability metadata and the location of Flutter-specific shared types. Extend each module's portable surface as its own behavior and conformance tests warrant it.
