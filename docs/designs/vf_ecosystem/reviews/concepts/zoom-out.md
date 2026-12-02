# VF 1.0 Concepts Review — Zoom Out (`zoom_out`)

- **Mode:** `BRAINSTORM` (concepts altitude)
- **Lens:** `zoom_out` — Product shape, simplicity, independent composition and evidence, open-source reuse, and release boundaries
- **Review date:** 2026-11-26
- **Review status:** Complete (no missing required inputs)
- **Prior transcript access:** None. This review did not search for or read any parent conversation transcript, prior reviewer context, other reviewer output, or memory.

## Inputs Read

### Instructions, persona, standards, and packet
- `AGENTS.md` (repository instructions) and `$HOME/.codex/AGENTS.md` (global working rules)
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/agents/zoom_out.md`
- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/{feature-spec-standard,heilmeier-standard,zoom-out-standard,re-implementation-standard,implementation-readiness-standard}.md`
- `docs/designs/vf_ecosystem/reviews/concepts/review_input.md`

### Common reading
- `docs/designs/vf_ecosystem/concepts_brief.md` and `docs/designs/vf_ecosystem/vf-1.0-acceptance.md`
- `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `ROADMAP.md`, and `STATUS.md`
- `docs/testing/mvp-verification.md` and `docs/designs/v_cli_flutter/v_cli_flutter.md` (including Post-MVP work and release gates, lines 314–334)
- `docs/research/{getx-community-analysis.md,getx-feature-comparison.md,getx-cli-analysis.md,getx-issue-coverage.json}` and `regression_tests/getx/README.md`
- `docs/designs/vf_ecosystem/generation-tools.md`

### Lens source anchors and manifests
- `README.md`, `pubspec.yaml`, `rfcs/0003-getx-migration-deferral.md`, `docs/decisions/phase-0-readiness.md`
- `packages/v_cli_flutter/{pubspec.yaml,lib/v_cli_flutter.dart,lib/src/full_app.dart,lib/src/official_module_set.dart}`
- `packages/vf_flutter/{pubspec.yaml,lib/vf_flutter.dart,lib/navigation_adapter.dart,lib/src/flutter_bootstrap.dart}`
- `packages/vf_cli/{pubspec.yaml,lib/src/commands/create_command.dart,lib/src/commands/generate_command.dart,lib/src/project/module_selection.dart,lib/src/project/project_generator.dart,lib/src/project/environment_manifest.dart,lib/src/project/feature_scaffold.dart}`
- All remaining workspace package manifests (`packages/{vf_cache,vf_config,vf_contracts,vf_core,vf_devtools,vf_diagnostics,vf_http,vf_i18n,vf_logger,vf_mcp,vf_plugin_sdk,vf_router,vf_state,vf_storage,vf_testing}/pubspec.yaml`), `packages/vf_plugin_sdk/lib/vf_plugin_sdk.dart`, and `packages/{vf_cache,vf_storage,vf_http}/README.md`
- `compatibility_tests/composition/verify_consumer_graphs.dart`, `compatibility_tests/{minimal_flutter,reference_router}/pubspec.yaml`, and `examples/ecommerce/README.md`

## Baseline Separation (Evidence vs. Gaps)

| Dimension | Current verified state vs. remaining gap |
| --- | --- |
| **Implemented behavior** | 18-package mixed workspace at fixed Flutter 3.50.0 / Dart 3.14.0 (`pubspec.yaml`). Pure-Dart `vf_core`, `vf_contracts`, `vf_config`, `vf_diagnostics`, `vf_logger`, `vf_http`, `vf_cache`, `vf_plugin_sdk`, `vf_testing`, `vf_mcp`, `vf_cli`; Flutter `vf_flutter`, `vf_state`, `vf_router`, `vf_storage`, `vf_i18n`, `v_cli_flutter`; zero-runtime-dep `vf_devtools` asset carrier. CLI supports `create` (flags only, full/minimal/custom, 3 fixed platforms, 3 fixed envs), `generate feature` (2-file stateless page + test), `run`, `build`, `doctor`, `inspect`, `mcp`. |
| **Retained test evidence** | Internal MVP closeout passed **78 of 78** scoped cases under D30 (`docs/testing/mvp-verification.md#internal-closeout`): 36 iOS simulator, 30 Playwright Web, 12 shared host cases, plus outside-workspace full/minimal/custom (`--exclude=http,router`) graph checks and a reference router adapter (`STATUS.md`). Only 2 of 32 GetX tracker cases are `already_addressed_and_verified` (`docs/research/getx-issue-coverage.json` lines 15–21). |
| **Implementation gaps** | Context-free `VF` facade, presentation hosts, theme/locale persistence, session reset coordinator, persistent cache, durable offline mutation journal/sync, connectivity port, HTTP auth refresh/retries, nested route conformance, interactive create wizard/config file, connected page/route/DI/model generators, declarative community generator SDK, VF Commerce app (`examples/ecommerce/README.md` is a 5-line placeholder), `vf_devtools` auto-wiring into generated `dev_dependencies`, benchmarks, and `LICENSE`/notices. |
| **Platform gaps** | 53 of 131 MVP catalog cases remain deferred (Android staging/prod installs & live inspection, live VS Code execution, full IntelliJ parity). macOS, Windows, and Linux app targets and Windows/Linux standalone CLI hosts have zero generated-project support or runtime evidence. `VfNativeSecureStorageAdapter` currently marks Web and all three desktop targets unsupported (`packages/vf_storage/README.md` lines 54–57). Newer-stable SDK CI lanes and hosted pub.dev resolution are unverified. |

