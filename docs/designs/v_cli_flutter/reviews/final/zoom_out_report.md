# EGM Stage 5 — Initial Zoom Out

Frozen specification SHA-256: `4815c2f4543c5f01fbda1c31963f2e045b9ce071effbf7e155b3a5a2a68654e3`. Reports below are the returned Paseo final outputs.

## zoom_out via codex

Paseo agent f752e4b3-e3df-448d-aa97-f0cc15403c20 · model gpt-6.2-sol · provider session 01a213c5-08bc-7cf2-8833-8ae897560a98

---

# EGM Zoom Out review — V CLI Flutter

Parent-turn marker: not provided

**Verdict: revise the dispatch and acceptance cards before implementation authorization.** The design addresses the central risk of a Flutter framework whose packages pass in isolation while a generated app fails to resolve, run, build, or attach. One outside-workspace consumer, early inspection probes, and reuse of Flutter, Signals, GoRouter, and Dio are proportionate to that risk. The findings below can be resolved within the 18 approved package boundaries, with Flutter 3.50.0 and Dart 3.14.0 fixed and Android, iOS, and Web equally mandatory. P1.1a remains complete. Design, lines 7–33 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:7`) · Decisions D16 and D26–D28 (local evidence `/tmp/vf-egm-final-d_phjhls/DECISIONS.md:27`)

## Blocking

1. **P1.1b requires an executable delivered by its successor.** The P1.1b card calls the Standalone recipe, which activates and invokes `vf`. The supplied package has a library marker, one smoke test, and a manifest without an executable declaration. P1.2 adds `bin/vf.dart` and the executable declaration, and depends on P1.1b. Split the recipe into **standalone package resolution** for P1.1b and **standalone executable activation** beginning at P1.2. Keep the real `flutter_test` member, `test 1.32.0`, and archived P1.1a lock evidence in P1.1b. This restores the first runnable sequence without pulling CLI implementation into workspace enrollment. Design, Standalone recipe and P1.1b–P1.2 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:214`) · Current CLI manifest (local evidence `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/pubspec.yaml:1`) · P1.1a verification, lines 5–9 and 75–79 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/testing/p1-1a-verification.md:5`)

2. **The dispatch section leaves the authorization boundary ambiguous.** The graph and first card say “final approval,” while the repository requires owner approval of the completed review **and** authorization to resume. The dispatch section provides scoped hashes for an uncommitted checkout but leaves the reviewed local Git checkpoint implicit. State both dispatch conditions in the graph and P1.1b card. Keep scoped hashes as the working baseline and explicitly require separate owner approval of the reviewed file set before staging or creating the local checkpoint. Design, lines 171–187 and P1.1b (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:171`) · Repository authorization rule (local evidence `/tmp/vf-egm-final-d_phjhls/AGENTS.md:5`) · Recorded Git baseline (local evidence `/tmp/vf-egm-final-d_phjhls/STATUS.md:3`)

3. **P3.5 has two acceptance checks with no early producer.** The card owns an attachment probe, a STDIO client, and an app-side probe. It also requires a responding MCP host fixture and discoverable DevTools assets. The named host and extension deliverables appear in P6.4a and P6.5a, whose prerequisites already include the early handshake and discovery. Add two explicit P3.5 deliverables under its existing ownership: a disposable candidate STDIO peer and a minimal discoverable development-only asset fixture installed through the outside-workspace consumer. Keep discovery and handshake as feasibility evidence. Require P7.1a to exercise the installed CLI, the discovered live DevTools extension, and an external STDIO client independently against the same authorized runtime session. Design, P3.5 and P6.4a–P7.1a (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:258`) · RFC 0002, lines 15–25 (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md:15`)

