# Phase 1–3 execution graph

Approved at G0 on 2026-11-25. This document preserves the full-phase task boundaries and gates. The [MVP execution specification](../designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan) governs the exact MVP sequence, file ownership and acceptance. The [MVP delivery plan](mvp-roadmap.md) summarizes those narrower slices. The lead owns public contracts, root metadata and gate verdicts. Workers own their assigned files and write in exclusive task-owned local copies when dispatched in parallel. Entries marked **Verify** define task checks.

P1.1a passed. Implementation awaits explicit owner authorization for the complete MVP. Consult [STATUS.md](../../STATUS.md) for current authorization, task evidence and blocked gates.

```mermaid
flowchart LR
    G0[G0] --> W[P1.1a Dart workspace]
    W --> WM[P1.1b Mixed workspace]
    WM --> C[P1.2 CLI]
    C --> CD[P1.3 Doctor]
    C --> CI[P1.4 Graph and CI]
    WM --> CI
    CD --> G1[G1]
    CI --> G1
    G1 --> CT[P2.1 Contracts]
    CT --> R[P2.2 Runtime]
    CT --> D[P2.3a Diagnostics]
    CT --> L[P2.3b Logger]
    CT --> CF[P2.4 Config]
    R & D & L & CF --> F[P2.5 Flutter]
    R & D & L & CF --> T[P2.6 Test harness]
    F & T --> G2[G2]
    G2 --> S[P3.1 State]
    G2 --> N[P3.2 Router]
    G2 --> H[P3.3 HTTP]
    G2 --> I[P3.5 Inspection feasibility]
    S & N & H --> A[P3.4 Integrated app]
    A & I --> G3[G3]
```

## File and package ownership

| Owner | Exclusive implementation area | First work |
|---|---|---|
| Lead / workspace | Root workspace manifest, root lock policy, baseline lints, package skeleton enrollment and shared decisions | P1.1a, P1.1b |
| CLI | `vf_cli` command code and tests. Lead coordinates root/CLI manifest changes | P1.1a, P1.2, P1.3 |
| Quality | `tool/`, CI workflows, compatibility/integration fixtures, `vf_testing`, and the root Makefile with lead review | P1.4, P2.6, P3.4 |
| Contracts | `vf_contracts` and public schema/version fixtures | P2.1 |
| Runtime | `vf_core` and core-specific tests | P2.2 |
| Diagnostics | `vf_diagnostics`. Logger owner handles `vf_logger` and native/web sink fixtures | P2.3a, P2.3b |
| Configuration | `vf_config` and typed config tests | P2.4 |
| Flutter | `vf_flutter` and `examples/minimal`. P3.5 app-side extension changes return to this owner | P2.5, P3.5 |
| State, routing, HTTP | `vf_state`, `vf_router`, `vf_http` respectively, with independent public, engine and unit tests | P3.1, P3.2, P3.3 |
| Runtime features and extensions | `vf_cache`, `vf_storage`, `vf_i18n`, `vf_plugin_sdk`, `v_cli_flutter`. Assign separate feature owners before starting these | Phase 4 implementation, P1.1b skeletons only |
| AI / developer tools | `vf_mcp`, `vf_devtools` with separate package owners, and P3.5 host-side test fixture under `compatibility_tests/` | P3.5 feasibility, Phase 6 implementation |

## Phase 1 — Workspace and pure Dart CLI

P1.1b independently solves the CLI package while verifying the mixed workspace. P1.2 adds executable activation. P1.3 needs P1.2 command context. P1.4a assembles local graph evidence, while P1.4b adds broader CI evidence for G1. Enroll packages in reviewed layers. Open hosted CI only with authorization.

