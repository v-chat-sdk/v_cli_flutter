# VF 1.0 Concepts Review — Structural Lens

- **Mode:** BRAINSTORM (concepts altitude)
- **Lens:** `structural` (long-term coupling, package boundaries, native vs. portable contracts, official vs. community generators, package graph, and public API footprint)
- **Date:** 2026-11-26
- **Review status:** Complete (all common inputs, standards, persona, and structural-lens source anchors were read directly)
- **Prior transcript / memory disclosure:** None. This session received no prior transcript, memory, or sibling reviewer context and performed no searches for them.

---

## Executive Summary

VF's internal MVP established a disciplined 18-package acyclic graph enforced by `tool/workspace_check.dart`, pure-Dart runtime/contract separation (`vf_contracts`, `vf_core`, `vf_cli`), and a verified engine-free router seam (`vf_flutter/navigation_adapter.dart` + `compatibility_tests/reference_router`).

At VF 1.0 concepts altitude, however, **three blocking architectural coupling issues** must be resolved before formal design drafting begins:

1. **Unplaced VF 1.0 cross-cutting subsystems** (`VF` facade, `VF.session.reset()` / account switch, persistent cache/journal, offline sync/connectivity) currently have no assigned home in the 18-package DAG and cannot operate portably over today's minimal `VfCache` / `VfStorage` contracts without breaking exclusion guarantees or forcing concrete adapter downcasts.
2. **Official vs. community generator boundary and CLI wiring duplication**: `vf_plugin_sdk` is a runtime-app package, whereas community generators are host-only declarative data; meanwhile `vf_cli` already duplicates `v_cli_flutter`'s curated exports and six module declarations—and custom-generated apps have **already drifted**, silently losing router, controller, storage, and cache inspection.
3. **Engine-specific leaks across official boundaries**: Official DI keys exist only inside `v_cli_flutter`, generated `lib/main.dart` hard-casts `VfRouter` to `VfGoRouterAdapter` (breaking drop-in router replacement), `vf_state` and `v_cli_flutter` re-export 39 / 3 raw `signals_flutter` symbols into VF's SemVer surface, and `vf_storage` bundles `shared_preferences` and `flutter_secure_storage` in one package with mobile-only target checks.

Resolving these three structural seams up front—while preserving the fixed local SDK (`Flutter 3.50.0`, `Dart 3.14.0`), explicit ownership model, six-target acceptance policy, and pre-release deferrals—will prevent compounding maintenance debt across VF 1.0 implementation.

---

## Evidence Baseline Separation

| Category | Current Checkout State (Verified from Source and Records) |
| --- | --- |
| **Implemented behavior** | 18 workspace packages; pure-Dart `vf_contracts`, `vf_core`, `vf_config`, `vf_diagnostics`, `vf_logger`, `vf_http`, `vf_cache`, `vf_plugin_sdk`, `vf_testing`, `vf_mcp`, `vf_cli`; zero-dependency `vf_devtools` asset carrier (`tool/vf_devtools_app/` builder outside workspace); flat `VfRouteDefinition` + `VfRouteScopeBinding` seam in `vf_flutter/navigation_adapter.dart`; static `VfPluginRegistration` compiling to `VfModule`; additive `FeatureScaffold` + `GeneratedFileTransaction` in `vf_cli`; hardcoded custom module declarations in `project_generator.dart`. |
| **Retained test evidence** | Internal MVP closeout (`D30`, `docs/testing/mvp-verification.md#internal-closeout`): 78/78 scoped cases accepted (36 iOS simulator, 30 Playwright Web, 12 shared host); `tool/workspace_check.dart` passing on 18 members; `compatibility_tests/reference_router` proving GoRouter-free conformance on 8 flat navigation cases; `compatibility_tests/composition/verify_consumer_graphs.dart` proving full, minimal, and one custom (`--exclude=http,router`) graph. |
| **Implementation gaps** | No `VF` facade; no `VF.session` coordinator or `VfSessionParticipant` contract; no persistent cache, mutation journal, connectivity, or sync queue; no shared declarative generator SDK or connected page/route/DI wiring; no nested `VfRouteDefinition` or per-route guards; no portable conformance suites for HTTP, storage, cache, i18n, or session reset; custom-generated apps omit module inspectors registered in `VfOfficialModuleSet`. |
| **Platform & host gaps** | Android staging/prod live runs and VS Code / IntelliJ live runs remain deferred from `D30` (53 open catalog cases); macOS, Windows, and Linux app targets and Windows/Linux standalone CLI hosts have zero runtime/build evidence; `vf_storage` capabilities hardcode `android`/`ios` (secure) and `android`/`ios`/`web` (preferences), excluding desktop targets; `ProjectGenerator` hardcodes `android,ios,web` platforms. |

---

## Actual Inputs Read

### Persona, Standards, and Packet
- `$HOME/.codex/AGENTS.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/agents/structural.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/feature-spec-standard.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/heilmeier-standard.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/zoom-out-standard.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/re-implementation-standard.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/implementation-readiness-standard.md`
- `docs/designs/vf_ecosystem/reviews/concepts/review_input.md`

