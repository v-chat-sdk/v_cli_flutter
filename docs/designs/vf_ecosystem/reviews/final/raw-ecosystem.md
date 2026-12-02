## Inventive Catalyst review (Mode: REVIEW)

The 56 inventory rows match CLI-01 through CLI-56. `CliRunner` registers seven commands. Nine rows are only partly present. CLI-01 is Pub activation, not a `vf` subcommand. The other 46 rows have no dispatcher entry. False compromises are confined to plan identity, the first-party trust shortcut, and the unclosed generator catalog. Windows support, connected generation, and crash recovery are specified and are not treated as impossible. The checkout does not implement them.

### Command reconciliation

Registered today in `CliRunner` (`packages/vf_cli/lib/src/cli_runner.dart` lines 35–41) plus global `--version` / `--json` (lines 25–33):

| Rows | Checkout invocation | What the runner actually does |
| --- | --- | --- |
| CLI-02 | `vf --version [--json]` | Version text or JSON only after a fully successful parse (`cli_runner.dart` lines 53–64). |
| CLI-03 | `--help` only | No `help` command. Bare `vf` is unspecified in code. |
| CLI-05 | `vf doctor` | One optional `--target` of `android\|ios\|web`. No `--flutter`. No repeatable target (`doctor_command.dart` lines 12–18). |
| CLI-06 | `vf create <name>` | Name required. Flags are `--org`, `--output`, `--minimal`, `--include`, `--exclude`, `--dry-run`, `--json` (`create_command.dart` lines 15–47). |
| CLI-16 | `vf generate feature` | Page plus widget test only (`generate_feature_command.dart` line 24; `feature_scaffold.dart` lines 45–81). |
| CLI-46 | `vf run <env> --device` | Environment is a required positional. No `--jsonl` (`run_command.dart` lines 22–58). |
| CLI-47 | `vf build <apk\|ios\|web> --env` | Those three artifacts. No `--json`, `--profile`, desktop, `appbundle`, or `ipa` (`build_command.dart` lines 46–51). |
| CLI-50 | `vf inspect [--list\|--events]` | No `--overview`, section argument, or `--scope` (`inspect_command.dart` line 75). |
| CLI-55 | `vf mcp serve` | Selectors only. No `--discover` (`mcp_serve_command.dart` lines 6–9). |

CLI-01 stays `dart pub global activate`. STATUS.md P1.2 records path activation, help, version, and unknown-option exit 64. It is not evidence for the 1.0 command schema.

No command class exists for CLI-04, CLI-07 through CLI-15, CLI-17 through CLI-45, CLI-48, CLI-49, CLI-51 through CLI-54, or CLI-56.

Slash-separated rows whose audit text already says to exercise each side separately: CLI-01, CLI-03, CLI-15, CLI-33, CLI-34, CLI-35, CLI-36, CLI-37, CLI-38, CLI-40, CLI-41, CLI-43, CLI-56. Pipe rows CLI-50 and CLI-55 are alternatives in prose (`cli-command-inventory.md` lines 114 and 122) but are not covered by the sentence that says to exercise slash forms independently.

Retained MVP evidence covers installed create, three compositions, dry-run and apply of the disconnected feature scaffold, and iOS/Web run-build-inspect. STATUS.md P5.1a, P5.1b, and P5.2a. `integration_tests/mvp/required_cases.json` `generated-create`, `cli-generate`, and `cli-doctor` match that narrower surface. They do not execute the 56-row 1.0 grammar.

## Findings

### IC-01 — One plan ID cannot be both a subprocess-free preview and the byte digest of `flutter create`

- **Category:** Implementation blocker
- **Severity:** Blocker
- **Affected scope:** Section 4.4; inventory "Save a plan"; B4. Packages: `vf_cli`.
- **False compromise:** Parameter "dry-run performs no Flutter/Pub launch" versus parameter "an approved plan ID verifies digests and preimages of the bytes that will be published."
- **Locator:** `design_draft.md` lines 168–169 and 576–580; `cli-command-inventory.md` lines 25 and 118; `concepts_brief.md` line 75. Checkout counterexample: `ProjectGenerator.buildFlutterCreateArguments` writes the final destination (`project_generator.dart` lines 37–46). Dry-run returns before any process and lists predicted overlay paths only (`project_generator.dart` lines 49–75 and 255–264; `create_command.dart` lines 107–121). Those paths are not scaffold bytes.
- **Consequence:** `vf create --dry-run --json > plan.json` then `vf plan apply` cannot verify Flutter scaffold preimages. The template is not on disk until apply. A later Flutter template change still matches the dry-run ID.
- **Proposed resolution:** Segmentation. Artifact A is an operation plan: inputs, literal `flutter create` argv, selected engine identity, overlay recipe, no subprocess. Artifact B is a stage manifest written only after `flutter create --no-pub` in a command-private sibling, before publish. Publish checks destination absence and the stage manifest. The dry-run ID hashes A only.
- **Secondary liabilities:** Two IDs to store and explain. A Flutter upgrade changes B without changing A. CI must retain both.
- **Ideal final result:** The developer approves the operation once. The host binds the actual scaffold bytes before any user-visible path changes.
- **Acceptance:** A dry-run of create launches no child and writes nothing. Apply with a different Flutter version than the plan fails before publish. Killing the process after stage creation and before publish leaves the destination absent and the sibling recoverable.