## Standards Check at Concepts Altitude

- **Zoom-Out Standard:** Context and root problem are clear, and the existing 18-package foundation + `vf_flutter` / `vf_cli` seams are solid reuse targets. The main risks are (1) scope breadth in a single 1.0 gate, (2) already-visible full-vs-custom composition duplication that the `VF` facade will amplify if misplaced, and (3) unverified open-source tool boundaries (`mason`/`analyzer`/`mason_logger`/persistence).
- **Feature Spec Standard:** Fails the **Alternatives Rule** at concepts altitude: `concepts_brief.md` lines 178–180 weigh only VF Commerce vs. `local_auth`, omitting rejected alternatives for the `VF` facade architecture, offline sync/journal placement, community generator distribution, and six-target simultaneous GA. Risks and limits for Web credentials, desktop flavors, and sync complexity need explicit treatment before formal design.
- **Heilmeier Catechism Standard:** Objectives, State of the Art, New Approach, Impact, and Final Exams (`vf-1.0-acceptance.md`, `getx-issue-coverage.json`) are well articulated. **Cost, timeline/sequencing, and mid-term exams** are missing; formal design must break VF 1.0 into runnable vertical milestones so scope pressure does not dilute P0 ownership guarantees.
- **Re-Implementation & Implementation Readiness Standards (look-ahead for formal drafting):** Before implementation authorization, formal design must freeze exact package homes for the `VF` facade, session reset, and offline journal/sync; exact CLI declarative-plan schema and registry edit seam; exact per-platform capability claims (Web credentials, desktop secure storage, desktop env isolation); and exact outside-workspace exclusion matrix.

---

## Findings (Ordered by Materiality)