### Common Repository Inputs
- `AGENTS.md`, `README.md`, `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `ROADMAP.md`, `STATUS.md`
- `docs/designs/vf_ecosystem/concepts_brief.md`
- `docs/designs/vf_ecosystem/vf-1.0-acceptance.md`
- `docs/designs/vf_ecosystem/generation-tools.md`
- `docs/testing/mvp-verification.md`
- `docs/designs/v_cli_flutter/v_cli_flutter.md` (including `Post-MVP work and release gates`)
- `docs/research/getx-community-analysis.md`, `docs/research/getx-feature-comparison.md`, `docs/research/getx-cli-analysis.md`, `docs/research/getx-issue-coverage.json`, `regression_tests/getx/README.md`
- `rfcs/0003-getx-migration-deferral.md`

### Structural Lens Anchors and Inspected Source
- Workspace and all 18 package manifests: `pubspec.yaml`, `packages/{v_cli_flutter,vf_cache,vf_cli,vf_config,vf_contracts,vf_core,vf_devtools,vf_diagnostics,vf_flutter,vf_http,vf_i18n,vf_logger,vf_mcp,vf_plugin_sdk,vf_router,vf_state,vf_storage,vf_testing}/pubspec.yaml`
- `rfcs/0004-replaceable-engine-contracts.md`
- `packages/vf_plugin_sdk/{README.md,lib/vf_plugin_sdk.dart,lib/src/plugin_registration.dart,lib/src/plugin_metadata.dart,lib/src/plugin_context.dart}`
- `packages/vf_core/lib/{vf_core.dart,src/module_declaration.dart,src/module_order.dart}`
- `packages/vf_cli/lib/{vf_cli.dart,src/project/module_selection.dart,src/project/project_generator.dart,src/project/feature_scaffold.dart,src/commands/create_command.dart,src/commands/generate_command.dart}`
- `packages/vf_testing/{README.md,lib/vf_testing.dart,lib/src/test_runtime.dart,lib/src/scope_assertions.dart,lib/src/navigation_conformance.dart}`
- Public barrels and seams: `packages/v_cli_flutter/lib/{v_cli_flutter.dart,src/official_module_set.dart,src/full_app.dart}`, `packages/vf_flutter/lib/{vf_flutter.dart,navigation_adapter.dart,src/route_definition.dart,src/flutter_bootstrap.dart}`, `packages/vf_contracts/lib/{vf_contracts.dart,src/capability.dart,src/vf_router.dart,src/vf_storage.dart,src/vf_cache.dart,src/vf_http_client.dart,src/vf_localization.dart}`, `packages/vf_state/lib/{vf_state.dart,src/vf_controller.dart}`, `packages/vf_router/lib/{vf_router.dart,src/go_router_adapter.dart,src/vf_go_route.dart}`, `packages/vf_storage/{README.md,lib/vf_storage.dart,lib/src/preferences_adapter.dart,lib/src/native_secure_storage_adapter.dart}`, `packages/vf_cache/{README.md,lib/vf_cache.dart}`, `packages/vf_http/{README.md,lib/vf_http.dart}`, `packages/vf_i18n/lib/vf_i18n.dart`, `packages/vf_config/lib/vf_config.dart`, `packages/vf_diagnostics/lib/vf_diagnostics.dart`, `packages/vf_logger/lib/vf_logger.dart`, `packages/vf_mcp/lib/vf_mcp.dart`, `packages/vf_devtools/README.md`
- Graph & conformance fixtures: `tool/workspace_check.dart`, `compatibility_tests/composition/verify_consumer_graphs.dart`, `compatibility_tests/reference_router/{pubspec.yaml,lib/reference_router.dart,lib/src/reference_router_adapter.dart}`

---

## Findings Summary

| ID | Category | Severity | Owner Decision? | Summary |
| --- | --- | --- | --- | --- |
| **STR-01** | Blocking architectural issue | Blocker | **Yes** | Unplaced VF 1.0 subsystems (`VF` facade, session reset, persistent cache, offline sync/connectivity) threaten the 18-package DAG and minimal/custom exclusion |
| **STR-02** | Blocking architectural issue | Blocker | **Yes** | Host declarative generator contracts lack a clean boundary from runtime `vf_plugin_sdk`, and duplicated module/export wiring in `vf_cli` has already drifted |
| **STR-03** | Blocking architectural issue | Blocker | **Yes** | Engine coupling leaks across boundaries: `v_cli_flutter`-only DI keys, concrete `VfGoRouterAdapter` cast in generated `main.dart`, 39 raw Signals exports, and bundled `vf_storage` engines |
| **STR-04** | Required VF 1.0 functionality | Major | No | Capability declarations hardcode mobile/Web targets, `ProjectGenerator` hardcodes 3 platforms, and multi-capability module replacement silently disables sibling capabilities |
| **STR-05** | Required VF 1.0 functionality | Major | No | `vf_testing` lacks Flutter/facade separation enforcement and conformance suites for 5 of 6 engines plus P0 routing cases (`GX-NAV-01`..`07`) |
| **STR-06** | Required VF 1.0 functionality | Major | No | Public API footprint leaks skeleton `*PackageName` constants, internal `vf_storage` backends, asymmetric `VfCache`/`VfStorage` re-exports, and a flat-only `VfRouteDefinition` |
| **STR-07** | Required VF 1.0 functionality | Major | No | Inspection registration is fragmented across `vf_flutter`, `v_cli_flutter`, and `vf_plugin_sdk`; DevTools carrier packaging (~44 MB) and `client` allowlist need hardening for 1.0 |
| **STR-08** | Implementation or prototype verification | Major | No | Template engine, Dart registry mutation mechanism, and current-project page maintenance (`GX-CLI-01`) remain unverified by prototype on standalone Dart 3.14 CLI |
| **STR-09** | Non-blocking improvement | Nit | No | Concepts brief lacks explicit rejected architectural alternatives, maintenance cost/milestone envelope (Heilmeier), and full 6-exclusion automation in `verify_consumer_graphs.dart` |
| **STR-10** | Deferred functionality | Nit | No | Keep deferred boundaries (`vf upgrade`, migrations, executable remote CLI plugins, GetX compatibility, universal state replacement) strictly out of 1.0 schemas |

---

## Detailed Findings

### STR-01 — Unplaced VF 1.0 cross-cutting subsystems threaten the 18-package DAG and exclusion guarantees

- **Category:** Blocking architectural issue
- **Severity:** Blocker
- **Owner-level decision:** **Yes** — Deciding whether VF 1.0 stays at 18 packages or introduces a dedicated optional `vf_sync` package, and whether `VF` facade feature accessors live as per-feature Dart extensions vs. generated local facades, directly changes the public package surface, install graph, and developer API across full, minimal, and custom apps.
- **Evidence:**
  - `ARCHITECTURE.md` (lines 15–36) and `tool/workspace_check.dart` (lines 23–69) enforce a strict acyclic graph where `vf_flutter` depends only on the 5 foundation packages (zero feature engines) and feature packages never depend on each other.
  - `docs/designs/vf_ecosystem/concepts_brief.md` requires: (a) a context-free `VF` facade covering DI, navigation, presentation hosts, HTTP, storage, secure storage, cache, connectivity, sync, config, i18n, theme, logging, and diagnostics (lines 36–54); (b) persistent cache, durable mutation journal, connectivity, synchronization, and conflict resolution (lines 134–148); and (c) provider-independent `VF.session.reset()` / `VF.session.switchAccount(...)` coordinating HTTP/refresh/retry cancellation, sockets, controllers/scopes, pending mutations, cache, storage, credentials, overlays, and navigation (lines 150–158).
  - `docs/research/getx-issue-coverage.json` (lines 458–462, 998–1005, 1278–1282) assigns `GX-SYNC-01` and `GX-STORE-01` to an unplaced `"sync workstream"`.
  - `packages/vf_contracts/lib/src/vf_cache.dart` (lines 1–6) defines synchronous-only `VfCache` (`Object? read`, `void write`), and `packages/vf_contracts/lib/src/vf_storage.dart` (lines 1–7) defines only `read`/`write`/`remove`—omitting `clear()`, `keys()`, and namespace/session scoping (which exist only on concrete `VfPreferencesAdapter` and `VfNativeSecureStorageAdapter`).
- **Implications (Coupling & Long-Term Tech Debt):**
  - Placing `VF` facade feature members, sync queues, or session cleanup logic inside `vf_flutter` or `vf_core` without port inversion will either drag optional engines into minimal/pure-Dart consumers (violating D03/D04/D07) or require brittle dynamic downcasts.
  - Conversely, placing `VF` facade only in `v_cli_flutter` breaks full/minimal/custom API parity (`concepts_brief.md` line 52), while generating facade code into every app's `lib/framework/vf.dart` shifts framework maintenance into user repositories.
  - Because `VfCache` is synchronous and `VfStorage` has no `clear()` or session-scoping contract, neither persistent caching nor provider-independent `VF.session.reset()` can be implemented cleanly through today's portable contracts.
- **Simplest Recommendation & Maintainability Requirement:**
  - Define small, segregated portable ports in `vf_contracts`: `VfSessionParticipant` (ordered fence/cancel/clear hook with session generation ID), `VfConnectivity`, `VfSyncQueue` / `VfConflictResolver`, `VfPresentationHost`, an async persistent cache/journal contract (`VfPersistentCache` / `VfMutationJournal`, or `FutureOr` evolution of `VfCache` if justified), and scoped `clear()` / child-namespace creation on `VfStorage` (or `VfScopedStorage`).
  - Place the pure-Dart `VfSessionCoordinator` (session generation fencing + serialized reset orchestration over `VfScope` and registered `VfSessionParticipant`s) inside `vf_core`, keeping it 100% engine-free.
  - Place the core `VF` default-runtime facade (`initialize`, `runtime`, `put`, `lazyPut`, `find`, `isRegistered`, `config`, `logger`, `diagnostics`, `session`) in `vf_core` / `vf_flutter`, and expose optional feature convenience (`VF.router`, `VF.http`, `VF.storage`, `VF.cache`, `VF.i18n`, `VF.sync`, `VF.overlay`) via **typed Dart extensions** exported by each feature package (resolving by capability/key on the active default runtime with target-aware missing-capability errors). Full, minimal, and custom apps then use the exact same `VF` facade class without pulling excluded engines.
  - Explicitly decide via RFC whether offline sync/journal/connectivity lives as a new optional pure-Dart package (`vf_sync`, depending only on `vf_core` + `vf_contracts`) rather than bloating `vf_cache`, `vf_storage`, or `vf_http`.
- **Required Future Evidence:**
  - Updated `tool/workspace_check.dart` and independent consumer graph checks proving minimal/custom apps using `VF` facade and `VF.session.reset()` pull zero excluded engines.
  - Conformance test proving `VF.session.reset()` clears a community `VfStorage` and `VfCache` adapter solely through portable ports without concrete adapter casts (`GX-SESSION-01`).

---

### STR-02 — Host declarative generator contracts lack a clean boundary from runtime `vf_plugin_sdk`, and duplicated CLI module wiring has already drifted

- **Category:** Blocking architectural issue
- **Severity:** Blocker
- **Owner-level decision:** **Yes** — Separating host-only declarative generator contracts from runtime `vf_plugin_sdk` and moving canonical `VfModule` factories out of `v_cli_flutter` into each official feature package changes package boundaries for both community generator authors and custom-composition app developers.
- **Evidence:**
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 93–110) specifies that official, local team, and distributed community generators share one public declarative generation SDK, operations, validation, and preview/transaction workflow while keeping host tooling outside application runtime dependencies.
  - `packages/vf_plugin_sdk/pubspec.yaml` (lines 1–15) and `packages/vf_plugin_sdk/lib/vf_plugin_sdk.dart` (lines 1–20) are strictly an **app-runtime** pure-Dart package (`vf_contracts` + `vf_core`), allowed inside `v_cli_flutter` (`tool/workspace_check.dart` line 56). Meanwhile `vf_cli` is restricted to `{'vf_contracts', 'vf_mcp'}` (`tool/workspace_check.dart` line 67).
  - Duplication and **active drift** between `v_cli_flutter` and `vf_cli`:
    - `packages/vf_cli/lib/src/project/module_selection.dart` (lines 86–127) manually mirrors the exact `show`/`hide` export lists of `packages/v_cli_flutter/lib/v_cli_flutter.dart` (lines 13–48).
    - `packages/vf_cli/lib/src/project/project_generator.dart` (`_customDeclarations`, lines 737–851) duplicates all six module factories from `packages/v_cli_flutter/lib/src/official_module_set.dart` (lines 98–253)—and they have **already diverged**: `VfOfficialModuleSet` binds `VfScopeInspection` into `_stateModule` (lines 102–115) and registers `vf.router`, `vf.storage.preferences`, `vf.storage.native_secure`, and `vf.cache` inspectors (lines 135–235), whereas `_customDeclarations` in `project_generator.dart` constructs bare `VfController()` without `VfScopeInspection` and registers **none** of those four module inspectors.
  - `packages/vf_cli/lib/src/project/feature_scaffold.dart` (lines 24–82, 119) hardcodes imperative Dart string interpolation and requires `material_ui`, with no declarative plan model, no `vf.yaml` capability check, and no shared pipeline with `ProjectGenerator`.
- **Implications (Coupling & Long-Term Tech Debt):**
  - Putting declarative generator schemas/manifests inside runtime `vf_plugin_sdk` or `vf_contracts` blurs the app-runtime vs. host-tooling boundary (AGENTS.md Rule 4).
  - Maintaining hand-copied module wiring and curated export lists inside `vf_cli` has already caused silent feature regressions in custom compositions; expanding to connected pages, controllers, services, repositories, models, and community templates will turn every runtime API change into multi-file string-template breakage.
- **Simplest Recommendation & Maintainability Requirement:**
  - Keep `vf_plugin_sdk` strictly for **static runtime plugins/adapters**. Put declarative generator schemas and plan/operation descriptors in a **host-only** boundary—either a small pure-Dart host package (e.g., `vf_generator_sdk` in `_hostAndToolPackages`) or a dedicated pure-data library exported by `vf_cli`—consumed only by `vf_cli` and generator author tests, never by Flutter apps.
  - Move each official module's canonical `VfModule` builder (including its `VfDiagnostics` inspector registration and disposal wiring) into its **owning feature package** (e.g., `vfStateModule()`, `vfRouterModule(...)`, `vfHttpModule()`, `vfStoragePreferencesModule()`, `vfStorageSecureModule()`, `vfCacheModule(...)`, `vfI18nModule(...)`). Both `VfOfficialModuleSet` (umbrella) and CLI-generated custom compositions then call the exact same factory functions—eliminating ~120 lines of duplicated string templates and guaranteeing inspection parity.
  - Route all built-in generators (`create`, `generate page/feature/controller/service/repository/model`) and community generators through one declarative `GenerationPlan` + `GeneratedFileTransaction` pipeline, checking capabilities from `vf.yaml` before planning writes and decoupling UI system imports (`material_ui`) into template choices (`concepts_brief.md` line 69).
- **Required Future Evidence:**
  - Parity test proving custom-composed generated apps register the exact same `vf.router`, `vf.storage.*`, `vf.cache`, and `VfScopeInspection` hooks as full apps.
  - Prototype proving built-in `vf generate page` and a local external-style declarative `local_auth` generator execute through the exact same plan schema, validator, dry-run JSON, and transaction rollback path.
  - `tool/workspace_check.dart` confirming zero generator/host packages enter any app runtime closure.

---

### STR-03 — Engine-specific coupling leaks across official boundaries (DI keys, concrete router cast, raw Signals re-exports, and bundled `vf_storage`)

- **Category:** Blocking architectural issue
- **Severity:** Blocker
- **Owner-level decision:** **Yes** — Defining the SemVer boundary for third-party engine re-exports (`signals_flutter`) in `v_cli_flutter` and deciding whether `vf_storage` stays one package or separates preferences from native secure storage materially affect consumer dependency trees and upgrade stability.
- **Evidence:**
  - **Umbrella-only DI keys & concrete adapter casts**: `packages/v_cli_flutter/lib/src/official_module_set.dart` (lines 32–43) defines all official `VfKey` constants (`stateKey`, `routerKey`, `httpKey`, `preferencesKey`, `secureStorageKey`, `cacheKey`, `catalogKey`, `localizationKey`), making them unavailable to custom/minimal apps and community plugins. Its `initialize`/`dispose` blocks downcast portable contracts to `VfGoRouterAdapter`, `VfDioHttpClient`, `VfPreferencesAdapter`, `VfNativeSecureStorageAdapter`, and `VfMemoryCache` (lines 132–228).
  - **Generated `main.dart` breaks router replacement**: `packages/vf_cli/lib/src/project/project_generator.dart` (lines 428–431) generates `final adapter = await app.runtime.root.resolve(const VfKey<VfRouter>()); router = (adapter as VfGoRouterAdapter).native;`. Replacing `VfRouter` with any compliant community router (such as `ReferenceRouterAdapter`) throws a `TypeError` at app startup.
  - **39 raw third-party Symbols re-exported in `vf_state`**: `packages/vf_state/lib/vf_state.dart` (lines 1–40) re-exports 39 `signals_flutter` classes/functions; `packages/v_cli_flutter/lib/v_cli_flutter.dart` (lines 30–42) and `module_selection.dart` (lines 106–119) re-export `FlutterComputed`, `FlutterSignal`, and `ReadonlySignal` directly on the umbrella surface.
  - **Bundled `vf_storage` engines**: `packages/vf_storage/pubspec.yaml` (lines 13–14) requires both `shared_preferences: ^2.5.6` and `flutter_secure_storage: ^11.2.0` unconditionally, forcing Web and desktop preference-only apps to link native secure-storage plugins.
  - **Deprecated SDK imports in `vf_router`**: `packages/vf_router/lib/src/go_router_adapter.dart` (lines 4–8) suppresses `deprecated_member_use` on `package:flutter/cupertino.dart` and `package:flutter/material.dart`.
- **Implications (Coupling & Long-Term Tech Debt):**
  - Drop-in adapter replacement in full apps fails out of the box due to the concrete `VfGoRouterAdapter` cast in `main.dart`.
  - Any major-version breaking change in `signals_flutter` becomes a breaking change to `v_cli_flutter`'s own curated facade unless the portable vs. native-escape-hatch boundary is explicitly drawn.
  - Bundling `flutter_secure_storage` inside `vf_storage` risks platform-specific build/entitlement friction (e.g., macOS Keychain entitlements, Linux `libsecret`) for desktop/Web consumers that only need `shared_preferences`.
  - Carrying `// ignore: deprecated_member_use` in `vf_router` risks breakage on newer-stable Flutter CI lanes (`GX-SDK-01`).
