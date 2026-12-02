# Antigravity via Paseo — Design Critic Brainstormer

Paseo agent ID `c6ddd2f4-babe-4a35-b7f5-621b400a9ae1`. Final reviewer response follows.

#### Inputs Read & Freshness Probe

- **Parent-turn marker:** not provided
- **Persona & EGM standards read:**
  - `$HOME/.gemini/config/plugins/egm/agents/design_critic.md`
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/heilmeier-standard.md`
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/feature-spec-standard.md`
- **Target review input read:**
  - `docs/designs/v_cli_flutter/review_input.md` (lines 1–37)
- **Selected source files read (from frozen snapshot):**
  - `ARCHITECTURE.md` (lines 1–75)
  - `DECISIONS.md` (lines 1–55)
  - `PLAN.md` (lines 1–144)
  - `docs/decisions/mvp-roadmap.md` (lines 1–56)
  - `docs/decisions/phase-1-3-task-graph.md` (lines 1–97)
  - `rfcs/0001-runtime-contracts-and-ownership.md` (lines 1–34)
  - `rfcs/0004-replaceable-engine-contracts.md` (lines 1–55)
  - `rfcs/0005-di-scope-overrides.md` (lines 1–146)
  - `rfcs/0006-environment-isolation.md` (lines 1–56)
- **Additional cross-referenced snapshot files read (cited by `review_input.md`):**
  - `rfcs/0002-diagnostics-and-host-inspection.md` (lines 1–25)
  - `docs/decisions/phase-0-readiness.md` (lines 1–71)
  - `STATUS.md` (lines 1–47)
  - `docs/testing/p1-1a-verification.md` (lines 1–157)
- **Missing inputs:** None (all prompt-specified inputs were present and readable).

---

#### Design Critic Findings (Mode: BRAINSTORM)

All 7 findings preserve the mandatory MVP outcomes, equal priority across Android/iOS/Web, fixed Flutter 3.50.0 / Dart 3.14.0, and verified P1.1a.

---

##### Finding 1 — Flutter-typed portable contracts have no valid package home, and `vf_state`'s "optional `vf_flutter`" edge is impossible in Dart Pub

- **Problem:** The architecture creates two structural contradictions in its package DAG that directly block engine replacement and true feature exclusion:
  1. `vf_contracts` must remain pure Dart with zero Flutter SDK dependency because `vf_core`, `vf_cli`, and `vf_mcp` depend on it. Meanwhile, `vf_router` depends on `go_router`, `vf_i18n` depends on `Slang/intl`, and `ARCHITECTURE.md` mandates keeping runtime interfaces outside engine packages so community adapters do not pull in official engines. However, portable `VfRouter` (route builders, `RouterConfig`/Navigator attachment, `BuildContext`) and `VfLocalization` (`Locale`, `LocalizationsDelegate`, RTL `TextDirection`) require Flutter SDK types. There is no designated Flutter-contract boundary in the 18-package table—putting them in `vf_contracts` breaks pure-Dart CLI/MCP/core; putting them in `vf_router`/`vf_i18n` drags GoRouter/Slang into every community adapter and custom consumer.
  2. `ARCHITECTURE.md` declares `vf_state` as depending on `vf_core, vf_contracts; optionally vf_flutter for widget integration; Signals`. Dart Pub has no optional required dependencies (`ARCHITECTURE.md` itself acknowledges this on line 9). Once `vf_state` ships narrow-rebuild Flutter widgets (`P3.1`) or imports `signals_flutter`, `vf_state` unconditionally requires the Flutter SDK.
- **Exact supporting evidence:**
  - `ARCHITECTURE.md:9` ("Dart required dependencies cannot be selectively removed while their requiring package remains installed"), `ARCHITECTURE.md:17` (`vf_contracts`: pure portable interfaces), `ARCHITECTURE.md:22–26` (`vf_flutter`, `vf_state` "optionally `vf_flutter`", `vf_router` + GoRouter, `vf_i18n` + Slang/intl), `ARCHITECTURE.md:32–33` (`vf_mcp`/`vf_cli` never Flutter SDK), `ARCHITECTURE.md:36` ("Keep runtime interfaces outside their engine implementation package").
  - `rfcs/0004-replaceable-engine-contracts.md:11–20`, `24–39`, `45` ("verify that a custom composition and community adapter can use the portable API without picking up the official engine"), `55` (leaves "the location of Flutter-specific shared types" unresolved).
  - `DECISIONS.md:D01, D04, D18, line 50` (defers split packages to P4).
  - `PLAN.md:59` (`P2.1: vf_contracts`), `72` (`P3.1: narrow rebuild widget`).