| Task and owner | Prerequisites and allowed files | Deliverable, acceptance tests, and verification |
|---|---|---|
| **P1.1a — Bootstrap a Dart-only workspace slice** (lead + CLI owner) | G0 and implementation authorization. Root `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`, `packages/vf_cli/pubspec.yaml`, one library marker and one smoke test under `packages/vf_cli/`, README/changelog/status for that scope | Add one explicit workspace member, set the candidate Dart floor and root non-publishability. Write the smoke test first. Resolve and analyze that member both within workspace and as an independent Dart package in a temporary directory. Inspect both dependency graphs for Flutter/MCP dependencies. **Verify** `dart pub get`, `dart pub workspace list`, per-package Dart fix/format/analyze then targeted `dart test`, standalone Dart `pub get` and `pub deps --json`. Create the pure Dart foundation for subsequent CLI work. |
| P1.1b — Mixed workspace and remaining skeletons (lead) | P1.1a and MVP authorization. Remaining package manifests, minimal markers/tests, root workspace metadata, package READMEs/changelogs as initialized | Enroll the other 17 named directories in layers with explicit member paths. Run a mixed solve with a real Flutter test member, detect stray nested locks/configs and forbid cycles or app-host dependency paths. **Verify** mixed workspace and an outside-workspace Dart-only CLI package solve and existing library check. Keep installed executable activation in P1.2. |
| P1.2 — Executable and command contract (CLI) | P1.1b. `vf_cli` public library, `bin/`, tests and package docs. Coordinate manifests through the lead. | Real `vf --help` and `vf --version`, `args` `CommandRunner`, injectable context for IO/process metadata, exit-code convention and ANSI-free machine output. Test unknown flags, command failure, help and version, noninteractive behavior, stdout/stderr separation and OS path argument handling. **Verify** pure Dart checks and outside-workspace local executable activation with isolated `PUB_CACHE`. |
| P1.3 — Doctor (CLI) | P1.2. `vf_cli` doctor implementation and fixtures | Detect Dart and Flutter executable versions, project root, compatibility and tools required for the requested target. Report missing/malformed/incompatible version, missing root and missing requested target tooling as actionable results. Do not modify host settings. Test injected process/filesystem results, path with spaces, timeout and exit mapping. **Verify** focused Dart tests plus standalone `vf doctor` and JSON mode. |
| P1.4 — Workspace enforcement and first CI gate (quality) | P1.1b and P1.2, with final evidence after P1.3. `tool/`, workflow YAML, Makefile, compatibility fixture metadata | Test the validator with a deliberate cycle or forbidden app-to-host edge and a clean graph. Inspect declarations and independent resolved trees, detect workspace/path/temporary fixture metadata crossing into a publishable manifest, verify test SDK pins, and establish recorded minimum/latest CI resolution. **Verify** root graph check and CI dry verification available in the actual checkout, evidence on installed floor and latest separately. |

**G1.** All 18 skeletons are recognized, valid for workspace use, and limited to their phase. Mixed workspace resolves and analyzes. A Dart-only install runs CLI help/version/doctor and its focused tests. Record minimum/latest solve evidence, dependency trees, command output, root lock policy, and blocked checks separately. Published-name resolution is deferred while names lack public artifacts. Early standalone fixtures can validate internal unpublished dependencies using explicit test-only references in disposable consumers. G1 checks that committed/package-facing manifests declare normal version constraints instead of path links or solver overrides. P8 verifies a real hosted release graph before publication.

## Phase 2 — Runtime and observability foundations

`G1 + authorization → P2.1 → {P2.2, P2.3a, P2.3b, P2.4} → {P2.5, P2.6} → G2`. P2.3a and P2.3b share protocol fixtures and own different packages. P2.6 implements portable checks after core/ports and runs the full gate after P2.5.

