# Antigravity via Paseo — Comprehension Brainstormer

Paseo agent ID `d9a3e71c-9a35-487a-a0df-ea2cd35a3d81`. Final reviewer response follows.

## Comprehension Goldfish Report — Mode: BRAINSTORM

**Parent-turn marker:** not provided

### Inputs read

All assigned inputs were read in full from the frozen snapshot and installed EGM plugin directory:

- Persona: `$HOME/.gemini/config/plugins/egm/agents/comprehension.md`
- Standards:
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/feature-spec-standard.md`
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/re-implementation-standard.md`
- Target review input: `docs/designs/v_cli_flutter/review_input.md`
- Assigned source files:
  - `ARCHITECTURE.md`
  - `DECISIONS.md`
  - `docs/decisions/mvp-roadmap.md`
  - `docs/cli/README.md`
  - `docs/testing/README.md`
  - `rfcs/0004-replaceable-engine-contracts.md`
  - `rfcs/0006-environment-isolation.md`
  - `packages/vf_cli/README.md`
  - `packages/vf_config/README.md`
  - `packages/vf_storage/README.md`
- Additional frozen-snapshot references checked for self-containment:
  - `rfcs/0002-diagnostics-and-host-inspection.md`
  - `docs/decisions/phase-1-3-task-graph.md`
  - `PLAN.md`
  - `STATUS.md`

**Missing inputs:** none.

---

### Findings

#### 1. Default `vf create` starter is conflated with the MVP verification harness

- **Severity & Implementation Impact:** **Major** — Implementers of `vf create` (P5.1) and MVP acceptance tests will either ship a bloated, noisy test harness as every new developer's default starter app, or ship a clean starter that fails MVP acceptance items 2–3 unless manually edited.
- **Dimension:** UX & Developer Ergonomics (starter vs. fixture ergonomics)
- **Usability Friction / Problem:** The documents describe `vf create my_app` as the default starter for new Flutter applications, yet MVP acceptance requires running that generated app directly to exercise auth guards, real HTTP calls against a deterministic fixture URL, environment-isolated storage/session marker writes, cache, localization, and controlled-future cancellation/stale-update suppression. Meanwhile, the generated default `.env` API URLs are non-routable placeholders (`https://dev-api.example.com`, etc.). A fresh developer does not want controlled-future race buttons or storage marker probes in their day-1 app, and an implementer cannot tell what belongs in the default `vf create` template versus test-only fixtures.
- **Exact Supporting Evidence:**
  - `docs/designs/v_cli_flutter/review_input.md` (L16, `Requirements to preserve`)
  - `docs/cli/README.md` (L13, `Proposed command groups`; L35–37, `Generated application contract`)
  - `docs/decisions/mvp-roadmap.md` (L50–52, `MVP acceptance` items 1–3)
  - `rfcs/0006-environment-isolation.md` (L14–15, `Generated configuration`; L49–51, `MVP acceptance tests`)
- **Confidence:** `confirmed document contradiction`
- **Simplest Solution & Ergonomic Requirement:** Separate the **clean developer starter** (`vf create my_app` — minimal runnable app with bootstrap, typed env display, one Signals controller, one route, basic i18n, and clean structure) from the **verification fixture** (either a dedicated template such as `vf create my_app --template=showcase` / `fixture`, or an automated test harness layer added on top of `vf create` output via `vf generate` + `integration_test/` pointing at a local HTTP fixture server). Never ship test-only race triggers or marker writers in the default developer starter.
- **MVP vs. Later:** **MVP** — Must be settled before designing `vf create` templates (P5.1) and writing MVP acceptance scripts.
- **Human Decision Required:** **Yes** — Confirm whether `vf create` defaults to a minimal starter with a separate `--template` (or test-injected fixture) for MVP acceptance, or ships an interactive demo/kitchen-sink starter by default.

---

#### 2. Inconsistent CLI environment/build-mode grammar and IDE debugger delegation trap