### IC-02 — The first-party shortcut collapses four trust decisions

- **Category:** Required contract clarification
- **Severity:** Major
- **Affected scope:** Section 4.3–4.4 against VF1-A15. Package: `vf_cli`.
- **False compromise:** Parameter "preview, file apply, dependency resolution, and execution stay distinct" versus parameter "the normal first-party path stays short."
- **Locator:** `DECISIONS.md` VF1-A15 (line 70). `design_draft.md` lines 570 and 580–581. Inventory line 118. The checkout currently avoids the collapse: create passes `--no-pub` and never fetches (`project_generator.dart` lines 37–39).
- **Consequence:** Line 580 resolves package intents inside create, before publish. Pub cache and package hooks then sit outside the file transaction, which line 581 admits cannot be rolled back. A later `vf run` can fetch again with no `--resolve-dependencies` and no `readiness: pending`.
- **Smallest resolution:** Keep `--no-pub` for the file step. Quick Start may show `resolve-dependencies` in the same confirmation, but the result reports `files` and `dependencies` separately. File apply without that approved step returns committed files and `readiness: pending`. `vf run`, `vf test`, and `vf build` do not fetch when readiness is pending. They print the resolve remedy.
- **Secondary liabilities:** One extra approved step before the first run. Offline create stays unrunnable until a cached resolve.
- **Acceptance:** Apply of a first-party create plan without `--resolve-dependencies` leaves no Pub mutation and reports pending readiness. A third-party `local_auth` plan lists proposed sources and known hooks and follows the same fields.

### IC-03 — Independent authors still have no single operation catalog

- **Category:** Required contract clarification
- **Severity:** Blocker
- **Affected scope:** B4, Section 4.2–4.3, public API host-generation row. Packages: `vf_cli`, `vf_plugin_sdk`.
- **False compromise:** Parameter "official and independent authors compose one typed catalog" versus parameter "register a route either by regenerating a host aggregate or by a narrow structured edit," with the allowlist deferred.
- **Locator:** `design_draft.md` lines 168–171 and 551 and 557. `public-api.md` line 19 states there is no public declarative plan yet and names `package:vf_cli/generator.dart`. `concepts_brief.md` lines 97–103 list categories, not operations. Concepts synthesis line 63 asked for a registry-versus-structured-edit comparison. Section 4 does not close it. Inventory CLI-29 and CLI-39 require an author bundle with no authored code.
- **Consequence:** The first connected page can ship as private Dart, which is what `FeatureScaffold` is now, and a second author can invent a different registration operation. `vf_cli` also depends on `vf_mcp` and `vm_service` (`packages/vf_cli/pubspec.yaml` lines 12–16; package graph row for `vf_cli`). Calling that library an author import drags inspection into author tooling. Data-only bundles do not need that import. D11 still allows AST when a registry proof needs it (`DECISIONS.md` line 17). This finding does not remove AST.
- **Proposed resolution:** Extraction plus one catalog, frozen before the connected page. Operations are only: write file bytes, register route, register binding, patch a named anchor, declare a package intent. The route operation has one host-owned mechanism. Prefer a command-owned aggregate that user files do not edit. Use a narrow edit only where the file is not fully command-owned. Author bundles stay data. `generator.dart` is the host loader. Add a leaf Dart SDK only if a prototype shows authors must import types, and that leaf must not depend on `vf_mcp` or `vm_service`. `vf_plugin_sdk` remains the runtime plugin surface.
- **Secondary liabilities:** Developers who edit the aggregate get a conflict on the next generate. A second library costs a package boundary review if it becomes necessary.
- **Acceptance:** The built-in page recipe and the `local_auth` recipe are lists of those operations. Neither path executes downloaded code. The same inputs produce the same plan ID. An unknown operation fails before writes.

### IC-04 — Machine framing is not applied to early or ordinary failures