4. **The final fixture can drift away from what `vf create` actually produces.** P5.1a retains a minimal scaffold, P5.1b verifies the final compositions in disposable locations, and P3.4 rewires the retained app. Recording test-only additions is useful, but the final gate does not require a clean replay that detects a hand-fixed scheme, manifest, bootstrap, origin, or inspector entry point. Add one P7.1a prerequisite: independently regenerate the final full app from the installed CLI in a clean directory, apply only the documented unpublished-source staging and scripted scenario overlay, and record the resulting delta. Put any fix needed for the normal generated workflow into the CLI or template and replay. The retained app can still serve as the working integration fixture. Design, P5.1a and generated overlay, lines 227–230 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:227`) · P5.1b, P3.4 and P7.1a, lines 259–268 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:259`) · MVP acceptance, lines 48–54 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/decisions/mvp-roadmap.md:48`)

## Implementation verification

- **Web rendering, artifact creation, and DWDS attachment each need their own result.** The supplied source-check record says the Web Server path requires a debugger extension, DDC registers custom service extensions only with a debugger attached, and Flutter’s Chrome launcher uses a different profile. P3.5’s `web-server` command is therefore a candidate. Record the authorized connection to the exact Playwright-observed page and match its live instance marker to a bounded extension call and a sequenced host JSONL event. Record the machine-event discovery result and an unattached or wrong-instance negative control with credentials removed. If the approved Playwright session renders but cannot attach, mark Web attachment **BLOCKED** and hold the dependent Web transport work. Record Web debug and release artifacts separately. Source checks, lines 22–23 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md:22`) · Design, P3.5 and final Web evidence (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:258`)

- **Make privacy and session separation observable across the real clients and writer.** In P6/P7, use one synthetic sensitive-data case and two simultaneous instances to exercise the installed CLI, discovered DevTools extension, real MCP client, and JSONL independently. Record authorized development and staging reads, denied wrong or stale sessions, production inspection off by default, production MCP denied, and release registration absence. Check redaction before retention and again at export, including saved manifests, client errors, and transport addresses. Demonstrate interruption, any known gap, clean detach, and a new diagnostic session after restart. The host file should account for events the writer received. Design, P6.1a–P7.1a and final matrix (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:263`) · RFC 0002, lines 7–15 and 25 (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md:7`) · RFC 0006, lines 48–55 (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0006-environment-isolation.md:48`)

## Non-blocking and Post-MVP

- **Non-blocking — make the transport choice explicit.** The early generated consumer versus package-first integration, the existing Flutter foundation seam versus a new package, and host versus device persistence are genuine alternatives. The broker row is less informative because it compares existing tooling with building a broker *before* proving need. Add the RFC’s concrete DevTools candidate: a direct authorized service-extension connection using the shared schema. Compare it with host mediation only if P3.5 exposes a specific discovery, concurrent-reader, or authorization failure. That decision belongs at the probe. Design, alternatives, lines 153–167 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:153`) · RFC 0002, lines 19–25 (local evidence `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md:19`)
- **Post-MVP — preserve the existing scope cut.** Standalone native file persistence, typed localization generation, AST mutations, richer inspection, desktop app targets, and the full per-feature exclusion matrix have later gates. The assigned code search found only the CLI marker and smoke test. The lock entries for `args` and `vm_service` are transitive test dependencies, so their presence supports reuse evaluation but establishes no runtime tooling integration. Design, lines 147–151 and 283–301 (local evidence `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md:283`) · P1.1a dependency evidence (local evidence `/tmp/vf-egm-final-d_phjhls/docs/testing/p1-1a-verification.md:75`)

## Inputs read and missing inputs

- **Installed EGM inputs** under `$HOME/.codex/plugins/cache/egm/egm/0.1.1/` — `agents/zoom_out.md` and `resources/document_standards/zoom-out-standard.md`.
- **Frozen target** — `docs/designs/v_cli_flutter/v_cli_flutter.md`, all lines 1–303.
- **Repository root** — `AGENTS.md`, `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `README.md`, `STATUS.md`, `pubspec.lock`, and `pubspec.yaml`.
- **Repository docs** — `docs/cli/README.md`, `docs/decisions/mvp-roadmap.md`, `docs/decisions/phase-1-3-task-graph.md`, `docs/designs/v_cli_flutter/proposed_mvp_graph.md`, `docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md`, `docs/observability/README.md`, and `docs/testing/p1-1a-verification.md`.
- **CLI package** — `packages/vf_cli/lib/vf_cli.dart`, `packages/vf_cli/pubspec.yaml`, and `packages/vf_cli/test/package_smoke_test.dart`.
- **RFCs** — `rfcs/0001-runtime-contracts-and-ownership.md`, `rfcs/0002-diagnostics-and-host-inspection.md`, `rfcs/0004-replaceable-engine-contracts.md`, `rfcs/0005-di-scope-overrides.md`, and `rfcs/0006-environment-isolation.md`.
- **Missing assigned inputs** — none. The supplied P1.1a report records executed checks. The supplied source-check record establishes candidate mechanisms and constraints. Mixed workspace resolution, generated consumer execution, and live inspection remain future implementation evidence.

This was a read-only review. No files were written. No builds, tests, browser or device sessions, network requests, or delegation were performed.

---

## inventive_catalyst via antigravity

Paseo agent 34068ba9-bce1-4db0-958e-1df6455002c3 · model gemini-4-neon · distinct provider session ed0be862-5ba6-4cbb-9c1a-d66779c9de6b.

