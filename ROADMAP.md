# Roadmap

The first internal milestone is a working app generated, run and built with VF and verified on the iOS simulator and Web. Android and IDE verification are deferred for this milestone under [D30](DECISIONS.md#product-scope-decisions-after-phase-0). The [MVP delivery plan](docs/decisions/mvp-roadmap.md) and [PLAN.md](PLAN.md) retain the broader platform, ecosystem and release work.

## MVP

Activate the standalone CLI. Generate, run and build a real Flutter app with isolated development, staging and production environments selectable through CLI and Makefile. Verify scope ownership, Signals, GoRouter, Dio, storage, cache and localization. Check navigation and controller disposal, debug and release builds, console and JSONL logs, and shared CLI, basic DevTools and read-only MCP inspection on both closeout targets. Preserve full, minimal and custom composition and public extension contracts.

## Post-MVP

Complete the runtime modules and their cooperation, typed routing and scoped controllers, durable offline caching and same-session mutation recovery, complete reset on account switch, and the full, minimal and custom compositions. Keep engine replacement and community extension contracts verifiable in independent consumers.

Prioritize the new-app CLI workflow. Include interactive and scriptable project creation, generators for features, pages, controllers, modules, services, repositories, models, typed routes and dependency registration, environment setup, run/build/test workflows, adapter scaffolds, custom templates and generators, logging, inspection and MCP. Connect generated components where appropriate. Keep file conflict detection, dry-run output, and protection of developer-owned files.

Use VF Commerce and smaller reference apps to verify the developer experience, adapter conformance, DevTools, and diagnostics. Complete Android and IDE evidence, add macOS, Windows, and Linux support, and verify the SDK and platform matrix. Keep the local Flutter 3.50.0 and Dart 3.14.0 toolchain fixed.

Use [GetX and Get CLI community research](docs/research/getx-community-analysis.md) as a formal design and release-readiness input. Map the [coverage tracker](docs/research/getx-issue-coverage.json) to the implementation task graph, owning packages and actual regression evidence. Prioritize P0 navigation and lifecycle, session reset, durable synchronization, and CLI correctness. Reassess current-project page rename and deletion as a development workflow independently of version upgrades.

## VF 1.0 delivery milestones

Build on the completed 78-case internal MVP. The approved sequence describes integrated delivery checkpoints. Independent work can overlap once its contracts are settled. Add diagnostics and relevant GetX regressions with each feature. Milestones 7 and 10 consolidate that evidence.

| Milestone | Integrated outcome |
| --- | --- |
| 1. Canonical composition | Official and community declarations use one initializer and typed capability registry. Independent consumers verify full, minimal, custom, exclusion and explicit replacement. |
| 2. Session ownership and lifecycle | Prove durable generation retirement, account teardown, stale result rejection and physical cleanup across restart and held writes. |
| 3. Connected routing and generation | Prove one connected typed page and scoped controller through the host planner. Exercise the same contract through an independent declarative generator using `local_auth`. |
| 4. Complete application engines | Integrate reactive state, HTTP, storage, cache and localization around the agreed scopes, typed contracts and target capabilities. |
| 5. Durable same-session sync | Prove journal acceptance, projection recovery, retry and conflict handling, and safe replay or reconciliation with deterministic fault injection. |
| 6. CLI and community workflows | Complete interactive and scriptable creation, published-format declarative extensions and independent runtime integrations. Evaluate guarded current-project page maintenance through the CLI safety proof. |
| 7. Shared observability and AI | Integrate expanded diagnostics, host JSONL, CLI, DevTools, logging and read-only MCP. Demonstrate correlated outcomes and capture behavior with the same authorized session. |
| 8. Reference and independent consumers | Verify Commerce and external-style consumers through the installed CLI and documented APIs. |
| 9. Platform and host compatibility | Close the applicable Android and IDE cases. Verify six Flutter app targets, three standalone CLI hosts, and the separate SDK and platform claims. |
| 10. Release readiness | Close GetX coverage gates, reproduce benchmarks, and verify documentation, AI skills and release candidate evidence. |

The final [EGM design](docs/designs/vf_ecosystem/design_draft.md) and independent review precede the dependency-aware Paseo implementation plan. Each milestone produces integrated and tested behavior with evidence tied to the relevant [acceptance requirements](docs/designs/vf_ecosystem/vf-1.0-acceptance.md).

## Pre-release development policy

The internal MVP validated the foundation. Breaking changes to APIs, contracts, CLI syntax, generated layouts, configuration, and dependencies are allowed when justified. Document significant decisions, update affected packages, tests, generators, and reference apps together, and remove superseded implementations. Preserve the approved unified architecture, package boundaries, compositions, community extensibility, platform roadmap, diagnostics, security, and lifecycle guarantees. Reconsider a package boundary only when a significant improvement warrants review.

Defer `vf upgrade` and compatibility between experimental VF versions. Compatibility layers, versioned app and source migrations, generated-baseline and advanced ownership tracking, three-way merges, migration rollback, historical templates, and community plugin migrations are outside pre-release implementation. This policy supersedes earlier upgrade and migration scheduling in the planning documents. File safety for current CLI commands remains part of their acceptance.

The [EGM completion design](docs/designs/vf_ecosystem/design_draft.md) is the active design work. Product implementation follows final design approval and explicit authorization.

## Stable release readiness

VF 1.0 requires all six Flutter targets. Android, iOS and Web run full Commerce acceptance. macOS, Windows and Linux require real generated-app runtime and release-build evidence. Verify live inspection, host JSONL capture, DevTools and read-only MCP on every app target. Verify standalone CLI operation on all three desktop hosts. Missing required runners block the relevant checks. See the [VF 1.0 acceptance policy](docs/designs/vf_ecosystem/vf-1.0-acceptance.md).

Implement and verify every P0 community requirement. Resolve each P1 through passing evidence or a documented release decision, and justify deferrals. The release gate also requires independent consumer and extension evidence, reproducible benchmarks, and verified security, lifecycle and SDK support claims.

Before the first public stable release, audit and stabilize public APIs, document supported interfaces, establish semantic versioning and deprecation policy, and define a practical upgrade and migration strategy. Evaluate release candidates at a separate gate. Public publishing and external setup require separate authorization. After stable release, compatibility and safe upgrades become development requirements.

## Future

Grow the community directory and tooling. Consider state history and time travel, general-purpose distributed synchronization, advanced graph and leak analysis, distributed tracing, a complete DevTools dashboard, richer MCP tools, runtime environment switching and deployment automation as the ecosystem grows.

VF targets new Flutter applications. GetX migration and compatibility are outside the current roadmap. Reassess migration after a stable VF release if there is demonstrated community demand. [Scope decision](rfcs/0003-getx-migration-deferral.md)

Deferred unless supported by an RFC: executable remote CLI plugins, package marketplace service, release-mode interactive debugging, general runtime code loading and complete universal state-engine replacement. Do not add these to the critical path.