- **Confidence:** `confirmed document contradiction`
- **Severity and implementation impact:** **Blocker.** Freezing `P2.1` without resolving Flutter-typed contract placement will either contaminate `vf_contracts` with Flutter (breaking `vf_cli`/`vf_mcp` pure-Dart guarantees) or couple `VfRouter`/`VfLocalization` to `vf_router`/`vf_i18n` (making true exclusion and community adapter portability impossible without a breaking package split in P4).
- **Simplest solution (strongest MVP-preserving alternative):** Keep the 18-package boundary without adding new contract packages by establishing a two-tier contract split across existing foundation packages:
  - `vf_contracts` (pure Dart): wire/diagnostic DTOs, capability/lifecycle/error contracts, `VfHttpClient`, `VfStorage`, `VfCache`, `VfLogSink`, pure-Dart route metadata/events, and pure-Dart keyed translation lookup (`VfTranslator`).
  - `vf_flutter` (Flutter foundation, zero engine deps): Flutter-typed portable adapter contracts (`VfRouter` / `VfRouterAdapter` widget & `RouterConfig` bridge, `VfLocalization` delegate bridge, widget scope hooks). A community router adapter depends only on `vf_flutter` + `vf_contracts` (zero GoRouter).
  - Remove the impossible "optionally `vf_flutter`" claim on `vf_state`: make `vf_state` explicitly a Flutter package (`vf_flutter`, `vf_core`, `vf_contracts`, `signals_flutter`), while pure-Dart consumers use `vf_core` directly (or `signals_core` via a future pure-Dart adapter if demand emerges).
- **MVP versus later:** **MVP** (must settle before `P2.1` freezes contracts).
- **Human decision required:** **Yes** — approve placing Flutter-typed portable contracts in `vf_flutter` (versus introducing `vf_flutter_contracts`) and confirm `vf_state` as a Flutter-only package for MVP.

---

##### Finding 2 — Non-blocking async factory disposal conflicts with dependent-before-dependency cleanup, leaves async singletons unspecified, and lacks an atomic handoff fence

- **Problem:** Three lifecycle invariants clash in `rfcs/0005` and `rfcs/0001`:
  1. **Use-after-dispose and double-disposal during in-flight async factories:** `rfcs/0005` states that `scope.dispose()` finishes cleanup of all previously acquired owned resources while logically cancelled async factories remain physically pending, AND that failed initialization rolls back attempt-owned acquisitions. If an in-flight async factory borrows a scope-owned singleton `Dep` (or acquires a scope-managed sub-resource `Sub`) before an `await`, and `scope.dispose()` runs during that `await`:
     - If `Sub` is already registered on `scope`, `scope.dispose()` disposes `Sub` and `Dep` *while the factory is still running*, violating dependent-before-dependency ordering (`rfcs/0001:19`), exposing a disposed `Dep` when the factory resumes, and racing the factory's own rollback cleanup (`rfcs/0005:60`) if the factory throws.
     - If `Sub` is not yet registered on `scope`, `scope.dispose()` finishes *without* having disposed `Sub`, contradicting `rfcs/0005:66` ("previously acquired scope-owned resources have completed disposal").
  2. **Async singleton omission:** `rfcs/0005:27` defines `Async singleton` and `rfcs/0001:17` shares one in-flight lazy init per scope, but `rfcs/0005:64–72` specifies non-blocking logical cancellation *only* for async factories. Whether `scope.dispose()` awaits or detaches an in-flight async singleton (or allows late singleton cleanup to race dependents) is unspecified.
  3. **Caller-owned handoff race boundary & stalled disposer visibility:** `rfcs/0005:68, 137` requires single-owner handoff under concurrent completion and closure, which is ambiguous across Dart microtasks unless a single synchronous commit fence is specified. Also, `rfcs/0005:72` notes an acquired disposer can stall closure indefinitely with no diagnostic warning threshold.
  - **Smallest deterministic proof:** A pure-Dart `Completer`-driven test in `P2.2`: register scoped disposable `Dep`, managed factory `Sub`, and async factory `Svc` that borrows `Dep`, acquires `Sub`, awaits `gate.future`, then accesses `Dep` (and throws on a second test variant). Start `scope.findAsync<Svc>()`, await `scope.dispose()`, then complete `gate` — verify whether `Dep` is already disposed mid-flight and whether `Sub` is double-disposed or leaked.