- **Severity & Implementation Impact:** **Major** — Causes avoidable CLI muscle-memory errors, forces implementers to guess omitted defaults/flags, and risks breaking native VS Code/IntelliJ debugging and hot reload if IDE configs shell out to `vf run`.
- **Dimension:** UX & Developer Ergonomics (CLI command model & IDE workflows)
- **Usability Friction / Problem:**
  1. Environment selection uses two conflicting grammars: positional in `vf run dev` / `vf run staging` / `vf run prod`, but flagged in `vf build apk --env=prod` / `vf build ios --env=staging` / `vf build web --env=prod`.
  2. `vf run` examples omit target/device selection and build-mode flags (`--debug`/`--profile`/`--release`), even though environment and build mode must be orthogonal. No default environment or default build mode is defined for bare `vf run` or `vf build <target>`.
  3. `vf create` specifies `--minimal`, `--include`, and `--exclude`, but leaves unspecified whether `--minimal` + `--exclude` or `--include` + `--exclude` conflict, and omits flags for native org/app ID or Web origins.
  4. Both `rfcs/0006-environment-isolation.md` and `docs/cli/README.md` require VS Code `launch.json` and IntelliJ `.run/` configurations to "delegate to" or "reuse" the same CLI environment selection as `vf run`. Standard Flutter IDE debuggers (`"type": "dart"` in VS Code, Flutter Run Config in IntelliJ) launch `flutter run` directly to attach breakpoints, widget inspection, and hot reload; delegating to a custom CLI wrapper in `launch.json` breaks first-class IDE debugging unless designed as a pre-launch validation/emit step.
- **Exact Supporting Evidence:**
  - `docs/cli/README.md` (L13–15, L21, `Proposed command groups`; L37, `Generated application contract`)
  - `rfcs/0006-environment-isolation.md` (L22–31, `Generated configuration`; L38, `Platform and data isolation`; L52, `MVP acceptance tests`)
- **Confidence:** `confirmed document contradiction` (positional vs. `--env=` syntax) and `prototype risk` (VS Code / IntelliJ Flutter debugger integration vs. `vf run` delegation).
- **Simplest Solution & Ergonomic Requirement:**
  - Use one consistent flag contract across commands: `vf run --env=<env> [--debug|--profile|--release] [-d <device>]` and `vf build <target> --env=<env> [--debug|--profile|--release]`. Define explicit defaults (e.g., `vf run` defaults to `--env=dev --debug` when omitted, while `vf build` requires explicit `--env` to prevent accidental prod/dev artifact mix-ups) and reject conflicting `--include`/`--exclude` combinations with actionable errors.
  - Keep VS Code `launch.json` and IntelliJ `.run/` on native Flutter launch types so breakpoints and hot reload work out of the box, paired with a CLI pre-launch validation task (e.g., `vf env validate --env=dev`) and shared `--dart-define-from-file` inputs generated from `vf.yaml`.
- **MVP vs. Later:** **MVP** — Freeze CLI flag grammar and IDE launch wiring before P5.3/P5.4. Extra `vf create` customization flags (`--org`, custom origins) can use defaults in MVP and expand Post-MVP.
- **Human Decision Required:** **Yes** — Confirm canonical `vf run`/`vf build` syntax, default `--env` behavior, and whether IDE launch configs use native Flutter launch + CLI pre-launch validation rather than wrapping `vf run`.

---

#### 3. Underspecified config transport, `vf.yaml`/`.env` overlap, `.env` secret footgun, and runtime mismatch ownership

- **Severity & Implementation Impact:** **Blocker** — Directly blocks clean implementation of `vf_config` (P2.4), `vf_flutter` (P2.5), and environment generation (P5.3), and creates a high-risk security footgun for app developers.
- **Dimension:** UX & Developer Ergonomics (environment configuration & actionable errors)
- **Usability Friction / Problem:**
  1. **Missing host-to-runtime transport:** `vf_config` is strictly pure Dart with no filesystem, CLI, or Flutter dependencies, yet `rfcs/0006-environment-isolation.md` generates `config/.env.dev/staging/prod` to supply typed values to the runtime. The docs never state how values cross into Android, iOS, and Web binaries (`--dart-define-from-file`, bundled Flutter assets, or CLI-generated Dart code). Those options have completely different developer workflows (hot restart vs. rebuild, whether raw `flutter run` works).
  2. **Unclear key ownership across files:** `vf.yaml`, `config/.env.*`, Gradle flavors, Xcode schemes/xcconfigs, and Web config all hold overlapping environment metadata. It is unstated which fields live in `vf.yaml` versus `config/.env.*`, and what happens if a developer edits one without the other.
  3. **`.env` naming & `.env.example` security trap:** Generating `config/.env.dev/staging/prod` *alongside* `config/.env.example` and mentioning `.gitignore` and "Secret values redacted from snapshots" signals standard backend `.env` conventions where developers store secrets in untracked `.env` files. Because VF explicitly states client `.env` files are public and must never hold backend credentials, this naming invites developers to paste secrets into `config/.env.prod` (which then get compiled/bundled into client artifacts).
  4. **Orphaned runtime mismatch check:** `packages/vf_config/README.md` and `rfcs/0006-environment-isolation.md` require failing before dependent services initialize on a "native flavor or scheme mismatch", yet pure-Dart `vf_config` cannot inspect Android `applicationId`, iOS `CFBundleIdentifier`, or Web `Uri.base.origin`. The docs do not state whether this check is CLI-only (pre-launch) or supplied by a `vf_flutter` platform probe at startup (for when someone runs `flutter run` directly).
