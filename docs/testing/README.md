# Quality and verification strategy

Every task requires tests appropriate to risk. Use test/flutter_test/integration_test, mocktail, fake_async, clock, coverage and benchmark_harness candidates, and Playwright for real web history tests. Verify current dependencies first.

## MVP verification

Verify scope and factory races with controlled futures, portable contracts, CLI safety and diagnostic redaction. Start the real generated app early and reproduce it from a clean consumer with explicit test-only package sources and a documented acceptance overlay. Run and build on Android, iOS and Web. Record actual Android system Back, iOS cancelled and completed Cupertino gestures, and Playwright Web history, deep links and refresh. Retain debug/release artifacts, live behavior, actual inspection attachment and endpoint-exclusion evidence as separate results. Missing required equipment, tooling or verification is **BLOCKED** for that target. See the [MVP execution specification](../designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

Test actual side-by-side mobile installations, separate Web origins and cookie behavior, VF-managed data isolation, CLI/IDE/Makefile entry points, API selection without fallback, and inspection eligibility independent of environment selection. For inspection, correlate the actual initiated app, instance marker, authorized snapshot and sequenced host JSONL record. Test denial, interruption, and parity through independent CLI and MCP readers and the discovered DevTools extension. [Environment acceptance tests](../../rfcs/0006-environment-isolation.md#mvp-acceptance-tests)

## Full-phase suites

- Core: sibling scope independence, duplicate/cycle detection, async initialization, rollback, disposal ordering and exceptions, external ownership, multiple runtimes, stale async work.
- Integration: route replace/pop/nested tabs, auth guard and deep link, browser refresh/back/forward, logout with in-flight HTTP, reactive batching/rebuilds, leak counters, diagnostic trace consistency.
- Services: token refresh single-flight, safe retry, cancellation, TTL/invalidation, secure storage privacy, localization fallback/RTL/multiline keys.
- CLI: deterministic templates, standalone dependency resolution, safe edits, path validation, dirty projects, conflicts, dry-run/rollback, flavor/IDE settings, noninteractive JSON, interrupted sessions.
- Extensibility: external plugins use public contracts, conformance rejects broken adapter, capability conflicts and hook cleanup, no optional engine leaked into minimal/excluded builds.
- Security: diagnostic redaction at ingestion/output, output bounds, session selection, no state mutation/eval, no debug endpoint in release, no untrusted downloaded scripts.

## Compatibility matrix

Verify the fixed Flutter 3.50.0 and Dart 3.14.0 baseline locally. Newer stable SDK evidence and desktop application checks follow the MVP. Do not claim a platform passes without the stated device, browser or build evidence. Compare independent CLI package resolution and executable activation separately, and prove full/minimal/custom consumer graphs outside the workspace. Test the broader exclusion matrix at the full gate. The workspace lock includes all members and is insufficient proof of exclusion.

### Melos local development

Run `melos bs` from the repository root. If the Melos launcher is unavailable,
run `flutter pub get` once and use `dart run melos bs`. The root Pub Workspace
links the framework packages, First Project, Light App, VF Commerce, and
`community/vf_http` with one lockfile. The bootstrap hook also resolves five
standalone compatibility fixtures and the separately locked DevTools builder.
It writes checkout-local path overrides where a fixture uses unpublished VF
packages and preserves overrides supplied by the developer.

For an already cached checkout, `VF_PUB_OFFLINE=1 melos bs --offline` applies
offline resolution to both the workspace and the standalone packages.

- `melos run verify:official` runs the isolated official package baseline.
- `melos run verify:examples` analyzes and tests the three Flutter examples.
- `melos run verify:community` analyzes and tests `vf_http`.
- `melos run verify:all` runs all three verification scripts.

### Local package baseline

Pure Dart packages use `lints/recommended.yaml`. Flutter packages and apps add
`flutter_lints/flutter.yaml` to the shared root analyzer policy. Run analysis
with fatal infos and warnings. Use the workspace checker for dependency
direction and the contract tests for resource ownership and adapter behavior.

Run from the repository root with Python 3.11 or newer, the pinned Flutter SDK, and both lockfiles' dependencies already cached. Choose a new output directory outside the checkout with an existing parent.

```sh
python3 tool/verify_packages.py --sdk "$HOME/flutter" --out /path/to/new/vf-package-baseline
```

The runner stages package and tool inputs under `--out`, resolves both lockfiles offline with `--enforce-lockfile`, and runs the workspace graph guard and its tests. It uses read-only Dart formatting, the appropriate analyzer, and Dart or Flutter tests for the 17 framework packages. The standalone `vf_devtools` carrier smoke runs directly with Dart. The separately resolved `tool/vf_devtools_app` builder runs as an additional Flutter suite. The command exits nonzero if a required check fails or is blocked.

For a focused replay, use a fresh output directory and pass suite names after `--only`. Use `vf_devtools_app` for the builder or `workspace_guard` for the graph guard and its regression script.

`results.json` contains exact commands, statuses, test counts including skips, SDK identities, and source and lockfile digests. `source-manifest.json` lists the staged input files and their SHA-256 hashes. Raw test events, command logs, and per-package LCOV are retained beside the result. Coverage percentages count instrumented lines in the package's own `lib/` files. The standalone carrier smoke has no test-runner coverage. This baseline exercises host-side package behavior and Flutter widget tests. Platform and release gates have their own evidence requirements.

## Performance

Use identical workloads, devices, build mode, warmup, repeated samples and documented versions. Capture raw metrics, not just a winner. Compare rebuild count, frame timing, startup, memory, retained resources, dependency resolution, reactive updates, app size and request handling. Coverage targets are proposals (overall >=90%, core ownership >=95%); never replace behavior tests with coverage metrics or fabricate results.
