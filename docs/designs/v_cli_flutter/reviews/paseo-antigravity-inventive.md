# Antigravity via Paseo — Inventive Catalyst Brainstormer

Paseo agent ID `032735bb-0a17-4486-9a7c-15893804b30b`. Final reviewer response follows.

Parent-turn marker: not provided

### Inputs Read and Missing Inputs

#### Inputs Read
- Persona: `$HOME/.gemini/config/plugins/egm/agents/inventive_catalyst.md`
- Standards:
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/zoom-out-standard.md`
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/feature-spec-standard.md`
- Frozen snapshot target and selected source files (repository-relative):
  - `docs/designs/v_cli_flutter/review_input.md`
  - `ARCHITECTURE.md`
  - `DECISIONS.md`
  - `docs/decisions/mvp-roadmap.md`
  - `docs/decisions/phase-0-readiness.md`
  - `docs/decisions/phase-1-3-task-graph.md`
  - `docs/observability/README.md`
  - `rfcs/0002-diagnostics-and-host-inspection.md`
  - `rfcs/0006-environment-isolation.md`
  - `packages/vf_devtools/README.md`
  - `packages/vf_diagnostics/README.md`
  - `packages/vf_logger/README.md`
  - `packages/vf_mcp/README.md`

#### Missing Inputs
- None.

---

### Findings (Mode: BRAINSTORM — Inventive Catalyst)

All seven findings preserve the mandatory requirements in `docs/designs/v_cli_flutter/review_input.md` (equal Android/iOS/Web MVP priority, fixed Flutter 3.50.0 / Dart 3.14.0, verified P1.1a, and live CLI + DevTools + read-only MCP inspection with host-persisted JSONL) while separating transport/tooling feasibility, release security, and lowest-effort proof.

---

#### Finding 1: Separate Web Transport Assumption and Duplicate JSONL Persistence Engines

- **Severity:** Blocker
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **Unified cross-platform inspection and host JSONL persistence across Android, iOS, and Web** versus **avoiding bespoke network brokers/Web forwarders and duplicate file-sink engines**. The design treats Web debug inspection/logging as requiring a separate transport while also mandating a full native in-app file JSONL sink (rotation, retention, permissions, backpressure, conditional `dart:io`) in `vf_logger` at P2.3b—even though host tooling must already build and own a second JSONL writer for `.vf/logs/` across all three targets.
- **Supporting Evidence:**
  - `rfcs/0002-diagnostics-and-host-inspection.md` (lines 11, 15, 21): calls in-app file sinks optional while requiring host capture of project-local JSONL and a "separate Web transport through Flutter tooling/DWDS or a verified platform adapter."
  - `docs/decisions/phase-1-3-task-graph.md` (lines 72, 89): makes native JSONL file sink with rotation, retention, backpressure, and permissions a mandatory P2.3b deliverable, and separates native VM Service from a Web transport proof in P3.5.
  - `packages/vf_logger/README.md` (lines 20, 22): specifies a native file JSONL sink with rotation/retention/permissions while stating "Host project logs are written by host tooling, not by mobile app assuming a shared filesystem."
  - `docs/decisions/mvp-roadmap.md` (lines 25, 53) and `docs/observability/README.md` (line 13): require host-persisted development JSONL isolated by app, environment, and instance across Android, iOS, and Web.