- **Exact supporting evidence:**
  - `rfcs/0005-di-scope-overrides.md:23–28` (`Async singleton` table entry), `60–61` (attempt rollback & dependent-before-dependency), `64–72` (closure completes while factory pending; late cleanup may run after dependencies are gone; acquired disposer stall risk), `134–140` (factory race acceptance cases).
  - `rfcs/0001-runtime-contracts-and-ownership.md:17` (shared in-flight lazy init), `19–20` (dependent-before-dependency disposal and cooperative cancellation).
- **Confidence:** `confirmed document contradiction` (between `rfcs/0005:60–61` and `66–70`) and `prototype risk` (for microtask handoff timing).
- **Severity and implementation impact:** **Blocker.** Getting this wrong in `vf_core` (`P2.2`) creates subtle double-disposal, leaked sub-acquisitions, and use-after-dispose bugs across every async controller, HTTP client, and storage initializer.
- **Simplest solution:** Unify async singletons and async factories under one `CreationAttempt` state machine:
  1. Give every async creation an explicit `CancellationToken` and an **attempt-local staging list** for sub-acquisitions created during that attempt.
  2. Define one **synchronous atomic commit fence** when an attempt returns: if `scope.isOpen`, atomically transfer staged acquisitions + result to `scope` (or to caller for caller-owned) *before* resolving the `Completer`; if `scope.isClosing`/`isClosed`, complete callers with `VfScopeClosedException`, dispose the late result first, then dispose attempt-staged acquisitions in reverse order (exactly once, zero race with `scope.dispose()`).
  3. Explicitly document that borrowed scope-owned dependencies MAY be disposed once `token.isCancelled` fires, so async factories must check `token.isCancelled` after `await` before using borrowed dependencies.
  4. Apply the exact same logical-cancellation + late-cleanup rule to in-flight async singletons.
  5. Keep hard disposal deadlines Post-MVP, but emit a bounded diagnostic warning if an acquired disposer stays pending beyond a debug threshold (e.g., 5s) so stalled disposers fail loudly in tests/inspection.
- **MVP versus later:** **MVP** (freeze in `P2.1`/`P2.2`); configurable hard cleanup timeouts and drain modes stay **Post-MVP**.
- **Human decision required:** **Yes** — confirm that in-flight async singletons share the same non-blocking logical-cancellation policy as async factories, and approve attempt-staged sub-acquisition ownership before commit.

---

##### Finding 3 — GoRouter 18.x page-key reuse, animated pop lifecycle, and Web ephemeral state conflict with route-instance ownership and portable `VfRouter` semantics

- **Problem:** Three platform/engine behaviors in GoRouter 18.x + Flutter Navigator 2.0 threaten the route-ownership and Web parity contracts:
  1. **Premature disposal during exit transitions & iOS swipe-back:** On a committed pop (including Android system Back and committed iOS Cupertino swipe-back), `NavigatorObserver.didPop` and `GoRouterDelegate` listeners fire *before* the exit transition finishes while the departing widget still builds and reads `Signals` state. Disposing the route-instance scope at pop-commit throws `ScopeClosed`/disposed-controller errors during exit frames. Conversely, cancelling a partial iOS swipe-back must leave the scope untouched.
  2. **Key reuse on `replace()` and declarative `go()`:** `phase-0-readiness.md:59` already confirmed from GoRouter 18.1.4 source that declarative match keys are path-derived and `replace` can reuse the previous `Page.key`. If `vf_router` ties scope disposal solely to Flutter widget `State.dispose()` using GoRouter's `state.pageKey`, Flutter matches and reuses the old `State`—leaking or cross-contaminating the previous route's scope and controllers across replaced instances.
  3. **Web refresh/Back/Forward vs portable arguments & results:** `rfcs/0004:28–30` mandates navigation arguments and return results as part of the common portable contract, while `mvp-roadmap.md:25` mandates Web refresh, browser Back/Forward, and deep links. In GoRouter on Web, in-memory `extra` arguments and imperative `push<T>` result futures do not survive browser refresh or cold deep links.
  - **Smallest deterministic proof:** Two `P3.2` widget tests:
    - (a) Cupertino route with a live `Signals` value read in `build()` under a 300ms pop transition: drag 40% and release (cancel) -> assert identical `scopeId` and 0 disposals; drag 80% and release (commit), pump mid-transition frames (`pump(100ms)`) before `pumpAndSettle()` -> assert 0 `ScopeClosed` exceptions during animation and exactly-once disposal after `pumpAndSettle()`.
    - (b) Imperative `replace()` from `/detail/1` to `/detail/2` (and `/detail/1` to `/detail/1`) -> assert a fresh `scopeId` is mounted and the prior scope is disposed exactly once.