- **Category:** Required implementation or verification task
- **Severity:** Major
- **Affected scope:** Section 4.1 and inventory output rules. Package: `vf_cli`.
- **False compromise:** None in the design. The design already requires recognizing output mode before dispatch. The checkout contradicts that.
- **Locator:** Inventory lines 23 and 27. `design_draft.md` line 594. `cli_runner.dart` lines 68–87 catches `UsageException` and writes `CommandResult.usageError` text to stderr. `command_result.dart` lines 4–12 has exits 0, 1, and 64 only. `cli_runner_test.dart` lines 36–50 expects `--version --json --unknown-option` to produce empty stdout and exit 64. `create_command.dart` lines 65–68 returns usage text before it reads `--json`. Lines 123–125 write generation failures to stderr. `generate_feature_command.dart` lines 32–42 and 65–73 do the same. Doctor failures are a different JSON object on stdout (`doctor_command.dart` lines 36–56). Inspect failures use `version` equal to the diagnostic protocol (`inspect_command.dart` lines 253–268). Create success uses `schemaVersion` (`create_command.dart` line 109). MVP run cases already allow exit 130 (`required_cases.json`, `android-untouched-starter`).
- **Consequence:** Automation cannot parse one JSON object for usage, validation, or apply failure. MCP must stay off that stdout path (inventory line 114).
- **Smallest resolution:** Preliminary scan of argv for the first `--json` or `--jsonl` before `CommandRunner.run`, stopping at `--`. On failure, print one stdout envelope: operation, status, stable code, safe field or path, remedy, exit. Keep diagnostic protocol version inside inspect payloads, not as the CLI envelope version. Map cancellation and prompt EOF to 130. Leave MCP usage errors on stderr.
- **Secondary liabilities:** A pre-scan can disagree with `args` if flag grammar drifts. One shared formatter has to grow a row per command.
- **Acceptance:** `vf doctor --target windows --json`, `vf create --json`, and `vf generate feature --json` with a bad name each produce one stdout object, empty stderr, and exit 64. `--json --jsonl` keeps the first mode. `vf mcp serve --json` writes no JSON envelope on protocol stdout.

### IC-05 — In-destination create and in-memory rollback are not the 1.0 recovery model

- **Category:** Required implementation or verification task
- **Severity:** Major
- **Affected scope:** Section 4.4 staged create and recovery. Package: `vf_cli`.
- **False compromise:** None. Lines 522 and 580–583 already reject in-place Flutter create and memory-only crash recovery. The checkout still has both.
- **Locator:** `project_generator.dart` lines 267–274 run `flutter create` in the destination. Lines 243–251 allow an empty existing directory. Lines 369–375 delete the tree only when it did not exist before the command. Overlay failure in an empty existing directory therefore leaves the Flutter scaffold. `generated_file_transaction.dart` lines 124 and 136 keep pre-images in a process-local list. Rollback (lines 235–276) cannot run after process death. There is no project lock.
- **Consequence:** A crash or a late overlay failure is not "command-owned rollback." Pub and Flutter side effects are already outside that list.
- **Smallest resolution:** Journal pre-images to a command-private record before the first user-visible write. Materialize `flutter create --no-pub` in a sibling. Publish only into a destination that is still absent. Keep empty-directory mode off until its own proof. Do not describe cache, Pub, or native tool effects as rolled back.
- **Secondary liabilities:** Sibling disk use and an extra move step. A lock does not stop editors outside VF.
- **Acceptance:** Kill after journal preparation, during partial publish, and after commit. Destination bytes match the spec for each point. An occupied destination is unchanged. A concurrent edit is reported and preserved.

### IC-06 — Connected generation is specified and not what `generate feature` does

- **Category:** Required implementation or verification task
- **Severity:** Major
- **Affected scope:** Section 4.2, GX-CLI-03, CLI-16 and CLI-17. Packages: `vf_cli`, generated app, `vf_flutter` route declarations.
- **False compromise:** None. The short Get CLI path is preserved on purpose (`getx-cli-analysis.md` line 5; `design_draft.md` lines 541–553).
- **Locator:** `FeatureScaffold` writes a `StatelessWidget` page and a widget test and does not register a route, controller, or binding (`feature_scaffold.dart` lines 8 and 45–81). GX-CLI-03 is `partially_addressed` (`getx-issue-coverage.json`). Verification matrix maps it to CLI-16, CLI-17, CLI-44, and CLI-45, execution pending.
- **Consequence:** Shipping more generators beside this command would bake in a second, unwired path.
- **Smallest resolution:** Implement `vf generate page` and `vf generate feature` only as recipes over the IC-03 catalog. One command must emit the page, scoped controller, typed route, registration, reactive example, and tests.
- **Secondary liabilities:** Generated files grow. Minimal and custom apps need an explicit `--standalone` failure when navigation or state is absent, with no prompt in machine mode (`design_draft.md` line 553; inventory page row).
- **Acceptance:** From an external full app, one command analyzes, navigates by typed call, name, and link, and opens two independent controllers. A duplicate route or a failed second write leaves the tree unchanged.