### 1. Duplicated full vs. custom module wiring will break under the proposed `VF` facade
- **Class:** **Blocking architectural issue**
- **Evidence:**
  - `packages/v_cli_flutter/lib/src/official_module_set.dart` (lines 89–254) defines the six official `VfModule` factories, wiring `VfController.forRegistration(..., observe: inspection.observeController)` (lines 106–109), eager `http` init (line 162), and diagnostic inspectors `vf.router`, `vf.storage.preferences`, `vf.storage.native_secure`, and `vf.cache` (lines 135–142, 189–210, 227–235).
  - `packages/vf_cli/lib/src/project/project_generator.dart` (lines 735–851) duplicates all six module factories as raw string templates (`_customDeclarations`) for custom apps because custom apps cannot depend on `v_cli_flutter` — and already drifts: it instantiates bare `VfController()` (line 745, losing controller inspection) and omits every module diagnostic inspector.
  - `packages/vf_cli/lib/src/project/module_selection.dart` (lines 85–127) duplicates the curated export surface of `packages/v_cli_flutter/lib/v_cli_flutter.dart` (lines 13–48).
  - `packages/vf_cli/lib/src/project/project_generator.dart` (line 431) casts `(adapter as VfGoRouterAdapter).native` inside generated `lib/main.dart`, leaking the official router engine into starter bootstrap.
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 36–54) adds a context-free `VF` facade promising identical contracts, target-aware missing-capability errors, and engine exclusion across full, minimal, and custom compositions.
- **Implications:** Adding the `VF` facade, session reset, theme/locale persistence, and offline sync on top of this split will multiply CLI string-template duplication, cause silent behavioral and diagnostic drift between full (`v_cli_flutter`), custom (`vf_flutter` + `vf_*`), and direct non-CLI installs (`ARCHITECTURE.md` line 9), and defeat the single-contract promise.
- **Simplest recommendation:**
  - Move each official module's canonical `VfModule` builder (including its diagnostic inspector registration and config options) into its owning package (`vf_state`, `vf_router`, `vf_http`, `vf_storage`, `vf_cache`, `vf_i18n`). `v_cli_flutter` and CLI-generated custom apps then call the exact same factory methods, deleting `_customDeclarations` from `vf_cli`.
  - Place the core `VF` facade (`VF.initialize`, `VF.runtime`, `VF.put`/`lazyPut`/`find`/`isRegistered`, `VF.config`, `VF.logger`, `VF.diagnostics`, `VF.session`) in `vf_flutter`, exposing capability accessors against pure-Dart `vf_contracts` interfaces (throwing actionable missing-capability errors when an optional provider is excluded) plus thin Dart extensions in feature packages where engine-adjacent ergonomics are needed.
  - Expose an engine-neutral `RouterConfig<Object>` getter on the Flutter navigation adapter contract (`packages/vf_flutter/lib/navigation_adapter.dart`) so generated `main.dart` does not cast to `VfGoRouterAdapter`.
- **Required future evidence:** Formal design specifies exact symbol ownership across `vf_contracts`, `vf_flutter`, each `vf_*` module, and `v_cli_flutter`. Outside-workspace full, minimal, custom, and non-CLI consumers pass identical runtime, inspection-snapshot, and missing-capability tests with zero excluded engines in resolved graphs.

---

### 2. Unassigned package boundaries and over-broad 1.0 bundle (offline sync, session reset, and remote community generators)
- **Class:** **Blocking architectural issue**
- **Evidence:**
  - `pubspec.yaml` (lines 15–33) and `ARCHITECTURE.md` (lines 15–36) define 18 explicit packages and forbid feature-to-feature edges that defeat exclusion (`ARCHITECTURE.md` line 36) and optional engines in the foundation (`DECISIONS.md` D07).
  - `docs/designs/vf_ecosystem/concepts_brief.md` brings durable offline mutation queues, reactive connectivity, exponential backoff, idempotency, conflict resolution, and cross-cutting `VF.session.reset()` / `switchAccount()` into VF 1.0 (lines 134–159, 176), yet neither has an owning package (`docs/research/getx-issue-coverage.json` lines 461, 1281 literally cite `"sync workstream"`).
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 93–110) also bundles local AND independently distributed remote community generator packages (`vf generator add`, discovery, validation, installation) alongside an interactive wizard, connected generators, VF Commerce, 32 GetX tracker cases, benchmarks, and 6 app + 3 CLI-host platforms into the same 1.0 gate, while providing only two sentences of weighed alternatives (lines 178–180) and no Heilmeier cost/timeline staging.
- **Implications:** Without explicit package boundaries, offline sync and session reset will either bloat `vf_flutter`/`vf_core` with connectivity and storage dependencies (breaking minimal composition) or create forbidden cross-feature links (`vf_http` ↔ `vf_storage` ↔ `vf_cache`). Simultaneously shipping remote community generator distribution before the declarative plan schema has been battle-tested in real apps risks premature schema lock-in and supply-chain/versioning complexity.
- **Simplest recommendation:**
  - **Session orchestration (zero new packages):** Put the provider-independent session identity, transition serialization, and fenced teardown registry in `vf_core` + `vf_contracts` (`VfSessionCoordinator` / participant hook), and let `vf_flutter` expose `VF.session`. Feature modules (`vf_router`, `vf_http`, `vf_storage`, `vf_cache`, optional sync) register cleanup participants on startup — zero cross-feature edges and clean exclusion.
  - **Offline queue & connectivity (strictly optional, minimal seam):** Do not embed connectivity or a general sync engine into `vf_flutter`, `vf_http`, or `vf_storage`. Define small portable ports (`VfConnectivity`, `VfPersistentStore`, `VfMutationQueue` / `VfConflictResolver`) in `vf_contracts` and evaluate in formal design whether the default durable queue + persistent cache adapter lives in `vf_cache` (via injected `VfStorage`/store port, preserving `ARCHITECTURE.md` line 28) or a dedicated opt-in package via RFC.
  - **Stage VF 1.0 cleanly in formal design:** Add a mandatory Alternatives Considered matrix and explicit mid-term milestones (M1: Facade + Session + Connected CLI; M2: Durable persistence/queue + HTTP refresh + VF Commerce on Android/iOS/Web; M3: Community generator SDK + Desktop targets + CLI hosts + Benchmarks + Release prep).