- **Exact supporting evidence:**
  - `docs/decisions/phase-0-readiness.md:59` ("GoRouter's declarative match key is path-derived. Imperative `push` and `pushReplacement` generate a fresh key and `replace` may reuse the previous page key.").
  - `rfcs/0004-replaceable-engine-contracts.md:28–32` (`push`/`pop`/`replace`/`go`, arguments and results), `37–41` (Android Back, iOS Cupertino back gestures, Web URL/Back/Forward/refresh, unique route-instance identity, committed removal vs hidden).
  - `docs/decisions/mvp-roadmap.md:23–25, 36`; `docs/decisions/phase-1-3-task-graph.md:86`.
- **Confidence:** `prototype risk` (GoRouter 18.1.4 key reuse is confirmed in `phase-0-readiness.md:59`; exact 18.1.4 transition/gesture ordering requires `P3.2` verification).
- **Severity and implementation impact:** **Blocker.** Route-scope leaks or mid-animation disposal crashes invalidate VF's core value proposition across all three equal-priority MVP targets.
- **Simplest solution:**
  1. Mint a VF-owned monotonic `routeInstanceId` per logical navigation entry (fresh on `push`, `replace`, or distinct route match; preserved across rebuilds of the same active entry) and key a `VfRouteScopeWidget` on `ValueKey(routeInstanceId)` instead of relying on GoRouter's `pageKey`.
  2. Use **two-phase route teardown**: on committed removal, emit a `routeClosing` cancellation signal (immediately cancelling in-flight scoped Dio requests and suppressing late state writes), and execute final `scope.dispose()` in `VfRouteScopeWidget`'s `State.dispose()` (or `Route.completed`) once the exit animation finishes.
  3. Clarify in `rfcs/0004` that **portable Web-safe arguments MUST use path/query parameters**, while in-memory `extra` arguments and `push<T>` return results are explicitly **ephemeral** (not preserved across Web page refresh or cold deep links).
- **MVP versus later:** **MVP** (validate in `P3.2` before `P4.2` and `P5` templates).
- **Human decision required:** **Yes** (only to confirm the Web-ephemeral clarification on `VfRouter` arguments/results in `rfcs/0004`; two-phase teardown is an implementation detail verified in `P3.2`).

---

##### Finding 4 — Direct multi-client Web DWDS attachment, missing push log transport, `vf_devtools` dependency pollution, and release-stripping boundaries risk breaking G6/MVP inspection parity

- **Problem:** Four concrete gaps undermine the shared Android/iOS/Web inspection architecture:
  1. **Web DWDS multi-client collision:** `rfcs/0002:21` assumes CLI, MCP, and DevTools each connect directly via VM Service/DWDS while `vf run` also collects persistent Web JSONL (`mvp-roadmap.md:25, 53`). Unlike native VM Service, Flutter Web's DWDS debug proxy is known to restrict or drop concurrent debug clients (`unverified` on exact Flutter 3.50.0 until `P3.5`). Direct multi-client attachment can break the mandatory MVP check of reading the same live Web session from CLI, DevTools, and MCP.
  2. **No streaming push transport specified for host JSONL:** `rfcs/0002:15` defines only a pull-based service extension (`registerExtension`), omitting how `vf run` continuously captures bounded events/logs from Android, iOS, and Web into `.vf/logs/<session>/` JSONL without lossy polling. Using `dart:developer.postEvent` on the VM Service `Extension` stream is the standard push path, but DWDS forwarding of `postEvent` on Flutter 3.50.0 is unverified.
  3. **`vf_devtools` pollutes consumer dependency solves:** `ARCHITECTURE.md:34` places `DevTools SDK/tooling and Flutter where required` inside `vf_devtools`'s dependencies, while `rfcs/0002:16` adds `vf_devtools` to consumer `dev_dependencies`. In Dart Pub, a package in `dev_dependencies` still solves all of its own `dependencies` (`devtools_extensions`, `devtools_shared`, `vm_service`, etc.) into the consumer app's `pubspec.lock`, risking version conflicts with consumer packages.
  4. **Compile-time vs runtime release stripping & MCP pagination conflation:** `rfcs/0006:17–18, 42` combines a runtime policy (`prod` debug off by default) with a release build invariant (all release artifacts omit debug endpoints, even `dev` release). If debug registration is gated only by runtime `vf_config` flags, Dart AOT/dart2js/dart2wasm cannot tree-shake `registerExtension` or `ext.vf.*` code. Separately, `phase-0-readiness.md:47` flags `dart_mcp 0.5.2`'s incomplete protocol pagination, which is orthogonal if VF implements pagination in tool input/output schemas.
