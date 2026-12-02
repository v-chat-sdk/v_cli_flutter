# EGM Stage 9 — Implementation Readiness

Frozen specification SHA-256: `4815c2f4543c5f01fbda1c31963f2e045b9ce071effbf7e155b3a5a2a68654e3`. Reports below are the returned Paseo final outputs.

## implementation_readiness via codex

Paseo agent d0e687f2-7067-4717-9d49-f32c4fe34082 · model gpt-6.2-sol · provider session 01a213db-a376-77e0-aa4b-4402176e645e

---

# Implementation readiness review

**Verdict: BLOCKING for dispatch as written.** P1.1a remains the verified baseline. The next task is P1.1b after the owner approves the completed EGM review **and** authorizes implementation. The plan preserves all 18 package boundaries, Flutter 3.50.0 and Dart 3.14.0, and equal MVP acceptance for Android, iOS, and Web. The changes below are to the plan. Mixed workspace resolution, live attachment, client parity, and release checks are future implementation evidence. Design, P1.1b (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:223`) · STATUS.md, lines 3–12 and 21–26 (local evidence `/tmp/vf-egm-final-d_phjhls/STATUS.md:3`) · D26–D28 (local evidence `/tmp/vf-egm-final-d_phjhls/DECISIONS.md:42`)

## Blocking

1. **Dispatch and Git need explicit authority boundaries.** The opening sentence, DAG edge, and P1.1b card say “final approval,” while AGENTS.md and STATUS.md require both design approval and implementation authorization. The plan provides baseline hashes for an unborn branch but omits the separate approval boundary for a reviewed local Git checkpoint. Update all three dispatch references to require both approvals. Specify that the lead continues with scoped hashes and reviewed diffs until separately authorized to create a local checkpoint from the reviewed file list. Keep SDK or tool changes, virtual-device launches, external setup, and publication subject to their existing approvals. Design, lines 173–183 and P1.1b (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:173`) · AGENTS.md, line 5 (local evidence `/tmp/vf-egm-final-d_phjhls/AGENTS.md:5`) · STATUS.md, lines 3–5 (local evidence `/tmp/vf-egm-final-d_phjhls/STATUS.md:3`)

2. **The cards need explicit ownership for shared files and separate prerequisites for coding and live verification.** P5.1a and P3.5 both list `integration_tests/mvp/prepare_consumer.dart`, P5.6a lists the acceptance README that the lead updates, and P5.2a leaves its writer order conditional. P6.1a requires the actual eligible app, but its prerequisites only identify the early probe and foundation packages. P5.6a checks the actual API destination without naming the P3.4 fixture service as an input. Make the lead the sole writer of the retained app, preparation script, acceptance README, shared CLI registrations, and manifest/lock changes. Declare the P5.2a generator slot and sequence P6.2a’s `run_command.dart` change after P5.4a. Give P6.1a and P5.6a explicit fixture checkpoints for their live exits. Record per-target readiness so an unavailable target holds its dependent transport and final closure while unrelated work can continue. Design, lines 175–217 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:175`) · Design, P3.5–P7.1a (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:258`) · AGENTS.md, lines 13–14 (local evidence `/tmp/vf-egm-final-d_phjhls/AGENTS.md:13`)

3. **P3.5 needs a runnable Web attachment procedure and a clear stop condition.** The card launches `web-server`, opens the emitted URL with Playwright, then starts `attach_probe.dart` with a target and project path. It leaves unspecified how the probe obtains and correlates the launch’s machine events and how the approved Playwright session gets the debugger attachment needed for DDC service-extension registration. The supplied source review specifically leaves that connection unverified. Define who owns the Flutter process, the working directory and launch arguments, and the private mechanism for handing the endpoint to the probe. Require a successful bounded service-extension call that matches the Playwright page marker and a sequenced event written by the host to JSONL. If the approved Playwright session cannot attach, record **Web attachment BLOCKED** and hold Web transport-dependent work pending an authorized decision. Record page rendering and build artifacts as their own evidence. Design, P3.5 and line 270 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:258`) · Source checks, lines 22–23 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:22`) · RFC 0002, lines 13–17 (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md:13`)

4. **P6 needs a cross-process authorization and discovery contract before client dispatch.** P6.1a establishes a reader and selector, while P6.2a–P6.5a can begin in parallel. The cards leave open how a separately launched installed `vf inspect`, actual STDIO `vf mcp serve`, and discovered DevTools extension find and authorize the same running instance. A reader interface and session ID leave that handoff unspecified. Make the P6.1a exit define the project/session lookup, private connection handoff, session lifetime and stale/ambiguous outcomes, and which DevTools path the probe proved. State which live client checks depend on the session producer. Keep credentials and raw service addresses out of JSONL, public manifests and review evidence. Require each independent client to read the same bounded snapshot, with the event sequence correlated to host JSONL, and exercise unauthorized and wrong-session requests. Any new broker or changed security boundary goes through the existing approval route. Design, P6.1a–P6.5a and line 281 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:263`) · RFC 0002, lines 13–25 (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md:13`)

5. **Generated-app acceptance needs a reproducible baseline and a checked fixture overlay.** P5.1a retains a minimal consumer, P5.1b extends it, and P3.5/P3.4 add test code and wiring. Listing actual additions in the acceptance README still leaves room for an undocumented fixture repair to supply behavior the generator must deliver. At P5.1b and P7.1a, record a fresh creation from the exact standalone activation under test. Save the generated baseline and have preparation apply an explicit, checked list of test-only changes and unpublished-source substitutions. Fail on any extra diff. Run generator-output, graph, and environment-entry-point checks against fresh generated output with only documented source-resolution substitutions. Record the overlay and the source baseline used for live runtime and inspection evidence. A needed repair to generated behavior goes back to the generator owner, followed by regeneration. Design, P5.1a and generated overlay (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:227`) · Design, P5.1b–P3.4 and P7.1a (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:259`) · MVP roadmap, acceptance items 1–3 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/decisions/mvp-roadmap.md:48`)

