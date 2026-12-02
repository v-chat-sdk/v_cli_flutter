# AI development plan / goal

**Current state.** Internal MVP complete, with 78 of 78 scoped cases accepted. VF 1.0 has six approved formal design sections. [Section 6](docs/designs/vf_ecosystem/design_draft.md#section-6-verification-performance-compatibility-and-release-readiness) and its evidence audits completed independent review. Use the [VF 1.0 implementation specification](docs/designs/vf_ecosystem/implementation-plan.md) for the proposed next phase. The [acceptance policy](docs/designs/vf_ecosystem/vf-1.0-acceptance.md) and [review synthesis](docs/designs/vf_ecosystem/reviews/concepts/synthesis.md) guide the design. Product implementation starts after independent review, design and task plan approval, and explicit authorization. [Status and evidence](STATUS.md)

## Goal

Deliver an independent Flutter framework for new applications. Take inspiration from GetX's simplicity while designing VF's own APIs for explicit ownership, reliability and debugging. Provide full, minimal and custom installations, public extension contracts, community adapters, replaceable engines, built-in diagnostics and logs, a standalone CLI and local read-only MCP. Reuse mature engines and own their integration contracts. GetX migration and backward compatibility are outside the implementation scope under [D21](DECISIONS.md#product-scope-decisions-after-phase-0).

## MVP delivery and phase gates

The first internal milestone verified a real `vf create` application on the iOS simulator and Web. [D30](DECISIONS.md#product-scope-decisions-after-phase-0) deferred Android and IDE verification and the public MVP launch. The [MVP execution specification](docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan) records the historical task ownership and commands. The [MVP delivery plan](docs/decisions/mvp-roadmap.md) summarizes the evidence. The [VF 1.0 roadmap](ROADMAP.md#post-mvp) defines the remaining product work and acceptance targets.

The historical phases below retain the original backlog and G1–G8 evidence requirements as input to VF 1.0 planning. Use the [MVP task log](STATUS.md#mvp-task-log) for actual completion and the formal design for new work. The approved implementation specification will assign new task ownership, dependencies and exact verification commands.

## VF 1.0 design priorities

| Priority | Workstreams |
|---|---|
| P0 | Runtime and lifecycle, session reset and account isolation, navigation and controller ownership, networking and data services, connected CLI generation, and GetX-derived regression coverage |
| P1 | Community adapter tooling and [comprehensive logging, diagnostics, DevTools and read-only MCP](docs/observability/README.md#vf-10-inspection-boundary) |
| Mandatory release evidence | Six Flutter targets, three standalone CLI hosts, closure of the deferred Android and IDE checks, documentation and AI skills, and reproducible benchmarks |
| Deferred | GetX migration and compatibility, experimental-version upgrades and migrations |

Use the [reviewed acceptance policy](docs/designs/vf_ecosystem/vf-1.0-acceptance.md) and the [32-finding tracker](docs/research/getx-issue-coverage.json) to assign verification tasks. Each in-scope finding needs an owner, task, assertion and execution evidence. Each P0 finding must pass. Each P1 finding must pass or have an explicit release decision. Workstream priorities do not change individual finding classifications.

## Orchestration rules

Use [STATUS.md](STATUS.md) and [AGENTS.md](AGENTS.md) with the execution specification for the authorized phase. After VF 1.0 implementation authorization, the lead reads the saved `CodexImplement` Paseo profile and dispatches only ready tasks. The lead owns shared contracts, manifests and integration. Parallel code writers use exclusive task-owned local copies. Use Git worktrees only at the owner's explicit request. Recommend a reviewed local Git checkpoint before parallel work, with separate owner approval before committing. Review worker diffs and evidence before integration. Keep dependent gates blocked until verified.

### Agent roles

| Role | Ownership |
|---|---|
| Lead / architect | Architecture, contracts, task DAG, decisions, integration gates |
| Runtime | DI, scopes, resources, lifecycle, module/plugin orchestration |
| State + Flutter | Signals integration, controller/widget binding, Flutter lifecycle |
| Routing | GoRouter, guards, route scopes, shell/navigation/web tests |
| Services | HTTP, cache, storage, i18n; split into independent owners when possible |
| Diagnostics | Events, logger, snapshots, privacy, shared inspection protocol |
| Tooling | Dart CLI, workspace tools, templates, project mutations, flavors |
| AI tooling | MCP host, DevTools, session transport and AI skills |
| Quality / security | Integration, negative tests, dependency graph, leak/privacy checks, benchmarks |
| Documentation / community | Guides, examples, extension SDK docs, governance, release readiness |

## Phase 0 — Readiness and research (no implementation)

- P0.1: Inventory actual machine tools and SDKs; verify latest supported Flutter stable, minimum SDK candidate, Dart/Flutter package workspace support and target platforms. Do not choose SDK based on stale model memory.
- P0.2: Check package names on pub.dev and publisher ownership; record engine versions, maintenance, SPDX/license obligations, platform constraints, transitive dependencies and official source URLs. Do not claim names are reserved.
- P0.3: Review the DAG and identify cycles/exclusion hazards. Write contract and lifecycle design RFCs; specify error taxonomy, cancellation, plugin ordering and redaction. Resolve minimum composition and host/runtime boundary.
- P0.4: Design small integration spikes for Signals/GoRouter/Dio/scope disposal and host inspection. Define reproducible test cases and SDK/device requirements. No code yet.
- P0.5: Create the execution backlog with prerequisites, file ownership and acceptance criteria. List risks and unanswered decisions. Update STATUS.md with evidence.

Gate G0: documented version candidates, license/name findings, dependency graph, proposed contracts/spikes and prioritized next tasks reviewed by the owner. No implementation until authorized. No fabricated evidence.

## Phase 1 — Workspace and CLI foundation

Prerequisite: G0 and implementation approval.

- P1.1a and P1.1b passed during the internal MVP. P1.1a established the Dart-only bootstrap. P1.1b enrolled the remaining 17 package skeletons, verified the mixed Dart/Flutter workspace and independently resolved and checked the pure-Dart CLI package. P1.2 handled executable activation. [MVP task log](STATUS.md#mvp-task-log)
- P1.2 (tooling): implement `vf_cli` as a pure Dart executable using args/CommandRunner, dependency-injected command context and process/filesystem interfaces, version/help, consistent human/JSON output, exit codes, noninteractive behavior, cross-platform process and path handling.
- P1.3 (tooling): `vf doctor` checks Dart/Flutter executable versions, project root, SDK compatibility and tools for requested platforms. Add fixtures and fake process runner. No automatic global changes.
- P1.4a verifies local graph rules and makes the MVP foundation available. P1.4b adds hosted compatibility evidence for the full gate when separately authorized and available.

Gate G1: CLI help/version/doctor are real and tested; workspace resolves and analyzes; host CLI works without Flutter package dependency; packages have valid skeletons; report real command output. Do not implement final generators before contracts stabilize.

## Phase 2 — Runtime and observability foundation

Full-phase prerequisite: G1. For the MVP, begin once the workspace and focused foundation checks pass. Freeze the initial interfaces before parallel package implementation.

- P2.1 (lead): vf_contracts: portable public ports, DTOs, capability IDs, error/cancellation semantics, schema compatibility; no engine types.
- P2.2 (runtime): vf_core: explicit scope tree, registrations, module/plugin dependency graph, startup failure rollback, resource ownership, async readiness and shutdown; no global mutable test coupling.
- P2.3a/P2.3b (parallel after P2.1): bounded redacted diagnostics, correlation, snapshots and no-op instrumentation in vf_diagnostics, with structured console, bounded memory and injectable sinks in vf_logger. Default persistent development JSONL is host-owned in P6.2a on all MVP targets. A standalone native file sink is Post-MVP.
- P2.4 (runtime/config): vf_config typed configuration with validation, precedence and redacted effective values. Runtime accepts typed values; CLI owns host parsing/generation.
- P2.5 (Flutter): vf_flutter integrates app bootstrap, widget/route ownership hooks, app lifecycle and Flutter error handling without feature engines.
- P2.6 (quality): vf_testing first isolated-runtime and contract harnesses; plugin/scope/lifecycle/diagnostics negative tests.

Gate G2: pure Dart runtime tests, independent sibling scopes, async resolution/disposal races, reverse cleanup/rollback, no-op and redaction tests, minimum Flutter counter with native state/navigation if required, no optional engines in minimal consumer.

## Phase 3 — Prove core engine cooperation

Full-phase prerequisite: G2. For the MVP, start after the required foundation contracts and lifecycle checks pass.

- P3.1 (state): minimal Signals-backed controller, observable/computed/effect ownership and narrow rebuild widget; verify equality/batching/disposal against current engine.
- P3.2 (router): GoRouter route-instance scope prototype; async auth guards, push/replace/pop, nested navigators, web URL and restoration edge cases. Distinguish visibility and disposal.
- P3.3 (services): minimal Dio adapter with scoped cancellation and stale-result protection; error mapping and single-flight refresh prototype.
- P3.4 (lead/quality): exercise the small integration app on Android, iOS and Web early. Verify same-route instances, platform Back and gestures, Web refresh and history, and retained resources after teardown. Add nested tabs and login/logout with in-flight requests during deeper integration. Report tool and platform limitations with observed results.
- P3.5 (AI tooling + Flutter): start with the provisional contract and the early generated debug fixture through P5.4a. First prove native VM Service and the Web DWDS path. Match the running instance, authorized bounded snapshot and sequenced event in host JSONL. On Web, also match the actual Playwright-observed page. Include an attachment negative control and distinguish DevTools discovery, host MCP handshake and release endpoint absence. [Task graph](docs/decisions/phase-1-3-task-graph.md#phase-3--engine-cooperation-and-first-inspection-proof)

Gate G3: integration tests pass on claimed targets; document unsupported paths; verify no orphaned owned resources and no stale state updates; public contracts reviewed before growing APIs. If a chosen engine cannot meet a contract, make an evidence-based RFC rather than silently changing the architecture.

## Phase 4 — Complete official runtime modules and composition

Full-phase prerequisite: G3. The MVP can implement the basic feature and composition slices alongside the core engine proof. Parallel work is allowed on distinct packages with stable contracts.

- P4.1: vf_state complete API, collections, computed/batch/effects, async state and inspection.
- P4.2: vf_router typed routes (optional generation), overlays, shell tabs, redirect/middleware, observer integration and restoration.
- P4.3: vf_http typed errors, multiple named clients, interceptors, retries, token refresh, upload/download progress, cancellation; HTTP cache bridge without required feature coupling.
- P4.4: vf_cache memory and optional persistence via port, TTL, invalidation, metrics, test clock.
- P4.5: vf_storage preferences/secure storage adapters, serializers, capability checks, privacy and teardown; no secret inspection.
- P4.6: vf_i18n runtime keys and optional typed Slang workflow, pluralization, fallback, RTL and module resources.
- P4.7: v_cli_flutter full composition, curated exports, unified bootstrap, replace/disable policies; test custom composition and full installation outside workspace.
- P4.8: vf_plugin_sdk public plugin/adapter lifecycle and conformance docs, hooks/middleware, registered inspectors; official modules use the same APIs.

Gate G4: all official modules meet package README acceptance; full/minimum/custom modes compile; remove each optional engine and confirm absence in independent dependency trees; verify external adapters without internal imports; collision and override tests pass.

## Phase 5 — Production CLI and extension workflows

Full-phase prerequisite: G4 contracts. The MVP CLI command scaffold and safety fixtures can start earlier. Template integration uses the working MVP composition once it is available.

- P5.1a / P5.1b: use the selected installed Flutter executable for the early outside-workspace scaffold, then integrate portable bootstrap and full, minimal and custom composition. Keep generated writes deterministic. Verify the unmodified generator output separately from the disclosed acceptance overlay; use explicit test-only package sources for unpublished VF packages. Additional template engines, generators and package automation belong to later tasks.
- P5.2: feature/page/controller/service/repository/model/route/test/localization generators, source formatting, safe connected registration and protection of developer edits. Dry-run and conflict detection first. Evaluate targeted page rename and deletion as a separate current-project workflow.
- P5.3: generate isolated development/staging/production environments using Android flavors, iOS schemes/build configurations and distinct Web origins. Include `vf.yaml`, public `.env` files, typed validation and matching VS Code, IntelliJ and Makefile entries in the MVP. Add icons, remote configuration, custom environment generation commands and desktop equivalents later. Keep secrets out of client configuration. [Environment isolation](rfcs/0006-environment-isolation.md)
- P5.4: `vf run/build/test/doctor` lifecycle and documented platform capabilities. The [pre-release policy](ROADMAP.md#pre-release-development-policy) defers `vf upgrade` and cross-version migration.
- P5.5: plugin and template authoring, manifest validation, pub.dev/local/git dependency metadata, static registration, dependency checks, add/remove/replace/restore, transaction rollback, no downloaded executable hooks by default.
- P5.6: CLI integration tests against disposable temporary projects; deterministic generation snapshots; platform-specific shell quoting; interrupted operation recovery; test dependency conflicts, dirty projects and edited generated files.

Gate G5: real generated projects analyze, test and build on supported targets, including required MVP debug and release evidence on Android, iOS and Web. Verify environment isolation and generated CLI, IDE and Makefile selection. Full and custom templates install correctly. Failures roll back CLI-owned changes, exclusion errors are actionable, and the extension scaffold passes conformance tests.

## Phase 6 — Live inspection, DevTools, MCP and AI tooling

Prerequisite: stable diagnostic schema and a host/runtime prototype for the capability under test. Begin transport in P3.5 and deliver the basic CLI, DevTools and MCP inspection slice for the MVP.

- P6.1: host session discovery, device/session selection and local protected transport. Connect via VM Service/service extensions or verified platform adapter. Define hot reload/restart, disconnect and stale session behavior. Unsupported platforms must report capability errors.
- P6.2a: persist authorized structured development events to host JSONL on Android, iOS and Web. Record app, environment, running instance and diagnostic session. Report collector disconnection and interruption, detect observable gaps, and verify rotation, retention, permissions and redaction. Broader log views, reports and standalone native persistence follow the MVP.
- P6.3: `vf inspect/logs/trace/snapshot/report/diagnose` human and JSON outputs, pagination and filters. One common diagnostic contract, no duplicate engine introspection logic.
- P6.4: vf_mcp host server; choose SDK via prototype (dart_mcp/mcp_dart candidates); STDIO and read-only namespaced tools, bounded outputs, timeouts, session authorization, redaction, no eval/mutation/arbitrary command execution. Integrate alongside official Dart/Flutter MCP.
- P6.5: vf_devtools extension UI for scopes, controllers, reactive state, requests, errors, traces and performance. Verify extension packaging/discovery from consumer installs. No fake live data except labeled demo fixtures.
- P6.6: package skills, `AGENTS.md` generation, `llms.txt`, supported AI client setup; do not overwrite user AI config or install skills without permission.

Gate G6: live Android, iOS and Web debug sessions yield consistent CLI, MCP and DevTools state. Redaction and permission tests pass. Each release build omits the debug endpoint. Verify attachment and reconnection separately on each target and keep outputs bounded and testable.

## Phase 7 — Real apps, compatibility, regression and performance

Full-phase prerequisite: G4. Full CLI and MCP verification depends on G5/G6. The first generated-app test grows alongside the MVP and runs once its basic CLI and inspection paths are ready.

- P7.1: examples counter, ecommerce, chat, playground, minimal, custom adapters and external-style plugin; realistic fixtures only, no real credentials. Use chat for high-frequency updates, multi-device-like state simulation and scope ownership.
- P7.2: reproduce defects relevant to VF's contracts and chosen engines. For upstream cases, record the issue URL, tested version, expected behavior and corresponding VF regression test. The [GetX and Get CLI audit](docs/research/getx-community-analysis.md) is a required input to the completion design. Map each in-scope [tracked behavior](docs/research/getx-issue-coverage.json) to the reviewed task graph and the [regression index](regression_tests/getx/README.md). Verify all P0 cases and resolve all P1 cases by evidence or documented release decision. Keep sampling and deduplicate behavioral requirements.
- P7.3: test the supported SDK floor, a newer stable lane, all six app targets, and the macOS, Windows and Linux standalone CLI hosts. Keep local Flutter 3.50.0 and Dart 3.14.0 fixed. Independently resolve consumers outside the workspace. Use the [VF 1.0 acceptance policy](docs/designs/vf_ecosystem/vf-1.0-acceptance.md) for evidence depth and record unavailable required runners as blocked.
- P7.4: benchmark equivalent workloads vs GetX, Riverpod, Bloc/Provider where fair; controlled build mode/device/warmup/repeats; publish raw data, not invented superiority.
- P7.5: external reference integrations: storage adapter, state-management bridge, inspector; verify registration/lifecycle/exclusion/conformance without modifying core.

Gate G7: evidence-backed compatibility matrix, regression pass, example builds, real performance baseline, external plugin integration, security and leak review. Document any unavailable platforms as not verified.

## Phase 8 — Release readiness and community launch

- P8.1: API audit and stability RFC. Document installation, architecture, extension development, observability, permissions, contribution and the VF upgrade policy.
- P8.2: prepare synchronized package versions, changelogs, dependency/license notices, pub.dev dry-run and package quality checks; dependency-order release plan, publisher permissions, CI security and release credentials handling.
- P8.3: GitHub organization, issue/PR/RFC templates, maintainer roles, private security reporting process, curated catalog policy; confirm license owner and publication approval.
- P8.4: final independent quality/security review, release candidate feedback, bug fixes and stable release decision.

Gate G8: owner approval, actual quality/security evidence and documented limitations; no publish without explicit approval. No promise of a release date. Stability is a verified outcome, not a version number.

## Cross-cutting verification

For every phase: format; analyze; unit tests; relevant integration tests; forbidden-dependency checks; validate generated output; update STATUS.md and README. Track targeted coverage (aim >=90% overall and >=95% for core ownership contracts after establishing baselines), but behavior/race/negative tests are mandatory regardless of coverage. See docs/testing/README.md.
