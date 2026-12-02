# Codex via Paseo — Design Critic Brainstormer

Paseo agent ID `9db61121-1f4c-4245-b373-4551857159e6`. Final reviewer response follows.

---

**Inputs read.** I read `docs/designs/v_cli_flutter/review_input.md` in full, the installed Design Critic persona and both EGM standards, and all nine assigned sources. These were `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `docs/decisions/mvp-roadmap.md`, `docs/decisions/phase-1-3-task-graph.md`, and RFCs 0001, 0004, 0005 and 0006. I also read the linked inspection RFC and relevant package READMEs in the frozen snapshot. All assigned inputs were available. The findings are document evidence. SDK, engine and platform behavior remains to be proved.

Parent-turn marker: not provided

#### 1. P3.5 can pass before Web log capture is proved

**Blocker · Confirmed document mismatch.** The inspection RFC puts persistent Web JSONL on the host in P3.5. The task graph asks that spike to compare a bounded snapshot and check discovery, while the roadmap schedules log persistence in a later increment. A reachable snapshot and a discoverable DevTools extension can both pass while the browser-to-host event path remains unproven. That could force transport and packaging changes during final integration. `rfcs/0002-diagnostics-and-host-inspection.md:13–25`, `docs/decisions/phase-1-3-task-graph.md:79–91`, `docs/decisions/mvp-roadmap.md:10–13, 53–54`

**MVP resolution.** Make one small P3.5 fixture emit a recognizable event and a bounded snapshot. Prove that the Web host writes the event to parseable JSONL and that the discovered DevTools extension reads the intended running session. Run the corresponding attachment and release-absence checks on Android and iOS. Compare session and sequence identity so a stale or wrong session cannot satisfy the proof. Complete CLI, DevTools and real MCP parity in Phase 6. A human decision is required if the spike shows that a fallback would change the approved packaging or local authorization boundary.

#### 2. Scope closure and unfinished factories need a rule for dependencies already in use

**Major · Prototype risk.** A factory can acquire a scope-owned dependency, suspend, and then resume after scope closure disposes that dependency. The RFC accounts for late result disposal and requires late cleanup to work independently of the closed scope. Its acceptance cases do not exercise a factory body resuming with a previously acquired dependency. Filtering result delivery alone leaves that body able to act on a disposed resource. `rfcs/0001-runtime-contracts-and-ownership.md:17–20`, `rfcs/0005-di-scope-overrides.md:57–72, 133–146`

**MVP resolution.** Define cancellation checks before resumed VF-managed work uses scope-owned dependencies. Document the corresponding obligation for factory authors, including cleanup for work the engine cannot interrupt. In a controlled-future test, acquire a fake dependency, suspend the factory, close the scope, then resume it. Assert closure completes, the dependency is never used after disposal, no result is delivered, and any late cleanup runs once. Keep configurable draining and deadlines later. A human decision is required only if a mandatory adapter cannot satisfy the agreed closure policy.

#### 3. Prove the router contract can live outside the official adapter before freezing it

**Major · Prototype risk.** The contract package is pure Dart, the Flutter foundation excludes engines, and a community router must support portable route declarations without installing `vf_router` or GoRouter. The RFC leaves Flutter-specific type placement to the prototype. If the shared widget or route declaration lands in the official adapter, custom composition can compile inside the workspace and still fail true exclusion. The same risk applies to a generated facade that re-exports the umbrella. `ARCHITECTURE.md:5–36`, `packages/vf_contracts/README.md:11–27`, `rfcs/0004-replaceable-engine-contracts.md:43–55`

**MVP resolution.** Keep navigation intent, results and lifecycle data in portable contracts. Put any shared Flutter widget seam in `vf_flutter` and keep GoRouter types in its adapter. Before freezing the API, compile the same small routed feature with the official adapter and an independent public-API fixture. Check the custom consumer’s resolved graph outside the workspace for absence of both `vf_router` and GoRouter. Recheck the standalone Dart CLI graph once real inspection dependencies enter it. Wider adapter coverage can follow. A human decision is required only if the fixture demonstrates a need for a new package boundary.

#### 4. Navigation acceptance needs one contract for route removal and pending results

**Major · Prototype risk.** The portable API promises navigation results, asynchronous guards and route-instance ownership. The official adapter also has to handle back gestures, browser history, deep links and refresh. The RFC leaves `replace` and `go` result and event order open. An adapter can display the expected page while leaving a pending result unresolved, disposing the wrong same-URL instance, or committing an obsolete redirect. `rfcs/0004-replaceable-engine-contracts.md:24–41, 49–55`, `docs/decisions/phase-1-3-task-graph.md:85–88`

**MVP resolution.** Define the terminal result and scope transition for each supported operation within a running app. State which information a new runtime can reconstruct from a URL. Use one fixture with repeated routes and a controlled guard, then exercise replace and Android Back, cancelled and committed iOS gestures, and Web Back/Forward plus direct refresh. Assert route IDs, result completion and cleanup as well as the rendered route. Keep nested tabs and advanced restoration later. A human decision is required if the prototype exposes a user-visible trade-off in route or result semantics.

#### 5. Environment isolation needs a real session check alongside origin and storage checks

**Major · Prototype risk.** RFC 0006 makes correctly scoped cookies part of the Web isolation boundary. Its acceptance table checks origins, stored state and separate API URLs, but a storage marker and a successful request alone cannot demonstrate that authentication state stays in its environment. The same gap can appear in tooling if the launch path chooses one environment while the running app or inspection session reports another. `rfcs/0006-environment-isolation.md:20–22, 33–54`, `docs/decisions/mvp-roadmap.md:50–54`

**MVP resolution.** Resolve one validated launch plan for CLI, IDE and Makefile workflows. Have the app and inspection host report the resulting identity. Include a fixture that creates distinct session markers for each environment and verifies actual requests receive only the intended marker. Exercise a potentially shared cookie configuration, since distinct origins alone are insufficient evidence for the cookie boundary. Check wrong-environment session selection while two authorized debug sessions are live. Custom environment generation and runtime switching can follow. A human decision is required only if a desired deployment topology conflicts with strict isolation.

#### 6. The thin sequence needs a generated-app checkpoint before feature expansion

**Major · Confirmed sequencing gap.** The roadmap distinguishes thin delivery from the full phase gates, but its first cross-platform engine run can use a disposable or planned example, with real generation and isolated environments following integration. That leaves `vf create`, native identities, Web origins, IDE launch handoff and actual inspection tooling to converge late. Platform access can also block that entire convergence. The roadmap makes each of these mandatory for the final gate. `PLAN.md:9–13, 68–78`, `docs/decisions/phase-1-3-task-graph.md:88–91`, `docs/decisions/mvp-roadmap.md:9–13, 48–56`

**MVP resolution.** After the minimum bootstrap and CLI foundation are ready, use one disposable CLI-generated project as the continuing acceptance fixture on Android, iOS and Web. Prove one launch and attach path per target early, then add the required environment, engine and client cases to the same project. Track each platform, workflow and artifact explicitly so a development run cannot stand in for a `vf build` result. Defer token refresh and replay, nested tabs, typed generation and richer inspection views as the roadmap already allows. Preserve the fixed SDKs and P1.1a evidence. Owner authorization is needed for any unavailable native runner that requires new access or permission. Its evidence stays **BLOCKED** until exercised.