- **Exact Supporting Evidence:**
  - `ARCHITECTURE.md` (L19, `Dependency direction` — `vf_config`: "no CLI or Flutter dependency")
  - `packages/vf_config/README.md` (L13, `Dependency boundary`; L19–21, `Implementation sequence`; L25–28, `Acceptance tests`)
  - `rfcs/0006-environment-isolation.md` (L9–20, `Generated configuration`; L51, `MVP acceptance tests`)
  - `docs/cli/README.md` (L35–37, `Generated application contract`)
- **Confidence:** `confirmed document contradiction` (pure-Dart `vf_config` vs. runtime native mismatch check; public-only config vs. `.env`/`.env.example`/secret-redaction framing) and `prototype risk` (Flutter 3.50.0 `--dart-define-from-file` format behavior).
- **Simplest Solution & Ergonomic Requirement:**
  - Standardize on one transport for MVP: Flutter's `--dart-define-from-file` passed by `vf run`/`vf build` and IDE configs (verify `.env` vs. `.json` support on Flutter 3.50.0), feeding typed `String.fromEnvironment` values into `vf_config` with zero runtime filesystem I/O.
  - Define a non-overlapping split: `vf.yaml` owns structural environment & platform identity mappings (flavor/appId, scheme/bundleId, Web origins, storage namespace); `config/env.<env>.json` (or `config/public.<env>.env` with a generated header warning and CLI lint rejecting secret-like keys such as `*_SECRET`/`PRIVATE_KEY`) owns flat public runtime settings (API URL, log level, public flags).
  - Split mismatch checks clearly: CLI validates `vf.yaml` against native/Web files before build/run; if runtime detection is needed when bypassing CLI, `vf_flutter` passes observed runtime identity (`appFlavor` / bundle ID / `Uri.base.origin`) into `vf_config` before services initialize.
- **MVP vs. Later:** **MVP** — Transport, key ownership, and mismatch-check boundary are needed for P2.4 and P5.3; secret-pattern linting can start minimal in MVP.
- **Human Decision Required:** **Yes** — Choose the host-to-runtime config transport (`--dart-define-from-file` vs. asset vs. codegen), confirm file naming (`.env.*` vs. `.json`), and decide whether native mismatch detection is CLI-only or also runtime-checked via `vf_flutter`.

---

#### 4. Build-mode × target × inspection ambiguities on Web, iOS, and `prod` debug runs

