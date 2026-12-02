# Repository instructions for coding agents

## Mission and scope

V CLI Flutter is an independent framework for new Flutter applications. The [internal MVP is complete](STATUS.md). Follow the [VF 1.0 concepts brief](docs/designs/vf_ecosystem/concepts_brief.md), [acceptance policy](docs/designs/vf_ecosystem/vf-1.0-acceptance.md), and [GetX scope decision](rfcs/0003-getx-migration-deferral.md). Work during the EGM gate is limited to documentation and planning. Start VF 1.0 implementation after final design approval and explicit owner authorization. Preserve the [historical MVP task graph and evidence](docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Required reading

Read README.md, DECISIONS.md, ARCHITECTURE.md, PLAN.md, STATUS.md, the relevant approved task card, the assigned package README and directly relevant docs. Historical package phase references describe their initial MVP slices. If instructions conflict, stop the conflicting change, record it in an RFC, and request a decision. Prefer the simplest architecture satisfying the contracts.

## Working agreement

1. The Codex lead owns the dependency graph, public contracts, manifests, integration and gate verdicts. Use actual Paseo Codex and Antigravity assignments. Assign one owner per file group. Parallel code writers work in exclusive task-owned local copies and the lead reviews and integrates into the existing checkout. Recommend a reviewed local Git checkpoint, subject to explicit owner approval before committing. Use worktrees only on the owner's explicit request.
2. Every task has a goal, allowed files, dependencies, excluded files, acceptance criteria and verification commands. Read actual repository state first. Do not invent APIs in another agent's package.
3. Contract-first and test-driven. Start with a failing behavior test, implement the smallest correct solution, run tests and analysis, and document the result. Use actual installed SDKs and pinned constraints; verify engine APIs against official docs/source.
4. Keep core, contracts, configuration and diagnostics independent of Flutter and optional engines. Never create dependency cycles. Never introduce host tooling into the app dependency graph. Avoid imports of another package's lib/src internals.
5. Every runtime resource, subscription, request or side effect registered through VF must have an owner and disposal policy. Do not use hidden global state to solve route-scope problems. Support multiple runtimes and test isolation.
6. Prefer constructor injection and scoped access. A convenience global facade is only an explicit default runtime; never infer scope from the last route opened. Test concurrent/nested route behavior.
7. Diagnostics are part of the definition of done. Record bounded structured events and redacted snapshots via public contracts. No arbitrary private-state reflection claims, credential dumps, unbounded histories or production debug endpoints.
8. Public adapters and official implementations follow the same contracts. Keep replacement and exclusion distinct. No forced dependency_overrides to hide conflicts.
9. Generated code must be idiomatic Dart, deterministic and formatter-clean. No destructive overwrites or arbitrary downloaded script execution. Support dry-run, JSON output, and rollback of CLI-owned project changes.
10. No fake test runs, placeholder features presented as working, fabricated benchmarks or coverage. Report unavailable tools/platforms honestly. No production secrets or private data in examples, logs, snapshots or commits.
11. Update package README, changelog once initialized, and STATUS.md as appropriate. Use an RFC for breaking changes. Avoid unrelated refactors.
12. Do not publish packages, change remotes, create public repositories, enable external services or access secrets without explicit authorization. Local implementation authorization is not release authorization.

## Definition of done per task

- Requirements implemented with a stable documented API and useful errors.
- Scope ownership, disposal, concurrency and relevant edge cases covered.
- Diagnostic events/snapshots and privacy behavior tested where relevant.
- Formatting, analysis and relevant unit/integration tests run; evidence includes commands and outcomes.
- No forbidden dependencies, no new undocumented platform claims.
- Update status with blockers and open decisions. Orchestrator independently reviews before merging or advancing.

## Reporting format

Task ID; changed files; contract decisions; actual tests/commands and results; dependency changes; platform limitations; risks; next handoff. If a required gate cannot be executed, mark it BLOCKED, not PASS.
