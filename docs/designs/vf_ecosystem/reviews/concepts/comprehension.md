# Comprehension review — VF 1.0 concepts

**Mode:** BRAINSTORM. Concepts altitude. This lane compares GetX and Get CLI ergonomics with VF quick start, scriptable creation, connected pages, typed routes, developer errors, and current-project page maintenance.

**Review status:** Complete. Every common input and every comprehension-lane source listed in the packet was read. No required input was missing.

**Prior transcript access:** None. This session started from the delegated review assignment, the repository instructions, the installed persona, and the five standards. It did not receive or search a parent transcript, another reviewer's output, or memory.

**Lane result:** No blocking architectural issue. A fresh reader can follow the intended outcome: a full starter from a short create flow, then one command that adds a page the developer can open. The same reader cannot yet state the command they type, the error they see, or what a cold link does with arguments. The formal design can close that on the existing create command, feature scaffold, write transaction, and route declaration.

Task-log PASS rows are historical MVP evidence. They do not prove the 1.0 developer path.

## What a fresh reader can reconstruct

VF 1.0 wants GetX's short path with VF's own contracts. Quick Start collects project identity, defaults to a full feature-first app on Android, iOS, and Web, and uses the same validated model as flags and a config file. `vf generate page products` is supposed to add a page, a route-scoped controller, a typed route, a small reactive example, and tests, registered so the page opens without a menu edit. Official and community generators share one declarative plan and one preview-and-apply transaction. Rename and delete of an existing page are explicitly undecided and stay separate from version migration.

The current checkout does a narrower job. `vf create <name>` never reads the terminal. It derives a display name, defaults the organization to `com.example`, and asks Flutter for Android, iOS, and Web. `vf generate feature <snake_case>` writes a stateless page and a widget test through the file transaction. It registers no route and no controller. Failures of that command stay prose on stderr, including when `--json` is set.

## Findings

### 1. The connected page is not yet a command, and today's generator leaves a page the developer cannot open

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Dimension:** UX and developer ergonomics
- **Evidence:** The brief's confirmed short path is an immediately navigable page, route-scoped controller, typed registration, reactive example, and tests (`concepts_brief.md`, Connected page generation, and the confirmed decision list). The call `VF.router.push(ProductsRoute())`, the file layout, the aggregate registration, and the flags are still candidates in that section. The installed command group has one subcommand, `feature` (`packages/vf_cli/lib/src/commands/generate_command.dart`). `FeatureScaffold.generate` writes `lib/features/<name>/<name>_page.dart` and a widget test, and stops (`packages/vf_cli/lib/src/project/feature_scaffold.dart`). `VfRouteDefinition` is a path, an optional name, and a builder (`packages/vf_flutter/lib/src/route_definition.dart`). D14 already allows optional typed routes without a mandatory build step (`DECISIONS.md`). Get CLI's valued workflow is a named screen with framework wiring (`docs/research/getx-cli-analysis.md`, Developer workflows worth preserving). GX-CLI-03 is P0 because a generation error and a success report must not describe the same run (`docs/research/getx-issue-coverage.json`, `GX-CLI-03`).
- **Usability friction:** A developer who follows the brief types `vf generate page products`. A developer who follows the installed CLI types `vf generate feature products` and receives a widget that no router opens. The success line `Generated feature products` reads as a finished feature. Two implementers can also choose different public URLs for `vf generate page products --feature=catalog`: `/products` or `/catalog/products`.
- **Implications:** The outcome that competes with Get CLI is the navigable page. An unwired page recreates the orphaned-wiring problem that page-maintenance requests describe, before any rename command exists. A second writer beside `GeneratedFileTransaction` would split the conflict and rollback behavior the tests already cover.
- **Owner decision:** The public path of a page placed in an existing feature. Recommended outcome: the page name is the path (`/products`). `--feature=catalog` selects the folder and the one registration file. A path that differs from the page name is an explicit flag. This changes the URL a deep link opens.
- **Recommendation:** Freeze one short-path invocation in the formal design and implement it by extending `FeatureScaffold` and `GeneratedFileTransaction`. Emit ordinary typed Dart and one registration update in that same transaction. Keep a separate build step off the default path, matching D14 and the brief. On success, print the files, the public path, the typed call, that the menu was left unchanged, and whether a running session needs a hot restart. Map `vf generate feature` onto that same planner, or remove it, so the installed command cannot report success for an unwired page.
- **Ergonomic requirement:** One command, one registration source, one status. The developer can open the new page from the printed call without editing a second list.
- **Required future evidence:** On a disposable full consumer, the generated page compiles, opens, constructs a new controller per open instance, and disposes that instance's resources. A forced registration failure leaves developer-owned files unchanged, prints only failure, and a retry does not duplicate the route. Record GX-CLI-03 from that run. Prototype the printed call against the existing route declaration before locking the method name.

