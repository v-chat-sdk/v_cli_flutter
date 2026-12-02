# V CLI Flutter — Goldfish review input

**Project owner and author:** Hatem Ragab

**Status:** Prepared for the EGM Brainstorm readiness checkpoint. Independent review awaits owner approval. Implementation remains paused.

## Working hypothesis

VF should deliver a small, coherent framework for new Flutter apps by generating, running, and building one real app on Android, iOS and Web. The same public API should work across all three targets, with explicit resource ownership, replaceable engines, isolated environments and one local read-only inspection model. Starting with a thin end-to-end slice should expose platform and contract problems early while preserving room for richer modules and community extensions.

## Requirements to preserve

- Keep the installed Flutter 3.50.0 and Dart 3.14.0, the approved monorepo and verified P1.1a. Target new VF apps. GetX migration and compatibility are outside the current scope.
- Keep the CLI standalone and the Flutter runtime usable in full, minimal and custom compositions. GoRouter, Signals and Dio are the default engines for their modules. Expose common public contracts, explicit advanced capabilities and native engine access. State integrations can interoperate through shared lifecycle and diagnostics while retaining their own programming models.
- VF owns its scope tree, typed and qualified keys, explicit overrides, singleton resolution and disposal. A managed factory product belongs to the effective requesting scope. Closure waits for acquired resources and can finish while logically cancelled creation is still pending. Late results follow ownership rules, and VF suppresses delivery to closed scopes.
- One CLI-generated app must pass Android, iOS and Web run, build and behavioral evidence. Include preferences, native secure storage isolation, cache, localization, persisted development JSONL and a live shared snapshot through CLI, DevTools and a real read-only MCP client. Exercise native navigation and Web history, refresh and deep links. macOS, Windows and Linux apps follow after the MVP.
- Generate isolated development, staging and production for all three platforms. Include configurable native identities and Web origins, typed public configuration, isolated VF-managed data and session metadata, and matching CLI, VS Code, IntelliJ and Makefile workflows. Release artifacts omit debug endpoints. Production MCP is disabled.

## Questions for independent review

- Identify any public contract, host dependency or adapter packaging choice that prevents true feature exclusion or makes engine replacement needlessly difficult.
- Identify lifecycle cases where concurrent disposal, async creation, or platform-driven navigation can leak resources, publish stale state or dispose a live instance prematurely. Name the smallest deterministic proof that would find the problem.
- Check whether the Android, iOS and Web debug attachment, Web host JSONL and DevTools discovery can share a protocol while remaining protected and absent from release. Distinguish known tooling limits from questions for P3.5.
- Challenge environment isolation across native identities, Web origins, cookies, stored data, generated settings and diagnostic session selection. Check whether the proposed file mapping stays simple and makes invalid inputs actionable.
- Review the MVP sequence for dependencies, missing pass criteria, unneeded implementation depth, performance and maintenance risks, and paths for community extension. Separate MVP blockers from reversible prototype and later-phase decisions.

The exact API signatures, target-specific engine and transport behavior, typed configuration mapping, and race mechanics remain subject to prototypes. Android and iOS device or simulator access and Web tooling availability must be reported per test. The recorded P1.1a verification covers the existing Dart-only workspace slice. The MVP and subsequent task gates still require their own evidence.

## Selected source documents

- [Decision register](../../../DECISIONS.md) and [architecture](../../../ARCHITECTURE.md)
- [MVP delivery and acceptance](../../decisions/mvp-roadmap.md), [development plan](../../../PLAN.md) and [Phase 1–3 task graph](../../decisions/phase-1-3-task-graph.md)
- [Runtime ownership](../../../rfcs/0001-runtime-contracts-and-ownership.md) and [scope overrides and async disposal](../../../rfcs/0005-di-scope-overrides.md)
- [Replaceable engine contracts](../../../rfcs/0004-replaceable-engine-contracts.md), [host inspection](../../../rfcs/0002-diagnostics-and-host-inspection.md) and [environment isolation](../../../rfcs/0006-environment-isolation.md)
- [Phase 0 readiness evidence](../../decisions/phase-0-readiness.md), [P1.1a verification](../../testing/p1-1a-verification.md) and [status](../../../STATUS.md)

Give reviewers fresh conversation contexts, this review input, the selected repository documents, and the installed EGM persona and reviewer standards for their assignments. Native Codex reviewers and the independent Antigravity reviewer coordinated through Paseo return findings to the Elephant. Reviewers have a read-only assignment. Synthesis follows actual reports and records missing or failed reviews as such. Product decisions remain with the owner.