- **Severity & Implementation Impact:** **Major** — Can trigger false **BLOCKED** verdicts on Web and iOS MVP acceptance gates, cause local Web storage to reset on every run, and produce fragile Xcode `project.pbxproj` generation.
- **Dimension:** UX & Developer Ergonomics (build modes, local Web isolation & target-specific acceptance)
- **Usability Friction / Problem:**
  1. **Web "debug build" contradiction:** `docs/decisions/mvp-roadmap.md` requires "Successful debug and release Web builds" and "Build debug and release through `vf build` per target". Standard `flutter build web` targets release (or profile), while Web debug mode runs through `flutter run` (DDC/DWDS) rather than a `flutter build web --debug` artifact. (`unverified` against installed Flutter 3.50.0 `flutter build web --help` — Elephant to confirm.)
  2. **Local Web origin isolation vs. persistence:** `rfcs/0006-environment-isolation.md` specifies deployed Web origins (`https://dev.example.com`, etc.), but does not define local development origins for `vf run`. If `vf run` uses Flutter's default ephemeral `localhost:<random-port>`, localStorage/cookies/IndexedDB vanish on every restart; if all environments share one fixed port, `dev`, `staging`, and `prod` share one browser origin and break origin isolation.
  3. **iOS 9-configuration matrix risk:** Supporting 3 environments × {Debug, Profile, Release} with distinct bundle IDs and display names requires 9 Xcode build configurations and 3 schemes in `Runner.xcodeproj/project.pbxproj`. Neither `rfcs/0006-environment-isolation.md` nor `docs/cli/README.md` defines how a pure-Dart CLI safely generates or edits `pbxproj` without brittle string patching.
  4. **Ambiguous `prod` debug inspection UX:** Because environment and build mode are orthogonal, a developer can run `vf run --env=prod --debug`. `rfcs/0006-environment-isolation.md` states production debug inspection is "Disabled by default" while production MCP is "Disabled". It is unclear whether `prod` debug inspection has an explicit opt-in flag or is hard-off, and what distinct error messages `vf inspect` / `vf mcp serve` show for: (a) release build (endpoint omitted), (b) `prod` debug policy block, vs. (c) no active session.
- **Exact Supporting Evidence:**
  - `docs/decisions/mvp-roadmap.md` (L23–25, `MVP platform requirements`; L54, `MVP acceptance` item 5)
  - `rfcs/0006-environment-isolation.md` (L15–18, `Generated configuration`; L35–38, `Platform and data isolation`; L42, `Logs and inspection`; L50, L54, `MVP acceptance tests`)
- **Confidence:** `confirmed document contradiction` (Web `vf build` debug artifact wording) and `prototype risk` / `unverified` (Flutter 3.50.0 `flutter build web` modes, Xcode `pbxproj` generation, local Web origin ports).
- **Simplest Solution & Ergonomic Requirement:**
  - Make target build modes explicit in `mvp-roadmap.md`: Android (`apk --debug` + `apk --release`), iOS (debug simulator run + unsigned `--release --no-codesign` device build), Web (debug via `vf run` DDC/DWDS + release via `vf build web --release`, plus `--profile` if needed).
  - Assign deterministic, configurable local Web ports per environment in `vf.yaml` (e.g., `dev: 5171`, `staging: 5172`, `prod: 5173`) so local `vf run` simultaneously preserves browser storage across restarts and isolates origins per environment.
  - For MVP iOS flavors, generate clean pre-templated xcconfig/scheme/pbxproj files during `vf create` only (defer mutating arbitrary user-edited `pbxproj` files to Post-MVP).
  - Define distinct, actionable CLI error codes/messages separating "endpoint absent in release build", "disabled by production environment policy", and "session not found / unauthorized".
- **MVP vs. Later:** **MVP** — Explicit per-target build matrix, deterministic local Web ports, clean `vf create` iOS templates, and distinct inspection error states. Mutating existing user `pbxproj` files is **Post-MVP**.
- **Human Decision Required:** **Yes** — Confirm Web debug acceptance uses `vf run` (not `vf build web --debug`), approve deterministic per-env local Web ports, and clarify whether `prod` debug inspection has a local opt-in flag or is always disabled.

---

#### 5. `VfStorage` secure-storage contract is ambiguous on Web under the "same public API" mandate

- **Severity & Implementation Impact:** **Major** — Implementers of `vf_storage` (P4.5) and the MVP cross-platform app face a direct dilemma between crashing the Web app on startup (capability validation failure) or silently backing secure storage with insecure browser storage.
- **Dimension:** UX & Developer Ergonomics (cross-platform contract clarity & failure behavior)
- **Usability Friction / Problem:** The review input mandates "the same public API should work across all three targets" including "preferences, native secure storage isolation, cache, localization". Yet `packages/vf_storage/README.md` forbids representing preferences as secure storage and requires unsupported capability errors, while `rfcs/0004-replaceable-engine-contracts.md` mandates failing *before initialization* if an app requires a capability unavailable on the current target. Browsers lack an OS Keychain/Keystore (`flutter_secure_storage` on Web relies on WebCrypto + `localStorage` with client-side key material — exact pinned-version behavior `unverified`, Elephant to confirm). The docs never specify whether `VfStorage` exposes one unified interface or separate `VfPreferences` and `VfSecureStorage` contracts, nor what happens when the same generated MVP app runs on Web and calls secure storage.
- **Exact Supporting Evidence:**
  - `docs/designs/v_cli_flutter/review_input.md` (L9, `Working hypothesis`; L16, `Requirements to preserve`)
  - `docs/decisions/mvp-roadmap.md` (L19, L25, `MVP platform requirements`; L38, `Scope by milestone`)
  - `packages/vf_storage/README.md` (L13, `Dependency boundary`; L19–22, `Implementation sequence`; L28–29, `Acceptance tests`)
  - `rfcs/0004-replaceable-engine-contracts.md` (L9, `Common contracts and advanced capabilities`; L16, table)
  - `rfcs/0006-environment-isolation.md` (L36–37, `Platform and data isolation`)