### 2. Quick Start still has the Get CLI stall shape unless defaults accept Enter

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Dimension:** UX and developer ergonomics
- **Evidence:** Quick Start "asks for" the project name, a derived display name, an organization defaulting to `com.example`, and a destination defaulting to the working directory plus the project name, then later previews and confirms (`concepts_brief.md`, Interactive and scriptable project creation). Command forms such as `--interactive`, `--non-interactive`, and `--config` are provisional there. Installed `CreateCommand` requires one positional name and reads no terminal (`packages/vf_cli/lib/src/commands/create_command.dart`). Display names are already title-cased from the package name, so `my_app` becomes `My App` (`environment_manifest.dart`, `EnvironmentManifest.defaults` and `_titleCaseProjectName`). GX-CLI-05 is P0: create prompts stalled at organization or project name, with 27 and 16 comments on the two threads (`getx-issue-coverage.json`, `GX-CLI-05`; `getx-cli-analysis.md`, prompt-stall rows). The tracker states that the wizard and cross-host input evidence are pending.
- **Usability friction:** A reader cannot tell whether Quick Start is one confirmation or a sequence of blocking questions. Get CLI's organization prompt is the reported stall. VF names that same field as something the wizard asks. Empty input, Enter, cancel, and EOF have no stated result. Noninteractive mode is required to avoid terminal reads, and the interactive side of the same fields is unspecified.
- **Implications:** The confirmed product outcome is a full modular starter after identity defaults. A multi-prompt wizard can still meet that outcome. A wizard that waits with no accepted default does not. Scripted creation and the wizard diverge if the preview is the only place a default exists.
- **Recommendation:** Quick Start asks for the project name, shows one preview, and confirms once. The preview uses the implemented derivation and defaults: display name, `com.example`, destination, Android, iOS, and Web, full composition, and the three environments. Enter accepts the visible value on every line. Cancel and EOF print a remedy and write nothing, including no `flutter create`. Custom Setup is how a developer changes those values. Flags override the config file, and the config file overrides defaults, as the brief already says.
- **Ergonomic requirement:** Every interactive field shows its default. Enter accepts it. Noninteractive mode and end-of-file never block. The human result includes a replay command or config that reproduces the same plan.
- **Required future evidence:** GX-CLI-05 on each declared CLI host: cancel, EOF, invalid name, and closed stdin. Assert no project directory and no Flutter invocation before confirmation. Assert a `--json` or config replay of the accepted preview matches the interactive plan, including a path that contains spaces.