6. **P7.1a needs a complete closure manifest.** “With actual matrix inputs” leaves the verifier to choose which invocations, outputs and negative controls count. Have P7.1a consume an explicit required-case manifest with the card, working directory, command or interaction, target, environment, mode, expected result and evidence path. Define the arguments and failure conditions for the artifact and parity verifiers. The manifest should cover all six matrix rows:

   | Gate | Required closure evidence |
   |---|---|
   | Composition and runtime | Standalone installed CLI, independently resolved full/minimal/custom graphs, external adapter conformance, controlled ownership races and the live guarded app flow on each target. |
   | Android | Explicit target ID, real system Back and route teardown, debug/release artifact identities, and side-by-side environment data isolation. |
   | iOS | Authorized simulator runs, committed and cancelled gestures, side-by-side bundle and Keychain evidence, and separately identified unsigned device-release artifact and registration-exclusion checks. |
   | Web | Playwright navigation, origin and behavioral cookie isolation, separate debug/release builds, live attachment, and the release-negative probe against the exact served bundle. |
   | Environment and release | Real API destinations and failure before fallback or service initialization, all generated entry points, production debug off by default, and release exclusion with matching debug-positive controls. |
   | Inspection and logs | Independent CLI, DevTools and actual STDIO MCP reads on each eligible target and environment, structured console and host JSONL evidence, simultaneous-instance isolation, bounded privacy checks, production MCP denial, and reconnect or restart outcomes. |

   Encode which cases require live execution and which close on artifact evidence, including the iOS release distinction. A missing mandatory tool, target, approval, attachment, or evidence row leaves final closure **BLOCKED**. The lead and independent verifier should sign off on the same manifest. Design, P7.1a and lines 272–281 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:268`) · MVP roadmap, acceptance items 1–5 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/decisions/mvp-roadmap.md:48`) · RFC 0006, acceptance matrix (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0006-environment-isolation.md:44`)

7. **The initial CLI contract is still open at worker dispatch.** P1.2 and P1.3 name commands and require stable behavior, while the CLI spec treats spelling, flags and output as provisional. A worker still has to choose exit codes, machine-output fields, and stdout/stderr behavior to write the first failing tests. Freeze a small lead-owned command table before dispatch for help, version, unknown options, and doctor success and failure. Include the exact fixture root, executable path, arguments and expected outputs. Apply the same handoff to later contracts that the RFCs explicitly reserve for a prototype. Design, lines 211–217 and P1.2–P1.3 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:224`) · CLI specification, lines 5–29 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/cli/README.md:5`) · Readiness standard, lines 12–37 (local evidence `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/implementation-readiness-standard.md:12`)

## Implementation verification

- **P1.1b** should establish the real mixed solve on the pinned SDKs and independently recheck the pure-Dart CLI. Capture and checksum the historical lock before the first mixed solve, and list the historical report link update explicitly in the card’s write scope. The frozen manifest, lock and smoke report establish the P1.1a starting point. Design, P1.1b (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:223`) · P1.1a verification, lines 3–9 and 75–79 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/testing/p1-1a-verification.md:3`)
- **P2.1, P3.2, P3.5 and P6.1a** are the right places to establish controlled ownership behavior, router event ordering, actual transport and DevTools discovery, and the initial authorized reader contract. Require the lead to record the proved contract and precise downstream inputs before dependent work begins. The supplied checks describe source capabilities and constraints. Live Flutter runs, device availability, Web attachment and DevTools discovery remain pending. Design, P2.1 and P3.2 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:236`) · Source checks, lines 18–32 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:18`)

## Non-blocking and Post-MVP

- **Non-blocking.** P4.8 assigns independent Codex verification to an Antigravity implementation, while the general dispatch rule calls for the other provider. Keep that explicit assignment and record both provider identities in the gate receipt. Design, lines 175–177 and P4.8 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:250`)
- **Post-MVP.** Hosted compatibility CI, the standalone native file sink, the full six-feature exclusion matrix, desktop app runs and release preparation stay on their existing phase gates. The MVP still requires host JSONL, the scoped composition proof and the three equally mandatory platforms. Design, lines 283–301 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:283`) · MVP roadmap, milestone scope (local evidence `/tmp/vf-egm-final-d_phjhls/docs/decisions/mvp-roadmap.md:29`)

## Review receipt

**Inputs read** — `docs/designs/v_cli_flutter/v_cli_flutter.md`, lines 169–303, and the installed `agents/implementation_readiness.md` persona and `resources/document_standards/implementation-readiness-standard.md` under `$HOME/.codex/plugins/cache/egm/egm/0.1.1/`. All paths below are relative to the supplied frozen checkout.

- Root instructions and records — `AGENTS.md`, `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `README.md`, `STATUS.md`.
- Documentation — `docs/cli/README.md`, `docs/decisions/mvp-roadmap.md`, `docs/decisions/phase-1-3-task-graph.md`, `docs/designs/v_cli_flutter/proposed_mvp_graph.md`, `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md`, `docs/observability/README.md`, `docs/testing/p1-1a-verification.md`.
- Baseline source and manifests — `packages/vf_cli/lib/vf_cli.dart`, `packages/vf_cli/pubspec.yaml`, `packages/vf_cli/test/package_smoke_test.dart`, `pubspec.lock`, `pubspec.yaml`.
- RFCs — `rfcs/0001-runtime-contracts-and-ownership.md`, `rfcs/0002-diagnostics-and-host-inspection.md`, `rfcs/0004-replaceable-engine-contracts.md`, `rfcs/0005-di-scope-overrides.md`, `rfcs/0006-environment-isolation.md`.