- **Confidence:** `confirmed document contradiction` (optional in-app file sinks in `rfcs/0002` line 11 vs. mandatory P2.3b native file rotation/retention in `phase-1-3-task-graph.md` line 72) + `prototype risk` (whether Flutter 3.50.0 / Chrome 158 DWDS reliably delivers `dart:developer.registerExtension` and `postEvent` over VM Service across hot restart/refresh; unverified on this SDK without running a spike).
- **Implementation Impact:** High. Eliminates an entire duplicate JSONL rotation/retention/permission implementation in Phase 2 and avoids designing/securing a custom Web-to-host HTTP/WebSocket log server.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Intermediary + Extraction / Taking Out**. Make `vf run` (wrapping `flutter run --machine`) the single host **Intermediary** across Android, iOS, and Web. `flutter run --machine` exposes a standard authorized VM Service WebSocket URI (`app.debugPort`) for both native devices/simulators and Web (via DWDS). The app emits bounded, redacted events via `dart:developer.postEvent` (with cursor catch-up over one `ext.vf.inspect` service extension), and `vf run` runs the **only** MVP JSONL persistence engine (rotation, retention, `0600` permissions) into `.vf/logs/<app>/<env>/<session>/`. Keep `vf_logger`'s sink port injectable in MVP (console + memory), and extract the in-app device file sink out of MVP.
  - **Alternative Considered:** Building a local host HTTP/WebSocket collector for Web (`POST /logs`) + keeping an in-app native file sink. Rejected for MVP because a custom HTTP endpoint adds CORS, auth-token, port-binding, and release-stripping surface that DWDS/VM Service already solves natively.
  - **Secondary Operational Trade-offs:** Host JSONL capture requires launching through `vf run` (or `vf attach`) rather than standalone `flutter run` without attachment; relies on DWDS `Extension` stream stability on Flutter 3.50.0 (must be verified in P3.5a, with cursor-based polling over `ext.vf.inspect` as a zero-extra-transport fallback if `postEvent` drops events on Web).
  - **Ideal Final Result (IFR):** One `dart:developer` wire mechanism (`ext.vf.inspect` + `postEvent`) and one host JSONL writer serve Android, iOS, and Web identically with zero custom network servers and zero conditional `dart:io` file-rotation code in MVP runtime packages.
- **MVP vs. Later:** Unified VM Service/DWDS transport + single host JSONL writer + injectable `vf_logger` sink port in **MVP**; optional in-app on-device file sink adapter for offline mobile crash/support logs in **Post-MVP**.
- **Human Decision Required:** Yes — confirm deferring the in-app native device file sink (rotation/retention/permissions) in `vf_logger` from P2.3b to Post-MVP while keeping host-persisted JSONL mandatory for Android, iOS, and Web.

---

#### Finding 2: Phase-Gate Ordering Defers Highest-Risk Transport, DevTools, and MCP Feasibility Proofs

- **Severity:** Blocker
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **De-risking the highest-uncertainty external platform constraints (Web DWDS attachment, multi-client VM Service concurrency, DevTools discovery, and `dart_mcp` vs. `mcp_dart` compatibility on Dart 3.14.0 / Flutter 3.50.0) before locking contracts** versus **enforcing sequential phase gates that complete all of Phase 1–2 before P3.5 and Phase 3–5 before P6 MCP SDK selection**. There is also a direct scheduling conflict between `mvp-roadmap.md` and `phase-1-3-task-graph.md`.
- **Supporting Evidence:**
  - `docs/decisions/phase-1-3-task-graph.md` (lines 24–30, 89): Mermaid graph gates `I[P3.5 Inspection feasibility]` strictly behind `G2` (which requires P2.1 Contracts, P2.2 full Scope Tree + async factory races, P2.3a Diagnostics, P2.3b Logger, P2.4 Config, P2.5 Flutter, and P2.6 Test harness).
  - `docs/decisions/mvp-roadmap.md` (lines 10, 13): places `P3.5` inside Order 2 alongside `P2.1–P2.6`, while keeping MCP and DevTools in Order 5 (`P6.1–P6.5`).
  - `DECISIONS.md` (line 30 `D19`, line 52) and `docs/decisions/phase-0-readiness.md` (line 47): defer `dart_mcp 0.5.2` vs. `mcp_dart 2.4.4` SDK selection and `vf_cli -> vf_mcp` wiring until Phase 6.