- **Owner-level decisions (material product outcomes change):**
  1. **Offline mutation queue home & scope:** Decide whether VF 1.0 ships a minimal, opt-in portable durable-queue/conflict mechanism (either via `vf_contracts` ports + `vf_cache`/bridge or an RFC-approved optional package, keeping connectivity outside `vf_flutter`) OR keeps offline cart/favorites queueing as a VF Commerce reference pattern built on VF's persistent storage/cache and HTTP contracts. *Outcome change:* Determines whether VF 1.0 owns and maintains an official sync/connectivity API surface and whether the 18-package boundary stays fixed.
  2. **Community generator distribution in 1.0:** Decide whether VF 1.0 requires remote/pub.dev community generator discovery and installation (`vf generator add`), OR scopes 1.0 to the shared public declarative SDK + local/path generators (proving the exact same contract and conformance suite, including the external-style `local_auth` proof) and defers remote distribution/version resolution to 1.1. *Outcome change:* Removes premature remote-registry versioning lock-in while preserving 100% of the shared built-in/community declarative plan contract.
- **Required future evidence:** Formal design RFC/section mapping every 1.0 capability to an exact package in the DAG, explicit Alternatives Considered table per major area, and outside-workspace graph proof showing minimal/custom apps exclude connectivity and sync dependencies.

---

### 3. Composition exclusion checks are incomplete and the generated facade leaks `material_ui` (and `intl`)
- **Class:** **Blocking architectural issue**
- **Evidence:**
  - `packages/vf_cli/lib/src/project/project_generator.dart` (lines 469, 647, 692–731) embeds the Material `VfStarterApp` widget inside `lib/framework/vf.dart`, forcing `import 'package:material_ui/material_ui.dart';` into the generated framework facade even for `--minimal` apps.
  - `packages/vf_cli/lib/src/project/feature_scaffold.dart` (lines 49, 66, 119–124) hardcodes `material_ui` and throws if `material_ui` is absent from `pubspec.yaml`.
  - `docs/decisions/phase-0-readiness.md` (line 34) and `STATUS.md` (line 66) confirm `material_ui` transitively pulls Flutter localizations and `intl` on Flutter 3.50.0, obscuring `vf_i18n` exclusion and contradicting `concepts_brief.md` line 69 (*"Keep UI systems optional"*).
  - `compatibility_tests/composition/verify_consumer_graphs.dart` (lines 4–17, 87–91) only validates three fixed graphs (`full`, `minimal`, and one hardcoded `custom` excluding `http,router`). It does not test single-module exclusions for `state`, `storage`, `cache`, or `i18n`, nor does it verify `vf_devtools` stays strictly in `dev_dependencies` when generated into starters.
- **Implications:** Claims of independent exclusion across all six official modules (`ARCHITECTURE.md` line 73; `vf-1.0-acceptance.md` line 20) are currently unverified for four of six modules, and the generated `lib/framework/vf.dart` facade itself couples every consumer to `material_ui`.
- **Simplest recommendation:**
  - Move `VfStarterApp` out of `lib/framework/vf.dart` into a starter feature/screen file so `lib/framework/vf.dart` has zero UI-kit (`material_ui`) imports and remains pure `vf_flutter` + selected module composition.
  - Parameterize `compatibility_tests/composition/verify_consumer_graphs.dart` to accept arbitrary `--include`/`--exclude` matrices (testing full, minimal, all six single-module exclusions, a pure-Dart `vf_core` consumer, and an external replacement adapter) and assert both runtime closure and `dev_dependencies` isolation.