**Missing supplied inputs** — none. **Verification performed** — read-only file inspection. No file writes, builds, tests, browser or device sessions, network access, or delegation.

Parent-turn marker: not provided

---

## codebase_details via antigravity

Paseo agent 5b128868-b294-4e20-9772-42b1c1e110f7 · model gemini-4-neon · provider session plugin:{"version":1,"data":{"sessionId":"9e20dde1-5cbd-4e87-9b44-2640c0b59fde"}}

Parent-turn marker: not provided

# Codebase Details Final Review — `docs/designs/v_cli_flutter/v_cli_flutter.md` (Lines 169–303)

## Pre-Implementation Evidence vs. Future Prototype Evidence

- **Verified pre-implementation from frozen checkout and supplied primary source checks**:
  - Workspace state: `pubspec.yaml:1-8`, `pubspec.lock:1-405`, `packages/vf_cli/{pubspec.yaml,lib/vf_cli.dart,test/package_smoke_test.dart}`, `STATUS.md:3, 21-26`, and `docs/testing/p1-1a-verification.md:1-157` confirm P1.1a passed on Dart 3.14.0 / Flutter 3.50.0 with `vf_cli` as the sole member, `lints 6.1.0`, `test 1.32.0`, `args 2.7.0` cached transitively, separate `pub deps --no-dev` and `pub deps --json` commands (Dart 3.14.0 rejects combining them), and local Git branch `main` with no commits or remotes.
  - Package boundaries: P1.1b (`v_cli_flutter.md:223`) plus `vf_cli` accounts for all 18 package names in `ARCHITECTURE.md:17-34`. Engine-free pure-Dart boundaries (`vf_contracts`, `vf_core`, `vf_config`, `vf_diagnostics`, `vf_logger`, `vf_http`, `vf_cache`, `vf_plugin_sdk`, `vf_testing`, `vf_mcp`, `vf_cli`) and Flutter boundaries (`vf_flutter`, `vf_state`, `vf_router`, `vf_storage`, `vf_i18n`, `v_cli_flutter`, `vf_devtools`) align with `ARCHITECTURE.md:15-35`.
  - Primary source constraints (`docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:20-30`): Flutter 3.50.0 `-d web-server` requires the Dart Debug Chrome extension for debugging; DDC `developer_patch.dart` registers custom service extensions only when a debugger is attached; `flutter build web --debug`/`--release` and `flutter build ios --debug --simulator` / `--release --no-codesign` match Flutter 3.50.0 command constraints; `xcodeproj.dart` expects `Debug-<Scheme>` / `Profile-<Scheme>` / `Release-<Scheme>` configurations; `devtools_shared 13.1.0` discovers extensions from `package_config.json` via `extension_discovery`; all 18 VF package names returned HTTP 404 on pub.dev (`DECISIONS.md:7`, `STATUS.md:45`).
- **Remains future prototype / runtime evidence (unverified before implementation)**:
  - Mixed Flutter/Dart workspace solve with `flutter_test` (P1.1b), standalone CLI activation and `vf doctor` (P1.2–P1.3), real Android/iOS/Web builds and runs (P5.4a, P3.4, P7.1a), actual DWDS attachment and Web host JSONL capture (P3.5, P6.1a–P6.2a), DevTools consumer discovery and extension build flags (P3.5, P6.5a), MCP SDK (`dart_mcp` vs `mcp_dart`) handshake and parity (P3.5, P6.4a), and release endpoint absence per target (P7.1a).

---

## Findings

### Blocking

#### 1. [Blocker] Web P3.5 launch path conflates Playwright page rendering with actual DWDS debugger attachment
- **Affected Scope**: `v_cli_flutter.md:258` (P3.5), `v_cli_flutter.md:263` (P6.1a), `v_cli_flutter.md:279, 281` (Evidence matrix); source evidence in `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:23`, `rfcs/0002-diagnostics-and-host-inspection.md:15`.
- **Discrepancy Description & Rationale**:
  - `v_cli_flutter.md:258` instructs launching Web with `flutter run --machine -d web-server --debug --web-hostname=127.0.0.1 --web-port=<port>` (without `--start-paused`) and opening the emitted URL via Playwright MCP, expecting the rendered page marker, an authorized bounded snapshot, and a persisted JSONL record.
  - Pre-implementation source evidence (`execution-and-source-checks.md:23`) already shows that Flutter 3.50.0's `web-server` device reports debugging requires the **Dart Debug Chrome extension** (`web_device.dart:439-453`), and Dart 3.14.0's DDC `developer_patch.dart:84-107` registers custom service extensions only when a debugger is attached and the registration hook is available. Opening `-d web-server` in Playwright's automation profile renders the page UI without attaching a DWDS debugger or triggering `registerExtension`.
  - Additionally, P3.5 tells the operator to run `attach_probe.dart` *after* launching the app, without specifying how `attach_probe.dart` receives the `--machine` stdout events (`app.debugPort`, `app.started`) emitted by the `flutter run --machine` process.