The original agent was canceled. This fresh retry finished after the initial Stage 5 wait and before the later stages used this report.

Parent-turn marker: not provided

# Inventive Catalyst Goldfish Review — `v_cli_flutter.md` (Mode: REVIEW)

## Inputs Read and Missing Inputs

### Inputs read
- **Installed persona:**
  - `$HOME/.gemini/config/plugins/egm/agents/inventive_catalyst.md` (lines 1–101)
- **Standards:** none
- **Target document (scope `1..303`):**
  - `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/v_cli_flutter.md` (lines 1–303, full 83,514 bytes)
- **GoldfishContext — root governance & workspace manifests:**
  - `/tmp/vf-egm-final-d_phjhls/AGENTS.md` (lines 1–37)
  - `/tmp/vf-egm-final-d_phjhls/ARCHITECTURE.md` (lines 1–75)
  - `/tmp/vf-egm-final-d_phjhls/DECISIONS.md` (lines 1–55)
  - `/tmp/vf-egm-final-d_phjhls/PLAN.md` (lines 1–144)
  - `/tmp/vf-egm-final-d_phjhls/README.md` (lines 1–41)
  - `/tmp/vf-egm-final-d_phjhls/STATUS.md` (lines 1–47)
  - `/tmp/vf-egm-final-d_phjhls/pubspec.yaml` (lines 1–8)
  - `/tmp/vf-egm-final-d_phjhls/pubspec.lock` (lines 1–405)
- **GoldfishContext — `packages/vf_cli` (P1.1a delivered slice):**
  - `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/pubspec.yaml` (lines 1–11)
  - `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/lib/vf_cli.dart` (lines 1–2)
  - `/tmp/vf-egm-final-d_phjhls/packages/vf_cli/test/package_smoke_test.dart` (lines 1–8)
- **GoldfishContext — docs and review/verification evidence:**
  - `/tmp/vf-egm-final-d_phjhls/docs/cli/README.md` (lines 1–45)
  - `/tmp/vf-egm-final-d_phjhls/docs/decisions/mvp-roadmap.md` (lines 1–56)
  - `/tmp/vf-egm-final-d_phjhls/docs/decisions/phase-1-3-task-graph.md` (lines 1–97)
  - `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/proposed_mvp_graph.md` (lines 1–60)
  - `/tmp/vf-egm-final-d_phjhls/docs/designs/v_cli_flutter/reviews/execution-and-source-checks.md` (lines 1–32)
  - `/tmp/vf-egm-final-d_phjhls/docs/observability/README.md` (lines 1–25)
  - `/tmp/vf-egm-final-d_phjhls/docs/testing/p1-1a-verification.md` (lines 1–157)
- **GoldfishContext — RFCs:**
  - `/tmp/vf-egm-final-d_phjhls/rfcs/0001-runtime-contracts-and-ownership.md` (lines 1–34)
  - `/tmp/vf-egm-final-d_phjhls/rfcs/0002-diagnostics-and-host-inspection.md` (lines 1–25)
  - `/tmp/vf-egm-final-d_phjhls/rfcs/0004-replaceable-engine-contracts.md` (lines 1–55)
  - `/tmp/vf-egm-final-d_phjhls/rfcs/0005-di-scope-overrides.md` (lines 1–146)
  - `/tmp/vf-egm-final-d_phjhls/rfcs/0006-environment-isolation.md` (lines 1–56)

### Missing inputs
- None from the assigned list. Referenced repository files not supplied in `GoldfishContext` (e.g., `rfcs/0003-getx-migration-deferral.md`, `docs/decisions/phase-0-readiness.md`, individual package READMEs, `analysis_options.yaml`, and prior Goldfish review files) were not read per isolation rules.

---

## Areas Where No False Compromise Was Detected

The following architectural choices are already balanced within the approved constraints (equal Android/iOS/Web, 18 package boundaries, Flutter 3.50.0, Dart 3.14.0, P1.1a complete, documentation-only):