- **Simplest Recommendation & Maintainability Requirement:**
  - Move canonical typed DI keys (e.g., `vfRouterKey`, `vfHttpKey`, `vfPreferencesStorageKey`, `vfSecureStorageKey`, `vfCacheKey`, `vfLocalizationKey`) into a shared engine-free location (`vf_core` or `vf_contracts` once `VfKey` placement is confirmed) so umbrella, custom apps, and community adapters share one authoritative key set.
  - Extend `vf_flutter/navigation_adapter.dart` with a small Flutter-facing mount seam (e.g., `VfFlutterRouterHost` or `RouterConfig<Object>?` / `WidgetBuilder` mount contract implemented by both `VfGoRouterAdapter` and `ReferenceRouterAdapter`) so generated `main.dart` mounts any compliant router with zero concrete casts.
  - Before 1.0 API freeze, narrow `v_cli_flutter`'s curated exports to VF-owned reactive abstractions (or explicitly document in the stability RFC which `signals_flutter` symbols are part of the native escape hatch vs. VF's SemVer-guaranteed surface).
  - Replace deprecated `flutter/material.dart` and `flutter/cupertino.dart` imports in `vf_router` with non-deprecated page construction or an injectable page builder seam.
  - Prototype `vf_storage` builds on all six targets early; if `flutter_secure_storage` imposes unwanted native setup on preference-only desktop/Web apps, split secure storage into an optional adapter package (or separate module) via RFC.