- **Smallest Proposed Change**: Update P3.5 (`v_cli_flutter.md:258`) so that: (1) `attach_probe.dart` owns/wraps the `flutter run --machine` subprocess (or reads a probe-owned session descriptor) to capture `app.debugPort`/`app.started`; (2) Playwright page rendering and actual DWDS debugger attachment (`app.debugPort` + `registerExtension` + service-extension read) are explicitly separated checks; and (3) if `-d web-server` + Playwright cannot establish a DWDS debug connection under the Playwright-only browser constraint, P3.5 marks Web attachment `BLOCKED` and escalates before committing `dwds_session.dart` in P6.1a.

#### 2. [Blocker] Unspecified secure cross-process session handoff for distinct host processes (`vf run`, `vf inspect`, `vf mcp serve`, DevTools)
- **Affected Scope**: `v_cli_flutter.md:263` (P6.1a), `v_cli_flutter.md:264` (P6.2a), `v_cli_flutter.md:265` (P6.3a), `v_cli_flutter.md:266` (P6.4a), `v_cli_flutter.md:270`, `v_cli_flutter.md:281`; source context in `docs/observability/README.md:13`, `rfcs/0002-diagnostics-and-host-inspection.md:15, 17`, `implementation-readiness-standard.md:12-18`.
- **Discrepancy Description & Rationale**:
  - `vf run` (P6.2a), `vf inspect --list` / `--session` (P6.3a), and `vf mcp serve` (P6.4a) execute as distinct host OS processes that must discover and read the **same** live authorized session (`v_cli_flutter.md:281`).
  - P6.1a forbids logging endpoint credentials (`rfcs/0002-diagnostics-and-host-inspection.md:15` forbids raw VM Service addresses/secrets in logs), and P6.2a specifies only `.vf/logs/<session>/manifest.json` and JSONL segments—omitting `.vf/sessions/` from `docs/observability/README.md:13`. The plan leaves the implementer to invent where `vf run` stores the live local connection descriptor (VM Service/DWDS URI + auth token, PID, app/env/instance/session IDs, owner-only permissions, and stale/exit cleanup) so distinct CLI/MCP processes can attach without leaking credentials into `.vf/logs/`.
  - Furthermore, P6.3a and P6.4a list only P6.1a (not P6.2a) as a prerequisite, while line 270 allows P6.2a–P6.5a to run in parallel without a frozen live-session registration file contract.
- **Smallest Proposed Change**: In P6.1a (`v_cli_flutter.md:263`), specify a gitignored, owner-only (`0600`) local session registry file under `.vf/sessions/<session>.json` (kept strictly separate from credential-free `.vf/logs/<session>/manifest.json` and JSONL) with PID liveness/stale cleanup, written by `run_command.dart` (P6.2a) and read by `session_selector.dart` (`vf inspect` and `vf mcp serve`). State that live multi-process verification in P6.3a/P6.4a depends on P6.2a's session writer.

#### 3. [Blocker] Missing separate-approval rule for reviewed local Git checkpoints and missing anti-undocumented-fixture-edit gate
- **Affected Scope**: `v_cli_flutter.md:173, 176` (Dispatch and integration), `v_cli_flutter.md:205, 214, 230, 258, 259, 262, 268` (Retained acceptance app and standalone fixtures); source context in `STATUS.md:3`, `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:5`, `AGENTS.md:24`.
- **Discrepancy Description & Rationale**:
  - **Local Git checkpoint**: `v_cli_flutter.md:176` states "The lead records scoped baseline hashes while Git has no initial commit," and `v_cli_flutter.md:173` omits local Git commits from the escalation list. This fails to enforce the approved constraint that creating an initial commit or any reviewed local Git checkpoint requires separate owner approval.
  - **Undocumented fixture edits**: `v_cli_flutter.md:205` retains and mutates a single `vf_acceptance` directory across P5.1a → P3.5 → P5.1b → P3.4 → P7.1a, and `v_cli_flutter.md:214` mutates standalone copies for unpublished sibling resolution, without a verification check ruling out manual, undocumented edits to CLI-generated files (`pubspec.yaml`, `build.gradle.kts`, `project.pbxproj`, `.xcconfig`, `.xcscheme`, `vf.yaml`, `config/.env.*`, `Makefile`, `.vscode/`, `.run/`, `lib/framework/vf.dart`). A retained directory mutated across five cards could pass acceptance while `vf create` itself remains broken.
