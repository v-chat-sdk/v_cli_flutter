# Compatibility verification

Build isolated consumer projects outside the workspace for full, minimum, pure Dart and each optional module exclusion; inspect actual resolved dependency trees. Verify external plugin conformance and public APIs. Establish min/latest stable Flutter and advisory beta/master, six target platforms where hardware/tools permit, host CLI Dart-only install, package publishing dry runs, diagnostic release safety. Document per-feature limitations and actual evidence. No platform support is verified yet.

## Local workspace validator (P1.4a)

Run the self-contained validator and its fixture tests from the checkout root:

```sh
dart fix --apply tool
dart format tool
dart analyze tool
dart run tool/workspace_check_test.dart
dart run tool/workspace_check.dart
```

`tool/workspace_check.dart` validates declared workspace membership, root `pubspec.lock` and `.dart_tool/package_config.json` parity, direct runtime and dev edges against `.dart_tool/package_graph.json`, the installed test contract, per-app runtime closures, acyclic graphs, forbidden app-to-host/tool and pure-Dart Flutter edges, and the absence of `path:` dependencies, `dependency_overrides`, `pubspec_overrides.yaml`, or nested package lock/config files. `tool/` stays outside independently staged packages.

## Analyze the fixture sources in the checkout

Run `flutter pub get --offline` in `minimal_flutter` and `reference_router`,
and `dart pub get --offline` in `reference_http`. Their local override files
resolve the unpublished VF sources in the checkout. The fixtures' normal
manifests retain their hosted version constraints for standalone verification.

## Independent standalone CLI check

To verify `vf_cli` outside the workspace without leaking fixture paths or overrides into package manifests:

1. Create a temporary directory outside the workspace root and seed an isolated `PUB_CACHE` from existing local caches.
2. Stage reachable unpublished VF sources with `compatibility_tests/standalone_cli/stage_local_sources.dart`:
   ```sh
   dart run compatibility_tests/standalone_cli/stage_local_sources.dart <outside-workspace-parent> vf_cli
   ```
   The stager strips `resolution: workspace`, rewrites reachable unpublished VF sibling edges to disposable relative paths inside the temporary fixture, verifies version bounds, and copies no nested locks or override files.
3. In the staged `vf_cli` directory, run `dart pub get --offline`, `dart pub deps --json`, `dart pub deps --no-dev`, `dart analyze`, and focused `dart test` runs. Confirm no `flutter` or `flutter_test` packages resolve in the standalone pure-Dart CLI graph.
4. Activate `vf` from the staged path into the isolated `PUB_CACHE` with `dart pub global activate --source path <staged-vf_cli>` and verify `vf --help`, `vf --version`, and `vf doctor` exit codes and output.
