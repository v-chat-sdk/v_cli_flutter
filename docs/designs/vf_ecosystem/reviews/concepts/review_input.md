# VF 1.0 Goldfish concepts review

**Mode** BRAINSTORM. The owner approved independent concepts review. Review the current checkout and the completion proposal. Product implementation, formal design approval, and publication have separate gates.

## Feature concept

VF 1.0 delivers a unified Flutter framework with an explicit ownership model, one convenient application facade, replaceable engines and a CLI that generates connected features. Built-in and community generators use the same declarative plan. Independent consumers and a generated Commerce reference app verify the public contracts across the approved six-platform policy.

## Common reading

All paths are relative to the repository root. Read the actual documents and source. Use the headings directly relevant to the assigned lens in longer records.

- `docs/designs/vf_ecosystem/concepts_brief.md` and `docs/designs/vf_ecosystem/vf-1.0-acceptance.md`
- `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `ROADMAP.md`, and `STATUS.md`
- `docs/testing/mvp-verification.md` internal closeout and the Post-MVP work section of `docs/designs/v_cli_flutter/v_cli_flutter.md`
- `docs/research/getx-community-analysis.md`, `docs/research/getx-feature-comparison.md`, `docs/research/getx-cli-analysis.md`, `docs/research/getx-issue-coverage.json`, and `regression_tests/getx/README.md`
- `docs/designs/vf_ecosystem/generation-tools.md` for the source-level tool evaluation

Read your installed EGM persona and these standards from the installed plugin's `resources/document_standards/` directory: `feature-spec-standard.md`, `heilmeier-standard.md`, `zoom-out-standard.md`, `re-implementation-standard.md`, and `implementation-readiness-standard.md`. Apply the standards at concepts altitude. Identify decisions and evidence needed for later drafting without judging the brief as an implementation specification.

## Review lanes

| EGM lens and report name | Focus and source anchors |
| --- | --- |
| `design_critic`, `design-critic.md` | Ownership and scaling across facade, nested routes, signed-in startup, account reset, persisted mutations, HTTP refresh, memory and queues. `rfcs/0001-runtime-contracts-and-ownership.md`, `rfcs/0005-di-scope-overrides.md`, `packages/vf_core/lib/src/{vf_runtime,vf_scope}.dart`, `packages/vf_flutter/lib/src/route_scope_binding.dart`, `packages/vf_router/README.md`, and the HTTP, storage and cache READMEs and relevant tests. |
| `codebase_details`, `codebase-details.md` | Baseline versus missing evidence and what comprehensive inspection can promise for 1.0. `rfcs/0002-diagnostics-and-host-inspection.md`, `packages/vf_flutter/lib/src/diagnostics/{scope_inspection,inspection_dispatcher,debug_inspection_registration}.dart`, `packages/vf_diagnostics/README.md`, `packages/vf_mcp/lib/src/inspection_tools.dart`, and `compatibility_tests/inspection/README.md`. Inspect any relevant tests. |
| `zoom_out`, `zoom-out.md` | Product shape, simplicity, independent composition and evidence, open-source reuse and release boundaries. `README.md`, `pubspec.yaml`, `packages/v_cli_flutter/lib/v_cli_flutter.dart`, `packages/vf_flutter/lib/vf_flutter.dart`, `compatibility_tests/composition/verify_consumer_graphs.dart`, `examples/ecommerce/README.md` and the CLI and package manifests that determine exclusion. |
| `comprehension`, `comprehension.md` | Compare GetX/Get CLI ergonomics with VF quick start, scriptable creation, connected pages, typed routes, developer errors and current-project page maintenance. Read `docs/cli/README.md`, `packages/vf_cli/lib/src/commands/{create_command,generate_command}.dart`, `packages/vf_cli/lib/src/project/{feature_scaffold,project_generator,generated_file_transaction}.dart`, and related CLI tests. |
| `implementation_readiness`, `implementation-readiness.md` | Runnable milestones, ownership/sequencing, what can run in parallel, verification dependencies and release blockers. Read `docs/ai/README.md`, `START_HERE.md`, `integration_tests/mvp/README.md`, `integration_tests/mvp/required_cases.json`, `compatibility_tests/README.md`, `tool/workspace_check.dart`, and the `.github/workflows/README.md`. Respect pre-release migration deferral. |
| `structural`, `structural.md` | Long-term coupling and package boundaries, native versus portable contracts, official versus community generators, package graph and public API footprint. Read workspace and affected manifests, `rfcs/0004-replaceable-engine-contracts.md`, `packages/vf_plugin_sdk/README.md`, `packages/vf_core/lib/src/{module_declaration,module_order}.dart`, `packages/vf_cli/lib/src/project/module_selection.dart`, and the `vf_testing` public exports. |
| `inventive_catalyst`, `inventive-catalyst.md` | Look for alternatives that preserve convenience, independent ownership, safe validated generator composition and bounded diagnostics. Apply the installed persona pattern catalog with secondary trade-offs. Read `rfcs/0001-runtime-contracts-and-ownership.md`, `rfcs/0002-diagnostics-and-host-inspection.md`, `packages/vf_cli/lib/src/project/generated_file_transaction.dart`, `packages/vf_router/lib/src/route_instance.dart`, and `packages/vf_core/lib/src/vf_scope.dart`. |

## Report requirements

Work independently. Use the packet, source, installed standards, and applicable workspace instructions. Do not consult the parent conversation, memory, or other reviewer outputs. Report missing required inputs as incomplete. Use no product writes, installs, test runs, remotes, commits or worktrees. Write only the report assigned to your lane. Check open-source behavior from repository source or existing source evidence. Any browser access must use Playwright.

Classify findings as **Blocking architectural issue**, **Required VF 1.0 functionality**, **Implementation or prototype verification**, **Non-blocking improvement**, or **Deferred functionality**. Give a source line or section, consequence, simplest recommendation, and required evidence. For a proposed owner decision, explain the material product outcome that changes. Separate implemented behavior, retained test evidence, implementation gaps, and platform gaps. Do not count task cards or current package selections as passing proof. Keep findings bounded and lead with the most material concerns.

Preserve the fixed local SDK, scope and composition decisions, six-target acceptance, the review and implementation authorization sequence, and the distinction between current-project maintenance and deferred migrations. Preserve the targeted GetX evidence scope and prioritize P0 behavior and evidence without cloning APIs. Identify a credible boundary for 1.0 comprehensive inspection, with release-safe privacy and read-only runtime MCP. Prefer reusing and incrementally improving the existing runtime, adapter, generator, and host diagnostic seams.