- **Exact supporting evidence:**
  - `rfcs/0002-diagnostics-and-host-inspection.md:15–17, 21, 25`; `ARCHITECTURE.md:34, 62`.
  - `docs/decisions/mvp-roadmap.md:25, 27, 42, 53–54`.
  - `rfcs/0006-environment-isolation.md:17–18, 42, 53–54`.
  - `docs/decisions/phase-0-readiness.md:47, 62`.
- **Confidence:** `confirmed document contradiction` (`ARCHITECTURE.md:34` vs clean dev-only consumer isolation in `rfcs/0002:16`) and `prototype risk` / `unverified` (exact Flutter 3.50.0 DWDS multi-client & `postEvent` behavior, and Flutter 3.50.0 Web hot reload support).
- **Severity and implementation impact:** **Blocker.** Web inspection and release endpoint absence are hard MVP acceptance gates (`mvp-roadmap.md:53–54`). Discovering a DWDS single-client limit in Phase 6 would force rewriting `vf run`, `vf inspect`, and `vf_mcp` transport late.
- **Simplest solution:**
  1. **Single-collector host session in `vf run`:** Let `vf run` hold the single authorized VM Service/DWDS connection per running session, subscribe to `postEvent('vf.diagnostic', ...)` (or bounded pull fallback if DWDS drops `postEvent`), write `.vf/logs/<session>/` JSONL + latest bounded snapshot, and serve `vf inspect` and `vf mcp serve` from that host-owned session (via local JSONL/snapshot files + optional localhost/IPC query relay). This eliminates multi-client DWDS contention between CLI/MCP/`vf run` and gives Android, iOS, and Web one identical reader path.
  2. **Zero-dependency asset-only `vf_devtools` package:** Author the DevTools web extension in an unpublished internal app directory (`tool/` or `packages/vf_devtools/extension_app/`) and commit/ship only the compiled `extension/devtools/build/` + `config.yaml` in `packages/vf_devtools` with **zero Dart `dependencies`**. Consumer apps get DevTools discovery with zero solver footprint.
  3. **Hard compile-time `if (kDebugMode)` outer gate:** Wrap all `registerExtension`/`postEvent` hooks in `if (kDebugMode)` (compile-time constant) with the `prod` default-off check inside it, and define an explicit release verification test (binary/JS symbol scan for `ext.vf.` + negative connection probe).
  4. Put `cursor`/`limit` pagination inside VF MCP tool schemas so either `dart_mcp` or `mcp_dart` satisfies bounded output rules cleanly, and keep `vf mcp serve` strictly free of non-JSON-RPC writes to `stdout`.
- **MVP versus later:** **MVP** (prove DWDS, `postEvent`, DevTools zero-dep discovery, and release stripping in an early `P3.5` spike before `P6`).
- **Human decision required:** **Yes** — approve zero-dependency asset-only packaging for `vf_devtools` and pre-authorize the single-collector `vf run` host session topology if `P3.5` confirms DWDS concurrent-client limits.

---

##### Finding 5 — Environment isolation (`rfcs/0006`) introduces 6-way IDE/CLI config drift, omits iOS `.pbxproj` generation mechanics, overlooks `localhost:<port>` cookie leakage, and blurs Web vs native secure storage