- **Required future evidence:** Passing outside-workspace graph runs for full, minimal, every single-module exclusion (all 6 modules plus any optional sync/connectivity module), and an external replacement adapter, with explicit attribution of any Flutter-SDK-owned shared edges (`intl`, `material_ui`).

---

### 4. Open-source reuse vs. custom reinvention and CLI dependency bloat need concrete boundaries before formal design
- **Class:** **Required VF 1.0 functionality**
- **Evidence:**
  - `docs/designs/vf_ecosystem/generation-tools.md` evaluates `mason 0.1.3` vs. `mustache_template 2.0.6` (lines 10–11), `analyzer 14.7.0` + `dart_style 3.1.14` (line 13), `mason_logger 0.3.6` (line 29, which pulls `ffi`, `io`, `win32`), `yaml_edit 2.2.4` (line 32), and `path 1.9.1` (line 33).
  - Current `packages/vf_cli/pubspec.yaml` (lines 12–17) is lean and pure Dart (`args`, `vf_contracts`, `vf_mcp`, `vm_service`, `yaml`), but `project_generator.dart` currently hand-slices `pubspec.yaml` by byte offset (lines 379–418) and regex-replaces `vf.yaml` (lines 113–116).
  - Neither `generation-tools.md` nor `docs/decisions/phase-0-readiness.md` evaluates an open-source persistent store/journal backend (that works on native AND Web for `concepts_brief.md` lines 134–148 and `GX-STORE-01`) or a connectivity provider across all six platforms.
- **Implications:**
  - Pulling `analyzer` directly into `vf_cli` runtime dependencies couples the standalone CLI tightly to Dart SDK releases (`phase-0-readiness.md` line 46) and inflates activation size.
  - Adopting full `mason` requires fighting/disabling its hook and remote-fetch subsystems (`generation-tools.md` line 10) while duplicating VF's existing `GeneratedFileTransaction`.
  - Hand-rolling a crash-safe persistent cache/mutation journal on top of `shared_preferences` (which is not transactional and fails `GX-STORE-01` recovery expectations) or raw `dart:io` (which fails on Web) risks reinventing a fragile storage engine.