- **Confidence:** `confirmed document contradiction` (pre-init unsupported capability error vs. same generated app API across Android, iOS, and Web) and `unverified` (exact `flutter_secure_storage` Web implementation in pinned version).
- **Simplest Solution & Ergonomic Requirement:** Explicitly separate `VfPreferences` (portable across Android, iOS, and Web) from `VfSecureStorage` (explicitly capability-declared for native OS Keychain/Keystore). Decide and document one concrete Web contract before P4.5: either (a) `VfSecureStorage` reports `nativeSecureStorage` as unsupported on Web (failing with an actionable message pointing to origin-scoped cookies / ephemeral memory / explicit Web opt-in), and the MVP app explicitly queries capability availability before running native secure-storage checks; or (b) Web supports `VfSecureStorage` only via an explicit opt-in `browserEncryptedStorage` capability with documented threat-model limits. Never silently downgrade `VfSecureStorage` to `SharedPreferences`/`localStorage`.
- **MVP vs. Later:** **MVP** — Contract split and Web capability behavior are required for P4.5 and MVP Web acceptance; external adapters (Hive/Drift) are **Post-MVP**.
- **Human Decision Required:** **Yes** — Choose between (a) treating `VfSecureStorage` as native-only (unsupported on Web with explicit capability check) or (b) allowing an explicitly labeled, opt-in Web browser-encrypted adapter.

---

#### 6. Unclear developer contract for `lib/framework/vf.dart` versus direct imports and engine escape hatches

- **Severity & Implementation Impact:** **Major** — Directly affects every generated file, every example, `v_cli_flutter` (P4.7), and `vf create` (P5.1), and risks accidental engine lock-in or merge conflicts on CLI-owned files.
- **Dimension:** UX & Developer Ergonomics (import ergonomics, portability visibility & CLI-owned files)
- **Usability Friction / Problem:** Three overlapping entry points are described without defining how a developer chooses between them:
  1. `v_cli_flutter` "exports a curated unified API" (`DECISIONS.md` D02), while direct non-CLI installs remain supported (`ARCHITECTURE.md` L9).
  2. CLI-generated apps generate a local facade at `lib/framework/vf.dart` "and static bootstrap" as "the import seam" in *both* full and custom modes (`ARCHITECTURE.md` L9; `docs/cli/README.md` L35).
  3. Native engine APIs (`GoRouter`, `Dio`, `Signals`) are accessible "via the adapter" without leaking into portable contracts (`rfcs/0004-replaceable-engine-contracts.md` L7–20).
  A new developer cannot tell: (a) whether app feature code should import `lib/framework/vf.dart` or `package:v_cli_flutter/...` (and how reusable packages work if CLI apps depend on a relative local facade); (b) whether `lib/framework/vf.dart` re-exports engine escape hatches or strictly portable contracts; and (c) why Full mode generates a CLI-owned facade file at all when `v_cli_flutter` already provides the curated barrel, creating unnecessary ownership-marker friction when developers edit it.
- **Exact Supporting Evidence:**
  - `ARCHITECTURE.md` (L9, `Composition model`; L36, `Dependency direction`)
  - `DECISIONS.md` (L8–10, D02–D04)
  - `docs/cli/README.md` (L13, `Proposed command groups`; L35, `Generated application contract`; L41, `Safe mutations`)
  - `rfcs/0004-replaceable-engine-contracts.md` (L7–20, `Common contracts and advanced capabilities`; L45, `Composition and community use`)