- **Smallest Proposed Change**:
  1. Add to `v_cli_flutter.md:173, 176`: "Creating an initial commit or any reviewed local Git checkpoint requires separate owner approval; do not commit automatically during implementation."
  2. Add to `v_cli_flutter.md:214, 268`: require all unpublished-source staging and test-only app overlays (`lib/inspection_probe.dart`, `lib/acceptance_flow.dart`, test files) to be applied exclusively by committed scripts (`stage_local_sources.dart`, `prepare_consumer.dart`) on top of a clean `vf create` output, and require P7.1a to regenerate `vf_acceptance` from scratch and record the exact diff against raw `vf create` output in `docs/testing/mvp-verification.md` for independent Antigravity verification.

---

### Implementation verification

#### 4. [Major] Standalone unpublished-package staging must rewrite transitive VF sibling edges and re-verify `vf_cli` after P6.1a/P6.4a
- **Affected Scope**: `v_cli_flutter.md:214` (Standalone consumer recipe), `v_cli_flutter.md:224` (P1.2), `v_cli_flutter.md:263` (P6.1a), `v_cli_flutter.md:266` (P6.4a); source context in `DECISIONS.md:7, 31`, `STATUS.md:45`.
- **Discrepancy Description & Rationale**: Because all 18 VF packages are unpublished (HTTP 404 on pub.dev), `v_cli_flutter.md:214`'s instruction "For CLI activation remove only workspace resolution metadata in the copy" works only while `vf_cli` has zero VF runtime dependencies (P1.1a–P5.x). Once P6.1a adds `vf_contracts` and P6.4a adds `vf_mcp` to `vf_cli` (and in multi-hop consumer graphs such as `v_cli_flutter` → `vf_flutter` → `vf_core` → `vf_contracts`), Dart Pub requires **every** staged transitive VF sibling copy to have `resolution: workspace` stripped and its VF sibling edges rewritten to `path:` (without `pubspec_overrides.yaml`) after validating original semver bounds. P6.4a also does not explicitly re-run standalone pure-Dart `vf_cli` activation after the lead adds the `vf_mcp` edge to `packages/vf_cli/pubspec.yaml`.
- **Smallest Proposed Change**: Clarify in `v_cli_flutter.md:214` that `stage_local_sources.dart` strips `resolution: workspace` and rewrites reachable VF sibling edges to `path:` across all staged transitive VF copies (including `vf_cli` once it depends on `vf_contracts`/`vf_mcp`), and add standalone pure-Dart `vf_cli` activation verification to P6.4a (`v_cli_flutter.md:266`).

#### 5. [Major] `packages/vf_cli/test/workspace_check_test.dart` breaks standalone `vf_cli` isolation and package ownership
- **Affected Scope**: `v_cli_flutter.md:226` (P1.4a); source context in `docs/decisions/phase-1-3-task-graph.md:38-39`, `packages/vf_cli/pubspec.yaml:1-11`.
- **Discrepancy Description & Rationale**: P1.4a places `workspace_check_test.dart` (testing root `tool/workspace_check.dart`) inside `packages/vf_cli/test/` under the Antigravity quality owner. In a standalone outside-workspace copy of `packages/vf_cli/`, `tool/workspace_check.dart` does not exist, so running `dart test` in the standalone CLI fixture would fail or require ad-hoc exclusions. This also crosses the ownership boundary in `docs/decisions/phase-1-3-task-graph.md:38-39` (CLI owns `vf_cli`; Quality owns `tool/` and compatibility fixtures).
- **Smallest Proposed Change**: Move `workspace_check_test.dart` from `packages/vf_cli/test/workspace_check_test.dart` to `tool/workspace_check_test.dart` (or `compatibility_tests/workspace_check_test.dart`) and run it from the root workspace in P1.4a.

#### 6. [Major] DevTools consumer discovery (`dev_dependencies`) and Web build flags not explicitly specified
- **Affected Scope**: `v_cli_flutter.md:258` (P3.5), `v_cli_flutter.md:259` (P5.1b), `v_cli_flutter.md:267` (P6.5a); source evidence in `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:29`, `rfcs/0002-diagnostics-and-host-inspection.md:16`.
- **Discrepancy Description & Rationale**: Pre-implementation source inspection (`execution-and-source-checks.md:29`) confirms `devtools_shared 13.1.0` discovers extensions from the consumer's `package_config.json` via `extension_discovery`. Neither P3.5, P5.1b, nor P6.5a specifies adding `vf_devtools` under `dev_dependencies` in the consumer fixture (which makes it discoverable in `package_config.json` while keeping it out of `flutter pub deps --no-dev` and release artifacts). Additionally, `flutter build web --release --output=extension/devtools/build` in P6.5a must confirm `--output` and any required `--base-href` flag against Flutter 3.50.0 during P3.5/P6.5a.
- **Smallest Proposed Change**: State in P3.5 (`v_cli_flutter.md:258`) and P6.5a (`v_cli_flutter.md:267`) that the consumer fixture declares `vf_devtools` in `dev_dependencies` (checking absence in `pub deps --no-dev` and release bundles) and verifies the exact `flutter build web` output/base-href flags with Flutter 3.50.0.