- **Simplest recommendation:**
  - **Keep existing reuse:** Retain `flutter create` delegation, `GeneratedFileTransaction`, `args`, `yaml`, and `VfRouteDefinition`/`VfRouteScopeBinding`.
  - **Adopt targeted official Dart helpers:** Adopt `yaml_edit` and `path` in `vf_cli` to replace brittle offset/regex edits for `pubspec.yaml` and `vf.yaml` across built-in and community generators.
  - **Prefer minimal rendering & zero-`analyzer` connected wiring:** Prefer `mustache_template` directly (into VF's declarative plan + `GeneratedFileTransaction`) over full `mason` unless a prototype proves Mason bricks save material work with hooks/fetches provably locked out. Design connected route/DI registration around a **dedicated VF-owned declarative registry file** (formatted via installed `dart format`) so ordinary `vf generate page` needs zero `analyzer` runtime dependency while still preserving modern Dart syntax (`GX-CLI-03`) in developer-owned files.
  - **Benchmark `mason_logger` vs. zero-dep `PromptPort`:** Prototype `mason_logger` (`ffi`/`win32` transitive footprint) against a small injected stdin/TTY `PromptPort` on macOS/Windows/Linux for cancellation, EOF, and non-TTY JSON (`GX-CLI-05`) before adopting it.
  - **Evaluate open-source cross-platform persistence & connectivity:** Before drafting the offline/sync design, evaluate proven cross-platform Dart/Flutter storage backends (for durable journal + persistent cache across native and Web) and a 6-platform connectivity adapter behind portable `vf_contracts` ports.
- **Required future evidence:** Updated source-level tool evaluation with standalone Dart CLI dependency/license solve, prototype verification of `GX-CLI-03` and `GX-CLI-05` across desktop CLI hosts, and crash/interruption recovery proof (`GX-STORE-01`) on native and Web.

---

### 5. Current-project page rename/delete should stay structurally simple rather than building a CLI Dart refactoring engine
- **Class:** **Required VF 1.0 functionality** *(explicit review focus in `concepts_brief.md` lines 168, 195)*
- **Evidence:**
  - `docs/research/getx-cli-analysis.md` (lines 16, 33) and `docs/research/getx-issue-coverage.json` (`GX-CLI-01`, lines 563–603) show low upstream signal (three requests, 0 comments, 1 total reaction; priority `P2`) and document how substring-based deletion in Stacked CLI risks corrupting developer code.
  - `ROADMAP.md` (line 23) defers versioned source migrations, generated-baseline tracking, and three-way merges until post-1.0.
- **Implications:** Adding mutating `vf rename page` / `vf delete page` commands to VF 1.0 would pull AST symbol resolution and partial-refactor failure modes into `vf_cli`, duplicating mature Dart Analyzer / IDE refactoring tools in VS Code and IntelliJ while introducing high risk to developer-owned files (`AGENTS.md` rule 9).
- **Simplest recommendation:** Design connected page generation around **one single authoritative registration seam** per route/feature so standard IDE rename/delete + removing one registry entry leaves zero orphaned routes or DI wiring. Defer mutating CLI rename/delete commands to post-1.0; at most, allow a read-only impact preview (`--dry-run`) if it reuses the registry reader at near-zero cost.
- **Owner-level decision (material product outcome changes):** Confirm that VF 1.0 satisfies `GX-CLI-01` via a single authoritative registration seam + documented IDE/manual maintenance (with optional read-only impact preview) instead of shipping mutating CLI rename/delete commands. *Outcome change:* Keeps `vf_cli` additive-only for developer source files in 1.0 and avoids pulling `analyzer`-level refactoring complexity into the CLI.
- **Required future evidence:** Verified walkthrough/test on the generated consumer confirming that renaming or deleting a generated page via standard editing/IDE refactor and updating the single registration seam leaves `flutter analyze` and tests green with no orphaned wiring (`GX-CLI-01`).

---

### 6. Per-target capability honesty (Web credentials, desktop secure storage, and desktop environments) under the six-target policy
- **Class:** **Required VF 1.0 functionality**
- **Evidence:**
  - `docs/designs/vf_ecosystem/vf-1.0-acceptance.md` (lines 5–16) mandates all six Flutter targets and all three desktop CLI hosts, while requiring that *"A secure credential request must only use an adapter that provides the claimed security guarantees"* (line 10).
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 140, 146) requires offline restart restoring local session and pending mutations across VF Commerce (Android, iOS, Web) while acknowledging native secure storage is unavailable on Web.
  - `packages/vf_storage/README.md` (lines 54–59) currently limits `VfNativeSecureStorageAdapter` to `android` and `ios` only — excluding macOS, Windows, and Linux even though `flutter_secure_storage` ships Darwin, Linux, and Windows federations (`docs/decisions/phase-0-readiness.md` line 37).
  - `packages/vf_cli/lib/src/project/project_generator.dart` (lines 24, 1024, 1095) and `environment_manifest.dart` (lines 454–457) hardcode `['android', 'ios', 'web']`; desktop targets have no CLI scaffold, build, run, or environment-isolation support yet.
- **Implications:**
  - Without an explicit Web session/credential contract, VF Commerce's Web offline-restart requirement directly collides with `VfNativeSecureStorageAdapter`'s strict refusal to fall back to browser storage.
  - Attempting to replicate Android/iOS native build-flavor patching on Windows and Linux (which lack native Flutter `--flavor` equivalents) would create fragile native project patchers (`CMakeLists.txt` / `.vcxproj` / `.desktop` hacking).
  - Missing Windows and Linux CI/host runners will keep the mandatory six-target and three-host acceptance gates **BLOCKED** (`vf-1.0-acceptance.md` line 16).