- **18 package boundaries and pure-Dart/Flutter contract split (`v_cli_flutter.md` lines 55–76, 98, 160, 241, 250):** **No false compromise detected.** Keeping portable contracts in `vf_contracts` and testing the shared widget-facing seam in `vf_flutter` against an engine-free reference adapter avoids premature package proliferation while preserving dependency exclusion.
- **P1.1b layered mixed-workspace enrollment and P1.1a lockfile archival (`v_cli_flutter.md` line 223):** **No false compromise detected.** Including one real `flutter_test` smoke member preserves `test 1.32.0` (`test_api 0.7.14` / `matcher 0.12.20`) compatibility at Flutter 3.50.0 / Dart 3.14.0, and pinning `docs/testing/fixtures/p1-1a/pubspec.lock` before root lock updates preserves P1.1a evidence cleanly.
- **Single-policy runtime ownership and async factory disposal (`v_cli_flutter.md` lines 104–107, 236–237; RFC 0001, RFC 0005):** **No false compromise detected.** Prototyping controlled ownership races in P2.1 before freezing signatures and keeping one closure policy for MVP avoids speculative shutdown modes.
- **Host-side JSONL default and MVP feature cut (`v_cli_flutter.md` lines 125–127, 147–151, 161, 167):** **No false compromise detected.** Deferring on-device file sinks, typed Slang generation, Mason/AST mutation, and desktop targets eliminates non-essential MVP complexity while keeping public ports extensible.

---

## Findings

### Blocking

#### 1. Browser rendering (`-d web-server` + Playwright) conflated with actual DWDS attachment and DDC service-extension registration
- **Severity:** Major
- **Classification:** Blocking
- **Affected Scope:** `v_cli_flutter.md` — Open Questions (line 41), Logging and inspection (line 129), Card **P3.5** (line 258).
- **Primary Source Citations:** `reviews/execution-and-source-checks.md` lines 22–23 (pinned Flutter 3.50.0 `web_device.dart#L439-L453`, `chrome.dart#L255-L278`, Dart 3.14.0 `developer_patch.dart#L84-L107`, `flutter_adapter.dart#L502-L538`); `rfcs/0002-diagnostics-and-host-inspection.md` line 15; `docs/decisions/mvp-roadmap.md` lines 25, 27.
- **Evidence Distinction:**
  - *Pre-implementation evidence (already established):* Pinned Flutter 3.50.0 `web_device.dart#L439-L453` states that `-d web-server` debugging requires the Dart Debug Chrome extension; `chrome.dart#L255-L278` launches Flutter's own temporary Chrome profile/port; and Dart 3.14.0 `developer_patch.dart#L84-L107` registers custom service extensions **only** when a debugger is attached and the registration hook is available.
  - *Future prototype evidence (pending execution):* Whether an authorized DWDS/CDP attachment path actually attaches to the Playwright-observed page, triggers `registerExtension`, emits `app.debugPort`, and survives hot reload/reconnect.
- **False Compromise:** **Playwright-controlled page rendering** (lines 215, 258) versus **actual DWDS debugger attachment and service-extension registration**. Card **P3.5** (line 258) instructs launching `flutter run --machine -d web-server --debug --web-hostname=127.0.0.1 --web-port=<port>` and opening the emitted URL via Playwright MCP, calling this *"a source-backed candidate path"* for reading a bounded snapshot and persisted JSONL event from that page. Under the pinned source evidence, `-d web-server` + extensionless Playwright only establishes HTTP serving and browser rendering—not DWDS attachment or `registerExtension` registration.
- **Proposed Resolution (Smallest Change — TRIZ: Segmentation + Beforehand Cushioning):**
  - Edit **P3.5** (line 258) and **Open Questions** (line 41) to remove the claim that `-d web-server` + Playwright is already a source-backed *attachment* path.
  - Explicitly segment Web P3.5 into (1) page serving/rendering in Playwright and (2) proving an authorized DWDS/debugger attach path that actually attaches to that same Playwright-observed instance and triggers `registerExtension` + `app.debugPort`.
  - Add an explicit stop rule: if `-d web-server` + Playwright cannot establish DWDS attachment under the approved browser and security rules (without switching browsers or installing unapproved extensions), record Web DWDS attachment as `BLOCKED` and escalate for an RFC/owner decision on an authorized local Web debug transport before Phase 6 Web work proceeds.
- **Secondary Liabilities:** Adds an explicit early escalation gate for Web inspection in P3.5; if DWDS cannot attach to Playwright's browser instance, any follow-on fallback transport requires a separate security/privacy review and introduces a Web-specific transport adapter.

---