#### 7. [Major] iOS mode-suffixed Xcode build configurations (`Debug-<Scheme>`, `Profile-<Scheme>`, `Release-<Scheme>`) omitted from P5.1a overlay
- **Affected Scope**: `v_cli_flutter.md:227, 230` (P5.1a), `v_cli_flutter.md:228` (P5.4a); source evidence in `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:26`.
- **Discrepancy Description & Rationale**: Pre-implementation source evidence (`execution-and-source-checks.md:26`, Flutter 3.50.0 `xcodeproj.dart:723-792`) shows Flutter expects Xcode build configurations named `Debug-<Scheme>`, `Profile-<Scheme>`, and `Release-<Scheme>` matching each flavor scheme. Line 230 lists `project.pbxproj`, `{dev,staging,prod}.xcscheme`, and per-environment `.xcconfig` files, but omits the required mode-suffixed configuration naming.
- **Smallest Proposed Change**: Add `Debug-<Scheme>`, `Profile-<Scheme>`, and `Release-<Scheme>` build configuration generation to `ios/Runner.xcodeproj/project.pbxproj` in `v_cli_flutter.md:230` and verify against Flutter 3.50.0 in P5.4a.

#### 8. [Nit] P3.5 MCP STDIO probe omits the candidate server fixture filename
- **Affected Scope**: `v_cli_flutter.md:258` (P3.5); source context in `rfcs/0002-diagnostics-and-host-inspection.md:17`.
- **Discrepancy Description & Rationale**: P3.5 runs `compatibility_tests/inspection/mcp_stdio_client.dart` "against the candidate host fixture" to validate `dart_mcp` or `mcp_dart` before P6.4a, but omits the server fixture file from its deliverables list.
- **Smallest Proposed Change**: Add `mcp_candidate_server.dart` to the `compatibility_tests/inspection/{...}.dart` brace list in `v_cli_flutter.md:258`.

---

### Non-blocking

#### 9. [Major] Task file lists omit explicit `Create` / `Modify` / `Delete` markers; P1.1b risks overwriting existing package specification `README.md` files and omits `docs/testing/p1-1a-verification.md` from its file list
- **Affected Scope**: `v_cli_flutter.md:223-299` (reported once across all cards per `codebase_details.md:50`), specifically `v_cli_flutter.md:223` (P1.1b); source context in `README.md:29`, `docs/testing/p1-1a-verification.md:79`, `implementation-readiness-standard.md:29-33`.
- **Discrepancy Description & Rationale**:
  - Task cards list file paths without tagging each path `Create`, `Modify`, or `Delete`.
  - In P1.1b (`v_cli_flutter.md:223`), `README.md:29` confirms all 18 package specification `README.md` files already exist, so saying "**Add** `pubspec.yaml`, `lib/<name>.dart`, `README.md` and `CHANGELOG.md`" risks overwriting existing package specs instead of preserving/updating them.
  - P1.1b instructs pinning `[Exact lockfile](../../pubspec.lock)` in `docs/testing/p1-1a-verification.md:79` to `docs/testing/fixtures/p1-1a/pubspec.lock`, but omits `docs/testing/p1-1a-verification.md` from P1.1b's listed files.
- **Smallest Proposed Change**: Mark existing files `Modify` and new files `Create` in the task tables; in P1.1b (`v_cli_flutter.md:223`), explicitly list `docs/testing/p1-1a-verification.md` (`Modify`, link-only update), `docs/testing/fixtures/p1-1a/pubspec.lock` (`Create`), and existing package `README.md` files as `Modify` (preserve specification content).

#### 10. [Nit] Minor legacy-doc drift (`docs/cli/README.md` build flag and `phase-1-3-task-graph.md` `examples/minimal`)
- **Affected Scope**: `v_cli_flutter.md:215, 241-242, 298`; source context in `docs/cli/README.md:21, 29`, `rfcs/0006-environment-isolation.md:28-30`, `docs/decisions/phase-1-3-task-graph.md:44, 74`.
- **Discrepancy Description & Rationale**: `docs/cli/README.md:21` shows `vf build --env=prod` (omitting `<target>`), whereas `v_cli_flutter.md:215` and `rfcs/0006-environment-isolation.md:28-30` use `vf build <apk|ios|web> --env=<env>` (flagged provisional in `docs/cli/README.md:29`). Similarly, `docs/decisions/phase-1-3-task-graph.md:44, 74` assigns `examples/minimal` to P2.5, whereas `v_cli_flutter.md:242` uses `compatibility_tests/minimal_flutter/` in P2.6 and omits `examples/minimal` from P2.5 and P7.1b–P7.5 (`v_cli_flutter.md:298`).
- **Smallest Proposed Change**: Add a brief note in P2.6 (`v_cli_flutter.md:242`) that `compatibility_tests/minimal_flutter/` supersedes `examples/minimal` for MVP minimal-consumer proof, and reconcile `docs/cli/README.md:21` when P5.4a freezes CLI flags.

---

### Post-MVP

#### 11. [Nit] Post-MVP cards are prospective summaries requiring full Zero-Decision scoping before dispatch
- **Affected Scope**: `v_cli_flutter.md:285, 289-299` (P1.4b, P2.3b-file, P4.1b–P4.8b, P5.1c–P5.6b, P6.1b–P6.6, P7.1b–P7.5, P8.1–P8.4).
- **Discrepancy Description & Rationale**: `v_cli_flutter.md:285` properly frames Post-MVP rows as prospective first deliverables that require their own scoped cards before dispatch, and `v_cli_flutter.md:299` keeps P8.1–P8.4 behind separate release-preparation and publication authorization. No MVP change is needed beyond preserving that gate.
- **Smallest Proposed Change**: None for MVP closure; enforce `v_cli_flutter.md:285` by authoring full file-boundary and acceptance cards before dispatching any Post-MVP workstream.