| Task and owner | Prerequisites and allowed files | Deliverable, acceptance tests, and verification |
|---|---|---|
| P2.1 — First contract tranche (contracts) | G1 and reviewed RFCs 0001/0002. `vf_contracts` and shared contract docs | Test-first portable capability, resource/ownership, readiness, error, cancellation, diagnostic/log ports and DTOs. Agree compatibility and optional/unavailable behavior with downstream owners. Test JSON round trip, unknown additive fields, malformed/unsupported versions and no forbidden imports. **Verify** pure Dart analysis/tests, independent Dart graph. |
| P2.2 — Scope tree and lifecycle (runtime) | P2.1. `vf_core` | Verify independent siblings/runtimes, explicit parent exports, borrowed versus transferred resources, one concurrent lazy acquisition, cycle/duplicate validation, deterministic plugin order, rollback, cancellation and dependency-aware exactly-once disposal. Exercise the [factory acceptance cases](../../rfcs/0005-di-scope-overrides.md#factory-acceptance-tests), including closure before pending factory completion, ownership handoff, late errors and acquired-resource cleanup failures. **Verify** focused pure Dart tests using controlled completions, independent graph without feature engines. |
| P2.3a — Diagnostics (diagnostics) | P2.1. `vf_diagnostics` | Test bounded history/bytes/pages/time, monotonic sequences within a session, redaction at capture and export, no-op, inspector namespace and ownership, failed/timed-out inspector isolation, retention gaps, and safe trace correlation. **Verify** focused Dart tests with oversized and sensitive fixtures, independent portable import. |
| P2.3b — Logger (logger) | P2.1. `vf_logger`. Share P2.3a envelope fixtures. | Console, bounded memory and injectable sinks. **Verify** structured output, sink failure without recursion, no-op disabled mode, bounded buffering and a portable package graph. P6.2a owns default host JSONL on all MVP targets. Standalone native file persistence is Post-MVP. |
| P2.4 — Typed configuration (config) | P2.1. `vf_config` | Immutable config with explicit overrides above supplied environment and defaults, actionable validation, version policy and redacted effective values. Keep host parser and file paths at caller boundary. **Verify** Dart tests for invalid values, unknown versions, precedence, redaction and pure Dart graph. |
| P2.5 — Flutter bootstrap (Flutter) | P2.2, P2.3a/b, P2.4. `vf_flutter`, `examples/minimal` | Use one bootstrap and explicit scoped widget ownership. Test mount/unmount, lifecycle visibility distinction, multiple runtimes, preservation of host error callbacks, cleanup and initialization failure. Native state/navigation works with zero optional engines. **Verify** Flutter analysis and widget tests, outside-workspace minimal solve and graph, smallest web compile/smoke needed for G2. |
| P2.6 — Reusable quality harnesses (quality) | P2.1–P2.4 and P2.5 for Flutter checks. `vf_testing`, integration/compatibility fixtures | Portable isolated runtime and deterministic failure/time fixtures, event and leak assertions, conformance suite with passing and intentionally invalid adapters. **Verify** targeted Dart tests, Flutter integration fixture at gate, independent pure Dart minimum, minimal Flutter app and host graph. |

**G2.** A pure Dart and a minimum Flutter consumer resolve independently. No minimum Flutter feature-engine or host packages in the app runtime graph. No-op, redaction, asynchronous scope and resource behavior pass, including reverse cleanup and failures. Minimum app compiles with native Flutter state/navigation. Establish the protocol and resource baseline before attaching engines.

## Phase 3 — Engine cooperation and first inspection proof

The diagram shows full-phase dependencies. The early MVP P3.5 proof starts on the generated debug fixture after P5.4a and the provisional P2.1 protocol, per the [MVP execution specification](../designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan). Reuse the retained app for later integration. Each owner keeps the first adapter narrow and asks the lead for shared contract changes. [MVP platform requirements](mvp-roadmap.md#mvp-platform-requirements)

| Task and owner | Prerequisites and allowed files | Deliverable, acceptance tests, and verification |
|---|---|---|
| P3.1 — Signals (state) | G2. `vf_state` engine and widget tests | Controller-owned signal, computed, effect and narrow widget binding. Characterize custom equality, nested synchronous batching, explicit collection mutation/update, computed chains, disposed effects and stale completions. Prove rebuild counts and independent state-only graph without router/HTTP. **Verify** Flutter widget tests and package/consumer graph checks. |
| P3.2 — GoRouter (routing) | G2. `vf_router` tests, public fixture | Define owner identity for mounted page instance, shell branch lifetime and overlay policy. Test same-URI pushes, declarative vs imperative replace, nested navigator/offstage tab persistence, cancelled or superseded auth redirect, pop/transition cleanup and deep links. **Verify** targeted Flutter tests, then Playwright browser reload/back/forward with P3.4. Distinguish browser restoration from native restoration. |
| P3.3 — Dio (HTTP) | G2. `vf_http` test adapter and pure Dart fixture | Map failure/cancellation, bind per-request cancellation to its owner, coordinate refresh once per live session/auth cohort, suppress stale completion after logout/disposal, isolate waiter cancellation, prevent recursion and unsafe automatic replay. **Verify** controlled Dart tests (including cancellation ignored by adapter, single refresh success/failure and privacy), standalone pure Dart resolution. |
| P3.4 — Integrated app and teardown (lead/quality) | P3.1–P3.3. `integration_tests/` and one disposable or planned example app | Exercise the same flow early across Android, iOS and Web. Verify same-route instances, rapid changes, Android system Back, iOS back gestures, browser history and refresh, trace correlation, resource counts and stale writes. Include nested tabs and login/logout with in-flight requests for full G3. **Verify** targeted Flutter integration, Playwright MCP for Web and authorized native device/simulator checks. Report missing target evidence as blocked. |
| P3.5 — Host inspection feasibility (AI tooling + Flutter) | G2 for the full phase. For the MVP, provisional P2.1 envelope and P5.4a runnable generated fixture per target. | Prove native VM Service and candidate Web DWDS attachment. Match the actual instance marker, authorized bounded snapshot and sequenced event persisted to host JSONL. For Web match the Playwright-observed page. Include an attachment negative control, actual MCP handshake, consumer DevTools discovery and release endpoint exclusion. Record evidence and blockers per target. |

**G3.** Engine integration tests pass on the actual targets claimed for the spike. Prove route-instance ownership, cleanup, cancellation and no stale presentation. Review native/web transport and discovery evidence with the lead. Missing transport evidence stays **BLOCKED** for G6 and narrows platform claims. A demonstrated engine or lifecycle contract mismatch requires an RFC before expanding its API.

## Verification rules and immediate handoff

After code changes, run `dart fix --apply`, `dart format .`, then `dart analyze` for pure Dart or `flutter analyze` for Flutter packages in sequence. Run targeted tests required by the relevant gate after these checks. Inspect the runtime-only Pub tree (`pub deps --no-dev`) and the full graph (`pub deps --json`) as separate commands. For minimum/latest and every claimed runtime platform, record SDK, device/browser version, feature exercised and observed result. Use Playwright MCP for web flows and respect the physical-device and download limits. Review one dependency layer at a time and update package docs/changelogs and `STATUS.md` with results.

**Historical first task:** P1.1a established the only implemented workspace member and passed its Dart workspace and standalone checks. **Next task after MVP authorization:** P1.1b enrolls and verifies the mixed workspace and preserves that baseline. Newer stable SDK compatibility is checked separately in authorized CI. Use the installed SDKs for local work.
