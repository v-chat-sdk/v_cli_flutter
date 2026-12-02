# System architecture

VF is designed for new Flutter apps. GetX compatibility and coexistence are outside the architecture's requirements, and GetX is excluded from the runtime dependency graph. [Scope decision](rfcs/0003-getx-migration-deferral.md)

## Composition model

The umbrella `v_cli_flutter` installs all official runtime modules. `vf_flutter` composes the mandatory Flutter foundation (`vf_core`, `vf_contracts`, `vf_config`, `vf_logger`, `vf_diagnostics`). `vf_core` is the pure Dart minimum and may depend on small portable contracts/utilities. Pure Dart consumers may explicitly install portable diagnostic/logging implementations. Host CLI, MCP, and testing tools stay outside app runtime dependencies. The DevTools extension is distributed as development tooling/assets. The [MVP execution specification](docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan) orders the implementation and evidence across the 18 package boundaries.

Full install -> umbrella -> official feature modules + foundation. Custom install -> vf_flutter + selected feature modules or community adapters. The CLI generates an application-local facade and a static module list in both modes. Direct non-CLI installation remains supported. Dart required dependencies cannot be selectively removed while their requiring package remains installed; true exclusion changes composition and must be verified in a standalone application.

## Dependency direction

Arrows below mean allowed dependency direction, not a finalized pubspec. `vf_contracts` must never depend on implementation packages. Keep the graph acyclic and check both direct and transitive dependencies.

| Package | Allowed VF dependencies / constraints |
|---|---|
| vf_contracts | None; portable interfaces and protocol DTOs |
| vf_core | vf_contracts; optional diagnostic port, never engine implementation |
| vf_config | vf_contracts; no CLI or Flutter dependency |
| vf_diagnostics | vf_contracts; no core/feature dependency |
| vf_logger | vf_contracts; portable console, memory and injected sinks. Standalone native persistence is Post-MVP. |
| vf_flutter | vf_core, vf_contracts, vf_config, vf_logger, vf_diagnostics; Flutter SDK |
| vf_state | vf_core, vf_contracts, Flutter SDK and Signals. The standalone state package keeps the other VF feature engines out of its runtime graph. |
| vf_router | vf_flutter, vf_core, vf_contracts; GoRouter |
| vf_dio | vf_core, vf_contracts; Dio, no Flutter |
| vf_i18n | vf_flutter and vf_contracts. Prove generation-free keyed localization with only needed dependencies. Optional typed Slang generation follows Post-MVP. |
| vf_storage | vf_flutter, vf_contracts; platform storage engines |
| vf_cache | vf_core, vf_contracts; no required HTTP or storage implementation |
| v_cli_flutter | foundation + six official feature packages; optional extension SDK re-export if useful |
| vf_testing | contracts/core and dev/test tools; split portable and Flutter helpers if needed |
| vf_mcp | portable contracts/protocol and host tooling; no Flutter SDK |
| vf_cli | vf_contracts, vf_mcp (host library), other portable dependencies as justified; never Flutter SDK |
| vf_devtools | contracts/protocol; DevTools SDK/tooling and Flutter where required; no dependency from core |

Do not introduce a direct feature-to-feature dependency that defeats exclusion. Cross-feature integrations belong in the composition root or explicit bridge adapters. Keep runtime interfaces outside their engine implementation package. Expose native engine access as an escape hatch without leaking engine types into portable contracts.

The Flutter-facing navigation seam in `vf_flutter/navigation_adapter.dart` exports `VfRouteDefinition` and `VfRouteScopeBinding`. The portable navigation intent and lifecycle contracts remain in pure Dart `vf_contracts`.

## Platform boundary