- **Problem:** Four practical platform/tooling hazards exist in `rfcs/0006`:
  1. **IDE launches bypass `vf` CLI validation & create config drift:** VS Code `.vscode/launch.json` (`"type": "dart"`) and IntelliJ `.run/` invoke `flutter run` directly so breakpoints, hot reload, and IDE DevTools work—they do not invoke `vf run`. Splitting configuration across `vf.yaml`, `config/.env.{dev,staging,prod}`, Android Gradle, iOS `xcconfig`/schemes, `launch.json`, `.run/`, and `Makefile` creates 6+ synchronized files where editing `vf.yaml`/`.env` silently drifts from IDE launches and bypasses `vf` CLI pre-flight validation.
  2. **Unaddressed iOS `project.pbxproj` mutation complexity:** `flutter create` does not generate multi-environment iOS schemes or the 9 required build configurations (`Debug`/`Profile`/`Release` × `dev`/`staging`/`prod`). Patching freshly generated `project.pbxproj` files (which contain SDK-version-dependent UUIDs) is notoriously brittle, yet neither `rfcs/0006` nor `PLAN.md:99–101` specifies how `vf create` generates or validates iOS schemes/configurations deterministically and reversibly.
  3. **Local Web cookie cross-environment leakage:** `rfcs/0006:37` relies on distinct Web origins for cookie and storage isolation. However, **HTTP cookies are not port-scoped**—testing `dev`, `staging`, and `prod` locally on `http://localhost:8081` vs `:8082` vs `:8083` leaks cookies across all three environments!
  4. **Web vs native secure storage & mobile reinstall persistence:** `flutter_secure_storage_web` encrypts into `localStorage` with JS-accessible keys (requiring a Secure Context for WebCrypto and offering no XSS isolation, unlike Android Keystore / iOS Keychain). Meanwhile, Android's default `allowBackup="true"` can corrupt Keystore-backed prefs on backup/restore, and iOS Keychain entries survive app uninstall (causing stale test markers across simulator runs). Also, Flutter Web's default service-worker generation in 3.50.0 is `unverified` (legacy PWA service worker was deprecated in recent Flutter 3.x releases).
- **Exact supporting evidence:**
  - `rfcs/0006-environment-isolation.md:9–22` (`vf.yaml`, 4 `.env.*`, VS Code/IntelliJ/Makefile), `35–38` (Android flavors, iOS schemes, Web origins/cookies/service workers), `48–52` (MVP acceptance tests including flavor/scheme mismatch detection and IDE launch parity).
  - `docs/decisions/mvp-roadmap.md:23–27, 38, 51`; `docs/decisions/phase-0-readiness.md:37`; `PLAN.md:99–101`.
- **Confidence:** `prototype risk` (iOS `pbxproj` generation and Flutter 3.50.0 service-worker defaults) and `confirmed` web/tooling constraint (port-insensitive HTTP cookies, IDE direct `flutter run` launch, WebCrypto `localStorage` threat model).
- **Severity and implementation impact:** **Major.** Directly impacts `P5.1`/`P5.3` CLI generation reliability, `rfcs/0006` acceptance tests on all three targets, and security accuracy for Web storage.
- **Simplest solution:**
  1. **Single-carrier `--dart-define-from-file`:** Use Flutter's built-in `--dart-define-from-file=config/.env.<env>` (or JSON) identically in `vf run`/`vf build`, VS Code `launch.json`, IntelliJ `.run/`, and `Makefile`. It feeds Dart `vf_config`, Android Gradle (`DART_DEFINES`), and iOS `xcconfig` from one file. Keep `vf.yaml` minimal (env -> flavor/scheme/web-host/port/define-file), and have `vf_config` perform fail-fast startup validation—including checking compiled `VF_ENV` against native application/bundle ID or flavor—so IDE F5 launches get the exact same mismatch/missing-field errors as `vf run`.
  2. **Deterministic iOS flavor templating:** Instead of regex-patching `flutter create`'s `project.pbxproj`, generate clean `Flutter/{dev,staging,prod}.xcconfig` files, `xcshareddata/xcschemes/{dev,staging,prod}.xcscheme`, and a deterministic `.pbxproj` generator/template validated by `xcodebuild -list` + `flutter build ios --no-codesign` in CI/fixtures.
  3. **`.localhost` subdomains for local Web testing:** Use distinct RFC 6761 loopback hostnames (`dev.localhost`, `staging.localhost`, `app.localhost`) in local Playwright/CLI runs so cookies are isolated AND Chromium treats each origin as a Secure Context for WebCrypto.
  4. **Explicit `VfStorage` security capability + Android backup rules:** Distinguish `osKeystore` (Android/iOS) from `browserOriginScoped` (Web) in `VfStorage` capabilities so Web never falsely claims Keychain-equivalent security; configure Android `dataExtractionRules`/`fullBackupContent` to exclude secure storage in generated templates.
- **MVP versus later:** **MVP** (lock design before `P5.1`/`P5.3`; verify iOS/Android flavor build early).
- **Human decision required:** **Yes** — approve `--dart-define-from-file` as the unified CLI/IDE/native config carrier and confirm `VfStorage` capability separation between native OS keystores and Web origin storage.

---

##### Finding 6 — Bulk 17-skeleton enrollment in `P1.1b` and late platform/transport proofs invert risk order and collide with already-missing Android hardware

