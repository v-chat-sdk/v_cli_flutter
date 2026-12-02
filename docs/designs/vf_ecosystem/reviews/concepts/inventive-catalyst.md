# Inventive catalyst concepts review — VF 1.0

**Mode:** BRAINSTORM. **Altitude:** concepts. **Lens:** inventive_catalyst.

**Review status:** Complete. Every common input and every source named in this lens row was read. No required input was missing.

## Session disclosure

This session received no prior transcript, reviewer output, or memory. None was searched. A directory listing showed other lane filenames beside this report. Their contents were not read.

## Inputs read

**Instructions and standards**

- `AGENTS.md` (repository)
- `$HOME/.codex/AGENTS.md` (global working rules, applicable constraints only)
- Installed persona `inventive_catalyst.md`
- `feature-spec-standard.md`, `heilmeier-standard.md`, `zoom-out-standard.md`, `re-implementation-standard.md`, `implementation-readiness-standard.md`
- `docs/designs/vf_ecosystem/reviews/concepts/review_input.md`

**Common product inputs**

- `docs/designs/vf_ecosystem/concepts_brief.md`
- `docs/designs/vf_ecosystem/vf-1.0-acceptance.md`
- `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `ROADMAP.md`, `STATUS.md`
- `docs/testing/mvp-verification.md` section Internal closeout
- `docs/designs/v_cli_flutter/v_cli_flutter.md` section Post-MVP work and release gates
- `docs/research/getx-community-analysis.md`, `docs/research/getx-feature-comparison.md`, `docs/research/getx-cli-analysis.md`, `docs/research/getx-issue-coverage.json`, `regression_tests/getx/README.md`
- `docs/designs/vf_ecosystem/generation-tools.md`

**Lens anchors and seams cited from the checkout**

- `rfcs/0001-runtime-contracts-and-ownership.md`
- `rfcs/0002-diagnostics-and-host-inspection.md`
- `packages/vf_cli/lib/src/project/generated_file_transaction.dart` and part `planned_file_write.dart`
- `packages/vf_cli/lib/src/project/feature_scaffold.dart` (current caller of that transaction)
- `packages/vf_router/lib/src/route_instance.dart` and `packages/vf_router/lib/src/navigation_request.dart`
- `packages/vf_core/lib/src/vf_scope.dart` and the snapshot-limit constructor in `packages/vf_core/lib/src/vf_runtime.dart`
- `packages/vf_storage/lib/src/storage_namespace.dart` (session prefix already present)

Task-card PASS rows and current package selections are not treated as 1.0 proof.

## How the standards were applied

The objective is clear: a convenient Flutter framework and CLI with explicit ownership, replaceable engines, one declarative generator plan, and measured acceptance on six targets. Context is sufficient. This review does not grade the brief as an implementation specification or a zero-decision plan.

Heilmeier cost and timeline are absent. They belong in the formal proposal, not in this concepts pass. The feature-spec alternatives rule is only partly met: `concepts_brief.md` records the Commerce choice, and `generation-tools.md` compares renderers, while the session coordinator, the route ledger, and the facade execution context still lack a recorded rejection. Those rejections are required future design evidence under the findings below.

Zoom-out constraints that stay in force: reuse the runtime, transaction, route-instance, and diagnostic seams; do not add a broker, a second route writer, executable community hooks, a distributed synchronizer, or state time travel in order to resolve the contradictions below.

## Invariants, not contradictions

These bounds stay. They are not compromises to remove.

- Cooperative cancellation cannot recall a request that has already reached a server. Late completion is fenced by session identity. `concepts_brief.md` Account switch and session reset; RFC 0001 Lifecycle and concurrency.
- Diagnostic bounds, redaction, read-only runtime MCP, and release-endpoint absence stay. RFC 0002. A larger dump, a reflection inspector, or a diagnostic broker would break privacy or add an unproven process.
- Downloaded Dart, shell hooks, and template hooks stay outside the initial generator contract. `concepts_brief.md` Community generator contracts; ROADMAP Future; D11 direction.
- GetX API cloning, migration, and compatibility stay outside scope. RFC 0003 via DECISIONS D21.
- Local Flutter 3.50.0 and Dart 3.14.0 stay fixed. Six application targets and three desktop CLI hosts stay required. An unavailable runner is BLOCKED, not an architecture change.
- `vf upgrade`, three-way merge, historical templates, and community plugin migrations stay deferred. Current-project file safety stays in scope.

**No false compromise detected** in the diagnostic topology, the hook ban, the engine-reuse choice, or the deferral of upgrade and time travel.

## Findings

### 1. Session convenience versus independent ownership

**Category:** Blocking architectural issue

**Severity:** Blocker

**Dimension:** Contradiction elimination and inventive transforms

**Contradiction:** One convenient account reset and one durable sync path, versus package exclusion, replaceable engines, and session isolation.

**Evidence**

- The completion concept requires `VF.session.reset()` / `switchAccount(...)` to cancel HTTP, refresh, retries, and sync, drop sockets and overlays, dispose descendant scopes, discard the mutation queue, clear private cache and credentials, fence late deliveries, and keep account-independent services. `concepts_brief.md` Account switch and session reset, lines 150–158. Confirmed decision, line 192.
- The same reset is P0 `GX-SESSION-01` (`missing_and_required`). Shared refresh that must not cross reset is P0 `GX-HTTP-02` (`missing_and_required`). A queue failure that must not wedge later work is P0 `GX-SYNC-01` (`missing_and_required`). Logout that starts a dashboard controller is the upstream scenario behind `GX-SESSION-01`.
- Architecture forbids a feature-to-feature dependency that defeats exclusion. Cross-feature work belongs in the composition root or a small port. `ARCHITECTURE.md` Dependency direction and Extension model. RFC 0001 Foundation and composition says the same.
- Authentication and account-scoped sync are optional. `concepts_brief.md` Application facade, line 52. A full-umbrella method that imports HTTP, router, storage, and cache would make the minimal and custom graphs carry those engines, or the method would be missing exactly where a custom adapter replaced one of them.
- Implemented ownership already fences a scope tree: `VfScope.close` cancels descendants, waits for acquired resources, and rejects re-entrant disposal (`vf_scope.dart` `close`, `_fence`, `_finishClose`). Storage can already isolate an optional session (`VfStorageNamespace.forSession`, `toSafeMetadata` omits the raw session id). There is no session generation, no participant registry, and no durable queue in the runtime.
- Implemented route results do not carry that generation. `RouteInstance.attach` records `popResult` from `visualRoute.popped`, and `completeResult` calls `NavigationRequest.finish` (`route_instance.dart` lines 42–65). `NavigationRequest.finish` completes the caller's `Completer` with no owner check (`navigation_request.dart` lines 12–15). `toJson` returns null, so the result is process-local, which matches the concept's deep-link rule and also means a reset cannot reconstruct or revoke it from the URL.
- Retained evidence covers scope cleanup, scoped HTTP cancellation, and top-level route disposal in the internal MVP. It does not cover overlapping account switches, shared refresh, or a durable journal. `STATUS.md` P2.2, P3.1–P3.3, P4.5; closeout is 78 iOS/Web/host cases under D30. Android, IDE, and desktop lanes are platform gaps, not proof of this behavior.
- RFC 0001 still says shared refresh and replay are Post-MVP. The completion brief, acceptance policy, and `GX-HTTP-02` bring same-session refresh into 1.0 and keep a general distributed synchronizer in Future. The formal design has to state that 1.0 refresh is the session-scoped policy, and that the RFC sentence is the internal-MVP deferral rather than a second product rule.

**Implications**

A facade method that calls each engine directly improves the call site and couples the umbrella to every participant. A process-wide queue improves throughput and survives as the wrong account's work. A sweep started after the new session exists loses the race the brief already names: writes submitted before reset can repopulate cleared data. `RouteInstance` will deliver a pop result into whichever completer is still waiting unless finish checks the generation that was current when the navigation started.

**Inventive resolution**

- **Extraction.** Put a session generation and a fence port in the existing core/contracts lifecycle. Invalidate that generation before cleanup, as the brief already requires. Every late result, storage completion, refresh replay, and navigation `finish` compares the generation it captured at start. Mismatch discards the effect and records a bounded diagnostic. `RouteInstance` and `NavigationRequest` stay the delivery seam. They gain a generation check. They do not grow a second result bus.
- **Intermediary.** The composition root registers optional participants (HTTP refresh, sync, router overlays, cache, credential store) against that port. Official modules and community adapters use the same participant contract. The convenient `VF.session` method calls the intermediary for the installed default runtime. A missing optional capability is an explicit empty participant, so exclusion still removes the package.
- **Segmentation.** The durable journal and its scheduler are resources of the session scope, stamped with the generation before the write (`Preliminary action` on the existing namespace helper). Same-session restart reloads that generation. Account switch invalidates it, then disposal drops the queue. A failed job becomes a terminal state on that scheduler (`Blessing in disguise`), so one failure cannot wedge a process-global worker that 1.0 should not have.
- **Beforehand cushioning.** Persist the new generation before deleting the old namespace. A crash between those two steps leaves orphan bytes for a dead generation, which the next open deletes. Cleanup failure stays observable and the old generation stays fenced, which the brief already requires.

**Secondary operational trade-offs**

- Every official and community adapter that performs cancellable work must honor the fence. Conformance gets another required case. A forgotten participant looks like a successful reset until a late write lands.
- Session-scoped queues do not batch across accounts. Cold start loads one generation.
- Callers waiting on `NavigationRequest.result` need a stable cancelled or session-reset completion. A silent null is indistinguishable from a real pop result.
- The intermediary is another hop in the composition root. It is not a runtime service locator and it does not replace constructor injection inside features.

**Ideal final result**

The default facade resets the installed runtime in one call. Core owns the generation. Each installed capability contributes a small participant or an explicit absence. Excluded engines are absent from the resolved graph. Late engine completions cannot publish into the new session. App-owned configuration, logging, and other account-independent services keep running. No feature package imports another feature package to achieve this.

**Recommendation**

Specify the generation, the participant port, and the journal owner in the formal design before any session or sync implementation. Extend `VfScope`, `VfStorageNamespace`, `RouteInstance`, and `NavigationRequest`. Do not add a global sync engine or a facade that imports feature engines.

**Owner decision:** Yes. The product outcome that changes is the public shape of reset on minimal and custom compositions, and whether a replaced router or HTTP adapter can participate without a VF source change.

- Candidate A, recommended: core generation plus composition-root participants. Minimal apps reset scopes and account-independent services. Optional engines participate only when selected. Replaced adapters participate through the same port.
- Candidate B: `VF.session` exists only on the full umbrella and knows the official engines. Custom and minimal apps have no equivalent reset. A community adapter is invisible to logout.

Candidate B is a real product fork. It fails the confirmed exclusion and replacement rules. Record the rejection in the formal design.

**Required future evidence**

- A pure Dart test: overlapping switches, partial init, late storage completion submitted before reset, and a disposer that cannot await its own close (the existing re-entrancy case stays).
- Adapter conformance for a reference participant and for a composition that omits HTTP and the router.
- One controlled refresh: eligible same-session callers share it; a caller or a reset does not cancel the other waiters; replay does not cross the generation. This supersedes the MVP "refresh is Post-MVP" reading for 1.0 only.
- Queue test for `GX-SYNC-01`: one failed job is terminal and visible; later work on the new generation runs; the dead generation does not replay after restart.
- Route test: pop completion after `remove` and after session invalidation does not complete the new session's result.
- Outside-workspace graph check that the participant port does not pull excluded engines back in.
- Platform evidence stays on the acceptance matrix. Android, IDE, and desktop are still open. Do not treat the 78-case closeout as this proof.

### 2. Connected generation convenience versus a file-byte transaction

**Category:** Required VF 1.0 functionality

**Severity:** Major

**Dimension:** Contradiction elimination and inventive transforms

**Contradiction:** One command that wires a living route and dependency registry, versus preservation of developer-owned files, one registration source, and a transaction that only understands whole-file bytes.

**Evidence**

- Confirmed concept: official and community generators emit one declarative plan. The host validates capabilities, file conflicts, and registration conflicts, previews, and applies through the VF transaction. Hooks and downloaded code stay out. `concepts_brief.md` Connected page generation and Community generator contracts, lines 79–110 and 189.
- `generation-tools.md` Recommended design to test: keep rendering separate from the plan and the transaction. Mason's file conflict policy does not cover route or DI registration. Mason's source also has hooks and remote substitutions that must be restricted before any external template is accepted. `go_router_builder` emits GoRouter calls from a Flutter context and leaves `$extra` outside the URL. The evaluation did not run those tools. Package choice is not proof.
- Implemented transaction: `PlannedFileWrite` is a relative path, full content, and `allowOverwrite`. `GeneratedFileTransaction` rejects traversal, symlinks, duplicate targets, and different bytes at an existing path. Rollback restores backups and deletes files that the command created. It has no registration operation. `generated_file_transaction.dart`; `planned_file_write.dart`.
- Implemented generator: `FeatureScaffold.generate` writes a new page and a widget test through that transaction. It does not register a route, a controller, or a dependency. `feature_scaffold.dart` lines 24–81.
- Retained tests, as cited by the tracker, cover dry-run, conflict, and rollback for that file workflow (`GX-CLI-03` is `partially_addressed`). Connected route and DI edits are the missing behavior. `GX-CLI-03` requirement: files, route wiring, and reported status are one validated outcome. `GX-CLI-05` (P0) requires cancel, EOF, and noninteractive completion with no terminal reads. Prompt tooling is a separate layer in `generation-tools.md`.
- CLI research records the failure mode of in-place source edits: a generator that breaks on valid Dart in a route file, and a Stacked file service whose removal is substring-based. `getx-cli-analysis.md` Issues and trade-offs; Independent CLI sample.
- Pre-release policy defers generated-baseline tracking and three-way merge, while current commands still need conflict detection and protection of developer-owned files. `concepts_brief.md` Pre-release development policy, lines 112–118.
- The same section asks for dependency adds and targeted native edits. Those effects are not reversible by the file transaction. `flutter create` remains the platform-shell owner. A failed `pub` resolution or a half-applied native project is residue the current rollback cannot undo.

**Implications**

If connected generation overwrites a hand-maintained routes file, the second page collides with the first formatted edit and the command either refuses the useful case or clobbers the developer. If it parses arbitrary Dart, it reintroduces the syntax-stall class of CLI failures. If Mason hooks or `build_runner` become the composition mechanism, community generators gain convenience and the host loses the validated, hook-free plan. If dependency installation is described as part of the same rollback, the CLI will promise an atomicity the filesystem and Pub cannot keep.

**Inventive resolution**

- **Intermediary.** Generators, including a local declarative package, emit a plan of structured operations. The host is the only writer. Rendering stays a pure function that fills the plan. The existing transaction applies the file subset.
- **Segmentation.** Keep one authoritative route and DI ledger that the CLI regenerates from the accepted plan. Developer routes, guards, and custom registrations live in a companion module the ledger imports and the CLI does not rewrite. That is one registration source with two roles, and it avoids a second writer such as `go_router_builder` for the default path. Parameter helpers are derived from the ledger. Process-local arguments stay process-local, matching `NavigationRequest.toJson`.
- **Extraction.** Prompts, flags, and config files compile into the same creation model. The prompt library never owns validation or writes. Native edits and dependency installation are separate authorized phases after the file transaction commits.
- **Preliminary action.** Validate the combined plan, capability set, path safety, and ledger conflicts before the first write. Dry-run and JSON describe that plan, including operations the file transaction will not roll back.
- **Cheap dispensables.** On failure after commit, roll back CLI-owned file bytes as today. Do not attempt to roll back the Pub cache or a native project with a synthetic merge. Report residue and the command that retries the unfinished phase.

The marked-region parser is the rejected default. It preserves a single hand-edited file and makes every supported Dart syntax part of the generator contract. A later prototype may overturn that rejection with a fixture of valid SDK syntax beside the ledger. It should not become a second authoritative registry.

**Secondary operational trade-offs**

- The plan vocabulary and the ledger format become public contracts. Community authors target operations, not the app's private files.
- Developers who expected to type routes into the generated list put custom routes in the companion instead. A hand-edited ledger is a conflict, not a merge.
- Two-phase apply means a failed dependency step can leave a compilable gap: files exist, packages do not. The status output has to say that plainly.
- Native review adds a confirmation the page command does not need for ordinary Dart files.
- Regenerating the ledger rewrites comments inside the ledger. Comments belong in the companion.

**Ideal final result**

`vf generate page products` plans the page, controller, tests, typed route, and root registration. It checks the selected composition. It previews one ledger diff and new files. It applies them in the existing transaction. The app navigates to a new route instance with its own scope. A community generator contributes operations to the same plan and never receives a filesystem, a shell, or a hook. Official and community output differ by operations, not by write path.

**Recommendation**

Extend the transaction with a plan model. Keep `GeneratedFileTransaction` as the byte layer. Ship the modular ledger and one independent template through that path before any distributed generator. Compare Mason's restricted in-memory target with direct Mustache against the same fixtures, as `generation-tools.md` already asks, and record the rejection. Leave `build_runner` off the default path unless a later owner decision accepts a mandatory build step.

**Owner decision:** Yes, on two outcomes.

1. Ledger regeneration plus a developer companion, versus in-place edits of one hand-written registry. This changes where application authors are allowed to write custom routes. Recommended: ledger plus companion.
2. Whether dependency installation and native edits are inside the rollback promise. Recommended: they are later authorized phases with an explicit residue report. Putting them inside the file rollback changes the CLI's failure promise into something the current transaction cannot honor.

**Required future evidence**

- Prototype, when implementation is authorized: two live instances of one generated route, URL arguments versus process-local arguments, a registry collision, a preserved companion file, a failed write with rollback, and a retry that does not duplicate the registration. `generation-tools.md` already lists this set.
- `GX-CLI-03` assertion on an existing feature, including nearby Dart syntax the declared SDK accepts.
- `GX-CLI-05` on cancel, EOF, and closed stdin, with JSON and no writes before confirmation. Wizard library choice (`mason_logger` 0.3.6 versus an injected prompt) waits on that host evidence, including Windows. `interact` 2.2.0 is already incompatible with Dart 3.14.0.
- A failed-phase fixture that shows committed files, an incomplete Pub step, and a residue report, plus a separate native-edit preview that does not write without the extra confirmation.
- Dependency solve of the chosen renderer on the fixed SDK, in the standalone CLI graph and in a custom app graph. Source inspection is the evidence available now.
- `local_auth` as the early external generator, with per-target capability errors, after the local plan path works.

### 3. Context-free facade versus scope identity

**Category:** Required VF 1.0 functionality

**Severity:** Major

**Dimension:** Contradiction elimination and inventive transforms

**Contradiction:** GetX-style context-free calls, versus multiple runtimes, nested navigators, and test isolation.

**Evidence**

- Confirmed: one explicitly installed default runtime per execution context. Root convenience resolves root capabilities. Feature, session, route, and widget work uses constructor injection or an explicit owner. Nested navigation and presentation take an explicit handle. Reactive primitives do not require the default runtime. `concepts_brief.md` Application facade, lines 36–54 and 191.
- The same rule is already architectural. RFC 0001 Foundation: the default resolves only at the app root unless passed a scope, and resolution never follows the last opened route. `AGENTS.md` working agreement items 5 and 6. `GX-DI-01` and `GX-UI-01` / `GX-UI-02` are the regression expression (P1): root-only convenience, sibling bindings, and separate overlay and page dismissal.
- Community evidence for the boundary: developers ask when a global lookup is appropriate, and a controller that calls a global snackbar is hard to test. `getx-community-analysis.md` finding 3.
- The brief leaves "execution context" unnamed and leaves facade member placement as a design choice. Lines 38 and 50. No `VF` facade type exists in the runtime sources read for this lens. `VfRuntime.start` creates an explicit runtime. That is the seam to wrap.

**Implications**

The split itself is balanced. **No false compromise detected** in "root facade, explicit children." The false compromise appears only if the unnamed execution context becomes a Zone or the current navigator. That would make `VF.find` and `VF.router` follow hidden ambient state, which is the GetX behavior this project already refused.

**Inventive resolution**

- **Segmentation.** The default is one explicit slot installed by bootstrap for that runtime. A second runtime is reached only by handle. Tests install, replace, or dispose the slot explicitly, or they call the handle.
- **Inversion.** Nested push, pop, dialog, sheet, and snackbar take the navigator or presentation handle created for that scope. Dismissal names that target. The facade does not search the element tree at call time.
- **Extraction.** Presentation hosts are ports. Controllers depend on the port they were given. The global snackbar is a root host, and tests substitute the port.

**Secondary operational trade-offs**

- Nested call sites name a handle. That is more code than `Get.snackbar` and it is the isolation the community reports asked for.
- An explicit slot is easier to leave installed across tests. Duplicate-default and disposed-default errors have to stay actionable, which the brief already requires.
- Zone-local overrides would make some tests shorter and would make the active runtime depend on the caller's zone. That cost is why this review rejects the Zone as the execution context.

**Ideal final result**

`VF.initialize` installs the default. `VF.find` and root navigation use that slot. A route scope, a second runtime, and a unit test never observe it unless they opt in by handle or by installing their own default. Missing, duplicate, closing, and disposed states fail with the existing typed failure style.

**Recommendation**

Close the open noun in the formal design as one explicit default slot for the installed runtime. Reject Zone inheritance and last-route inference in the alternatives section. Keep method names and export placement free only inside that rule. This is a design closure of a confirmed decision, not a new product fork.

**Owner decision:** Only if Zone-scoped defaults remain under consideration. Adopting them changes test and multi-runtime behavior. The recommended closure does not.

**Required future evidence**

- Parallel runtimes, duplicate install, disposal, root versus child lookup, two instances of one route, context-free root navigation, and two overlays dismissed independently. The brief already lists this set.
- A negative test that a Zone and the most recently opened route do not change root resolution.
- `GX-UI-02` so a controller test can run without a global presentation binding.

### 4. Comprehensive inspection versus bounded diagnostics

**Category:** Required VF 1.0 functionality

**Severity:** Major

**Dimension:** Contradiction elimination and inventive transforms

**Contradiction:** Acceptance asks for comprehensive inspection, DevTools, and read-only MCP on six targets, versus a protocol whose safety depends on bounds, redaction, and partial results.

**Evidence**

- RFC 0002: one versioned JSON protocol, allowlisted payloads, bounds on count, bytes, nesting, page size, queue, and inspector duration. Readers return unavailable or partial results. Sequence gaps and stale cursors differ. No bodies by default. No mutation, eval, shell, raw files, or default remote listener. A broker needs separate evidence. Release endpoints stay absent.
- Implemented scope reads are already non-activating and bounded. `VfScope.snapshotTree` reports `registered`, `initializing`, or `initialized` and sets truncation flags. Default page arguments are 16 scopes and 16 registrations, clamped by the runtime limit. `vf_scope.dart` lines 71–134. `VfRuntime.start` defaults the limit to 0 without a diagnostic writer and 64 with one, and rejects values outside 0–256. `vf_runtime.dart` lines 22–36. `_remember` drops the oldest history row at the limit. `toSafeMetadata` on the storage namespace shows `hasSession` and withholds the session id.
- The concept reuses that policy and says inspection reads metadata without activating lazy dependencies. `concepts_brief.md` Observability and hooks.
- Acceptance uses "comprehensive" for Android, iOS, and Web Commerce, and requires the same inspection tools on desktop smoke. `vf-1.0-acceptance.md` lines 1–8 and 20–23. D29 and RFC 0002 assign default host JSONL persistence to Android, iOS, and Web. Standalone native file persistence is Post-MVP (`P2.3b-file`).
- Retained evidence: iOS and Web dev/staging same-session CLI, DevTools, MCP, and host JSONL parity, bounded redacted reads, gaps, and release-endpoint absence. `docs/testing/mvp-verification.md` Internal closeout; `STATUS.md` P6. Android staging/production inspection and desktop targets are platform gaps. `GX` tracker statuses and task labels are not this proof.

**Implications**

"Comprehensive" can be implemented later as a larger snapshot, private-state reflection, or a broker that joins CLI, DevTools, and MCP. Each of those improves a single-call view and breaks the privacy and lifecycle bounds. Commerce will exceed 16 scopes and 64 history rows. Truncation is the success behavior, not a defect to remove.

**Inventive resolution**

**No false compromise detected.** Keep the RFC 0002 topology.

- **Segmentation.** Comprehensive means the client can walk every allowlisted page. Each page is bounded. Truncation and cursor gaps are explicit. The hard cap of 256 stays a single-read ceiling.
- **Blessing in disguise.** Inspector timeout, writer interruption, and cleanup failure are partial or unavailable results for that provider. Other providers still return. Reset and queue conflicts emit the same kind of bounded event. They do not attach credentials, bodies, or raw session ids.
- **Dynamics is the rejected pattern.** Growing the limit until one Commerce snapshot fits makes the worst session the memory bound and hides truncation bugs.

**Secondary operational trade-offs**

- MCP and DevTools clients must follow cursors. One tool call will not show the whole Commerce tree.
- Host JSONL on desktop is not specified. Desktop 1.0 inspection can still use the debug service extension and the CLI/MCP readers. Claiming host-file parity on desktop would pull Post-MVP native persistence onto the critical path.
- Pagination logic is extra client work. A silent truncation would be worse.

**Ideal final result**

CLI, DevTools, and read-only MCP read the same authorized development session through the paths already proved on iOS and Web. They see scopes, registrations, queue and cache metadata, and session-reset outcomes without resolving a lazy dependency or writing the runtime. Release builds expose none of those endpoints. Desktop and Android close the same contract on their own runners.

**1.0 inspection boundary to record**

| In 1.0 comprehensive inspection | Outside this boundary |
| --- | --- |
| Allowlisted metadata, paginated scope tree, explicit truncation, redaction, correlation, session and instance identity | Private user content, secrets, cookies, auth headers, secure-storage values, raw URLs that carry values, request and response bodies |
| Reads that do not call `resolve` and do not activate lazy factories | Reflection of arbitrary fields, evaluation, mutation, shell, raw file access |
| Local STDIO MCP, debug service extension, discovered DevTools extension | A new broker, a remote listener, release-mode interactive debugging |
| Unavailable or partial when one provider fails | One failed inspector blocking the session |
| Android, iOS, and Web host JSONL as already specified | Standalone native log sink, distributed tracing, leak-graph analysis, state time travel |

**Recommendation**

Write this boundary into the formal design as the meaning of "comprehensive." Reuse `snapshotTree`, the protocol, and the host session. Add Commerce pages for queue, cache, and reset metadata under the same caps. Do not raise the cap to fit the reference app.

**Owner decision:** No. Unbounded or release-mode inspection would change the privacy outcome, and both are already refused.

**Required future evidence**

- A Commerce-sized scope tree whose read sets `scopesTruncated` or `registrationsTruncated` and whose next page continues without resolving a lazy registration.
- Session-reset and queue events that show counts, states, and failure codes, and that fail a fixture if a credential or body appears.
- Same-session parity on each required target, with Android and desktop recorded separately from the retained iOS and Web closeout.
- Release artifacts on those targets with the VF endpoints absent.
- A negative attachment and a stale cursor after restart, as RFC 0002 already requires.

### 5. Current-project page maintenance versus deferred merge

**Category:** Deferred functionality for automated rewrite of edited files. A preview-only impact report is a non-blocking improvement.

**Severity:** Nit

**Dimension:** Contradiction elimination and inventive transforms

**Contradiction:** Convenient rename and delete of a generated page, versus developer edits and the deferred three-way merge.

**Evidence**

- The brief reopens rename and deletion as a current-project workflow and separates it from `vf upgrade`. It asks for a decision on what automated apply belongs in 1.0, using research and a narrow safety prototype. `concepts_brief.md` lines 168 and 195. ROADMAP Post-MVP repeats that split.
- `GX-CLI-01` is P2. Upstream rename and delete requests had little discussion. `getx-cli-analysis.md` cites substring removal as the risk in another CLI. Acceptance requires P0 to pass and P1 to pass or receive a release decision. P2 can wait.
- The file transaction can already tell whether a CLI-owned path still matches the bytes it wrote. It cannot merge a hand edit.

**Implications**

Shipping apply against edited files in 1.0 either clobbers developers or builds the merge tooling the pre-release policy defers. With the ledger in finding 2, a rename is a plan change that rewrites the ledger and moves a page file only while that file's bytes still match the last apply. Edited files stay listed and unwritten. That is file safety, not upgrade support.

**Inventive resolution**

**Segmentation** of three outputs: a dry-run impact list now or in 1.0 if the ledger exists, apply only for paths that still match, and editor or manual edit for everything else. **Cheap dispensables:** regenerate the ledger from the plan rather than patching surviving user text.

**Secondary operational trade-offs**

- A preview that names files the command will not touch can look incomplete. The output has to say which paths are developer-owned.
- Matching bytes treats a formatter-only change as developer ownership. That is conservative and may force a manual move after a format.
- Building this before the ledger exists creates a second editor. Sequence it after finding 2.

**Ideal final result**

The developer can see every route, DI registration, and file a rename or delete would affect. 1.0 apply, if included, rewrites only the ledger and unmodified generated files. Version migration stays deferred.

**Recommendation**

Do not block 1.0 on apply. Prefer a preview once the plan exists. Record automated apply as an owner choice, not as merge infrastructure.

**Owner decision:** Yes. The outcome that changes is whether 1.0 has a rename or delete command that writes, or only an impact preview plus documented manual removal. Recommended default while P2: preview, and apply only under the byte-match rule if the ledger work is already authorized. Reject three-way merge in either case.

**Required future evidence**

- A fixture with an unmodified generated page, a modified page, and a companion registration. The preview names all three. Any apply leaves the modified page and the companion bytes unchanged.
- A written release note if apply is deferred, so `GX-CLI-01` has a disposition rather than a silent skip.

## Formal-design evidence to attach

These items do not add product scope. They stop the next draft from inventing a second architecture.

| Decision to record | Why the concept is not yet closed | Smallest evidence |
| --- | --- | --- |
| Session generation in core, participants at the composition root | Reset spans optional engines that must stay removable | Rejection of an engine-aware god facade, plus the tests in finding 1 |
| CLI-owned ledger plus developer companion | Connected edits and byte safety currently disagree | Rejection of hooks, `build_runner` as the default writer, and in-place merge |
| File transaction, then separate dependency and native phases | One workflow contains non-reversible steps | Residue fixture |
| Explicit default slot | "Execution context" is still an open noun | Rejection of Zone and last-route inference |
| Inspection boundary table | "Comprehensive" is wider than the protocol if left undefined | Pagination and redaction fixture on a large tree |
| Rename apply versus preview | The brief asks for this decision | P2 disposition |

Heilmeier cost, headcount, and calendar timeline remain for the formal proposal. They were not estimated here.

## Preserved product rules

This review leaves in place the fixed local SDK, full/minimal/custom composition, six-target acceptance, the concepts-then-design-then-authorization sequence, current-project maintenance versus deferred migration, targeted GetX evidence without API cloning, and P0 behavior for navigation identity, session reset, durable same-session sync, and safe connected generation. The implementation path is incremental use of `VfScope`, `VfStorageNamespace`, `RouteInstance`, `GeneratedFileTransaction`, and the RFC 0002 protocol.
