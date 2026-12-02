# Changelog

## 0.1.0-dev.1

- Allow concurrent `vf create` calls in the same output parent. Private stages are independent, and duplicate destinations still refuse to replace the first published project.
- Add `vf run --no-pub` for resolved projects and `--no-web-resources-cdn` for local Web engine resources.

- Declare `v_platform: ^4.0.0` in new Flutter apps and document the file holder and image rendering APIs in starter and managed guidance. Existing stock guides and managed guidance ownership proofs remain eligible for refresh.

- Generate version 4 starters with a scoped widget-test harness and persisted appearance preferences when storage is selected. Add an optional async-list page pattern and scoped feedback utility.

- Scaffold light and dark themes and app-scoped language and theme controls in editable utilities. Use `--no-appearance` for the version 2 starter.

- Generate a versioned starter with resolved settings, a composition-specific app shell, and a startup smoke test. Continue to recognize the original starter for existing projects and reviewed plans.

- Initialized the pure Dart `vf_cli` workspace member and public library marker.
- Verified independent Pub resolution, analysis and the library smoke test with Dart 3.14.0.
- Added the `vf` executable with help, text and JSON version output, and usage exit code 64.
- Added an injectable command context and a shell-free process boundary with working-directory and timeout support.
- Added `vf doctor` with read-only SDK, project and target-tool checks and structured JSON output.
- Added `vf create` (`CreateCommand`, `ProjectGenerator`, `EnvironmentManifest`, and `GeneratedFileTransaction`) for deterministic Android, iOS, and Web project creation via `flutter create --no-pub`, `dev`/`staging`/`prod` flavors and iOS schemes/build configurations, public `vf.yaml` and `config/.env.*` files, IDE/Makefile entry points, path safety, overwrite protection, and rollback.
- Added Flutter run and build handlers with explicit target selection, independent environments and build modes, streamed child output, and private machine-event discovery for host tooling.
- Added full, minimal and custom composition, additive feature generation, and generated IDE and Makefile workflows with explicit native flavor checks and separate default Web hosts.
- Added standalone HTTP adapter authoring with `package:http` and moved diagnostic inspector management to `vf inspector`. Retired the runtime plugin commands and plugin scaffolding.
- Generate `package:http` adapters with opt-in development HTTP trace previews on the canonical VF event pipeline.
- Export a selected retained session as canonical event JSONL for Vector and Logdy. Fresh starters expose independent console and custom event sink switches with quiet production defaults.