### IC-07 — Windows capture is refused, and Windows session ACLs are skipped

- **Category:** Required implementation or verification task
- **Severity:** Major
- **Affected scope:** Section 5.5 and CLI-49. Package: `vf_cli`.
- **False compromise:** None. The design marks the lane BLOCKED until a real Windows proof. It does not drop Windows.
- **Locator:** `jsonl_capture.dart` lines 245–247 throws `Secure capture path unavailable.` on Windows. `session_store.dart` lines 353, 365, 376, and 388 return immediately on Windows, so mode checks never run. `jsonl_capture_test.dart` skips POSIX permission tests on Windows.
- **Consequence:** `vf run` and `vf logs` cannot claim host JSONL on Windows. An app run is not that proof (`design_draft.md` lines 674–676; `vf-1.0-acceptance.md` lines 14–16).
- **Smallest resolution:** Keep the refusal until a host seam checks the opened object's owner SID, owner-limited ACL, and reparse points. Then run the cross-user fixture.
- **Secondary liabilities:** Native ACL code is host-specific and must stay out of the Flutter app graph.
- **Acceptance:** On a real Windows runner, the owner can capture, read, rotate, and recover under a non-ASCII path with spaces. A second ordinary user cannot read or replace those files. Without that run, the lane stays BLOCKED.

### IC-08 — Unicode path claims do not match, and path equivalence is case-sensitive

- **Category:** Required contract clarification
- **Severity:** Major
- **Affected scope:** Sections 4.4, 4.6, 5.5, and 6.3 versus the acceptance policy. Package: `vf_cli`.
- **False compromise:** Parameter "reject case collisions" is treated as enough for host path identity. Unicode is required in one gate and absent in the others.
- **Locator:** Section 4.4 line 578 requires case-collision rejection. Section 4.6 line 594 tests spaces only. Acceptance policy line 16 says spaces and Windows path semantics, not Unicode. Section 6.3 line 726 requires spaces and Unicode on the CLI host lane. Section 5.5 line 676 requires non-ASCII names for Windows capture. `normalizeSafeRelativePath` compares raw strings (`generated_file_transaction.dart` lines 23–60 and 68–79). No case-fold and no Unicode normalization.
- **Consequence:** A Windows pair `Foo.dart` / `foo.dart`, or a macOS NFC/NFD pair of the same name, can pass the planner and collide on disk. "Windows CLI supported" means different tests under Section 6.3 and under the acceptance policy.
- **Smallest resolution:** Define one host equivalence rule and use it in the planner and the acceptance policy. Windows: case-fold. macOS: normalization-insensitive comparison. Test a spaced non-ASCII directory and one equivalent alternate spelling. Reject both before any write.
- **Secondary liabilities:** Canonical NFC renames user-facing path bytes. Compare without rewriting unless the plan says so.
- **Acceptance:** The three-host create, generate, and capture fixtures include one non-ASCII path. The colliding spelling fails with a stable path code and zero writes.

### IC-09 — Default Windows Flutter is a batch shim, and the literal-argv guard does not see it

- **Category:** Required contract clarification
- **Severity:** Major
- **Affected scope:** GX-CLI-02, CLI-06, CLI-46, CLI-47. Package: `vf_cli`.
- **False compromise:** None in the design. The design requires literal SDK arguments and Windows subprocess semantics. The checkout only half-enforces them.
- **Locator:** `process_runner.dart` lines 26–35 refuses `.bat` and `.cmd` only when that suffix is in the executable string, and warns that Windows may shell batch files. Create still starts `'flutter'` (`project_generator.dart` lines 269–274). Doctor has no `--flutter` override (`doctor_command.dart` lines 12–18). Inventory line 122 requires the same Flutter override on every Flutter command. The create, run, build, and test rows do not list that flag.
- **Consequence:** A default Windows `flutter.bat` either fails to start or runs through a shell. A shell breaks the literal argv proof for paths with spaces.
- **Smallest resolution:** Resolve one native executable, record its path and version in the plan, and refuse batch and cmd with a remedy. Thread `--flutter` through doctor, create, run, build, and test.
- **Secondary liabilities:** Users must pass the native shim once on Windows. Doctor has to print that path.
- **Acceptance:** A Windows create whose executable path contains a space uses `runInShell: false` and the child receives the same argument list the plan stored.