---

## Inputs Read and Missing Inputs

### Inputs Read
- **Persona**:
  - `$HOME/.gemini/config/plugins/egm/agents/codebase_details.md`
- **Target**:
  - `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md` (lines 169–303)
- **Standard**:
  - `$HOME/.gemini/config/plugins/egm/resources/document_standards/implementation-readiness-standard.md`
- **GoldfishContext (23 files)**:
  - Root docs & manifests:
    - `/tmp/vf-egm-final-d_phjhls/AGENTS.md`
    - `/tmp/vf-egm-final-d_phjhls/ARCHITECTURE.md`
    - `/tmp/vf-egm-final-d_phjhls/DECISIONS.md`
    - `/tmp/vf-egm-final-d_phjhls/PLAN.md`
    - `/tmp/vf-egm-final-d_phjhls/README.md`
    - `/tmp/vf-egm-final-d_phjhls/STATUS.md`
    - `/tmp/vf-egm-final-d_phjhls/pubspec.yaml`
    - `/tmp/vf-egm-final-d_phjhls/pubspec.lock`
  - `docs/`:
    - `/tmp/vf-egm-final-d_phjhls/docs/cli/README.md`
    - `/tmp/vf-egm-final-d_phjhls/docs/decisions/mvp-roadmap.md`
    - `/tmp/vf-egm-final-d_phjhls/docs/decisions/phase-1-3-task-graph.md`
    - `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/proposed_mvp_graph.md`
    - `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md`
    - `/tmp/vf-egm-final-d_phjhls/docs/observability/README.md`
    - `/tmp/vf-egm-final-d_phjhls/docs/testing/p1-1a-verification.md`
  - `packages/vf_cli/`:
    - `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/lib/vf_cli.dart`
    - `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/pubspec.yaml`
    - `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/test/package_smoke_test.dart`
  - `rfcs/`:
    - `/tmp/vf-egm-final-d_phjhls/rfcs/0001-runtime-contracts-and-ownership.md`
    - `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md`
    - `/tmp/vf-egm-final-d_phjhls/rfcs/0004-replaceable-engine-contracts.md`
    - `/tmp/vf-egm-final-d_phjhls/rfcs/0005-di-scope-overrides.md`
    - `/tmp/vf-egm-final-d_phjhls/rfcs/0006-environment-isolation.md`

### Missing Inputs
- None (all supplied persona, target, standard, and GoldfishContext files were readable and read in full within the assigned scope).

---

## style via codex

Paseo agent 7bf91648-f7cd-4355-a3e3-804d358e2297 · model gpt-6.2-sol · provider session 01a213db-a4b1-7331-9485-788d1c5a5001

---

## Goldfish style review — Detailed Implementation Plan, lines 169–303

**Disposition: resolve the authorization, prerequisite, and fixture-provenance wording before dispatching implementation.** P1.1a remains the recorded pass for the one-member Dart workspace and standalone `vf_cli` smoke test. The mixed 18-package workspace and the equally required Android, iOS, and Web paths remain future verification on Flutter 3.50.0 and Dart 3.14.0. The supplied source review supports attempting the proposed Web transport. Whether Playwright and DWDS can reach the same running instance remains an open P3.5 check. `STATUS.md:3–7, 21–26, 40–45`; `docs/decisions/mvp-roadmap.md:19–33, 48–56`; `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:22–23, 28–32`.

### Blocking

| Finding | Smallest change |
|---|---|
| **The dispatch trigger leaves two approval decisions implicit.** “After final approval” and the diagram’s “Final EGM approval” can be read as permission to start P1.1b. “Wait for its checkpoint” can also be read as permission to create a Git commit in the shared checkout. Design lines 173, 176, 183, 223, 270, 301. `AGENTS.md:5`; `STATUS.md:3–5, 12, 40`. | In the prose, diagram, and P1.1b card, require both **owner approval of the completed design review and explicit implementation authorization**. At line 270, specify a lead-recorded fixture revision or hash by default. State that creating a reviewed local Git checkpoint requires separate owner approval. |
| **The diagram and cards give different dispatch orders.** The diagram shows P5.4a leading directly to the grouped P5.2a/P5.6a node, while P5.6a also needs P5.1b, P5.2a, and P2.4. It also shows P3.5 feeding the grouped host work without showing P6.1a’s P2.3a and P2.5 gates. P3.5 names a provisional P2.1 envelope even though the diagram shows a dependency on P2.1 as a whole. Workers could start against different interface revisions. Design lines 187–202, 205, 258, 260–267, 270. `docs/decisions/phase-1-3-task-graph.md:81, 89`; `docs/designs/v_cli_flutter/proposed_mvp_graph.md:29–32`. | Mark the diagram as illustrative and make the cards the dispatch authority. Split the workflow and host groups or show their missing incoming edges. In P3.5, identify the lead-recorded provisional envelope and runnable **same-target** P5.4a fixture as the prerequisites. State which evidence unlocks shared reader work and which unlocks each target’s transport work. |
| **The fixture rules allow evidence to pass after an unrecorded edit.** The plan records effective dependency paths and test-only additions, but does not require a reproducible record of manifest rewrites, probe registration, environment edits, or the differences between release and debug inputs. In particular, manually removing probe registration before a release build could satisfy the negative check without demonstrating build-mode exclusion. Design lines 214, 227, 230, 258–260, 262, 268, 279–281. `docs/decisions/mvp-roadmap.md:15, 46, 50–54`; `docs/testing/p1-1a-verification.md:9`; `rfcs/0002-diagnostics-and-host-inspection.md:15–16, 24–25`. | Add one fixture rule to the verification recipe. Record the installed `vf` identity, generated baseline, exact replayable fixture overlay and dependency rewrites, and the effective graph and artifact identity. Reject evidence with unexplained differences. Build the debug-positive and release-negative controls from the same recorded source and fixture overlay, with the selected build mode supplying exclusion. |