- **Required Future Evidence:**
  - Outside-workspace test booting a `vf create` app with `ReferenceRouterAdapter` replacing `VfGoRouterAdapter` via `VfFullApp.start(additionalModules: ...)` without editing generated `main.dart` casts.
  - Six-target build proof for `vf_storage` (Android, iOS, Web, macOS, Windows, Linux) verifying clean builds and explicit secure-storage capability behavior.

---

### STR-04 — Capability declarations hardcode mobile/Web targets, `ProjectGenerator` hardcodes 3 platforms, and multi-capability module replacement disables sibling capabilities

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Owner-level decision:** No (aligns implementation with approved 6-target acceptance and RFC 0004 replacement rules).
- **Evidence:**
  - `packages/vf_storage/lib/src/preferences_adapter.dart` (lines 37–40) hardcodes `targets: {'android', 'ios', 'web'}`; `packages/vf_storage/lib/src/native_secure_storage_adapter.dart` (lines 43–46, 62–65) hardcodes `targets: {'android', 'ios'}` and checks only `TargetPlatform.android` / `TargetPlatform.iOS`.
  - `packages/vf_core/lib/src/module_order.dart` (lines 37–85) adds the entire `displacedId` module to `replacedModules` whenever any single capability in `module.replaces` matches it (line 69). Meanwhile `packages/v_cli_flutter/lib/src/official_module_set.dart` (lines 166–168) declares **two** capabilities (`preferencesCapability`, `secureStorageCapability`) on a single `'storage'` module.
  - `packages/vf_core/lib/src/module_order.dart` (lines 127–135) validates `declaration.supports(target)` only when another module declares `requiresCapabilities`, with no public runtime query API for optional capabilities (like biometrics or native secure storage).
  - `packages/vf_cli/lib/src/project/project_generator.dart` (line 24, lines 291–309) hardcodes `requiredPlatforms = ['android', 'ios', 'web']` and throws if Android Gradle/Manifest or iOS Info.plist/pbxproj are missing.