### IC-10 — Initializing an existing Flutter app has no command and no deferral

- **Category:** Required contract clarification
- **Severity:** Nit
- **Affected scope:** Get CLI journeys versus the deferred surface. Package: `vf_cli`.
- **False compromise:** The researched journey was dropped without a disposition. That is an omission, not a chosen trade-off.
- **Locator:** `getx-cli-analysis.md` line 5 lists initializing an existing project among workflows worth preserving. Inventory lines 183–185 defers upgrades, migration, marketplace, shell hooks, executable generators, and remote MCP writes. It does not mention adopting an existing app. Create defaults to a new destination (`design_draft.md` line 580).
- **Consequence:** A developer with a Flutter app already on disk has no documented VF command. Acceptance consumers are generated, so this does not block those lanes.
- **Smallest resolution:** Add one sentence to the deferred surface: adopting an existing Flutter app is out of 1.0. Do not add `vf init` in this design.
- **Secondary liabilities:** None if it stays deferred.
- **Acceptance:** The deferred list names that journey. The 56-row count stays unchanged.

### IC-11 — Pipe-grouped invocations are easier to skip than slash-grouped ones

- **Category:** Non-blocking improvement
- **Severity:** Nit
- **Affected scope:** CLI-50 and CLI-55. Package: `vf_cli` tests.
- **False compromise:** None.
- **Locator:** Inventory line 114 requires independent exercise of slash forms. CLI-50 and CLI-55 use pipes. Their assertion text does mention the separate modes.
- **Smallest resolution:** State that every pipe alternative is its own assertion, same as a slash.
- **Secondary liabilities:** More test rows, no product change.
- **Acceptance:** Inspect list, overview, and events, and MCP serve versus discover, each have a failing test if that mode is absent.

## Rubrics with no false compromise

- **Connected page versus the file transaction.** The design keeps one host planner and one command. The checkout gap is IC-06, not an accepted loss of wiring.
- **Crash recovery versus the current transaction.** The design adds a durable journal and a sibling stage. It does not treat the in-memory backup list as crash safety. IC-05 is the implementation gap.
- **Windows support.** The design requires a real runner and says BLOCKED without it. IC-07 records the missing proof.
- **Runtime plugins versus host generators.** `vf_plugin_sdk` stays on `vf_contracts` and `vf_core`. Host planning stays in `vf_cli`. The import wording is IC-03.
- **Import cleanup and `vf clean`.** `getx-cli-analysis.md` line 20 keeps cleanup out of connected generation and points SDK cleanup at Flutter. No missing-command defect.
- **Guarded rename and remove.** CLI-43 stays proof-gated. GX-CLI-01 is P2 and editor-assisted until the fixture proves ownership. That is an explicit bound, not a compromise.
- **Unhandled failure as mere logging.** Section 4.4 distinguishes rejection, rollback, recovery pending, commit, and later optional-step failure. The missing piece is machine encoding (IC-04), not the state model.

## Evidence limits

Source and the cited docs were read. No product tests, analyzer, or CLI process were run. Behavior above is what the source and the checked-in tests encode.

These supplied files were not read line by line. No finding depends on an unseen sentence in them: workspace `AGENTS.md`, `ARCHITECTURE.md`, `PLAN.md`, `ROADMAP.md`, the full `requirements-traceability.md` beyond the VF1-CLI and VF1-EXT rows, the full verification matrix beyond its CLI and GX-CLI rows, `getx-issue-coverage.json` beyond GX-CLI-01 through GX-CLI-05 and the sample counts, `mvp-verification.md` beyond the standalone-CLI mention, `required_cases.json` after the sampled CLI and Android run rows, `reviews/concepts/synthesis.md` beyond B4 and the CLI verification bullets, `package-dependency-graph.md` beyond the `vf_cli` edges, and `DECISIONS.md` beyond D11 and the VF1-A rows. `vf-1.0-acceptance.md`, the command inventory, `getx-cli-analysis.md`, and all six design sections were read.

## Scope verdict

Close IC-01 and IC-03 in the design before cutting implementation tasks. They are the contradictions that would let a subprocess-free preview, a byte-exact apply, a private page generator, and an independent author diverge. IC-02 needs one contract sentence so the first-party path does not hide dependency resolution. IC-04 through IC-09 are implementation and host-proof work against the current runner. They do not require dropping approved commands. IC-10 and IC-11 are dispositions and test wording.