- **Simplest recommendation:**
  - **Explicit per-target credential boundary:** Keep `VfNativeSecureStorageAdapter` strict (never downgrade to browser preferences). Define how Web apps (and VF Commerce on Web) persist/restore sessions honestly (e.g., browser-managed session cookie with deterministic backend or explicit opt-in non-native browser session persistence clearly distinguished from native secure storage). Evaluate enabling `flutter_secure_storage` on macOS/Windows/Linux only with explicit per-OS capability checks (Keychain entitlements, Linux `libsecret`/active keyring, Windows DPAPI) and clean `unsupportedPlatform` fallback when a Linux keyring is absent.
  - **Keep desktop environment isolation simple:** Use `--dart-define-from-file` + validated VF environment namespaces on macOS, Windows, and Linux (avoiding invasive Windows/Linux native flavor patching; only wire macOS schemes/bundle IDs if cleanly justified).
  - **Validate runner availability early:** Confirm authorized Windows and Linux runner/CI access during early implementation so desktop app and CLI-host lanes are not late release blockers.
- **Required future evidence:** Per-target capability matrix in formal design; live VF Commerce Web session-persistence test proving `VfNativeSecureStorageAdapter` still throws `unsupportedPlatform` on Web; actual macOS/Windows/Linux generated-app and CLI-host evidence records (or explicit `BLOCKED` status if a runner is unavailable).

---

### 7. Keep 1.0 "comprehensive inspection" bounded, release-safe, and strictly outside app runtime dependencies
- **Class:** **Implementation or prototype verification**
- **Evidence:**
  - `packages/vf_devtools/pubspec.yaml` (lines 1–10) is a clean zero-runtime-dependency asset carrier; `packages/vf_cli/pubspec.yaml` and `packages/vf_mcp/pubspec.yaml` are pure Dart; `packages/vf_flutter/lib/src/flutter_bootstrap.dart` (lines 125–131) registers debug inspection only under `kDebugMode`.
  - `packages/vf_cli/lib/src/project/project_generator.dart` (lines 379–418) does not yet wire `vf_devtools` into generated apps' `dev_dependencies`, even though `concepts_brief.md` (line 66) lists development DevTools as a Quick Start default.
  - `concepts_brief.md` (lines 46, 144) expands inspection to cover lazy DI metadata, cache activity, pending offline mutations, sync failures/conflicts, and session state, while `STATUS.md` (line 70) established a 256 KiB VF diagnostic response cap (1 MiB DWDS discovery cap).
- **Implications:** Expanding inspection without strict boundaries risks leaking PII (cart contents, account identifiers, auth tokens), exceeding the 256 KiB payload budget, or accidentally pulling DevTools/host packages into runtime closures.
- **Simplest recommendation:** Define a credible 1.0 comprehensive-inspection boundary by reusing the existing `VfDiagnosticRegistry` allowlist, bounded event/snapshot protocol, read-only STDIO MCP, and `dev_dependencies`-only `vf_devtools` carrier. Limit new 1.0 inspectors (cache, sync queue, session, navigation, theme/locale) to **allowlisted operational counts, states, IDs, and redacted error codes** — never raw storage/cache payloads, HTTP bodies, or arbitrary object reflection. Wire `vf_devtools` exclusively into `dev_dependencies` during `vf create`.
- **Required future evidence:** Generated-app graph check verifying `vf_devtools` is absent from runtime closure; redaction and 256 KiB payload-bound tests covering sync/cache/session inspectors; release-build symbol-omission verification across all six targets.

---

### 8. Release boundaries, packaging hygiene, and hosted consumer resolution remain unverified across the 18 packages
- **Class:** **Implementation or prototype verification**
- **Evidence:**
  - `docs/decisions/phase-0-readiness.md` (lines 23–26) and `README.md` (line 41): all 18 package names were HTTP 404 on pub.dev on 2026-11-25 (unreserved), there is no repository `LICENSE` or `NOTICE` file, and copyright holder / verified publisher ownership remain pending (`DECISIONS.md` D01, D13).
  - `packages/vf_cli/lib/src/project/module_selection.dart` (line 14) hardcodes `packageConstraint = '^0.0.1'`, and all MVP external consumer tests used path-rewriting staging (`stage_local_sources.dart`; `DECISIONS.md` D20; `STATUS.md` line 89).
  - `STATUS.md` (line 3): the local checkout has zero commits and no remote.