#### 2. Cross-process session discovery vs. credential privacy, P6 card prerequisite inversion, and omitted production-debug default-off check
- **Severity:** Major
- **Classification:** Blocking
- **Affected Scope:** `v_cli_flutter.md` — Logging and inspection (lines 125–129), Work order diagram (line 199), Cards **P6.1a** (line 263), **P6.2a** (line 264), **P6.3a** (line 265), **P6.4a** (line 266), paragraph at line 270, Mandatory final evidence matrix (lines 280–281).
- **Primary Source Citations:** `rfcs/0002-diagnostics-and-host-inspection.md` lines 11, 15, 17; `rfcs/0006-environment-isolation.md` lines 17–18, 42, 54; `docs/observability/README.md` lines 13, 21.
- **Evidence Distinction:**
  - *Pre-implementation evidence (already established):* RFC 0002 (line 15) and `v_cli_flutter.md` (lines 129, 263) forbid writing connection secrets and raw VM Service addresses (which carry bearer auth tokens) into logs or client output. RFC 0006 (lines 17, 42, 54) requires production debug inspection to be disabled by default in addition to production MCP denial and release absence. In `v_cli_flutter.md`, **P6.3a** (`vf inspect --list --json`, `--session <id>`) and **P6.4a** (`vf mcp serve`) list only `P6.1a` as prerequisite (and line 270 marks P6.2a–P6.5a parallel), while only **P6.2a** modifies `run_command.dart` and writes `.vf/logs/<session>/manifest.json`.
  - *Future prototype evidence (pending execution):* Live multi-process discovery, stale-session eviction, and cross-client parity against running Android/iOS/Web targets.