- **Confidence:** `confirmed document contradiction` (`phase-1-3-task-graph.md` line 28 `G2 --> P3.5` vs. `mvp-roadmap.md` line 10 placing P3.5 in Order 2) + `prototype risk` (DWDS multi-client behavior, Flutter 3.50.0 DevTools discovery, and `dart_mcp 0.5.2` handshake/solver fit with Dart 3.14.0 + `test 1.32.0`).
- **Implementation Impact:** High. Discovering a Web DWDS limitation, DevTools packaging constraint, or MCP SDK incompatibility *after* freezing P2.1 contracts and finishing Phases 2–5 forces cascading rework across `vf_contracts`, `vf_diagnostics`, `vf_flutter`, and `vf_cli`.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Preliminary Action + Cheap Dispensables**. Split P3.5 into two distinct checks:
    1. **P3.5a (Lowest-Effort Feasibility Probe — runs right after P1.1b, before P2.1 freezes contracts):** A disposable ~100-line Flutter app + ~150-line Dart host script (zero `vf_core`, `vf_config`, or feature engines) that verifies on Flutter 3.50.0 / Dart 3.14.0:
       - `flutter run --machine` -> VM Service URI -> `ext.vf.probe` + `postEvent` -> host JSONL on Android (if device present; else record blocked), iOS Simulator, and Web Chrome (Playwright).
       - Concurrent attachment of 2–3 VM Service clients (host collector + DevTools + second reader) and reconnect across hot reload / Web refresh.
       - Zero-dependency `extension/devtools/` discovery in DevTools 2.61.0 and positive-control release artifact stripping (`kDebugMode`).
       - Real STDIO MCP handshake with 1 read-only tool using `dart_mcp 0.5.2` (switching to `mcp_dart 2.4.4` immediately if `dart_mcp` fails handshake or solver constraints).
    2. **P3.5b (Integrated Proof — runs at G2 / Order 2):** Re-runs the same checks against the real `vf_flutter` + `vf_diagnostics` protocol.
  - **Secondary Operational Trade-offs:** ~1 day of upfront throwaway spike code before P2.1; small risk of discarding spike glue once real `vf_contracts` DTOs exist.
  - **Ideal Final Result (IFR):** Every external transport, DevTools discovery, release-stripping, and MCP SDK unknown is settled with primary evidence *before* a single line of `vf_contracts` transport API is finalized.
- **MVP vs. Later:** P3.5a probe before P2.1 and P3.5b at G2 are **MVP**; production multi-view DevTools polish and desktop target attachment are **Post-MVP**.
- **Human Decision Required:** Yes — approve splitting P3.5 so P3.5a runs ahead of P2.1 and locking the MCP SDK choice immediately after P3.5a instead of holding both candidates open until P6.

---

#### Finding 3: DevTools Extension Packaging Risks Polluting Consumer Dependency Resolution

- **Severity:** Major
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **Reliable DevTools extension discovery for consumer apps (including minimal and direct non-CLI installs)** versus **keeping consumer `pubspec.lock` and release artifacts free of `devtools_extensions`, `devtools_shared`, and `vm_service` version constraints**. `ARCHITECTURE.md` and `phase-0-readiness.md` treat `vf_devtools` as a single package depending on `devtools_extensions 0.5.1` (`vm_service >=13 <16`, `devtools_shared ^13.0.0`), while `rfcs/0002` proposes adding it to consumer `dev_dependencies`—which forces `devtools_extensions`'s entire transitive dependency graph into every consumer app's Pub solver.
- **Supporting Evidence:**
  - `ARCHITECTURE.md` (lines 7, 34): defines `vf_devtools` as depending on "contracts/protocol; DevTools SDK/tooling and Flutter where required" while requiring no DevTools server/UI in runtime.
  - `docs/decisions/phase-0-readiness.md` (line 47): records `devtools_extensions 0.5.1` constraining `vm_service >=13 <16` and `devtools_shared ^13.0.0` (13.1.0).
  - `rfcs/0002-diagnostics-and-host-inspection.md` (line 16): proposes consumer discovery via a development-only package dependency, with an unexamined fallback of placing compiled assets in a discoverable package.
  - `packages/vf_devtools/README.md` (lines 13, 28): requires `vf_devtools` to verify official SDK packaging with no DevTools UI dependency in ordinary application runtime.