- **Implications:** Coordinated release of 18 interdependent packages can fail at the last mile due to version skew between `vf_cli` templates and published constraints, missing Apache-2.0/BSD-3-Clause/MIT attribution notices (`signals_*` is Apache-2.0), or transitive solver conflicts hidden by workspace resolution (`phase-0-readiness.md` line 15).
- **Simplest recommendation:** Keep the 18-package structure stable unless an RFC justifies a change, derive `vf_cli`'s generated dependency constraints from one synchronized version constant, and run pre-release dry-run verification against an unrewritten local/staged package repository (plus `pub publish --dry-run` in topological order) before requesting publication authorization.
- **Required future evidence:** Passing `dart/flutter pub publish --dry-run` on all publishable members, complete `LICENSE` + third-party `NOTICE` inventory for the final 1.0 resolved lockfile, non-rewritten `vf create` resolution proof, and explicit owner authorization before publishing or external setup.

---

### 9. Unify `examples/ecommerce` and the VF Commerce acceptance app to avoid maintaining redundant example suites
- **Class:** **Non-blocking improvement**
- **Evidence:**
  - `docs/designs/vf_ecosystem/concepts_brief.md` (lines 11, 17, 120–132) designates VF Commerce as the official end-to-end reference app built via `vf create` + `vf generate` and using `examples/ecommerce/README.md` (currently a 5-line placeholder) as its starting point.
  - `PLAN.md` (line 125) and `docs/designs/v_cli_flutter/v_cli_flutter.md` (line 329) also list separate `examples/{counter,ecommerce,chat,playground}` apps plus `minimal` and external adapters.
- **Implications:** Maintaining both a hand-wired in-repo `examples/ecommerce` and a separately generated VF Commerce acceptance fixture — plus redundant `counter`/`chat`/`playground` examples — adds maintenance drag without adding unique verification signal.
- **Simplest recommendation:** Make `examples/ecommerce` the single canonical, CLI-reproducible VF Commerce reference app (verified outside the workspace via `vf create` + `vf generate` + deterministic backend). Let the default `vf create` starter supersede `examples/counter`, keep `compatibility_tests/minimal_flutter` and the external adapter/generator fixtures as the composition proofs, and defer `examples/chat` and `examples/playground` to post-1.0 unless a specific P0/P1 regression case requires them.
- **Required future evidence:** Reproducible script/doc proving VF Commerce builds and passes its acceptance suite outside the workspace using only installed `vf` + public APIs.

---

### 10. Explicit 1.0 deferrals to protect simplicity and prevent scope creep
- **Class:** **Deferred functionality**
- **Evidence:** `ROADMAP.md` (lines 19–41), `rfcs/0003-getx-migration-deferral.md`, `docs/designs/vf_ecosystem/concepts_brief.md` (lines 69, 106, 116, 176), and `docs/decisions/phase-0-readiness.md` (line 46).
- **Implications:** Keeping the items below explicitly outside VF 1.0 prevents dependency conflicts, security-model expansion, and maintenance bloat before 1.0 stabilizes.
- **Simplest recommendation (confirm as deferred in formal design):**
  - **GetX migration, compatibility adapters, and API cloning** (D21 / RFC 0003).
  - **`vf upgrade`, cross-version app/source migrations, three-way merges, and historical templates** (Pre-release development policy; define the semver, deprecation, and upgrade *policy* before 1.0 GA, implement migration tooling post-1.0).
  - **Executable remote CLI plugins, template Dart hooks, and a hosted plugin marketplace** (keep 1.0 community generators strictly declarative data).
  - **General distributed sync engine, state time travel, release-mode interactive debugging, runtime code loading, and universal state-engine replacement.**
  - **Extra official architecture templates (`Simple`, `Clean Architecture`, `MVVM`) beyond Official Modular + one independent custom template proof** (`concepts_brief.md` line 69).
  - **Optional typed Slang generation (`P4.6b`) and standalone native on-device log file sink (`P2.3b-file`):** Defer unless a concrete P0/P1 requirement demands them — `phase-0-readiness.md` line 46 notes a `slang_build_runner` (`build <5`) vs. `build_runner 2.17.1` (`>=5`) conflict, and keyed localization (with nested catalogs, script-qualified locales, and RTL) plus host JSONL already cover VF Commerce and `GX-I18N-01`/`02`.
- **Required future evidence:** Explicit Non-Goals / Deferrals section in the formal VF 1.0 design and release-readiness audit confirming none of these items leak into 1.0 blockers.