- **Problem:** The execution order in `phase-1-3-task-graph.md` and `mvp-roadmap.md` contradicts `review_input.md:9`'s goal ("Starting with a thin end-to-end slice should expose platform and contract problems early"):
  1. **High-risk unknowns are scheduled late:** `P1.1b` enrolls all 17 remaining packages upfront (including inert skeletons for Phase 4 and Phase 6 packages), followed by `P1.2`/`P1.3`/`P1.4` and the entire 6-package Phase 2 foundation (`P2.1–P2.6`) *before* proving the three highest-risk MVP gates: (a) mixed Dart/Flutter workspace + `P3.5` Web DWDS / native VM Service / DevTools dev-only discovery, (b) GoRouter 18.1.4 + iOS back-gesture / Web refresh lifecycle, and (c) Android/iOS multi-flavor builds and device availability.
  2. **Pre-existing hardware blocker ignored until the end:** `phase-0-readiness.md:13` explicitly observed **`adb devices -l` returned no devices**, yet `mvp-roadmap.md:54–56` declares that missing device/simulator/unsigned-iOS-release evidence leaves the MVP gate **BLOCKED** and defaults Android testing to a physical device. Discovering at Order 5 that Android or unsigned iOS release builds are blocked wastes months of upstream work.
  3. **Upfront 18-package tax without alternatives analysis (`feature-spec-standard.md` Alternatives Rule):** `vf_core`, `vf_config`, `vf_diagnostics`, and `vf_logger` are all mandatory inside `vf_flutter` (`ARCHITECTURE.md:7`) and cannot be excluded by Flutter apps. Maintaining 18 separate pre-1.0 packages (`ARCHITECTURE.md:66` warns Pub resolves them independently) multiplies pubspec, changelog, lockstep versioning, and consumer compatibility cost for minimal pure-Dart exclusion benefit—yet no consolidation alternative was evaluated.
- **Exact supporting evidence:**
  - `docs/designs/v_cli_flutter/review_input.md:9` (thin end-to-end slice to expose platform/contract problems early).
  - `docs/decisions/phase-1-3-task-graph.md:7–31` (DAG places `P3.5` after `G2` and `P3.4` after `P3.1–P3.3`), `56` (`P1.1b` enrolls all 17 remaining directories upfront).
  - `docs/decisions/mvp-roadmap.md:7–13, 23–24, 54–56`; `docs/decisions/phase-0-readiness.md:13` (`adb devices -l` empty), `23` (18 package names); `ARCHITECTURE.md:7, 66`; `STATUS.md:43`.
- **Confidence:** `confirmed document contradiction` (upfront 17-skeleton waterfall vs thin early-risk slice) and `confirmed` local blocker (`adb devices -l` empty vs hard MVP pass rule).
- **Severity and implementation impact:** **Major.** Directly governs the very next authorized task (`P1.1b`), total MVP engineering cost/timeline (Heilmeier Cost/Timeline), and risk of hitting a late **BLOCKED** gate.
- **Simplest solution:**
  1. **Replace bulk `P1.1b` with a just-in-time minimal mixed workspace + Gate 1.5 Fail-Fast Spike:** Enroll only `vf_cli` (done), `vf_contracts`, and `vf_flutter` (plus a minimal disposable spike app) in `P1.1b`. Immediately verify: (i) mixed `flutter pub get` with `test 1.32.0`, (ii) Android target readiness (connected device or authorized emulator), iOS simulator + `flutter build ios --release --no-codesign`, and Playwright Web run/build, and (iii) `P3.5` native VM Service + Web DWDS + DevTools dev-only discovery.
  2. Enroll remaining packages **just-in-time** as each vertical slice begins (`P2` foundation -> `P3` core engines -> `P4` storage/cache/i18n/umbrella -> `P6` MCP/DevTools).
  3. Explicitly weigh keeping 18 packages versus consolidating non-excludable foundation packages (e.g., folding `vf_config`, `vf_diagnostics`, `vf_logger` into `vf_core` or `vf_foundation`, reducing 18 packages to 15 while keeping `vf_contracts` pure Dart and all 6 feature modules independently excludable).
- **MVP versus later:** **MVP** (determines `P1.1b` scope immediately upon EGM approval).
- **Human decision required:** **Yes** — approve just-in-time package enrollment + early Gate 1.5 transport/platform readiness spike, clarify Android device vs authorized emulator policy for MVP acceptance, and decide whether to keep 18 packages or consolidate the mandatory foundation packages.

---