- **False Compromise:** **Brokerless cross-process discovery for independent `vf inspect` and `vf mcp serve` processes** versus **strict exclusion of raw VM Service/DWDS auth URIs from `.vf/logs/<session>/manifest.json` and client output**. Because no host-private session handle store is specified in P6.1a (unlike `docs/observability/README.md#L13`'s `.vf/sessions/`), implementers are forced either to leak auth URIs into `.vf/logs/<session>/manifest.json` (breaking privacy) or leave `vf inspect --list` and `vf mcp serve --session <id>` unable to discover live `vf run` sessions. Independently, P6.1a and lines 280–281 drop RFC 0006's explicit **production debug inspection disabled-by-default** check.
- **Proposed Resolution (Smallest Change — TRIZ: Extraction / Taking Out + Segmentation):**
  - **Extract** ephemeral local connection handles into a separate, host-private descriptor under `.vf/sessions/<session>.json` (owner-only permissions `0600`, `.vf/` gitignored, removed on clean exit, liveness-checked on read, never written to `.vf/logs/` or returned in CLI/MCP output). Define its schema/selector in **P6.1a** (line 263) and register/clean it from `run_command.dart` in **P6.2a** (or a small lead-owned hook right after P6.1a).
  - Clarify in **P6.3a** (line 265), **P6.4a** (line 266), and line 270 that unit tests run in parallel against injected readers after P6.1a, while **live-session** CLI/MCP attachment commands depend on `run_command.dart` session registration.
  - Add **production debug inspection disabled-by-default** to **P6.1a** (line 263) and the **Inspection and logs** matrix row (line 281) to match RFC 0006 line 54.
- **Secondary Liabilities:** Adds stale-descriptor garbage collection (after crashes/`SIGKILL`) and host-permission validation (`0600` on POSIX vs. non-POSIX hosts); live-session verification of P6.3a/P6.4a waits for `run_command.dart` registration (unit tests stay parallel).

---

#### 3. Missing separate-approval gate for reviewed local Git checkpoints and non-revertible hash-only baseline on an uncommitted shared checkout
- **Severity:** Major
- **Classification:** Blocking
- **Affected Scope:** `v_cli_flutter.md` — Detailed Implementation Plan: Dispatch and integration (lines 173, 176–177).
- **Primary Source Citations:** `STATUS.md` line 3; `docs/testing/p1-1a-verification.md` line 3; `reviews/execution-and-source-checks.md` lines 5, 16; `AGENTS.md` line 24.
- **Evidence Distinction:**
  - *Pre-implementation evidence (already established):* The workspace has `git init -b main` with **no commits and no remotes** (`STATUS.md#L3`, `p1-1a-verification.md#L3`); all repository files are currently untracked.
  - *Future prototype evidence:* Not applicable (governance and pre-dispatch workflow safety constraint).
- **False Compromise:** **Safe multi-agent review, diff inspection, and out-of-scope edit rejection on a shared checkout** (lines 176–177) versus **avoiding unapproved Git history mutations**. Line 173 omits creating a reviewed local Git commit/checkpoint from the separate-approval/escalation list, and line 176 states *"The lead records scoped baseline hashes while Git has no initial commit."* First, that leaves local Git commit authority ambiguous. Second, on an untracked tree with no `HEAD`, baseline hashes detect *that* an excluded or shared file changed only after overwrite, providing neither a line-level diff nor a clean rollback path to reject an out-of-scope edit.
- **Proposed Resolution (Smallest Change — TRIZ: Beforehand Cushioning):**
  - Add **"creating an initial or reviewed local Git commit/checkpoint"** explicitly to the separate-approval/escalation rules in **lines 173 and 176**, and state that worker agents never run mutating Git commands.
  - While Git has no owner-approved checkpoint commit, upgrade line 176's *"scoped baseline hashes"* to a **pre-card baseline snapshot copy (stored outside the checkout or in an ignored temp path) plus hash manifest** before dispatching any writer card, enabling exact diffs and deterministic restoration of rejected or out-of-scope edits until a reviewed local Git checkpoint is separately approved.
- **Secondary Liabilities:** Requires minor lead-side snapshot capture/cleanup per writer dispatch until a local Git checkpoint is approved, and introduces an explicit owner approval pause whenever a reviewed local checkpoint commit is requested.

---

#### 4. Long-lived retained generated app (`$VF_ACCEPTANCE`) mutated across cards cannot rule out MVP pass by undocumented fixture edits
- **Severity:** Major
- **Classification:** Blocking
- **Affected Scope:** `v_cli_flutter.md` — lines 121, 205, 214, Cards **P5.1a** (line 227), line 230, **P3.5** (line 258), **P5.1b** (line 259), **P5.6a** (line 261), **P3.4** (line 262), **P6.5a** (line 267), **P7.1a** (line 268), Mandatory final evidence matrix (lines 276–281).
- **Primary Source Citations:** `docs/decisions/mvp-roadmap.md` lines 3, 50–54; `rfcs/0006-environment-isolation.md` lines 20–22, 46–55; `AGENTS.md` line 22.
- **Evidence Distinction:**
  - *Pre-implementation evidence (already established):* **P5.1a** (line 227) creates `vf_acceptance --minimal`; **P3.5** (line 258) injects `lib/inspection_probe.dart`; **P5.1b** (line 259) extends the overlay without requiring clean regeneration from full `vf create`; **P3.4** (line 262) directly edits **generated `lib/main.dart`** inside the retained app; and **P5.6a**/**P7.1a** verify that same retained directory. Meanwhile, **P5.1a**/**P5.1b** never specify declaring `vf_devtools` in generated consumer `dev_dependencies`, even though **P3.5**/**P6.5a** expect consumer DevTools discovery.
  - *Future prototype evidence (pending execution):* Actual `vf create` / `vf generate` output, dependency resolution, and cross-platform builds.
- **False Compromise:** **Incremental in-place reuse of one early generated directory** (to save setup time from P5.1a through P7.1a) versus **provable assurance that pristine `vf create` + `vf generate` output works without undocumented fixture patches**. Carrying forward a P5.1a `--minimal` directory that is manually or script-patched across five cards can mask broken CLI templates, missing `dev_dependencies`, or broken native flavor/scheme/Web configs.
- **Proposed Resolution (Smallest Change — TRIZ: Cheap Dispensables + Extraction / Taking Out):**
  - **Cheap Dispensables:** Require **P5.1b** and **P7.1a** to regenerate `$VF_ACCEPTANCE` **from scratch** in a clean outside-workspace directory using the installed standalone `vf create` (full default) + `vf generate` before running final environment, build, inspection, and platform checks.
  - **Extraction / Taking Out:** Constrain `prepare_consumer.dart` to a version-controlled, machine-checked allowlist: (a) local sibling dependency staging only (validated against original version constraints, adding no extra packages absent from `vf create` output); and (b) strictly additive test-harness files (`lib/acceptance_flow.dart`, `test/acceptance_flow_test.dart`, `integration_test/acceptance_flow_test.dart`, invoked via a separate entry point such as `lib/acceptance_main.dart` or an audited single-line hook), **explicitly forbidding edits** to generated `vf.yaml`, `config/.env.*`, `android/`, `ios/`, `.vscode/`, `.run/`, `Makefile`, `lib/framework/vf.dart`, and pristine `lib/main.dart`.
  - Require **P7.1a** (`verify_artifact.dart` / `docs/testing/mvp-verification.md`) to record both (i) a pristine `vf create` + `vf generate` analyze/test sanity check and (ii) the exact automated diff and SHA-256 checksums between pristine `vf create` output and the prepared fixture for independent Antigravity verification.
- **Secondary Liabilities:** Adds one clean regeneration + `pub get` cycle at P5.1b and P7.1a and requires ~50–100 lines of allowlist/diff verification in `prepare_consumer.dart` and `verify_artifact.dart`; disallows ad-hoc fixture quick-fixes (forcing every template defect back into `vf_cli`).

---

### Implementation Verification

#### 5. Concurrent multi-reader contention on Web DWDS is unprobed in P3.5
- **Severity:** Major
- **Classification:** Implementation verification
- **Affected Scope:** `v_cli_flutter.md` — Alternatives Considered (line 162), Card **P3.5** (line 258), Card **P7.1a** (line 268), Mandatory final evidence matrix (line 281).
- **Primary Source Citations:** `reviews/execution-and-source-checks.md` line 23 (*"They leave the authorized Playwright-page attachment, Web log capture, concurrent reader behavior and hot-reload/reconnect path unverified"*); `rfcs/0002-diagnostics-and-host-inspection.md` lines 15, 21.
- **Evidence Distinction:**
  - *Pre-implementation evidence:* `execution-and-source-checks.md#L23` explicitly marks **concurrent reader behavior** on Web DWDS as unverified, while P7.1a requires simultaneous agreement across host JSONL capture (`vf run`), CLI (`vf inspect`), `vf_devtools`, and `vf mcp serve` on the same session.
  - *Future prototype evidence:* Live multi-client connection test against one Flutter 3.50.0 Web DWDS session.
- **False Compromise:** Avoiding a host-side reader broker before proof (line 162) while probing only a **single** reader in P3.5 (line 258) defers discovery of DWDS single-client contention until P7.1a, after P6.1a–P6.5a have already been built around direct per-client transport.
- **Proposed Resolution (Smallest Change — TRIZ: Preliminary Action):**
  - Add a **two-concurrent-reader check** (e.g., streaming event reader + concurrent snapshot reader, plus DevTools attach) to **P3.5** (line 258) on Web and native. If DWDS rejects concurrent clients, P3.5 immediately yields the concrete prototype evidence required by line 162 to justify a host-owned local reader multiplexer before Phase 6 begins.
- **Secondary Liabilities:** Slightly expands P3.5's probe script; if DWDS proves single-client, introducing a local host multiplexer adds local IPC/authorization/lifecycle logic in `vf_cli` (requiring an RFC 0002 update).

---

#### 6. `vf_devtools` root Flutter web app couples extension-builder dependencies into consumer `dev_dependencies`
- **Severity:** Major
- **Classification:** Implementation verification
- **Affected Scope:** `v_cli_flutter.md` — Package table (line 76), Cards **P3.5** (line 258), **P5.1b** (line 259), **P6.5a** (line 267).
- **Primary Source Citations:** `reviews/execution-and-source-checks.md` line 29 (*"Keep an asset-only `vf_devtools` carrier as a candidate under the existing package boundaries"*); `rfcs/0002-diagnostics-and-host-inspection.md` line 16; `ARCHITECTURE.md` line 34.
- **Evidence Distinction:**
  - *Pre-implementation evidence:* `devtools_shared` 13.1.0 discovers extensions from the consumer's `package_config.json` via `extension_discovery` (`execution-and-source-checks.md#L29`). Putting `lib/{main.dart,src/inspection_view.dart}` and `web/index.html` directly at the root of `packages/vf_devtools/` (line 267) requires Flutter + `devtools_extensions` in `vf_devtools/pubspec.yaml`'s `dependencies:`, dragging the DevTools UI SDK dependency closure into every consumer's Pub solve. In addition, **P5.1b** (line 259) does not specify whether `vf create` adds `vf_devtools` to consumer `dev_dependencies`.
  - *Future prototype evidence:* Consumer discovery proof via `devtools_shared` / `extension_discovery` on an outside-workspace consumer in P3.5.
- **Proposed Resolution (Smallest Change — TRIZ: Segmentation / Extraction):**
  - In **P3.5** (line 258) and **P6.5a** (line 267), test keeping `packages/vf_devtools/` as a **zero-runtime-dependency asset carrier** (`extension/devtools/config.yaml` + built `extension/devtools/build/`) while extracting the un-published Flutter web builder source into an internal `publish_to: none` subproject (e.g., `tool/vf_devtools_app/` or `packages/vf_devtools/extension_src/`), keeping all 18 package boundaries intact.
  - Record explicitly in **P5.1b** (line 259) whether `vf create` includes `vf_devtools` in generated `dev_dependencies` so consumer discovery does not depend on fixture-only edits.
- **Secondary Liabilities:** Adds one internal `publish_to: none` build directory that `tool/workspace_check.dart` (P1.4a) must explicitly permit (rather than flagging as a stray nested manifest/lockfile) and that must be excluded from published package contents (`.pubignore`).

---

#### 7. Local Web cookie-isolation test hosts need distinct loopback hostnames rather than `127.0.0.1:<port>`
- **Severity:** Nit
- **Classification:** Implementation verification
- **Affected Scope:** `v_cli_flutter.md` — Alternatives Considered (line 166), Cards **P3.5** (line 258), **P5.6a** (line 261), Mandatory final evidence matrix — Web (line 279).
- **Primary Source Citations:** `reviews/execution-and-source-checks.md` line 27 (RFC 6265 §8.5 port-sharing of cookies).
- **Evidence Distinction:**
  - *Pre-implementation evidence:* RFC 6265 §8.5 specifies that cookies are shared across ports on the same host (`127.0.0.1:<portA>` and `127.0.0.1:<portB>` share cookies), while line 279 specifies separate origins and host-scoped cookie verification without identifying a zero-host-mutation loopback hostname scheme.
  - *Future prototype evidence:* Verifying distinct RFC 6761 loopback subdomains (e.g., `dev.localhost`, `staging.localhost`, `prod.localhost` with host-only cookies) inside Playwright's Chromium automation profile without editing `/etc/hosts`.
- **Proposed Resolution (Smallest Change — TRIZ: Preliminary Action):**
  - Clarify in **line 279** that multi-environment Web cookie isolation in one Playwright profile must use distinct loopback hostnames (e.g., `dev.localhost`, `staging.localhost`, `prod.localhost` with host-only cookies, requiring no `/etc/hosts` changes) rather than distinct ports on `127.0.0.1`.
- **Secondary Liabilities:** Requires the local fixture HTTP server and Web serving setup to validate CORS/host headers for `*.localhost` origins.

---

### Non-Blocking

#### 8. Minor verdict ambiguity between unsigned iOS release artifact checks and runtime release blocking
- **Severity:** Nit
- **Classification:** Non-blocking
- **Affected Scope:** `v_cli_flutter.md` — Mandatory final evidence matrix: iOS (line 278) vs. Inspection and logs (line 281).
- **Primary Source Citations:** `reviews/execution-and-source-checks.md` line 25 (pinned Flutter 3.50.0 `build_ios.dart#L988-L1006`); `docs/decisions/mvp-roadmap.md` lines 24, 54.
- **Evidence Distinction:**
  - *Pre-implementation evidence:* Pinned Flutter 3.50.0 `build_ios.dart#L988-L1006` rejects `--release` for iOS Simulator and warns that unsigned device release builds must be signed before deploying. Line 281 handles this cleanly (*"Check transport-level absence of release inspection wherever the release artifact can run, plus registration exclusion in the built artifact"*), whereas line 278 says *"If a required runtime release check cannot run under the authorization and available devices, record it as blocked."*
  - *Future prototype evidence:* Whether a signed physical iOS device is authorized at P7.1a.
- **Proposed Resolution (Smallest Change):**
  - Align one sentence in **line 278** with **line 281** to state explicitly whether, when no signed iOS device is authorized, verified unsigned release build + `CFBundleIdentifier` + artifact-level debug-endpoint exclusion closes the iOS release requirement (with on-device runtime release noted as not applicable without signing) or leaves P7.1a `BLOCKED`.
- **Secondary Liabilities:** None; removes a P7.1a verdict ambiguity.

---

### Post-MVP

#### 9. Phase-gate prerequisite cycle in Post-MVP card `P2.3b-file`
- **Severity:** Nit
- **Classification:** Post-MVP
- **Affected Scope:** `v_cli_flutter.md` — Post-MVP table, Card **P2.3b-file** (line 290).
- **Primary Source Citations:** `PLAN.md` lines 55–66 (Phase 2 / G2 precedes Phase 6).
- **Evidence Distinction:**
  - *Pre-implementation evidence:* Line 290 sets **P2.3b-file** prerequisites to `G1, P2.3b, P6.2a` and states `Feed results to G2.` Because `P6.2a` is a Phase 6 task downstream of `G2`, this creates a formal gate cycle (`G2 -> ... -> P6.2a -> P2.3b-file -> G2`) if full-phase gates are enforced literally.
  - *Future prototype evidence:* None required.
- **Proposed Resolution (Smallest Change — TRIZ: Segmentation):**
  - In **line 290**, either remove `P6.2a` from `P2.3b-file`'s prerequisites (consuming the `P2.1`/`P2.3a` JSONL envelope directly) or replace `Feed results to G2` with feeding the Post-MVP logging/release gate so full `G2` does not depend on Phase 6.
- **Secondary Liabilities:** None.

*(All other Post-MVP scope cuts in lines 283–301: **No false compromise detected**.)*