- **Confidence:** `prototype risk` (solver constraint coupling of `devtools_extensions` is directly confirmed by `phase-0-readiness.md` line 47; exact DevTools 2.61.0 discovery behavior for `dev_dependencies` vs. `dependencies` and release bundle omission of `extension/devtools/` on Flutter 3.50.0 must be verified in P3.5a).
- **Implementation Impact:** Medium. Prevents hard-to-debug Pub version-solving conflicts in consumer apps and guarantees zero DevTools Dart code ever enters consumer compilation.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Extraction / Taking Out + Preliminary Action**. Separate the *DevTools extension builder* (an internal, non-published Flutter web package inside the monorepo that depends on `devtools_extensions` and `vf_contracts` and compiles static web output) from the *published consumer asset payload* (`extension/devtools/config.yaml` + precompiled `extension/devtools/build/`). Publish the static assets via one of two solver-clean shapes:
    - **Option A (Recommended for smallest `vf_flutter`):** `vf_devtools` published as a **zero-dependency asset package** (`dependencies: {}`, no `devtools_extensions`, no `vm_service`, no Flutter SDK constraint) added to `dev_dependencies` by `vf create`.
    - **Option B (Recommended for zero-config non-CLI discovery):** Ship `extension/devtools/config.yaml` + `extension/devtools/build/` directly inside `vf_flutter` (outside `lib/` and omitted from `flutter: assets:`, so Flutter release builds ignore it while `.dart_tool/package_config.json` exposes it automatically to DevTools).
  - **Secondary Operational Trade-offs:** Option A keeps `vf_flutter` tiny (~KB) and strictly optional, but direct non-CLI installers must add `vf_devtools` to `dev_dependencies` to see the tab. Option B gives automatic discovery to every `vf_flutter` consumer, but adds ~1–3 MB of static prebuilt web assets to `vf_flutter`'s pub.dev download cache (not to app release binaries, subject to P3.5a build verification). Both require a CI check that committed/published `extension/devtools/build/` matches the builder source.
  - **Ideal Final Result (IFR):** Consumer apps get instant DevTools discovery with zero `devtools_extensions` / `devtools_shared` / `vm_service` entries in `pubspec.lock` and zero DevTools bytes in Android, iOS, or Web release artifacts.
- **MVP vs. Later:** Choose Option A vs. B and prove discovery + zero release inclusion in P3.5a (**MVP**); automated asset freshness CI and richer DevTools tabs in **Post-MVP**.
- **Human Decision Required:** Yes — choose between Option A (zero-dependency `vf_devtools` in `dev_dependencies`) and Option B (prebuilt `extension/devtools/build/` inside `vf_flutter`).

---

#### Finding 4: Release Security and Production MCP Disablement Need a Compile-Time Tree-Shaking Gate and Two-Sided Lock

- **Severity:** Major
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **Keeping environment (`dev`/`staging`/`prod`) independent of build mode (`debug`/`release`) while guaranteeing zero debug endpoints in all release artifacts and disabled MCP in production (even in `prod` debug builds)** versus **relying on runtime configuration flags that leave extension handler code/strings in release binaries or trust the app alone to block `prod` MCP**.
- **Supporting Evidence:**
  - `rfcs/0006-environment-isolation.md` (lines 17–18, 38, 42, 54): requires environment/build-mode independence, debug endpoints omitted from *all* release builds (including `dev`/`staging` release), `prod` debug inspection disabled by default, and `prod` MCP disabled.
  - `rfcs/0002-diagnostics-and-host-inspection.md` (lines 15, 25): specifies an "explicitly enabled Flutter-owned service extension" and leaves the "release-absence strategy" open until P3.5/G6 proofs.
  - `docs/decisions/mvp-roadmap.md` (lines 46, 54): mandates verifying debug endpoint absence in every MVP release artifact (Android, iOS, Web) and confirming production MCP is disabled.