##### Finding 7 — Binding `vf_i18n` to `Slang/intl` in the MVP contradicts generation-free MVP scope and inherits an already-observed `build_runner` conflict

- **Problem:** `ARCHITECTURE.md:26` specifies `vf_i18n` with dependencies `vf_flutter, vf_contracts; Slang/intl`. However:
  1. `mvp-roadmap.md:38` scopes MVP localization strictly to **key-based translations with fallback** (generation-free), deferring plurals, RTL, and optional typed Slang generation to Post-MVP.
  2. `phase-0-readiness.md:46` already documented a live dependency conflict: `slang_build_runner 4.19.0` requires `build <5` while `build_runner 2.17.1` requires `>=5 <5.1`.
  3. Because Dart Pub cannot drop required dependencies of an installed package (`ARCHITECTURE.md:9`), linking `vf_i18n` to `slang`/`slang_flutter` in MVP forces every full-umbrella and generation-free consumer to carry unused Slang runtime dependencies and couples `vf_i18n` to an engine that isn't even exercised in MVP.
- **Exact supporting evidence:**
  - `ARCHITECTURE.md:9, 26` (`vf_i18n`: `vf_flutter, vf_contracts; Slang/intl`).
  - `docs/decisions/mvp-roadmap.md:38` (MVP: "key-based translations with fallback"; Post-MVP: "locale behavior including RTL and plurals, optional typed Slang generation").
  - `docs/decisions/phase-0-readiness.md:36, 46` (`slang_build_runner` vs `build_runner 2.17.1` conflict; "Keep generated typed translations optional and prove a separate generation-free keyed workflow").
  - `rfcs/0004-replaceable-engine-contracts.md:15`; `DECISIONS.md:D06, D18, line 50`.
- **Confidence:** `confirmed document contradiction`
- **Severity and implementation impact:** **Major.** Avoidable engine dependency bloat in `v_cli_flutter` and `vf_i18n`, plus unnecessary solver friction if users add `build_runner` to their apps.
- **Simplest solution:** Implement MVP `vf_i18n` as a lightweight, **zero-Slang** generation-free keyed localization package implementing the portable `VfLocalization` contract (JSON/map key lookup + locale fallback + Flutter `LocalizationsDelegate`, zero codegen). Deliver Slang typed generation Post-MVP as an optional separate adapter package (or opt-in bridge) once `slang_build_runner` and `build_runner` align without version pins.
- **MVP versus later:** **MVP** (zero-Slang keyed `vf_i18n`); **Post-MVP** (optional Slang typed adapter + plurals/RTL).
- **Human decision required:** **Yes** — confirm removing `slang`/`slang_flutter` from `vf_i18n`'s MVP runtime dependencies and moving Slang to an optional Post-MVP adapter.

---

#### Summary of Recommended Human Decisions Before Resuming Implementation

| # | Decision Needed | Impact |
|---|---|---|
| 1 | Place Flutter-typed portable contracts (`VfRouter`, `VfLocalization` Flutter hooks) in `vf_flutter` and treat `vf_state` as Flutter-dependent (no "optional `vf_flutter`") | Unblocks `P2.1` without breaking pure-Dart CLI/MCP or engine exclusion |
| 2 | Confirm unified `CreationAttempt` staging + atomic commit fence for both async factories and async singletons | Prevents `vf_core` (`P2.2`) use-after-dispose and double-disposal races |
| 3 | Clarify `VfRouter` Web-ephemeral `extra`/result semantics (path/query params for Web-persistent args) | Aligns `rfcs/0004` with Web refresh/deep-link acceptance in `P3.2` |
| 4 | Approve zero-dep asset-only `vf_devtools` packaging and single-collector `vf run` host session fallback/primary for DWDS | De-risks `P3.5` Web inspection parity and consumer dependency cleanliness |
| 5 | Approve `--dart-define-from-file` as unified CLI/IDE/native config carrier + `VfStorage` native-vs-Web security capability split | Eliminates 6-file IDE/CLI drift and Web storage security ambiguity in `P5` |
| 6 | Replace bulk 17-skeleton `P1.1b` with incremental enrollment + Gate 1.5 Fail-Fast Spike (and confirm Android device/emulator availability + whether to keep 18 vs ~15 packages) | Prevents late **BLOCKED** MVP gate and cuts premature multi-package overhead |
| 7 | Make MVP `vf_i18n` zero-Slang generation-free, deferring Slang to an optional Post-MVP adapter | Eliminates unused MVP engine dependency and `build_runner` conflict |