### 3. A failed create or generate does not speak one machine result

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Dimension:** UX and developer ergonomics
- **Evidence:** `CommandResult.usageError` exits 64 and `CommandResult.failure` exits 1 (`packages/vf_cli/lib/src/command_result.dart`). Module mistakes name the legal modules (`module_selection.dart`). Project-name issues include a correction (`environment_manifest.dart`, `EnvironmentValidationIssue`). Transaction conflicts name the path and say to choose another name or move the path (`generated_file_transaction.dart`). The feature test expects exit 1, null stdout, and that prose on stderr even for `--dry-run --json` (`packages/vf_cli/test/feature_scaffold_test.dart`, conflicting-content test). `inspect` already returns a JSON error object on stdout and leaves stderr empty in JSON mode (`inspect_command.dart`, `_failure`). Create and generate do not. The CLI spec requires a stable human and JSON contract and no ANSI in machine output (`docs/cli/README.md`, Initial CLI milestone and CLI acceptance). GX-CLI-03's upstream reports include an error followed by an existing-name message, and success output beside an error.
- **Usability friction:** A script that passes `--json` still has to parse English sentences. A human and a script can disagree about whether the command wrote files. Create, generate, doctor, and inspect already use different failure shapes.
- **Implications:** AI and CI creation is part of the 1.0 workflow. Prose-only failures make the "scriptable equivalent" of a wizard depend on exit codes alone. Exit codes remain useful. They do not carry the field or the remedy.
- **Recommendation:** For create and generate, reuse the existing split: JSON mode writes one object to stdout and leaves stderr empty; human mode writes the remedy to stderr. On failure the object carries a status, the exit class, the field when there is one, the remedy, and an empty written-file list. Keep the current 0 / 1 / 64 classes. Extend the transaction's conflict list into that object. Do not add a second diagnostic protocol for generator errors.
- **Ergonomic requirement:** The printed status and the filesystem describe the same outcome. Failure names the next legal action. Machine output contains no prompt and no color.
- **Required future evidence:** Failed validation, conflict, and mid-write rollback for both create and page generation, with and without `--json`, on a closed stdin. Assert stdout and stderr follow the mode, the exit code matches the class, and a retry after the cause is removed writes each path once. Cover the same cases in the Windows CLI-host lane from the acceptance policy.

### 4. Process-local route arguments have no cold-link behavior

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Dimension:** UX and developer ergonomics
- **Evidence:** The brief says only URL-encoded values can be reconstructed from a deep link, and that the design must state what happens when process-local arguments are unavailable (`concepts_brief.md`, Connected page generation). `NavigationRequest.toJson` returns null, and its comment says the command identity and arguments are process-local (`packages/vf_router/lib/src/navigation_request.dart`). The tool evaluation records that GoRouter builder `$extra` is outside the URL (`generation-tools.md`, go_router_builder row). The connected-page checks require typed parameters (`concepts_brief.md`, the verification paragraph of Connected page generation).
- **Usability friction:** A developer who generates a page with an argument learns the happy call and then loses that argument on a refreshed or shared link. The page can crash, render blank, or show a defined empty state. The brief leaves those as different products.
- **Implications:** This is the developer-facing form of cold-link readiness. Shipping arguments in the default page generator without a visible missing state repeats a class of navigation surprise the GetX sample already records for protected and direct links.
- **Owner decision:** Whether the 1.0 page generator offers process-local arguments. The product outcome changes for the person who opens the link and for the developer who reads the generated page.
- **Recommendation:** Keep the default generator to path and query parameters, which a cold link can carry. Leave process-local arguments out of the short path. If a later flag adds them, the generated page contains an explicit unavailable branch, and the success text says a cold link cannot restore them.
- **Ergonomic requirement:** A generated route tells the developer which values survive a new process. The running page shows that state without a framework exception.
- **Required future evidence:** A generated route with a path or query parameter opens from a cold link on Web and from an in-app call, with the same controller inputs. A prototype that adds a process-local argument shows the documented unavailable branch after a refresh and does not apply the value to a different route instance.

### 5. Current-project page maintenance needs a seam; automated rename and delete are a separate product choice