- **Implications (Coupling & Long-Term Tech Debt):**
  - Desktop targets (`macos`, `windows`, `linux`) will fail capability checks or report `unsupportedPlatform` in `vf_storage` even where the underlying plugins work.
  - A community plugin that declares `replaces: {'storage.native_secure': 'storage'}` silently deletes `storage.preferences` from the active runtime—breaking unrelated app preferences and localization/theme persistence!
  - Custom Setup (`concepts_brief.md` line 71) cannot generate platform subsets (e.g., Web-only or desktop-enabled apps) while `ProjectGenerator` unconditionally requires Android and iOS files.
- **Simplest Recommendation & Maintainability Requirement:**
  - Enforce **one replaceable capability group per `VfModule`** by splitting `'storage'` into `'storage.preferences'` and `'storage.native_secure'` (or validating in `module_order.dart` that replacing a multi-capability module explicitly accounts for all its capabilities instead of silently dropping siblings).
  - Define canonical six-target platform constants (`android`, `ios`, `web`, `macos`, `windows`, `linux`) in `vf_contracts`, update `vf_storage` target sets to match actually verified platform support, and expose `runtime.supportsCapability(id)` on `VfRuntime` for optional capabilities (`local_auth`, secure storage, desktop features).
  - Refactor `ProjectGenerator` native patchers into per-platform contributors run only for the requested platforms in `ProjectCreateRequest`.
- **Required Future Evidence:**
  - `vf_core` unit test proving replacing `storage.native_secure` preserves `storage.preferences` (or rejects incomplete multi-capability displacement with an actionable `VfFailure`).
  - `vf_cli` tests generating platform subsets (`web`, `macos,windows,linux`, `android,ios,web`) without requiring unselected platform files.
  - Six-target capability verification records per `vf-1.0-acceptance.md`.

---

