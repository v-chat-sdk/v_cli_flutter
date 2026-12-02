# vf_cli

**Status:** Installed help, version, and `doctor` are verified on the local Dart and Flutter toolchain.

Classification: Independent host tooling / pure Dart.

Install the coordinated prerelease from pub.dev with `dart pub global activate vf_cli 0.1.0-dev.1`. The installed command is `vf`. For source development, activate the staged `vf_cli` package from a resolved checkout with `dart pub global activate --source path <staged-vf-cli>`. Verify the installation with `vf --version --json`. Flutter is required for application commands such as `create`, `run`, `build`, and Flutter tests. Reviewed project writes currently require macOS arm64 and qualified APFS. [Host verification](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/testing/vf-1.0-local-followup.md)

P1.1b verified the independent pure Dart package solve. P5.1a creates an early plain Flutter consumer before complete VF bootstrap. Later MVP tasks extend that consumer and prove the generated developer workflow. See the [Detailed Implementation](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Responsibility

Project creation, generators, capability and inspector management, flavors, developer workflows, inspection and MCP entry point. The [VF 1.0 command inventory](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/cli-command-inventory.md) records which commands are proposed and which are available in the checkout.

## Dependency boundary

The CLI uses `args` for command parsing and `yaml` for the run/build manifest reader. The inspection host uses the pure Dart `vm_service` client and VF diagnostic contracts. The pinned Dart formatter runs in memory for new official recipe output. Flutter SDK packages stay outside this package's dependency graph. Generated models and author kits use their declared package dependencies.

Follow ../../ARCHITECTURE.md. Do not add dependencies or change public contracts without coordinating with the lead agent. Candidate engines must be verified during Phase 0.

## Executable contract

| Invocation | Exit | Standard output | Standard error |
| --- | ---: | --- | --- |
| `vf --help` | 0 | Usage | Empty |
| `vf --version` | 0 | CLI package version followed by a newline | Empty |
| `vf --version --json` | 0 | One ANSI-free JSON line with `schemaVersion: 1` and `version` | Empty |
| `vf --unknown-option` | 64 | Empty | Argument error |
| `vf doctor [--project <path>] [--target <android\|ios\|web>] [--json]` | 0 or 1 | Read-only toolchain and project report | Empty |
| `vf create [<project_name>] [--setup <quick\|custom>] [--config <file>] [--dry-run] [--json]` | 0, 1, 64, or 130 | Creation summary or one JSON result | Human validation, generation, or cancellation error |
| `vf generate <recipe> [<input>] [--dry-run] [--json]` | 0, 1, or 64 | Reviewed preview or generated paths | Validation or generation error |
| `vf run [<env>] --device <id\|web-server> [--debug] [--jsonl]` | Flutter exit, 1, 64, or 130 on Ctrl-C | Flutter progress or typed JSONL events and a final result | Human-mode errors |
| `vf build <artifact> [--env <env>] [--debug\|--profile\|--release] [--json]` | Flutter exit, 1, 64, or 130 on Ctrl-C | Flutter progress or a result with artifact evidence | Human-mode errors |
| `vf test [<path>] [--name <pattern>\|--tags <expression>] [--json]` | Test exit, 1, 64, or 130 on Ctrl-C | Test progress or a structured result | Child diagnostics |
| `vf inspect [--list \| --events] [--session <id>] [--json]` | 0, 1, or 64 | Session metadata, snapshot, or one bounded event page | Text errors outside JSON mode |
| `vf mcp serve [--project <path>] [--session <id>]` | 0, 1, or 64 | Read-only MCP STDIO frames | Startup or selection errors |

The package entry point is `runVf(arguments, context: ...)`. `CommandContext` supplies the working directory, stdout and stderr writers, filesystem existence checks and a `ProcessExecutor`. `CommandResult` carries the exit code and the text for each output stream. Invocation errors are reported before command output.

`doctor` checks Dart and Flutter versions, validates a selected project by its `pubspec.yaml`, and checks Android platform-tools, Xcode or the installed Chrome binary when the corresponding target is selected. A failed required check exits 1 and includes a correction in the report. `--json` returns one object with `schemaVersion`, `status`, and checks with `id`, `status`, and `message`. Application builds, runs, and inspection have separate verification tasks.

The default `runProcess` accepts an executable and literal arguments, sets the child working directory, closes stdin and captures stdout and stderr. It returns the child exit code, including nonzero exits. A timeout terminates the direct child. VF can identify the installed SDK's `bin\flutter.bat` on Windows and invoke its cached Dart and Flutter tool directly. Other launchers must be native executables. Update `vfCliVersion` alongside the manifest version. The version contract test checks both formats against the manifest.

## Create a project and review environment changes

Run `vf create` in a terminal for Quick Start, or select `--setup custom` for additional choices. With a project name, VF uses supplied configuration and flags unless you request `--interactive`. Named flags override `--set` values, which override YAML values and starter defaults. `--output` selects an existing parent. `--git` opts into local repository initialization. A dry run reports the proposed project and checks that require the real scaffold. It creates no files and starts no child processes.

`vf commands create --json` shows the registered options. Finite commands that accept `--json` emit one versioned result, including parse and validation failures. Use `--non-interactive` in scripts. Explicit `--interactive` with machine output is a usage error. MCP reserves stdout for protocol frames.

New projects record `starterSourceVersion: 4` in `vf.selection.json`.
They include light and dark themes and follow the device theme by default.
The stock home screen has a theme menu. Compositions that include localization
also start in English and have a language menu with Arabic and a device
setting. The menu picks up extra locales from the active translation catalog. Both
menus update the running app. The active screen and its state stay in place.
With `storage.preferences` active, selections survive an app restart. Other
compositions keep them for the current app run.

Edit the generated `lib/utils/app_theme.dart` for colors and themes and
`lib/utils/app_translations.dart` for translations. The sample commands in
`app_preferences_menu.dart` show how to add controls to your own screens.
Use `AppPreferences.of(context).setThemeMode(ThemeMode.dark)` to select a theme,
`setLocale(const Locale('ar'))` to select a language, and `useSystemLocale()`
to follow the device again. The CLI preserves your utility edits in reviewed
operations.

Use `vf create my_app --no-appearance` to omit the appearance utilities.
YAML accepts `appearance: false`, and scripts can pass `--set appearance=false`.
The starter with appearance enabled includes `test/support/app_test_harness.dart`
and exposes
`withTestApp(tester, body, additionalModules: ...)`. It mounts the generated
app, supplies its root scope to the test and unmounts after the test. Tests
start with in-memory preferences unless they explicitly enable persistence.
Pass `ready: find.byType(MyPage)` when the test needs to wait for a specific
screen after the app shell mounts.

From a generated project, use `vf config show` for declared public settings, `vf config validate` to check mappings, and `vf capability list` to inspect declared providers and target support. The provider report separates declarations from local Pub resolution. A fresh starter can report pending resolution. For example, in a Web-only project:

```sh
vf env list --json
vf env add qa --from staging --role development --dry-run --json > env-plan.json
vf plan apply env-plan.json --approve <plan-id> --json
vf config validate --env qa --target web --json
```

Use the exact `planId` from the saved preview. The apply step verifies the affected files and launchers before writing. `vf env set` previews one mapped field, and `vf env remove` requires `--default <surviving-id>` when removing the current default. Public API URL and log level edits also have a `vf config set environments.<id>.<key> <value>` form.

Managed environment edits support intact VF starters that select Android, iOS, Web, or a combination of those targets. If Android and iOS share the generated Native debugger profile, the Android flavor and iOS scheme must match. To select an existing icon resource, supply a public setting such as `--set 'android_icon="@mipmap/qa_mark"'` or `--set 'ios_icon="QaAppIcon"'` on the matching target. The reviewed plan verifies those resources and retains the asset files when it removes an environment. Desktop environment mutations remain unqualified. The macOS arm64/APFS host supports reviewed publication. Native Windows and Linux publication require host verification.

## Handle files and render images

Every new Flutter project created by `vf create` declares `v_platform: ^4.0.0`
under `dependencies`. In an existing project that uses files or images, add
the same constraint to `pubspec.yaml` and run `flutter pub get`. The generated
`AGENTS.md` records the convention. Preview `vf ai init --dry-run --json` and
apply the reviewed plan to include it in a project's managed usage guide and
agent skill.

Convert a file to `VPlatformFile` at the app boundary and pass the resulting
holder through the app. Choose the constructor based on the source.

- Picked files on a browser or WASM target use `VPlatformFile.fromBytes(name: name, bytes: bytes)`.
- A file available at a native path uses `VPlatformFile.fromPath(fileLocalPath: path)`.
- A bundled asset declared in `pubspec.yaml` uses `VPlatformFile.fromAssets(assetsPath: path)`.
- A remote file uses `VPlatformFile.fromUrl(networkUrl: url)`. Resolve relative URLs against the app's configured media base before creating the holder.

Render a regular image with `VPlatformImageBuilder`.

```dart
import 'package:flutter/widgets.dart';
import 'package:v_platform/v_platform.dart';

Widget buildProductPhoto(VPlatformFile photo) => VPlatformImageBuilder(
  source: photo,
  width: 160,
  height: 120,
  fit: BoxFit.cover,
  semanticLabel: 'Product photo',
  config: VImageRenderConfig.thumbnail,
  errorBuilder: (context, error, stackTrace) => const Text('Photo unavailable'),
);
```

Use `VPlatformAvatarImage` for profile images, `VPlatformFilePreview` for
attachment previews, and `VPlatformImageProviderResolver` when an API needs
an `ImageProvider` for a decoration, preload or paint operation. For private
network images, set `isProtected: true` or use `protectedResolver` when the app
needs to obtain fresh authorized URLs or headers. Keep persistent caching off
for protected images by default. On Web, use same-origin media or configure
the media server to allow the app's origin. See the
[v_platform 4.0.0 guide](https://pub.dev/packages/v_platform/versions/4.0.0).

## Generate project code

Use `vf commands generate <recipe> --json` to inspect the available inputs. Official recipes include `feature`, `page`, `controller`, `service`, `repository`, `model`, `module`, `route`, `guard`, `localization`, `test`, `feedback`, `adapter`, `inspector`, `generator`, `template` and `recipe`. Connected generation verifies the starter, declared capabilities and source references. Typed routes encode URL fields separately from process-local arguments and results. For a connected page with a typed path and query, run from the project root.

```sh
vf generate page order --path '/orders/:id' \
  --param path:id:int --param 'query:tab:String?' --dry-run --json > order-plan.json
vf plan apply order-plan.json --approve <plan-id> --json
```

Saving a preview leaves the project files untouched. Review the paths and effects and pass the exact `planId` to apply. Apply rebuilds the plan from the current project. Changing an inspected source, JSON sample or managed registry requires a new preview. Model samples use project-relative paths, and their exact contents are represented by a digest. Models use the Dart SDK. Independent author kits are generated in named child directories.

On a version 4 project with state and routing, generate an editable searchable
list and its tests with `vf generate page products --pattern async-list --dry-run --json`.
The generated controller uses an injected loader and supplies sample data for a
fresh app. The page supports loading, empty and error states plus retry and
pull-to-refresh.

Use `vf generate feedback --dry-run --json` to preview a scoped feedback
utility at `lib/utils/app_feedback.dart`. Pass it a `VfScopedPresentation`
with the scope and target that own the presentation. The utility can show
messages, ask for confirmation and dismiss its own loading dialog. The recipe
leaves host mounting to the app. The built-in `VfPresentationHost` reads the
Flutter SDK Material localization resource from its navigator.

For an app in the VF checkout, add it to the root Dart workspace, set `resolution: workspace` in the app, and run `flutter pub get` before previewing. Keep the generated VF dependency constraints. Connected generation checks that the shared Pub resolution points to the expected local packages under `packages/`. Changes to the reviewed workspace inputs require a fresh plan.

Once you replace stock startup wiring, preview dependent recipes in an intact
starter and port the relevant files into your app. A temporary override for
unpublished VF packages should be added after generation, or use the shared
workspace to verify the original package declarations.

`vf capability disable <id>` previews a runtime change that keeps the installed packages. Use `--exclude` to request a custom composition that removes its unused dependencies, then resolve dependencies after applying the reviewed plan. A capability needed by generated wiring must remain available. `vf capability enable <id>` previews restoration or selection of a supported official provider.

## Author HTTP adapters and diagnostic inspectors

`vf generate adapter <name> --for http [--engine http]` creates an independent
`package:http` adapter. The kit supplies the typed `VfHttpClient` capability,
uses the generated app’s configured API base URL for relative requests, and
owns the client for the runtime’s lifetime. Run `dart test` in the generated
kit to exercise typed replacement, transport disposal, and the shared host
loopback conformance test. `--for cache [--engine memory]` creates the bounded
in-memory cache kit.

From a generated VF project, preview the adapter selection:

```sh
vf adapter select http community.example_http --source example_http/bundle.json --dry-run --json > adapter-plan.json
vf plan apply adapter-plan.json --approve <plan-id> --json
```

`vf inspector list` and `vf inspector info <id>` read installed inspector
metadata. `vf inspector add <source>` and `vf inspector remove <id>` produce
reviewed plans. Create a diagnostic-only bundle with `vf generate inspector`.
A newly generated inspector registers through public `vf_core` and
`vf_diagnostics` APIs.

If `vf.extensions.json` contains a legacy runtime plugin, back up the
project and use the previous VF CLI to preview `vf plugin remove <id>` and
apply that version’s reviewed removal. The current CLI stops when it detects
an installed legacy runtime plugin. An older inspector remains manageable
through `vf inspector`. Replace it with an updated bundle before removing its
SDK package source.

## Review project maintenance

From a verified generated project, use `vf project impact page <id>` or
`vf project impact feature <id>` to find affected declarations, references and
editor paths. Add `--new-name <name>` to inspect a proposed rename. The report
distinguishes typed references, literals, dynamic usage and external or unknown
references.

Use `vf project rename` or `vf project remove` to preview a change. Automatic
changes require exact managed source and complete proof within the supported
project scope. An intact stock connected page is eligible. VF preserves its
existing route URL on rename. When the proof is incomplete, use the reported
paths to make the change in an editor.

```sh
vf project impact page receipt --new-name checkout_receipt --json
vf project rename page receipt checkout_receipt --json > rename-plan.json
vf plan apply rename-plan.json --approve <plan-id> --json
```

An approved plan that changes packages reports committed files and pending
dependency resolution. Pass `--resolve-dependencies` on the original approved
apply to run Pub as a separate step. Add `--offline` to use cached packages.
Check both the file outcome and dependency readiness in the result. A Pub failure can leave the reviewed files committed,
so inspect the dependency result before retrying resolution.

`vf project recover --json` lists interrupted reviewed transactions. Use
`vf project recover --resume --transaction <id> --json` to settle a particular
record. A prepared record can be rolled back and a committed record can be
cleaned up. If recovery reports conflicting paths, keep the record and inspect
those paths before trying again.

## Run and build a generated project

Start from the project root. VF uses the project default when the environment
is omitted. It validates the selected environment and forwards public settings
as Dart defines. Android uses the selected flavor and iOS uses the selected
scheme. Web and desktop use the same public settings without a native flavor.

```sh
vf run dev --device <exact-device-id> --debug
vf run --device web-server --jsonl
vf run dev --device web-server --no-pub --no-web-resources-cdn --jsonl
vf run staging --device web-server --target lib/inspection_probe.dart
vf build apk --env dev --release
vf build ios --env staging --debug --simulator
vf build ios --env prod --release --no-codesign
vf build web --env prod --profile --json
```

Use `flutter devices --machine` to find the exact device ID. Web runs use a
loopback address. A host override for a managed environment must match its
declared address. Use `--web-port` to select a local port. In JSONL mode, a
matching ready event carries the Web origin and one final result records the
exit. Press Ctrl-C to stop the Flutter child. The debug endpoint is available
to the private inspection callback.

After resolving dependencies, use `--no-pub` to reuse that resolution.
For `web-server`, `--no-web-resources-cdn` serves the engine resources cached
with Flutter. Requests made by the app still follow its own configuration.

Open the exact reported `webOrigin`, including its address spelling and port.
The runtime compares browser origins. A mapped IPv6 address and its IPv4
counterpart are separate browser origins even when they reach the same listener.

Build artifacts are `apk`, `appbundle`, `ios`, `ipa`, `web`, `macos`,
`windows` and `linux`. Builds default to release. Choose one mode with
`--debug`, `--profile` or `--release`. iOS simulator builds require debug.
`--no-codesign` applies to iOS device builds. IPA export uses the project's
existing signing configuration. JSON results report the child exit and
project-relative paths for changed artifacts. Unchanged outputs have an
explicit status and an empty path list.

Generated VS Code and IntelliJ configurations expose Native and Web entries for each environment. Select one matching Flutter device for Native entries. IntelliJ Web entries use the bundled Shell Script runner with `vf` and `flutter` on the terminal's `PATH`, then report the local URL to open in the browser. The generated Makefile accepts an exact device ID through `make run-dev DEVICE=<id>` or `DEVICE=web-server`. VF passes the validated Android flavor or iOS scheme to Flutter and to the starter's runtime identity check.

The launch process streams child output and provides typed start, ready, page URL, debug endpoint, and stop events to host tooling. The debugger connection stays in the private callback. Console output shows the local app origin and redacts debugger URLs. Platform builds, browser interaction and debugger attachment each have their own acceptance checks.

When inspection is enabled in the running debug app, `vf run` verifies the
runtime before publishing a local session under the ignored `.vf/sessions/`
directory. Access is restricted to the machine user. A clean stop removes the
owned session record.

In an interactive debug run, type `r` then Enter to reload, or `R` then Enter
to restart when Flutter advertises support. Host JSONL capture reports
`connected`, `disconnected`, or `interrupted` and writes the received events
to `.vf/logs/<session>/`. Each directory has a manifest that records the
application, environment, instance, session and detectable sequence gaps.

## Run tests

```sh
vf test
vf test 'test/checkout screen_test.dart' --name 'displays the order' --json
vf test --tags 'smoke && !slow'
vf test integration_test/checkout_test.dart --integration --device <exact-native-id>
```

Host tests run without a device. VF uses the project’s existing package
resolution and selects the Dart runner for a Dart package or Flutter for
a Flutter app. A managed Flutter project can select public settings with
`--env`. Native integration requires the Flutter SDK's `integration_test`
dependency and an exact supported physical device. JSON results retain the test
exit and include counts when the complete stock test reporter supplies them.

## Inspect a local session and read retained logs

```sh
vf inspect --list --json
vf inspect --overview --session <id> --json
vf inspect vf.scopes --session <id> --scope <owner-id> --limit 25 --json
vf inspect --events --session <id> --after 0 --limit 25 --json
vf trace <operation-id> --session <id> --json
vf diagnose --section vf.scopes --session <id> --json
vf report --session <id> --json
vf devtools --session <id> --json
vf logs --session <id> --after 0 --limit 25 --json
vf logs --session <id> --follow --jsonl
vf logs --session <id> --event-jsonl
vf logs --session <id> --follow --event-jsonl
```

`--event-jsonl` writes one canonical VF event per stdout line for an explicitly
selected session. A finite export requires a closed capture and reads all the
remaining pages. Use `--follow` for a running session. An interrupted capture,
gap, or dropped record fails the export. In CI, check the exit code before using
the exported file. [Vector and Logdy workflow](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/observability/README.md#view-vf-events-in-vector-and-logdy)

Fresh starters have independent `log_console` and `log_export` environment
settings. Preview each change with `vf env set prod log_console true --json`
or `vf env set prod log_export true --json`, then apply the reviewed plan. VF
projects them as `VF_LOG_CONSOLE` and `VF_LOG_EXPORT` in the public dotenv file.
Console output defaults off for production and on for other roles. Export
defaults off and enables the `eventSinks` you pass to `createApp` or `startVf`.
`VF_LOG_LEVEL` controls admission, with `warning` in the generated production
environment. A sink can apply its own stricter minimum. Development `vf run`
host capture uses the inspection policy.

Live reads use the project's validated environment role, the selected runtime
identity and the named client on one authenticated loopback connection.
Use an exact session ID when several sessions match. These reads require the
role-aware v2 handshake. Production debug inspection requires explicit project
opt-in and grants neither MCP nor automatic capture.

Use `--scope` for an exact snapshot row owner or event scope ID. To resume a
page, pass its `nextCursor` object as one shell-quoted JSON argument to
`--cursor` with the same view and scope. `--after` is the numeric event-only
alternative.

A host capture retains segments and an index under `.vf/logs/<session>/`.
By default, capture rotates at 1 MiB or one hour of host wall-clock age when
the next event is written, and keeps up to five committed segments per
session. The project budget is 128 MiB of logical file bytes and 64 capture
directories. Capturing stops safely if the budget or storage checks fail.
Existing captures stay available within their recorded bounds. Supported
private storage is currently qualified on macOS arm64 with APFS.

A retained page includes its available cursor and any gap in the captured
range. Follow stays on the selected identity and reports a closed or
interrupted capture after draining committed pages. Ctrl-C cancels the
follower and leaves the app running.

`vf devtools` prints connection guidance for the authorized session.
`--open` requires a supported private launcher. When one is unavailable, VF
reports that condition and gives the local IDE connection remedy.

## Local verification

Use Dart 3.14.0 and the resolved workspace. Run the following sequence from `packages/vf_cli`.

```sh
dart fix --apply
dart format .
dart analyze
dart test test/package_smoke_test.dart test/cli_runner_test.dart test/cli_version_test.dart test/doctor_command_test.dart test/environment_manifest_test.dart test/project_generator_test.dart
dart test test/flutter_launch_plan_test.dart
```

To prepare independent CLI sources, run this from the repository root with an existing disposable parent outside the workspace.

```sh
dart run compatibility_tests/standalone_cli/stage_local_sources.dart "$VF_FIXTURE_PARENT"
```

The script creates a unique fixture directory and prints its path and package paths as JSON. The optional package arguments default to `vf_cli`. In workspace manifests, declare VF sibling dependencies as block entries with inline version constraints. The stager validates sibling versions, copies the reachable sources and uses relative path dependencies in the copies. Use `packages.vf_cli` from the output as `VF_CLI_FIXTURE`. Follow the standalone recipe with a disposable `PUB_CACHE` to resolve dependencies, inspect the runtime graph, activate the path package and invoke the installed `vf` from its fixture working directory. See the [activation recipe](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#verification-commands-and-evidence) and the [P1.1a verification record](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/testing/p1-1a-verification.md).

## Implementation sequence

1. Implement and activate `vf` in P1.2, including help, version, stable errors and injectable process context. Add read-only doctor checks in P1.3. Follow the [CLI design](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/cli/README.md).
2. In P5.1a use the installed `flutter create` to generate the Android, iOS and Web scaffold. Validate project and environment inputs, then add VF starter code, three environments and targeted native configuration. Keep fixture-only markers out of the normal starter.
3. In P5.1b prove full, minimal and custom consumers resolve independently, with one module selection for the manifest, facade and registrations. Add one deterministic feature generator with dry-run, conflict reporting and rollback of its own writes.
4. Add run/build delegation, bounded session reads, host JSONL and read-only MCP. Exercise generated CLI, IDE and Makefile entry points. Reproduce the final acceptance app from the installed generator using recorded test-source staging and scripted scenario additions.
5. Keep CI/agent output noninteractive and machine-readable. Broader generators, capability and inspector administration and extended reporting are completion work. Follow the [pre-release policy](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/ROADMAP.md#pre-release-development-policy) for version upgrades and the [VF 1.0 acceptance policy](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/vf-1.0-acceptance.md#standalone-cli-host-support) for host verification. Keep arbitrary downloaded executable hooks disabled.

## Acceptance tests

Completion acceptance includes installed CLI creation outside the workspace, literal SDK arguments and paths with spaces, connected page and registry edits in one transaction, deterministic model output, and actionable preflight and generation failures. Verify supported host and SDK lanes separately. [Get CLI research](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/research/getx-cli-analysis.md)

- [x] Public library import smoke test passes in the workspace and after an independent Dart Pub solve.
- [x] Local help, text and JSON version, invalid arguments, literal process arguments, timeout and injected exit-code tests.
- [x] Standalone Dart activation and installed help/version verification.
- [x] Standalone installed doctor, JSON reports, and local Android, iOS, and Web toolchain probes.
- [ ] Full, minimal and dependency-excluding custom projects generate deterministically and resolve independently. Independent adapter selection requires standalone consumer checks.
- [ ] No shell injection; OS path/quoting; interrupted transaction, dirty project and dependency conflict tests.
- [ ] Host session selection, redaction, no user-file overwrite, JSON output without ANSI.

## Definition of done

Read ../../AGENTS.md and ../../PLAN.md before work. Follow the task authorization and prerequisites in the final implementation plan. Document public API, limitations, ownership/error behavior, supported platform evidence and engine escape hatches where relevant. Add unit/negative tests and applicable integration tests. Register safe diagnostic events/snapshots when participating in the runtime. Run format, analyze and relevant tests, and report real results. Update changelog and README once initialized.

## Package layout

`bin/vf.dart` wires the host I/O. `lib/vf_cli.dart` exposes the entry point and package marker. `lib/src/` implements dispatch, version and the process boundary. `test/` checks the package import and command behavior.