- **Category:** Required VF 1.0 functionality for the documented seam. Deferred functionality for a mutating rename or delete command, unless the owner selects that command.
- **Severity:** Major
- **Dimension:** UX and developer ergonomics
- **Evidence:** The brief reopens rename and deletion as a review focus, separate from `vf upgrade` and migrations (`concepts_brief.md`, GetX community evidence, and the review-focus decision). The CLI spec lists page rename and removal as under design review (`docs/cli/README.md`, command table). GX-CLI-01 is P2. The sampled requests had zero comments and one reaction, and the tracker keeps general automated refactoring provisional (`getx-issue-coverage.json`, `GX-CLI-01`; `getx-cli-analysis.md`, rename/delete row). The pre-release policy defers upgrade, migration, and historical templates (`ROADMAP.md`, Pre-release development policy). The current transaction refuses a destination whose content differs. It does not rewrite references.
- **Usability friction:** Once generation writes a route registration, a mistyped page name is no longer a single file. A developer who looks for `vf generate page --rename` finds an open question. A developer who edits by hand needs to know the one file that owns the route.
- **Implications:** Connected generation increases the cost of a wrong name. Low upstream demand supports deferring a general rewrite. It does not support hiding the registration. Shipping both a mutating rename command and cross-version migration would mix the two policies the brief keeps apart.
- **Owner decision:** Whether 1.0 applies automated page rename or deletion. The outcome changes: the product either rewrites project files or it tells the developer which file to edit.
- **Recommendation:** Keep automated apply out of 1.0. Name the single registration file in the page-generation success text. Document the manual removal and rename steps against that file and the page directory. A later dry-run that lists references can be added on the same transaction if a narrow prototype proves it refuses ambiguous edits. Leave symbol-wide rewrite, three-way merge, and `vf upgrade` deferred.
- **Ergonomic requirement:** After the short path, a developer can remove or rename the generated page without leaving a registered route behind, using the documented seam.
- **Required future evidence:** A sample project whose generated page was edited by hand still has one registration after the documented procedure, and an intentional conflict refuses the change. If the owner selects automated apply, the narrow prototype must preview the route, references, and files, refuse an ambiguous edit, and preserve user edits when the write fails. That evidence is GX-CLI-01. It is not evidence for version migration.

### 6. "Native alternative" is undefined, and a composition without a router cannot keep the short path

- **Category:** Required VF 1.0 functionality
- **Severity:** Major
- **Dimension:** UX and developer ergonomics
- **Evidence:** Page generation checks the selected composition before writes. "An explicitly requested native alternative is valid when supported." Otherwise the CLI explains the missing capability and how to proceed, and it preserves exclusions (`concepts_brief.md`, Connected page generation). The phrase is not defined in the brief, the CLI spec, or the glossary-level sections of the architecture. The same section uses `local_auth` as an early external-dependency proof. The acceptance policy uses biometrics as an example of a per-target native claim (`vf-1.0-acceptance.md`). A minimal composition has an empty module list (`module_selection.dart`). The confirmed short path applies to the default full project.
- **Usability friction:** A reader can take "native alternative" as a platform plugin, a replacement router, or a permission to write a page without navigation. Those produce different errors and different files. `local_auth` also appears as a generator example and as an early flow, so a reader can think Quick Start installs biometric login. Commerce remains the acceptance journey (`concepts_brief.md`, Overview and Alternatives weighed).
- **Implications:** The capability check is the developer's protection against a page that claims to be navigable in a project that excluded the router. Adding an excluded module during page generation would break the exclusion the developer already chose.
- **Owner decision:** What an explicit native request may change, and what page generation does when the composition has no router. Both change the files the developer receives.
- **Recommendation:** Define a native request as a named platform capability, such as the biometric package used for the early proof, allowed only when every selected target supports it. It does not restore an excluded VF module. When the typed route needs the router and the composition excluded it, write nothing and print the missing module plus the composition command that would add it. Keep widget-only generation behind an explicit flag if the formal design still wants it. In the next draft, call `local_auth` the Flutter package used as a fixture, and keep VF Commerce as the only acceptance app.
- **Ergonomic requirement:** The error names the missing capability and one next command. The command does not change composition as a side effect of generating a page.
- **Required future evidence:** A minimal or custom consumer that excludes the router exits with the remedy and an empty written-file list. A full consumer still gets the navigable page. A requested native capability that the target does not support writes nothing and names the unsupported target. The `local_auth` fixture stays outside the Quick Start default graph.

### 7. The command catalog describes three different CLIs

- **Category:** Non-blocking improvement
- **Severity:** Nit
- **Dimension:** UX and developer ergonomics
- **Evidence:** `docs/cli/README.md` titles the command table "Proposed command groups (not yet executable)" and says the initial scope includes one additive feature generator. Create and `vf generate feature` are implemented and covered by tests (`STATUS.md`, P5.1a, P5.1b, P5.2a; this report does not treat those rows as 1.0 proof). The brief adds provisional create forms and example generator commands (`concepts_brief.md`, Interactive and scriptable project creation, and Community generator contracts). `PLAN.md` Phase 5 lists a broader generator set as later work.
- **Usability friction:** A new teammate cannot tell which document names the command to type. Example commands such as `vf generator add` read as a contract because they sit beside the short path.
- **Implications:** The formal design can freeze the short path and still leave authors copying a stale table. That is a documentation defect, not a second architecture.
- **Recommendation:** When the short-path commands are frozen, replace the CLI table with three labeled groups: commands the checkout runs, the 1.0 create and page commands, and examples that are not commands yet. Point Phase 5 and the concepts brief at that table.
- **Ergonomic requirement:** One command table is the developer contract. Examples stay marked as examples.
- **Required future evidence:** A reader can execute the 1.0 rows from that table against a generated app and can see that the example rows are absent from `vf --help`.