### STR-05 — `vf_testing` lacks pure-Dart boundary enforcement and conformance suites for 5 of 6 engines plus P0 routing invariants

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Owner-level decision:** No (uses existing `ARCHITECTURE.md` line 31 and `DECISIONS.md` D10/D22 direction; becomes owner-level only if introducing a new `vf_flutter_testing` package rather than a `vf_flutter/testing.dart` entry point).
- **Evidence:**
  - `packages/vf_testing/lib/vf_testing.dart` (lines 1–9) and `packages/vf_testing/pubspec.yaml` (lines 9–12) are pure Dart, yet `tool/workspace_check.dart` omits `vf_testing` from `_pureDartPackages` (lines 10–21) and permits `vf_testing -> vf_flutter` (line 61).
  - `packages/vf_testing/lib/src/navigation_conformance.dart` (lines 78–112) tests 8 flat navigation cases and calls `_observeSafely(pushFuture)` on `replace`/`go` (lines 389, 451) without asserting that displaced `push<T>` futures settle (`GX-NAV-05`), and omits async guard/redirect/cancel (`GX-NAV-04`), nested/parent-retention (`GX-NAV-02`, `GX-NAV-03`), same-route stack replacement (`GX-NAV-01`), and rapid reopen (`GX-NAV-06`).
  - No reusable conformance suites exist in `vf_testing` for `VfHttpClient`, `VfStorage`, `VfCache`, `VfLocalization`, `VfSessionParticipant`, or declarative generators.
- **Implications (Coupling & Long-Term Tech Debt):**
  - If VF 1.0 puts Flutter widget/overlay test helpers (`GX-UI-01`) directly into `vf_testing`, `vf_testing` becomes a Flutter package and can no longer be used as a `dev_dependency` by pure-Dart packages (`vf_core`, `vf_http`, `vf_cache`, `vf_plugin_sdk`, `vf_cli`).
  - Without contract-level conformance suites per replaceable engine, community adapters cannot prove equivalence to official adapters and P0 GetX regression invariants risk being tested only on official implementations.
- **Simplest Recommendation & Maintainability Requirement:**
  - Lock `vf_testing` as strictly **pure Dart** in `tool/workspace_check.dart` (add to `_pureDartPackages`, remove `vf_flutter` from its allowed edges).
  - Expand `vf_testing` with portable conformance suites for `VfRouter` (adding async guards, multi-push result settlement, nested/branch ownership, repeated same-route replacement), `VfHttpClient`, `VfStorage`, `VfCache`, `VfLocalization`, and `VfSessionParticipant`, plus parallel-runtime / default-facade isolation helpers (`GX-TEST-01`).
  - Provide Flutter widget/presentation test fakes (e.g., `FakeVfPresentationHost` for `GX-UI-01`) via an opt-in `package:vf_flutter/testing.dart` library (pure `flutter/widgets.dart`, zero `flutter_test` dependency) to avoid unnecessary package proliferation while keeping `vf_testing` pure Dart.
- **Required Future Evidence:**
  - Standalone pure-Dart `vf_testing` solve test with zero Flutter SDK dependency.
  - Passing conformance runs for both official adapters and independent reference adapters (`reference_router`, `reference_storage`, fake HTTP/cache/session participants).

---

### STR-06 — Public API footprint leaks skeleton markers, internal backends, asymmetric contract exports, and a flat-only `VfRouteDefinition`

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Owner-level decision:** No (pre-release API cleanup and required P0 nested/typed routing).
- **Evidence:**
  - All 17 library packages export skeleton `const String vf<Name>PackageName = '...'` constants (e.g., `v_cli_flutter.dart:54`, `vf_flutter.dart:45`, `vf_contracts.dart:22`), requiring `hide vfFlutterPackageName` in `v_cli_flutter.dart` (line 15) and `module_selection.dart` (line 88).
  - `vf_cache/lib/vf_cache.dart` (lines 1–4) and `vf_storage/lib/vf_storage.dart` (lines 1–13) do not re-export `VfCache` / `VfStorage`, unlike `vf_http`, `vf_router`, `vf_i18n`, and `vf_logger`. This forces special-case `vf_contracts` dependency injection in `module_selection.dart` (lines 63–64, 72–77), `v_cli_flutter.dart` (line 14), and `verify_consumer_graphs.dart` (line 97).
  - `vf_storage/lib/vf_storage.dart` (lines 1–10) exports internal backend and diagnostic implementation files (`flutter_secure_storage_backend.dart`, `shared_preferences_async_backend.dart`, `storage_diagnostics.dart`).
  - `packages/vf_flutter/lib/src/route_definition.dart` (lines 7–17) supports only flat `path`, `name`, and `builder`—no child routes, shell/tab branches, or per-route guards/scopes—and `vf_router/lib/src/go_router_adapter.dart` (lines 35–43) builds only a flat `GoRoute` list.
- **Implications (Coupling & Long-Term Tech Debt):**
  - Freezing these accidental exports into 1.0 creates permanent SemVer surface debt and perpetuates brittle special-cases in `vf_cli` composition logic.
  - Without nested route and shell/guard metadata on `VfRouteDefinition`, Commerce and connected page generation will bypass the portable route seam and couple directly to `GoRoute` / `ShellRoute`.
- **Simplest Recommendation & Maintainability Requirement:**
  - Standardize package barrels before 1.0 freeze: re-export each feature's own portable contract from its feature package (eliminating the `vf_contracts` special-case in `module_selection.dart`), remove or relocate `*PackageName` skeleton constants out of public runtime barrels, and hide internal `vf_storage` implementation details behind curated `show` exports.
  - Evolve `VfRouteDefinition` (in engine-free `vf_flutter/navigation_adapter.dart`) to express nested `routes`, shell/branch containers, and per-route guards/scope bindings so typed route wrappers (e.g., `ProductsRoute`) stay engine-neutral and require zero `build_runner` step by default.
- **Required Future Evidence:**
  - Public API inventory audit (P8.1) showing zero skeleton constants and symmetric contract re-exports across all feature packages.
  - Nested/shell/guarded `VfRouteDefinition` tests passing on both `VfGoRouterAdapter` and `ReferenceRouterAdapter`.

---

