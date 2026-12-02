# V CLI Flutter

**Status** The internal MVP passed 78 of 78 scoped iOS simulator, Playwright Web and shared host cases. All six VF 1.0 design sections completed [independent review](docs/designs/vf_ecosystem/reviews/final/consolidated_review_report.md). VF 1.0 implementation is in progress. See [STATUS.md](STATUS.md) for evidence and [ROADMAP.md](ROADMAP.md) for the completion roadmap.

An independent, open-source framework for building new Flutter applications. VF takes inspiration from GetX's simplicity and gives new apps explicit resource ownership, replaceable engines, public extension contracts, an independent Dart CLI and built-in diagnostics. GetX migration is deferred. [Scope decision](rfcs/0003-getx-migration-deferral.md)

## Product promise

- The coordinated prerelease uses one umbrella dependency (`flutter pub add 'v_cli_flutter:^0.1.0-dev.1'`), one curated import, and one bootstrap with the official runtime capabilities.
- Advanced: replace or disable an engine, or compose a minimal `vf_flutter` application with selected modules. Exclusion means removing a dependency, not merely disabling it.
- Pure Dart foundation: `vf_core`. No Flutter dependency in pure Dart packages.
- Host tools: `vf_cli` provides the `vf` executable, including basic MCP and inspection workflows. Host executables and test libraries stay outside production app dependencies.
- The community can publish adapters, inspectors, templates and generators without editing the core repository. See the [adapter author guide](docs/community/README.md).
- Every framework-owned resource has an owner and an observable lifecycle. Privacy, bounded telemetry and explicit cleanup are defaults.

## Start here

1. Read [AGENTS.md](AGENTS.md), [ARCHITECTURE.md](ARCHITECTURE.md), [DECISIONS.md](DECISIONS.md) and [PLAN.md](PLAN.md).
2. Use [START_HERE.md](START_HERE.md) for the current phase, the [VF 1.0 design brief](docs/designs/vf_ecosystem/concepts_brief.md), and [docs/ai/README.md](docs/ai/README.md) for orchestration.
3. Read the README of every assigned package before any implementation.
4. Check authorization, gates, and verification results in [STATUS.md](STATUS.md).

The Dart and Flutter workspace has 17 framework packages, eight runnable examples, and the community `vf_http` adapter. The installed Dart CLI and scoped MVP workflows are recorded in [STATUS.md](STATUS.md). Keep the local SDKs fixed at Dart 3.14.0 and Flutter 3.50.0. Verify newer stable releases separately. See the [CLI package setup](packages/vf_cli/README.md).

## Local development

From the repository root, run:

```sh
melos bs
melos run verify:all
```

Bootstrap resolves the 26 Pub Workspace members and prepares the standalone
compatibility fixtures and DevTools builder. The root manifest pins Melos
8.10.1. See the [local bootstrap and verification guide](docs/testing/README.md#melos-local-development).

## Repository map

| Directory | Purpose |
|---|---|
| packages/ | The framework and tooling packages; each has a specification README |
| examples/ | Reference apps covering real production and custom configurations |
| community/ | Community adapters linked for local development |
| templates/ | Future CLI templates and extension scaffolds |
| ecosystem/ | Curated links to independently distributed packages and templates |
| integration_tests/ | Cross-package behavior |
| regression_tests/ | Reproductions of verified upstream bugs |
| compatibility_tests/ | SDK, platforms, standalone dependency graphs, adapter contracts |
| benchmarks/ | Reproducible comparative performance measurements |
| docs/ | Architecture, CLI, testing, debugging, community, AI and release documentation |
| rfcs/ | Design proposals and decisions |
| tool/ | Future repository validation and release scripts |

V CLI Flutter is available under the [MIT License](LICENSE), copyright Hatem
Ragap. Bundled third-party assets retain their own terms. See [NOTICE](NOTICE).