### 8. Custom Setup can bury the first successful app

- **Category:** Non-blocking improvement
- **Severity:** Nit
- **Dimension:** UX and developer ergonomics
- **Evidence:** Custom Setup is "progressive questions" about composition, architecture, platform, environments, localization, theme, development and AI tooling, tests, and community extensions (`concepts_brief.md`, Interactive and scriptable project creation). Quick Start already defaults the full modular starter, three environments, English with Arabic and RTL available, themes, IDE files, Makefile, tests, DevTools, and read-only MCP. Desktop targets are added to Custom Setup as their support is verified. The acceptance policy still requires all six application targets, with desktop evidence narrower than Commerce (`vf-1.0-acceptance.md`).
- **Usability friction:** The topic list is longer than the job of creating the first app. A reader cannot see which question appears before a project exists, or that Quick Start's three platforms are intentional while desktop acceptance remains a later host-and-target proof.
- **Implications:** Putting AI skills, community extensions, or unverified desktop targets in front of the first compile recreates a long prompt sequence. The confirmed Quick Start outcome already avoids that.
- **Recommendation:** Custom Setup stays optional after the Quick Start preview. Each of its questions defaults to the Quick Start value. The formal design lists those questions in order. Desktop choices appear with a separate host-tool report, and only once that target's support evidence exists.
- **Ergonomic requirement:** The first app does not depend on answering the extended questionnaire.
- **Required future evidence:** A scripted Quick Start and a Custom Setup that accepts every default produce the same module list, platforms, and environments.

### 9. The post-create summary is specified and still a one-line result

- **Category:** Implementation or prototype verification
- **Severity:** Nit
- **Dimension:** UX and developer ergonomics
- **Evidence:** The brief requires the finished command to print location, modules, environments, validation, missing tooling, and the relevant run, generate, inspect, logging, DevTools, and MCP instructions, plus a replay form (`concepts_brief.md`, Interactive and scriptable project creation). Installed text success is one sentence with the project path, environment names, and overlay count (`create_command.dart`, `_renderTextSummary`). JSON success lists composition, modules, platforms, environments, and files. Dry-run returns before `flutter create` (`project_generator.dart`, `generate`). Retained MVP evidence covers installed creation and dry-run file safety. It does not cover the wizard summary.
- **Usability friction:** After creation, the developer still has to know `vf run`, inspection, and the three environments from another document. The brief already assigns that guidance to the command.
- **Implications:** This is a copy and output gap on a clear requirement. It does not need a new architecture. Inspection stays the existing read-only development session. The summary may point at it. Page generation may call the existing logging hooks. Neither command needs a new inspection surface, a credential read, or a production endpoint.
- **Recommendation:** Teach the human and JSON summaries to carry the replay line and the next commands once Quick Start exists. Keep dry-run free of Flutter invocation and dependency installation, as it is today.
- **Ergonomic requirement:** The first screen after creation tells the developer how to run, generate a page, and inspect, and how to repeat the same create.
- **Required future evidence:** A recorded Quick Start transcript and the matching `--json` plan. Assert the replay command regenerates that plan and that dry-run creates no directory.

## Standards at concepts altitude

The feature-spec alternatives rule is met for rendering and prompts by `generation-tools.md` and `getx-cli-analysis.md`, which the brief links. The brief's own "Alternatives weighed" section does not carry those reasons. The formal design should point the short-path choice at those comparisons. This review does not treat the brief as a failed implementation specification.