### STR-07 — Inspection registration is fragmented across layers; DevTools carrier packaging (~44 MB) and `client` allowlist need hardening for 1.0

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Owner-level decision:** No (aligns with approved D08/D09/RFC 0002 read-only inspection architecture).
- **Evidence:**
  - `packages/vf_plugin_sdk/lib/src/plugin_registration.dart` (line 21) and `plugin_context.dart` (lines 18, 51–75) expect a `VfDiagnosticWriter` to be passed into `VfPluginRegistration(...)` at declaration time—before `VfRuntime.start()` creates the runtime's `VfDiagnostics` registry—so plugins cannot emit diagnostics into the active runtime without manually resolving `VfKey<VfDiagnostics>()`.
  - `packages/vf_flutter/lib/src/flutter_bootstrap.dart` (lines 32–46) hardcodes a 9-key event allowlist, while `VfOfficialModuleSet` registers feature inspectors only for full composition (omitted in custom compositions; see STR-02).
  - `packages/vf_devtools/README.md` (lines 15–33, 50) documents that: (a) `debug_inspection_registration.dart` restricts `client` to `{'cli', 'mcp'}`, causing DevTools to omit `client` and appear as `'cli'`; and (b) `tool/vf_devtools_app/` lives outside the 18-member workspace and builds ~44 MB of Flutter Web/CanvasKit assets into `packages/vf_devtools/extension/devtools/build/`.
- **Implications (Coupling & Long-Term Tech Debt):**
  - Expanding to "comprehensive inspection" in VF 1.0 (covering scopes, dependencies, controllers, reactive metadata, HTTP, cache, storage, sync queue, navigation, and session generation) without one runtime-resolved registration seam will fragment diagnostics across full vs. custom vs. plugin modules.
  - An untracked out-of-workspace `tool/vf_devtools_app/` can silently drift from `vf_contracts` protocol updates, and a ~44 MB compiled carrier risks pub.dev archive bloat and slow consumer `pub get`.
- **Simplest Recommendation & Maintainability Requirement:**
  - **Credible 1.0 comprehensive inspection boundary**: Keep the shared `v1` protocol strictly **read-only, bounded, allowlist-redacted, debug/staging-only, and absent in release builds**, with explicit `'devtools'` added to the `client` allowlist alongside `'cli'` and `'mcp'`.
  - Have `VfPluginContext` resolve `VfDiagnostics` automatically from `VfResolution` (falling back to any explicit injected writer) and provide a first-class `context.registerInspector(...)` helper that automatically binds ownership to the module scope. Official feature modules (STR-02) and community plugins then use the exact same inspection registration path.
  - Add a workspace/CI verification step checking `tool/vf_devtools_app` against `vf_contracts`, and evaluate Web renderer/asset trimming for `vf_devtools` before P8 release prep.
- **Required Future Evidence:**
  - Four-source parity checks (CLI, DevTools, read-only STDIO MCP, host JSONL) on all six targets covering full, custom, and community-plugin namespaces, plus release-build endpoint absence and production MCP denial.

---

### STR-08 — Template engine, Dart registry mutation mechanism, and current-project page maintenance (`GX-CLI-01`) lack prototype evidence on standalone Dart 3.14 CLI

- **Category:** Implementation or prototype verification
- **Severity:** Major
- **Owner-level decision:** No at concepts stage (`concepts_brief.md` line 195 explicitly reserves `GX-CLI-01` scope for formal CLI design review after prototype evidence).
- **Evidence:**
  - `docs/designs/vf_ecosystem/generation-tools.md` (lines 10–35) evaluates `mason 0.1.3`, `mustache_template 2.0.6`, `go_router_builder 4.5.3`, `analyzer 14.7.0`, `dart_style 3.1.14`, `mason_logger 0.3.6`, `yaml_edit 2.2.4`, and `path 1.9.1` by source inspection only—no standalone CLI solve, Windows/Linux check, or prototype execution has been run.
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 85, 95, 168) leaves aggregate route/DI registration wiring, community generator distribution, and page rename/delete scope open for prototype validation.
  - `docs/research/getx-cli-analysis.md` (lines 16, 21, 33) documents upstream breakage from regex/substring edits on valid Dart syntax (`#296`, Stacked CLI `file_service.dart`) and interactive prompt stalls (`#146`, `#160`).
- **Implications (Coupling & Long-Term Tech Debt):**
  - Pulling heavy or transitive-native dependencies (`analyzer`, `mason` with hooks/network fetchers, `mason_logger` with `ffi`/`win32`) into `vf_cli` without standalone multi-host solves risks activation bloat, Windows/Linux failures, or security-boundary erosion if Mason hooks/file-fetchers are not strictly disabled.
  - Ad-hoc string/regex edits into developer-owned Dart files for connected page wiring or rename/delete create brittle maintenance debt whenever Dart syntax evolves (`GX-CLI-03`).
- **Simplest Recommendation & Maintainability Requirement:**
  - Before locking the formal CLI design, run narrow prototypes testing:
    1. **Isolated CLI-owned registry seam** (e.g., dedicated `lib/app/routes.vf.dart` / `bindings.vf.dart` or AST-verified insertion) so connected page generation never regex-patches developer-owned Dart files and survives Dart 3.14 syntax (`GX-CLI-03`).
    2. **`mustache_template` + VF declarative manifest vs. restricted `mason`** on standalone Dart 3.14.0 solve size, determinism, and strict exclusion of hooks/network fetches.
    3. **Safe current-project page maintenance (`GX-CLI-01`)**: compare read-only impact preview + CLI-owned registry cleanup against relying on Dart LSP/IDE refactoring for arbitrary cross-file symbol renames.
  - Hide prompt (`mason_logger` vs. stdin/stdout), template rendering, and YAML/Dart editing behind small internal `vf_cli` interfaces so noninteractive/JSON runs never touch terminal I/O (`GX-CLI-05`).
- **Required Future Evidence:**
  - Standalone `vf_cli` dependency solve, activation, and license audit on macOS, Windows, and Linux for the chosen tooling set.
  - Prototype regression suite covering Dart 3.14 syntax preservation (`GX-CLI-03`), EOF/Ctrl+C/closed-stdin handling (`GX-CLI-05`), and transaction rollback on mid-write failure.

---

### STR-09 — Concepts brief lacks explicit rejected architectural alternatives, cost/milestone envelope, and full 6-exclusion graph automation

