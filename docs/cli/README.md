# CLI design specification

The `vf` executable is a separate pure Dart package. `vf create` delegates the base project to the installed `flutter create`, then adds VF composition, public environment settings and developer entry points. Reverify the applicable native flavor and scheme patches when adding a supported Flutter SDK. The [MVP execution specification](../designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan) records the implementation baseline. The [VF 1.0 CLI design](../designs/vf_ecosystem/design_draft.md#section-4-cli-generators-templates-and-community-extensions) specifies the proposed product workflow and tool evaluation.

## Initial CLI milestone (Phase 1)

P1.1b independently solves and checks the existing pure-Dart package. P1.2 adds help/version, independent executable activation, typed command context, structured errors and testable process/filesystem interfaces. P1.3 adds doctor. Use argument arrays for subprocesses. Define process exit codes and a stable human and JSON output contract. Keep ANSI and progress text out of machine output. Never assume Flutter is present.

## Command surface

Use `vf commands --json` for the installed command schema and `vf help <command>` for interactive help. The installed surface includes composition, environment and capability management, verified local extensions, reviewed generation and maintenance, platform commands, live inspection, retained logs, AI guidance and read-only MCP. The [CLI command inventory](../designs/vf_ecosystem/cli-command-inventory.md) records the acceptance cases and capability requirements.

## Try the local preview

Use the provisioned `vf` binary or activate the staged package in a private Pub cache using the [installation instructions](../../packages/vf_cli/README.md). Keep only one VF installation on PATH.

```sh
vf --version --json
vf create sample_app --composition full --platforms web --non-interactive
cd sample_app
flutter pub get
vf generate page inventory --path /inventory --dry-run --json > inventory-plan.json
vf plan apply inventory-plan.json --approve <plan-id> --json
vf test --json
vf run dev --device web-server --jsonl
```

Use the exact `planId` from the preview and open the `webOrigin` printed by the running CLI. Use `--flutter <path>` to select a specific SDK for create, run, build or Flutter tests. When using staged unpublished sources, follow the [consumer verification workflow](../../integration_tests/vf1/README.md) to resolve the manifest against the staged packages.

Full includes the official runtime set via `v_cli_flutter`. Minimal starts from `vf_flutter`. Custom selects declared capabilities through `--composition custom --include <set>` or `--exclude <set>`. Inspect the accepted options with `vf commands create --json`. Connected recipes require their capabilities. For an intentionally disconnected page in a minimal app, preview it with `vf generate page welcome --standalone --dry-run --json`.

Use [the CLI package guide](../../packages/vf_cli/README.md) for generator, testing and maintenance examples, [the community guide](../community/README.md) for templates and static extension distribution, [the examples index](../../examples/README.md) for sample consumers, and [AI and MCP setup](../ai/README.md) for project guidance and diagnostics.

Upgrades between experimental VF versions and GetX migration tooling are deferred. [Pre-release policy](../../ROADMAP.md#pre-release-development-policy), [GetX scope decision](../../rfcs/0003-getx-migration-deferral.md)

## Generated application contract

Default projects include all runtime features through `v_cli_flutter`. Custom projects use `vf_flutter` and selected dependencies. The local facade at `lib/framework/vf.dart` and static bootstrap remain the import seam. Use a feature-first modular default and allow alternative declarative templates. The broader roadmap includes `vf.yaml`, public typed config, example environment files, gitignore, IDE configurations, Makefile, AGENTS.md, architecture docs and tests. Validate precedence and required fields. Keep secrets out of app configuration, compile-time defines and assets.

For the MVP, `vf create` generates three isolated environments, `vf.yaml`, the `config/.env.*` defaults and example, Android product flavors, iOS schemes and Web settings. VS Code launch and task entries, IntelliJ run configurations and the Makefile delegate to the same validated environment selection used by `vf run` and `vf build`. Reproduce the developer path from a clean CLI-generated consumer. Record explicit temporary sources for unpublished packages. Apply any acceptance-only scenario through a versioned overlay and verify a clean replay. [Generated configuration](../../rfcs/0006-environment-isolation.md#generated-configuration)

## Safe mutations

Plan dependency and source changes, resolve known conflicts, show the diff (`--dry-run`), and require confirmation for destructive operations. Apply changes atomically where practical. Format, resolve and validate the result using the supported project workflow, and roll back command-owned writes on failure. Preserve developer edits with checked targets, structured operations and explicit conflicts for ambiguous changes. Detect symlink/path traversal issues, dirty projects and concurrent commands. Keep writes within the project transaction, honor declared dependency constraints, and treat community generators as declarative data. Verify actual dependency absence in an isolated consumer.

## CLI acceptance

Cross-platform path/quoting fixtures; no shell injection; deterministic output; no ANSI in JSON; failed command exit codes; existing files untouched on dry-run; failed dependency resolution rolls back owned files; full/custom generated apps compile; plugin installation static and safe; noninteractive runs work for AI/CI. Host logs/session metadata must be scoped to project and device.