Heilmeier objectives, current practice, and the new approach are readable for this lane. Cost and timeline are outside the comprehension question. Zoom-out favors the existing Flutter scaffold, write transaction, and route declaration over a new generator stack. Re-implementation and implementation-readiness detail, including exact flags and error schemas, belong to the section-approved design. The contracts above are the decisions that design has to lock so an implementer is not choosing the developer experience.

## Evidence boundaries

**Implemented behavior.** Noninteractive `vf create` with organization, output directory, full, minimal, and custom module selection, dry-run, and JSON success. Flutter receives a literal argument list for Android, iOS, and Web. Display name and `com.example` are derived. `vf generate feature` writes a page and a widget test. The transaction checks paths, symlinks, conflicts, and rollback. Usage errors exit 64 with a correction. Several create failures name the offending path and clean up a directory the command created.

**Retained test evidence.** `feature_scaffold_test.dart` covers the unwired page, JSON dry-run, conflicts, rollback, and name validation. `project_generator_test.dart` and `module_selection_test.dart` cover create planning, unsafe paths, and module errors. `cli_runner_test.dart` covers help and unknown-option behavior. These tests do not open a generated route, run a wizard, or close stdin on a prompt.

**Implementation gaps.** Interactive Quick Start, config-file create, connected page generation, typed route emission, machine-readable create and generate failures, the post-create replay summary, and any current-project rename or delete workflow.

**Platform gaps.** Quick Start's three targets are the implemented create set. Desktop application targets and the Windows and Linux CLI hosts are acceptance work, not current create behavior. The feature symlink test is skipped on Windows. Android and IDE launch evidence remains deferred under D30. None of those gaps changes the developer-contract findings above.

**Inspection boundary for this lane.** 1.0 comprehensive inspection remains the existing authorized, redacted, read-only development session already shared by the CLI, DevTools, and host MCP. Create and page generation may mention that session and may emit the runtime's existing diagnostics. They do not widen inspection, read credentials, or expose a production endpoint.

## Inputs read

**Persona and standards**

- `$HOME/.codex/plugins/cache/egm/egm/0.1.1/agents/comprehension.md`
- `feature-spec-standard.md`, `heilmeier-standard.md`, `zoom-out-standard.md`, `re-implementation-standard.md`, and `implementation-readiness-standard.md` in that plugin's `resources/document_standards/`
- Repository `AGENTS.md`
- `docs/designs/vf_ecosystem/reviews/concepts/review_input.md`

**Common inputs**

- `docs/designs/vf_ecosystem/concepts_brief.md`
- `docs/designs/vf_ecosystem/vf-1.0-acceptance.md`
- `ARCHITECTURE.md`, `DECISIONS.md`, `PLAN.md`, `ROADMAP.md`, `STATUS.md`
- `docs/testing/mvp-verification.md`, including the internal closeout
- `docs/designs/v_cli_flutter/v_cli_flutter.md`, Post-MVP work and release gates
- `docs/research/getx-community-analysis.md`, `getx-feature-comparison.md`, `getx-cli-analysis.md`
- `docs/research/getx-issue-coverage.json`, read for GX-CLI-01 through GX-CLI-05 and the surrounding case structure. Non-CLI cases were not used as this lane's evidence.
- `regression_tests/getx/README.md`
- `docs/designs/vf_ecosystem/generation-tools.md`

**Comprehension-lane source**

- `docs/cli/README.md`
- `packages/vf_cli/lib/src/commands/create_command.dart`
- `packages/vf_cli/lib/src/commands/generate_command.dart`
- `packages/vf_cli/lib/src/commands/generate_feature_command.dart`
- `packages/vf_cli/lib/src/project/feature_scaffold.dart`
- `packages/vf_cli/lib/src/project/project_generator.dart`
- `packages/vf_cli/lib/src/project/generated_file_transaction.dart`
- Related behavior read to check the claims above: `command_result.dart`, `module_selection.dart`, `environment_manifest.dart`, `environment_validation_issue.dart`, `inspect_command.dart` `_failure`, `packages/vf_flutter/lib/src/route_definition.dart`, `packages/vf_router/lib/src/navigation_request.dart`
- Related tests: `feature_scaffold_test.dart` (failure and rollback cases read; remaining cases identified by name), and the test names and roles of `project_generator_test.dart`, `module_selection_test.dart`, and `cli_runner_test.dart`