- **Category:** Non-blocking improvement
- **Severity:** Nit
- **Owner-level decision:** No.
- **Evidence:**
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 178–180): `## Alternatives weighed` covers only VF Commerce vs. `local_auth`, omitting rejected structural paths for package boundaries, `VF` facade composition, session/sync ownership, and generator SDK placement (`feature-spec-standard.md` Alternatives Rule).
  - `heilmeier-standard.md` (lines 25–29): The concepts brief does not consolidate the **cost/maintenance envelope** (18+ packages, 6 app targets, 3 CLI hosts, DevTools builder) or high-level **milestone/runner sequencing** in one place.
  - `compatibility_tests/composition/verify_consumer_graphs.dart` (lines 16, 87–91) verifies only one hardcoded custom graph (`--exclude=http,router`), leaving the other four individual feature exclusions (`state`, `storage`, `cache`, `i18n`) unautomated despite `ARCHITECTURE.md` line 73 and `DECISIONS.md` D18.
  - `tool/workspace_check.dart` (line 36, line 61) allows unused edges (`vf_state -> vf_flutter`, `vf_testing -> vf_flutter`).
- **Implications (Coupling & Long-Term Tech Debt):**
  - Unrecorded structural alternatives increase the chance of divergent design decisions across parallel formal-design authors.
  - Unautomated single-feature exclusions can let accidental transitive edges slip into `vf_state`, `vf_storage`, `vf_cache`, or `vf_i18n`.
- **Simplest Recommendation & Maintainability Requirement:**
  - Add a compact architectural alternatives table and a high-level cost/milestone/runner envelope when transitioning from concepts brief to the formal VF 1.0 design document.
  - Tighten `tool/workspace_check.dart` allowed edges to match actual minimal requirements and parameterize `verify_consumer_graphs.dart` to check all six single-feature exclusions plus replacement-adapter consumers.
- **Required Future Evidence:**
  - Formal design specification passing the Alternatives Rule and Heilmeier checks.
  - Automated `verify_consumer_graphs.dart` run covering full, minimal, all six single-feature exclusions, and at least two replacement-adapter consumers (`reference_router`, `reference_storage`).

---

### STR-10 — Keep deferred boundaries strictly walled off from VF 1.0 contracts and schemas

- **Category:** Deferred functionality
- **Severity:** Nit
- **Owner-level decision:** No (preserves approved scope boundaries).
- **Evidence:**
  - `rfcs/0003-getx-migration-deferral.md` (lines 9–19), `ROADMAP.md` (lines 23, 37–41), and `docs/designs/vf_ecosystem/concepts_brief.md` (lines 106, 116, 176) explicitly defer GetX migration/compatibility, `vf upgrade`, cross-version app/source migrations, three-way merges, historical templates, executable remote CLI plugins / Dart template hooks, package marketplace service, release-mode debugging, dynamic AOT code loading, universal state-engine replacement, general distributed sync engines, and state time travel.
- **Implications (Coupling & Long-Term Tech Debt):**
  - Adding speculative hook interfaces, generated-baseline ownership comments, or compatibility shims into VF 1.0 schemas violates YAGNI (`zoom-out-standard.md` lines 31–39) and creates premature SemVer commitments.
- **Simplest Recommendation & Maintainability Requirement:**
  - Require an explicit `schemaVersion: 1` field on `vf.yaml`, declarative generator manifests, and diagnostic protocol payloads, and reject unknown future schema versions with actionable errors—enabling clean post-1.0 evolution without speculative migration or executable-plugin machinery in 1.0.
- **Required Future Evidence:**
  - Negative schema-version tests across `vf_config`, `vf_contracts` diagnostics, and declarative generator manifest validation.

---

## Summary of Genuine Owner-Level Decisions Needed Before Formal Design

Only the following three structural choices materially change public product outcomes and require an explicit owner call before section-level formal design drafting:

| Decision | Options | Material Product Outcome That Changes |
| --- | --- | --- |
| **1. Package count & placement for offline sync/connectivity + `VF` facade** (STR-01) | **(A) Recommended:** Keep `VfSessionCoordinator` in `vf_core`, core `VF` facade in `vf_core`/`vf_flutter`, feature facade members as typed Dart extensions exported by each feature package, and add one optional pure-Dart `vf_sync` package (19 packages total, included in `v_cli_flutter` umbrella). <br>**(B)** Fold sync/journal into `vf_cache` or `vf_http` (keeps 18 packages, increases coupling/footprint for non-sync apps). | Public package catalog (`pub.dev` count), minimal/custom install footprint, and whether minimal/custom developers use the exact same `VF` facade API as full-install developers. |
| **2. Host declarative generator SDK boundary & official module factories** (STR-02) | **(A) Recommended:** Keep `vf_plugin_sdk` runtime-only; place declarative generator schemas in a dedicated host-only package (`vf_generator_sdk`, or host-only `vf_cli` library); move canonical `VfModule` factories and DI keys into owning packages so `vf_cli` stops duplicating wiring. <br>**(B)** Put generator schemas in `vf_contracts`/`vf_plugin_sdk` and keep wiring in `v_cli_flutter` + `vf_cli`. | How community authors package/validate declarative generators, whether host schemas leak into app graphs, and whether custom-composed apps get identical inspection/lifecycle wiring to full apps. |
| **3. SemVer engine-export boundary & `vf_storage` split** (STR-03) | **(A) Recommended:** Curate `v_cli_flutter` to distinguish VF-owned portable types from native engine escape hatches (`signals_flutter`), add a Flutter router mount seam so `main.dart` never casts to `VfGoRouterAdapter`, and decide after a 6-target build spike whether `vf_storage` splits secure storage from preferences. <br>**(B)** Keep broad `signals_flutter` re-exports in `v_cli_flutter` and keep `vf_storage` always bundling `flutter_secure_storage`. | VF 1.x breaking-change exposure to upstream `signals_flutter` major updates, drop-in router replaceability in generated apps, and desktop/Web build ergonomics for preference-only apps. |