### Implementation verification

- **P3.5 and P6.1a — make Web attachment independently observable.** At design lines 258, 263, 279 and 281, identify who starts and owns the Flutter machine process, how the probe consumes the discovery event from that process, and which Playwright page it must correlate. Require three recorded observations for the same instance: the rendered marker, an authorized bounded read over the actual DWDS session, and a sequenced event in host JSONL. Record Playwright rendering separately and mark attachment **BLOCKED** if the approved automation profile cannot attach. Escalate any debugger, profile or tooling change that requires authorization. The supplied source review identifies discovery candidates and debugger prerequisites. This is a future prototype result and need not delay P1.1b. `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:22–23, 32`; `rfcs/0002-diagnostics-and-host-inspection.md:15, 24`; `docs/decisions/mvp-roadmap.md:25–27, 54`.

- **P6.1a–P6.5a and P7.1a — define what counts as independent client and privacy evidence.** At design lines 263–268 and 281, make the parity verifier consume separately captured results from the installed CLI, the discovered live DevTools extension, and an independent STDIO client calling the installed MCP server. Compare the bounded data and session identity, and correlate the event sequence with the host writer’s JSONL. Require synthetic sensitive values and a second live instance or environment to exercise unauthorized, stale, wrong-target, production MCP, and release cases. Check observable client output, host JSONL and the session manifest for sensitive values and connection credentials. P3.5’s handshake and DevTools discovery are feasibility evidence. The live client calls, denials and retained records belong to the later cards. `rfcs/0002-diagnostics-and-host-inspection.md:7, 11, 15–17, 24–25`; `rfcs/0006-environment-isolation.md:42, 53–54`; `docs/observability/README.md:13–25`.

- **P1.1b, P5.4a and P7.1a — make prospective commands reproducible.** Design lines 211–215, 223, 228, 258, 261–268 and 277–281 mix package-relative commands, checkout-relative harnesses, shell placeholders, and slash-separated variants. Record the working directory, resolved installed SDK and CLI paths, and one actual argv per invocation when the owning card verifies it. For P5.4a, record the wrapper argv and effective Flutter argv for each target, environment, and mode. Preserve separate runtime, build artifact, signing, and release attachment results. P1.1a used bundled Dart directly while Flutter was absent from `PATH`, so executable discovery needs explicit evidence. `docs/testing/p1-1a-verification.md:3–9`; `docs/cli/README.md:21, 45`; `docs/decisions/mvp-roadmap.md:54–56`.

### Non-blocking

- **Grouped copy edits.** In the command examples, use quoted variable placeholders consistently and repeat the command or say “repeat with” when listing alternatives. Expand ambiguous task ranges such as `P2.1–P2.4` at line 242 and `P6.2a–P6.5a` at line 268 into explicit card IDs, especially where numbered tasks have lettered parts. Name `flutter run` in the Web example at line 258. These edits make the prospective commands and dispatch prerequisites easier to read. Design lines 175, 214–215, 242, 258, 268, 270.

### Post-MVP

The hosted compatibility checks, native persistent sink, wider platform coverage, and release preparation at lines 283–301 have later gates. Keep them there when correcting the graph. The MVP still requires host JSONL and live inspection on all three targets. `docs/decisions/mvp-roadmap.md:29–44, 53–56`.

### Inputs read and missing inputs

Paths below are relative to the frozen checkout unless absolute.

- Persona: `$HOME/.codex/plugins/cache/egm/egm/0.1.1/agents/style.md`.
- Target: `docs/designs/v_cli_flutter/v_cli_flutter.md`, lines 169–303.
- Root documents: `AGENTS.md`, `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `README.md`, `STATUS.md`.
- Project documents: `docs/cli/README.md`, `docs/decisions/mvp-roadmap.md`, `docs/decisions/phase-1-3-task-graph.md`, `docs/designs/v_cli_flutter/proposed_mvp_graph.md`, `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md`, `docs/observability/README.md`, `docs/testing/p1-1a-verification.md`.
- Source and manifests: `packages/vf_cli/lib/vf_cli.dart`, `packages/vf_cli/pubspec.yaml`, `packages/vf_cli/test/package_smoke_test.dart`, `pubspec.lock`, `pubspec.yaml`.
- RFCs: `rfcs/0001-runtime-contracts-and-ownership.md`, `rfcs/0002-diagnostics-and-host-inspection.md`, `rfcs/0004-replaceable-engine-contracts.md`, `rfcs/0005-di-scope-overrides.md`, `rfcs/0006-environment-isolation.md`.

Missing inputs: none among the supplied files. No separate style standard was supplied. No file writes, builds, tests, browser or device activity, network access, or delegation occurred.

Parent-turn marker: not provided
