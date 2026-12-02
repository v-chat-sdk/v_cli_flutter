# modular template

Default feature-first application template for `vf create`.

## P5.1a early starter overlay

`vf create <project_name>` delegates base scaffolding to `flutter create --no-pub --platforms=android,ios,web` and applies a deterministic overlay owned by `packages/vf_cli/lib/src/project/`:

- `pubspec.yaml`, `lib/main.dart`, and `lib/framework/vf.dart` (early plain runnable Flutter starter with compile-time `VF_*` settings and no fixture-only markers; full VF runtime bootstrap wires in P5.1b).
- `vf.yaml` and `config/.env.{dev,staging,prod,example}` for public environment configuration and isolation metadata.
- `android/app/build.gradle.kts` with `dev`, `staging`, and `prod` product flavors under the `environment` dimension, plus native display-name links in the Android manifest and iOS Info.plist.
- `ios/Runner.xcodeproj/project.pbxproj`, `ios/Runner.xcworkspace/contents.xcworkspacedata` (when absent), `ios/Runner.xcodeproj/xcshareddata/xcschemes/{dev,staging,prod}.xcscheme`, and `ios/Flutter/{Debug,Profile,Release}.xcconfig` plus per-environment copies for `Debug-<scheme>`, `Profile-<scheme>`, and `Release-<scheme>`.
- `.vscode/{launch,tasks}.json`, `.run/{Development,Staging,Production}.run.xml`, `Makefile`, `AGENTS.md`, and `.gitignore`.

All overlay writes run through `GeneratedFileTransaction` with package-safe path validation, symlink rejection, conflict detection, dry-run planning, and rollback on write failure.

## Composition-aware AI guidance

`vf create` writes the initial stock `AGENTS.md` for the starter overlay. To publish or refresh composition-aware guidance after project creation or composition/target updates, run:

- `vf ai init [--profile default] [--llms] [--dry-run] [--json]` to preview a write-free v2 reviewed plan, then apply with `vf plan apply <plan.json> --approve <plan-id>`.
- `vf ai check [--json]` for read-only drift detection (`current`, `missing`, `edited`, or `stale`) without writing files.

The managed guidance set consists of `AGENTS.md`, `docs/vf/usage.md`, `docs/vf/architecture.md`, and `.agents/skills/vf-project/SKILL.md`, plus `llms.txt` when `--llms` is enabled, tracked by `docs/vf/guide-manifest.json`. Stock starter `AGENTS.md` is adopted only when its bytes exactly match the stock starter renderer; hand-edited files are preserved and reported. Generated docs reflect the validated template layout (`lib/<featureRoot>`, `test/<featureRoot>`), composition (`full`, `minimal`, `custom`), declared targets, environment roles, declared target capability coverage (with reasons and remedies for absent or target-unsupported capabilities), and the discovered public CLI command grammar without embedding dotenv values, credentials, secrets, raw tool endpoints, private APIs, or external links. Live Flutter role-registration and same-app v2 inspection remain gated on `VF1-7.02`.