Use the same public runtime API across Android, iOS and Web. The internal MVP closeout requires iOS simulator and Web evidence under [D30](DECISIONS.md#product-scope-decisions-after-phase-0). Isolate platform I/O in adapters and conditional imports. Browser-compatible runtime packages cannot import `dart:io` unconditionally. The authorized local host collects development JSONL for the supported targets. Document platform-specific implementation limits and verify actual behavior per target. Desktop app support follows after the MVP. [Platform acceptance gates](docs/decisions/mvp-roadmap.md#mvp-platform-requirements)

Generated environments use separate mobile app identities and Web origins, with app-and-environment namespaces for VF-managed data. The CLI maps the environment to the target configuration and supplies public, validated values to the runtime's typed API. Environment and build mode are independent. Host logs and inspection sessions carry application, environment, running instance and diagnostic session identity. [Environment isolation](rfcs/0006-environment-isolation.md)

## Runtime ownership

An explicit application root owns child scopes. Session, feature, route-instance, widget and test scopes have distinct identity, parent, ownership and disposal. Resolution traverses local and ancestor registrations according to documented export rules. Multiple live sibling scopes are supported; never use a global scope stack as implicit ownership. Constructor injection is preferred. External objects are not destroyed unless ownership is explicitly transferred.

Scopes automatically inherit visible ancestor registrations and require an explicit override to shadow the same typed key. Overrides affect the child and its descendants. A singleton resolves dependencies from its owning scope, even when a child triggers initialization. A managed factory instance belongs to the effective requesting scope. Runtime inspection reports the selected binding, its registration scope and the instance owner. See the [DI scope and inspection specification](rfcs/0005-di-scope-overrides.md).

Lifecycle: configuration validation -> module graph validation -> deterministic registration -> async initialization -> ready -> operation -> cancellation/child disposal -> dependency-aware disposal of owned resources -> closed. Dispose dependents first and use reverse acquisition order for independent resources. Define intermediate failure rollback, idempotence, error aggregation and stale async-result handling. Registration, creation and visibility are distinct. App backgrounding, route visibility and disposal are distinct concepts. Flutter termination is not guaranteed to invoke graceful disposal; persist essential state at appropriate times.

Closure waits for disposal of previously acquired owned resources. Pending factory requests are logically cancelled, and any late physical completion follows the agreed ownership and error reporting policy. [Async factory cancellation](rfcs/0005-di-scope-overrides.md#async-factory-cancellation-and-scope-disposal)

## Extension model

Adapters are ordinary packages with static module factories. Modules declare stable IDs, provided and replaced capabilities, requirements and supported targets. VF validates the graph before initialization. Official and community modules implement the same public contracts. [Community adapter decision](rfcs/0007-community-adapters.md).

Portable feature code uses common contracts with documented behavior. Adapters declare advanced capabilities where support varies by engine or platform. If the app requires an unavailable capability, configuration fails before initialization. Engine-specific APIs are available through the relevant adapter. VF owns scope, lifecycle and diagnostics across adapters. An app that excludes `vf_router` can use its own navigation with explicit widget and feature scopes. See the [replaceable-engine contract boundaries](rfcs/0004-replaceable-engine-contracts.md).

## Diagnostics topology

All framework-owned services emit structured events via injected diagnostic/log ports. A no-op implementation avoids runtime instrumentation costs when disabled. `vf_diagnostics` owns the bounded event/snapshot registry, redaction, correlation, stable IDs and schema policy. `vf_logger` routes approved records to console, bounded memory and injectable sinks. The host persists the events it receives and reports disconnection, interruption or detectable gaps. CLI, the local read-only MCP process and the discovered DevTools extension independently select the same authorized development session through the proved local paths and use one protocol. Prototype transport and session discovery before adding any infrastructure. Restrict inspection to explicitly exposed safe state and omit release endpoints. [Diagnostic protocol](rfcs/0002-diagnostics-and-host-inspection.md)

## API and versioning

Start with coordinated pre-1.0 versions across official packages. Choose supported Dart/Flutter versions from actual compatibility results. Curate exports; no duplicate class names. Document public contracts and compatibility. Major behavior changes require an RFC. Package versions are resolved by Pub; coordinated versions do not guarantee compatibility without independent consumer tests.

## Architecture acceptance

- Full app and minimum Flutter app compile independently; pure Dart runtime tests without Flutter SDK imports.
- All six feature exclusions work when the remaining graph permits them; test selected combinations and each exclusion in isolated consumers.
- Custom adapters can live outside the monorepo and use only documented extension contracts.
- Scope/resource regressions pass across routing, state and async HTTP.
- Host CLI installs and operates without Flutter package dependencies (Flutter SDK executable required for Flutter commands).
- No debug endpoint or sensitive diagnostic content in release tests; cross-platform limitations documented.