- **Confidence:** `prototype risk` (the release-absence enforcement and verification strategy is explicitly open in `rfcs/0002` line 25; Dart/Flutter `kDebugMode` constant folding is a well-established platform invariant, but artifact verification on Android/iOS/Web builds must be demonstrated in P3.5a/MVP).
- **Implementation Impact:** Medium. Establishes a clean, verifiable security boundary at minimal code cost before P2.5 (`vf_flutter`) and P6 (`vf_mcp`) are implemented.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Preliminary Action + Beforehand Cushioning**. Separate release security from runtime environment policy with a **two-sided lock**:
    1. **Compile-time app gate (Release Security):** Wrap ALL `dart:developer.registerExtension('ext.vf.*', ...)`, `postEvent`, and snapshot serialization entrypoints in `if (kDebugMode)` (Flutter's compile-time constant `!kReleaseMode && !kProfileMode`), so AOT/dart2js/dart2wasm tree-shakers eliminate all debug endpoint code and `'ext.vf.'` string literals from every `release` (and `profile`) build regardless of environment. In debug mode, additionally check `env != prod` (defaulting inspection off in `prod`).
    2. **Host-side hard lock (Production MCP & Credential Safety):** Store active session records (`appId`, `env`, `target`, `instanceId`, `pid`, `vmServiceUri`) exclusively in gitignored, owner-only (`0600`) `.vf/sessions/<sessionId>.json`—never in `.vf/logs/`, `.vf/snapshots/`, or `.vf/reports/`. Strip `vmServiceUri` in the session reader before returning any metadata. Hard-code `vf_mcp` to reject any session whose verified `env` is `prod` or missing/unrecognized.
    3. **Lowest-Effort Release Proof:** Run a deterministic check on every target's release artifact (`libapp.so`, unsigned iOS binary, Web `main.dart.js`/`.wasm`) asserting zero occurrences of the `ext.vf.` marker—paired with a **positive control** on the debug build proving the same check *does* detect `ext.vf.` when present—plus `pub deps --no-dev` verifying zero host/DevTools packages in the runtime graph.
  - **Alternative Considered:** Runtime-only feature flag disabling `registerExtension`. Rejected because dead handler code and extension strings can survive tree-shaking into release artifacts and create audit ambiguity.
  - **Secondary Operational Trade-offs:** Gating on `kDebugMode` disables VF service-extension inspection in `profile` builds (matches `rfcs/0006` lines 17–18, which specify `debug` builds only); `0600` file permissions on `.vf/sessions/` differ on Windows (Post-MVP, where NTFS user-profile ACLs or per-user local app-data paths will be needed).
  - **Ideal Final Result (IFR):** The compiler itself guarantees zero inspection code exists in any release artifact, while the host MCP server independently guarantees zero attachment to production sessions even if an app misconfigures debug flags.
- **MVP vs. Later:** Compile-time `kDebugMode` gate, `0600` `.vf/sessions/` isolation, host-side `prod` MCP refusal, and positive-control artifact checks are **MVP**; Windows ACL hardening and authenticated remote inspection remain **Post-MVP / Future**.
- **Human Decision Required:** No if inspection remains `debug`-only as documented in `rfcs/0006` lines 17–18; Yes only if the owner wants `profile`-mode inspection (which would require `!kReleaseMode` instead of `kDebugMode`).

---

#### Finding 5: Protocol/MCP Tool Proliferation and Unverified Multi-Client Attachment Contradict the Thin MVP Goal

- **Severity:** Major
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **Comprehensive, plugin-extensible inspection across CLI, DevTools, and MCP** versus **keeping the MVP wire protocol small, guaranteeing identical data across all three clients, and surviving Web DWDS multi-client concurrency without building a bespoke daemon/broker**. `mvp-roadmap.md` scopes MVP to "basic shared runtime snapshots" and "basic read-only STDIO MCP," yet `docs/observability/README.md` and `packages/vf_mcp/README.md` specify 14–16 bespoke MCP tools and `packages/vf_devtools/README.md` specifies 8 full UI views. Meanwhile, no fallback is defined if Web DWDS degrades when `vf run`, DevTools, and `vf mcp serve` open 3 concurrent VM Service connections.
- **Supporting Evidence:**
  - `docs/decisions/mvp-roadmap.md` (lines 41–42, 53): scopes MVP to "basic shared runtime snapshots for controllers, dependencies, scopes and reactive state," "basic read-only STDIO MCP," and "basic DevTools inspection."
  - `docs/observability/README.md` (line 17): enumerates 16 MCP tool categories (`app/session list, snapshot, scope tree, dependencies, controllers, state/history, routes, request metadata, logs, errors, trace, cache stats, rebuild/performance metrics, sanitized config, registered inspectors, diagnostic export`).
  - `packages/vf_mcp/README.md` (line 20) and `packages/vf_devtools/README.md` (line 20): list 14 MCP tool families and 8 DevTools views without separating MVP from Post-MVP.
  - `rfcs/0002-diagnostics-and-host-inspection.md` (lines 17, 21): recommends direct VM Service attachment without a dedicated broker, leaving multi-client Web DWDS contention unaddressed.
- **Confidence:** `confirmed document contradiction` (thin MVP scope in `mvp-roadmap.md` lines 41–42 vs. full tool/view lists in `docs/observability/README.md` line 17, `vf_mcp/README.md` line 20, `vf_devtools/README.md` line 20) + `prototype risk` (3 concurrent VM Service clients on Web DWDS).
- **Implementation Impact:** High. Shrinks MVP wire contracts, MCP tool handlers, CLI subcommands, and DevTools views by ~70% while making plugin inspectors work automatically across all three clients.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Segmentation + Beforehand Cushioning**.
    1. **Three-Primitive Protocol & MVP MCP Surface:** Replace 14–16 bespoke endpoints with **3 orthogonal, bounded read-only primitives** shared verbatim across CLI, DevTools, and MCP:
       - `vf_list_sessions()` — reads `.vf/sessions/` (marking dead PIDs stale automatically via **Self-Service**, hiding `vmServiceUri`, excluding `prod` live sessions).
       - `vf_get_snapshot(sessionId, sections?)` — invokes ONE `ext.vf.inspect` method (`snapshot`) returning bounded JSON keyed by registered inspector namespace (`app`, `scopes`, `dependencies`, `controllers`, `state`, `routes`, `config`, plus any community plugin namespace; missing sections return explicit `{status: "unavailable", reason}`).
       - `vf_query_events(sessionId, {cursor, limit, categories, minLevel, traceId, source: "live" | "persisted"})` — queries either the live bounded ring buffer (`ext.vf.inspect` `events`) or host-persisted JSONL using the exact same envelope, retention-gap flag, and restart-invalidated cursor semantics.
    2. **Pre-Planned Web Multi-Client Fallback (Beforehand Cushioning):** Default to direct VM Service attachment via one shared `VfSessionClient` (plus DevTools' built-in VM Service connection). If P3.5a shows Web DWDS breaks or throttles >2 concurrent VM Service clients, `vf run` (which already holds the single VM Service connection to persist JSONL) atomically updates `.vf/sessions/<id>/latest_snapshot.json` on state/event ticks or file-signal—letting CLI and MCP read local files with zero extra DWDS connections and zero network daemon!
  - **Secondary Operational Trade-offs:** Coarse-grained `sections` filtering gives slightly less tailored JSON schemas per domain for LLM callers than 16 specialized tools (mitigated by documenting allowed `sections` values in the tool description and enforcing strict byte/depth caps); the file-snapshot fallback (if needed on Web) introduces minor snapshot freshness lag compared to synchronous live RPC.
  - **Ideal Final Result (IFR):** Two wire response DTOs (`SnapshotResponse`, `EventPageResponse`) and three MCP tools deliver 100% of mandatory MVP and community-plugin inspection with guaranteed CLI/DevTools/MCP parity.
- **MVP vs. Later:** 3-primitive MCP/CLI/DevTools protocol + basic snapshot/event DevTools view in **MVP**; domain-specific convenience MCP tools (`vf_get_routes`, `vf_export_report`) and rich visual DevTools timelines/graphs in **Post-MVP**.
- **Human Decision Required:** Yes — approve scoping MVP MCP and `ext.vf.inspect` to the 3 generic primitives and updating `docs/observability/README.md`, `packages/vf_mcp/README.md`, and `packages/vf_devtools/README.md` to mark the 14–16 specialized tools and 8 rich DevTools views as Post-MVP.

---

#### Finding 6: Sibling Separation of `vf_diagnostics` and `vf_logger` Causes Duplicated Redaction, Buffers, and Recursion Risk

- **Severity:** Major
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **Keeping `vf_diagnostics` and `vf_logger` as strictly independent sibling packages (`vf_contracts`-only)** versus **enforcing one non-drifting secret-redaction policy, one monotonic event sequence, one bounded memory buffer, and zero duplicate/recursive events**. Because `vf_flutter` unconditionally bundles both packages yet neither can depend on the other, both packages currently duplicate redaction, buffering, and correlation duties.
- **Supporting Evidence:**
  - `ARCHITECTURE.md` (lines 7, 20–21): `vf_flutter` always includes both `vf_logger` and `vf_diagnostics`, yet lines 20–21 restrict both to `vf_contracts` with no dependency between them.
  - `rfcs/0002-diagnostics-and-host-inspection.md` (lines 7, 10): assigns redaction, bounded retention, sequence assignment, and correlation to `vf_diagnostics`, while stating `vf_logger` routes approved structured logs without recursion.
  - `packages/vf_logger/README.md` (lines 19–21, 28) and `docs/decisions/phase-1-3-task-graph.md` (lines 71–72): require `vf_logger` to also implement redaction before write, memory sink, bounded sink queues/backpressure, and coordination with diagnostic event IDs to avoid duplicate events.
- **Confidence:** `confirmed document contradiction` (duplicated redaction, buffering, and event-ID ownership across two packages forbidden from sharing implementation).
- **Implementation Impact:** Medium. Prevents security-critical redaction drift (a secret redacted in snapshots leaking into console/JSONL logs), removes duplicate in-memory buffers, and simplifies P2.3a/P2.3b.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Inversion + Extraction / Taking Out**. Establish **one single pipeline and one redaction implementation**:
    - **Option A (Simplest):** Permit a single acyclic edge `vf_logger -> vf_diagnostics` (or invert `vf_logger` into a thin sink/formatter adapter wired by `vf_flutter` that subscribes to `vf_diagnostics`'s already-redacted, already-sequenced, already-bounded immutable `VfDiagnosticEvent` stream, wrapped in a non-reentrant try/catch guard). App/framework log calls enter `vf_diagnostics` once, pass through the single `VfRedactor` + byte/depth cap, get a single monotonic sequence ID, land in the single bounded ring buffer, and fan out to `vf_logger` sinks (console/custom) and debug `postEvent`.
    - **Option B (If `vf_logger` must remain usable without `vf_diagnostics` in pure Dart):** Keep `vf_logger` depending only on `vf_contracts`, and place the tiny pure-Dart deterministic `VfRedactor` + `VfBoundedJson` value-sanitizer in `vf_contracts` (zero external dependencies) so both packages execute the exact same redaction code while `vf_flutter` wires `vf_logger` as a sink on `vf_diagnostics`.
  - **Secondary Operational Trade-offs:** Option A makes pure-Dart consumers of `vf_logger` pull in `vf_diagnostics` (minimal overhead since `vf_diagnostics` is pure Dart with no engine dependencies). Option B puts ~100 lines of pure sanitization logic into `vf_contracts`, slightly broadening `vf_contracts` beyond pure interfaces/DTOs. Synchronous redaction on the unified hot path must enforce early byte/depth caps to stay O(bounded payload).
  - **Ideal Final Result (IFR):** Every log and diagnostic event traverses one redactor, gets one sequence number, and is stored once—making redaction drift and duplicate log/diagnostic events structurally impossible.
- **MVP vs. Later:** Unified pipeline and single redaction implementation in P2.3 (**MVP**); advanced log sink filters/formatters and custom native file sinks in **Post-MVP**.
- **Human Decision Required:** Yes — choose between Option A (adding the acyclic `vf_logger -> vf_diagnostics` edge in `ARCHITECTURE.md`) and Option B (sharing the single pure-Dart `VfRedactor` inside `vf_contracts`).

---

#### Finding 7: Ephemeral Localhost Ports and Cookie Port-Sharing Undermine Local Web Isolation and Session Matching

- **Severity:** Major
- **Dimension:** Contradiction Elimination & Inventive Transforms
- **Problem & Contradiction:** **True local Web environment isolation (`dev`/`staging`/`prod` storage, cookies, service workers, and simultaneous debug sessions) with persistent storage across restarts** versus **zero `/etc/hosts` editing, zero local TLS setup, and zero manual port management**. Flutter's `flutter run -d chrome` defaults to random ephemeral `localhost:<port>` origins—breaking browser storage persistence across restarts—while RFC 6265 cookies are scoped by host *ignoring port* (so `127.0.0.1:5100` and `127.0.0.1:5101` still share cookies!). Additionally, nothing currently verifies that a live debug session's runtime `(appId, env, buildMode)` actually matches the environment `vf run` intended to launch.
- **Supporting Evidence:**
  - `rfcs/0006-environment-isolation.md` (lines 15, 37, 42, 50, 53): mandates distinct Web origins, origin-based security isolation with correctly scoped cookies, service worker scoping, and verifying two simultaneous debug instances and at least two environments through CLI, DevTools, and MCP.
  - `docs/decisions/mvp-roadmap.md` (lines 25, 27, 51, 53): requires verifying separate Web origins, isolated VF-managed data/sessions, and environment identity through CLI, DevTools, and MCP using Playwright.
- **Confidence:** `prototype risk` (RFC 6265 cookie port-sharing across same-host origins is a fixed browser invariant; Chrome 158 + Flutter 3.50.0 `--web-hostname=dev.localhost` behavior and fixed-port ergonomics should be checked during P3.5a/P5).
- **Implementation Impact:** Low implementation cost, high reliability gain for MVP Web acceptance tests (`rfcs/0006` lines 50, 53) and daily developer workflow.
- **Simplest Solution:**
  - **Inventive Resolution Pattern:** **Segmentation + Self-Service**.
    1. **Deterministic Per-Environment Local Web Ports in `vf.yaml`:** Generate editable default local web ports per environment (e.g., `dev: 5100`, `staging: 5101`, `prod: 5102`, overridable via `--web-port`) passed to `flutter run -d chrome --web-port=<port>`. Distinct ports isolate `localStorage`, IndexedDB, Cache Storage, and Service Workers across environments and preserve storage across restarts with zero DNS/TLS setup.
    2. **Explicit Cookie Isolation Strategy:** Document the RFC 6265 port-sharing invariant; for local cookie isolation and Playwright acceptance checks, use loopback subdomains (`dev.localhost`, `staging.localhost`, `prod.localhost`—resolved natively to loopback by modern Chrome per RFC 6761 without `/etc/hosts`, pending P3.5a check with `flutter run --web-hostname`) or separate Playwright browser contexts.
    3. **Self-Service Session Identity Handshake:** Immediately after attaching to VM Service, `vf run` queries `ext.vf.inspect` (`app` section) and asserts `(reportedAppId, reportedEnv, reportedBuildMode)` matches the invoked CLI target/environment before publishing `.vf/sessions/<sessionId>.json`—immediately catching native flavor/scheme mismatches or stale browser tabs.
  - **Secondary Operational Trade-offs:** Fixed default ports can collide if two distinct VF projects run `dev` concurrently (mitigated by actionable port-in-use errors and `--web-port` / `vf.yaml` override); `--web-hostname=*.localhost` may require verifying Chrome/DWDS origin allowlisting in P3.5a.
  - **Ideal Final Result (IFR):** Running `vf run dev` and `vf run staging` side-by-side on Web yields automatic, reproducible origin/storage isolation and self-verified session manifests with zero manual host configuration.
- **MVP vs. Later:** Deterministic per-environment local web ports + `ext.vf.inspect` identity handshake in **MVP** (Order 4 / P5); custom environment generation and local HTTPS tooling in **Post-MVP**.
- **Human Decision Required:** No — fits within the P5 `vf.yaml` environment mapping already deferred in `DECISIONS.md` line 51 (confirm exact default port/hostname convention during P5).

---

### Summary of Decision Points for the Owner

| Finding | Severity | Core Architectural Simplification | Human Decision Required? |
|---|---|---|---|
| 1. Unified VM Service/DWDS + Single Host JSONL | Blocker | Drop duplicate P2.3b in-app native file rotation; make `vf run` the single host JSONL writer across Android, iOS, and Web | **Yes** (defer in-app device file sink to Post-MVP) |
| 2. Early P3.5a Feasibility Probe | Blocker | Run a ~1-day disposable transport + DevTools + `dart_mcp` probe *before* P2.1 freezes contracts | **Yes** (reorder P3.5a before P2.1; lock MCP SDK early) |
| 3. Solver-Clean DevTools Asset Packaging | Major | Separate DevTools builder from prebuilt static `extension/devtools/build/` assets | **Yes** (zero-dep `vf_devtools` vs. bundling in `vf_flutter`) |
| 4. Compile-Time Release Security & Host Lock | Major | `kDebugMode` tree-shaking + `0600` `.vf/sessions/` + host-side `prod` MCP refusal + positive-control binary check | **No** (unless `profile`-mode inspection is desired) |
| 5. 3-Primitive Protocol & Web Multi-Client Fallback | Major | Scope MVP to 3 generic MCP/wire primitives (`list_sessions`, `get_snapshot`, `query_events`) + snapshot-mirror fallback if DWDS breaks multi-client | **Yes** (defer 14–16 specialized MCP tools & 8 DevTools views to Post-MVP) |
| 6. Unified Diagnostics/Logger Redaction Pipeline | Major | Single redaction + sequence + ring-buffer path feeding `vf_logger` sinks | **Yes** (`vf_logger -> vf_diagnostics` edge vs. shared `vf_contracts` redactor) |
| 7. Local Web Origin Ports & Identity Handshake | Major | Deterministic per-env local web ports, RFC 6265 cookie handling, and `ext.vf.inspect` startup identity check | **No** (settle exact defaults in P5) |