- **Confidence:** `confirmed document contradiction` / specification ambiguity.
- **Simplest Solution & Ergonomic Requirement:** Split **wiring** from **imports**:
  - Generate one small, clearly CLI-managed `lib/framework/vf_bootstrap.dart` strictly for static module registration and typed config wiring.
  - Keep `lib/framework/vf.dart` (if retained as a convenience barrel) strictly **portable-only** (never re-exporting raw `Dio`, `GoRouter`, or `Signals` types), and require an explicit adapter import (e.g., `package:vf_http/dio.dart` or `adapter.nativeEngine`) whenever code uses an engine escape hatch. That way, any engine lock-in is immediately visible in file imports, and Full, Custom, and non-CLI apps share one mental model.
- **MVP vs. Later:** **MVP** — Must be frozen before P4.7 (`v_cli_flutter`) and P5.1 (`vf create`).
- **Human Decision Required:** **Yes** — Confirm whether `lib/framework/vf.dart` stays as a portable-only barrel alongside `vf_bootstrap.dart`, or whether generated apps import VF packages directly and only generate `vf_bootstrap.dart`.

---

#### 7. Undefined "one basic scaffold generator" and late validation of environment/flavor builds in the MVP sequence

- **Severity & Implementation Impact:** **Major** — Risks late rework if Android flavors, iOS schemes, or Web origin/DWDS builds fail on Flutter 3.50.0 at Order 4/5, and risks implementers overbuilding AST mutation machinery for MVP.
- **Dimension:** UX & Developer Ergonomics (scaffolding ergonomics & MVP delivery sequencing)
- **Usability Friction / Problem:**
  1. `docs/decisions/mvp-roadmap.md` puts "one basic scaffold generator" in MVP (Order 4, Acceptance item 1), while `docs/cli/README.md` lists 8 sub-generators (`feature/controller/service/repository/model/route/test/localization`) with safe edits, and `mvp-roadmap.md` defers "AST rename/remove" to Post-MVP. Implementers have no specification of *which* single generator ships in MVP, what files it generates, or whether it auto-wires routes/DI (which implies AST or marker-based edits to existing Dart files).
  2. In `docs/decisions/mvp-roadmap.md` (Order 1–5), `vf create`, isolated `dev`/`staging`/`prod` flavors/schemes/Web settings, `vf run`, and `vf build` do not land until **Order 4**, and cross-target release/inspection verification lands in **Order 5**. Meanwhile Orders 2 and 3 build separate hand-wired Flutter apps (`examples/minimal` and an integration app). Deferring native flavor/scheme generation and `vf run`/`vf build` until after all 6 runtime modules are integrated delays discovering the hardest cross-platform build/config issues on Flutter 3.50.0 and forces throwaway hand-wired app boilerplate.
- **Exact Supporting Evidence:**
  - `docs/decisions/mvp-roadmap.md` (L7–13, `Delivery sequence`; L39, `Scope by milestone`; L50, `MVP acceptance` item 1)
  - `docs/cli/README.md` (L16, `Proposed command groups`; L39–41, `Safe mutations`)
  - `docs/decisions/phase-1-3-task-graph.md` (L44, L74, L88, `File and package ownership`, `Phase 2`, `Phase 3`)
- **Confidence:** `confirmed document contradiction` (unspecified single MVP generator vs. 8 listed generators / Post-MVP AST scope) and `prototype risk` (late discovery of Android/iOS/Web flavor & build failures in Order 4/5).
- **Simplest Solution & Ergonomic Requirement:**
  - Name the single MVP generator explicitly (simplest high-value choice: `vf generate feature <name>` or `vf generate controller <name>`) and scope MVP generation to **additive-only deterministic files** with conflict detection (refuse overwrite unless `--force`, support `--dry-run`, no Dart AST mutation in MVP; print or append one marker-delimited registration snippet if needed).
  - Pull a thin **`vf create --minimal` + `dev`/`staging`/`prod` flavor/scheme/Web-port + `vf run`/`vf build` smoke** forward to run alongside **Order 2 / early Order 3**, so the Order 3 cross-platform engine integration app is generated and exercised through the real CLI from the start instead of maintaining a separate hand-wired skeleton.
- **MVP vs. Later:** **MVP** — Naming the single additive generator and pulling minimal environment/build scaffolding earlier; the other 7 generators and AST-based edits/rename/remove remain **Post-MVP**.
- **Human Decision Required:** **Yes** — Confirm which single generator is in MVP (additive-only) and whether to pull `vf create` environment/build scaffolding forward into Order 2/3.
