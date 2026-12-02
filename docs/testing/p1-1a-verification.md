# P1.1a verification

**PASS on 2026-11-25.** Dart Pub workspace bootstrap and `vf_cli` smoke test on arm64 macOS using the installed Dart **3.14.0** bundled with Flutter **3.50.0**. Git was initialized locally with `git init -b main`. The branch has no commits or remotes. The workspace root is non-publishable and `packages/vf_cli` is its sole explicit member.

## How the checks ran

Executed the installed `flutter/bin/cache/dart-sdk/bin/dart` binary directly. The Flutter executable was absent from `PATH` during the final verification. Pub prints a Flutter SDK heading because this Dart distribution is bundled with Flutter. No package resolved from the Flutter SDK. The installed SDKs were used as provided.

The workspace solve started at the repository root. The standalone solve used a new directory outside the workspace, with byte-identical library, smoke test and analyzer config. The fixture's copy of the member manifest omitted only `resolution: workspace` and began without a lockfile or package configuration. It resolved from pub.dev using the existing Pub cache and generated its own lockfile. Neither solve used dependency overrides.

## Command output

`dart pub get` succeeded in both contexts. Selected lines from each Pub solve:

```text
Resolving dependencies...
Downloading packages...
+ lints 6.1.0
+ test 1.32.0 (1.33.0 available)
+ test_api 0.7.14 (0.7.15 available)
+ test_core 0.6.20 (0.6.21 available)
Changed 50 dependencies!
3 packages have newer versions incompatible with dependency constraints.
```

The three notices come from retaining the approved test family. Newer versions are outside its constraints. The selected set resolved without conflicts. Initial test-first run exited 1 because `lib/vf_cli.dart` and `vfCliPackageName` were absent. After the marker was added, each command below exited 0.

**Workspace** from `packages/vf_cli`

```text
$ dart pub workspace list
Package                  Path
v_cli_flutter_workspace  ../../
vf_cli                   ./
$ dart fix --apply
Computing fixes in vf_cli...
Nothing to fix!
$ dart format .
Formatted 2 files (0 changed) in 0.00 seconds.
$ dart analyze
Analyzing vf_cli...
No issues found!
$ dart test test/package_smoke_test.dart --reporter expanded
00:00 +0: loading test/package_smoke_test.dart
00:00 +0: public library exposes the CLI package marker
00:00 +1: All tests passed!
$ dart pub deps --no-dev
Dart SDK 3.14.0
Flutter SDK 3.50.0
v_cli_flutter_workspace 0.0.0
vf_cli 0.0.1
```

**Standalone** from the disposable package directory

```text
$ dart fix --apply
Computing fixes in standalone...
Nothing to fix!
$ dart format .
Formatted 2 files (0 changed) in 0.00 seconds.
$ dart analyze
Analyzing standalone...
No issues found!
$ dart test test/package_smoke_test.dart --reporter expanded
00:00 +0: loading test/package_smoke_test.dart
00:00 +0: public library exposes the CLI package marker
00:00 +1: All tests passed!
$ dart pub deps --no-dev
Dart SDK 3.14.0
Flutter SDK 3.50.0
vf_cli 0.0.1
```

Compared `dart pub deps --json` output and the generated lockfiles. All 50 hosted package names, versions, source URLs, SHA-256 values and dependency edges match. Both graphs report zero direct runtime dependencies and exactly two direct dev dependencies in `vf_cli`. `args` and `vm_service` are transitive test tools. Both runtime-only trees show the local package roots with no external dependencies. Dart 3.14.0 rejects the combination `pub deps --no-dev --json` (exit 64), so runtime trees and full JSON graphs were collected separately.

## Exact license inventory

The 50 exact licenses were read from packages installed by Pub. Each exact name, version and archive checksum matched the lockfile, Pub cache checksum receipt and official versioned Pub registry metadata. Six archives were independently fetched and SHA-256-checked to match the cached license and notice bytes, covering both direct dependencies and the packages with additional license terms. No resolved package is flagged as discontinued and no selected release is retracted. Three transitive packages have latest stable releases dating to 2023: `node_preamble`, `shelf_packages_handler` and `webkit_inspection_protocol`. They are part of the test toolchain. [Exact lockfile](fixtures/p1-1a/pubspec.lock) · [Pub version metadata example](https://pub.dev/api/packages/test/versions/1.32.0)

| Resolved packages | Packaged license findings |
|---|---|
| `lints 6.1.0`, `test 1.32.0` and 46 other packages in the inventory below | BSD-3-Clause top-level license. [Lints license](https://pub.dev/packages/lints/versions/6.1.0/license) · [Test license](https://pub.dev/packages/test/versions/1.32.0/license) |
| `yaml 3.1.4` | MIT. [YAML license](https://pub.dev/packages/yaml/versions/3.1.4/license) |
| `node_preamble 2.0.2` | Combined MIT and BSD-3-Clause terms in the packaged license. [Node preamble license](https://pub.dev/packages/node_preamble/versions/2.0.2/license) |
| Additional notice in `crypto 3.0.8` | Apache-2.0 for Wycheproof files under `third_party/wycheproof`. Its top-level BSD-3-Clause license is counted above. [Exact crypto archive](https://pub.dev/api/archives/crypto-3.0.8.tar.gz) |
| Additional notice in `mime 2.1.0` | Apache-2.0 and upstream subcomponent terms under `third_party/httpd/LICENSE`. Its top-level BSD-3-Clause license is counted above. Preserve the full upstream notice if redistributing those files. [Exact MIME archive](https://pub.dev/api/archives/mime-2.1.0.tar.gz) |

These findings cover the actual P1.1a development graph. The framework's project license and notices for later distribution remain separate release work.

## Complete resolved dependency graph

Verbatim `dart pub deps --style=compact` from the standalone copy. The workspace member resolves the same hosted graph.

```text
Dart SDK 3.14.0
Flutter SDK 3.50.0
vf_cli 0.0.1

dev dependencies:
- lints 6.1.0
- test 1.32.0 [analyzer async boolean_selector collection coverage http_multi_server io matcher node_preamble package_config path pool shelf shelf_packages_handler shelf_static shelf_web_socket source_span stack_trace stream_channel test_api test_core typed_data web_socket_channel webkit_inspection_protocol yaml]

transitive dependencies:
- _fe_analyzer_shared 111.0.0 [meta]
- analyzer 14.7.0 [_fe_analyzer_shared collection convert crypto glob meta package_config path pub_semver source_span watcher yaml]
- args 2.7.0
- async 2.13.1 [collection meta]
- boolean_selector 2.1.2 [source_span string_scanner]
- cli_config 0.2.0 [args yaml]
- cli_util 0.6.1 [ffi meta path]
- collection 1.19.1
- convert 3.1.2 [typed_data]
- coverage 1.16.2 [args cli_config cli_util glob logging meta package_config path source_maps stack_trace vm_service yaml]
- crypto 3.0.8
- ffi 2.2.0
- file 7.0.1 [meta path]
- frontend_server_client 4.2.0 [async package_config path]
- glob 2.2.0 [async collection file path string_scanner]
- http_multi_server 3.2.3 [async]
- http_parser 4.1.2 [collection source_span string_scanner typed_data]
- io 1.1.0 [meta path string_scanner]
- logging 1.3.0
- matcher 0.12.20 [async meta stack_trace term_glyph test_api]
- meta 1.19.0
- mime 2.1.0
- node_preamble 2.0.2
- package_config 3.0.0 [meta]
- path 1.9.1
- pool 1.5.3 [async stack_trace]
- pub_semver 2.2.1 [collection]
- shelf 1.4.3 [async collection http_parser path stack_trace stream_channel]
- shelf_packages_handler 3.0.2 [path shelf shelf_static]
- shelf_static 1.2.0 [convert http_parser mime path shelf]
- shelf_web_socket 3.0.0 [shelf stream_channel web_socket_channel]
- source_map_stack_trace 2.1.2 [path source_maps stack_trace]
- source_maps 0.10.14 [source_span]
- source_span 1.10.2 [collection path term_glyph]
- stack_trace 1.12.2 [path]
- stream_channel 2.1.4 [async]
- string_scanner 1.4.1 [source_span]
- term_glyph 1.2.2
- test_api 0.7.14 [async boolean_selector collection meta source_span stack_trace stream_channel string_scanner term_glyph]
- test_core 0.6.20 [analyzer args async boolean_selector collection coverage frontend_server_client glob io meta package_config path pool source_map_stack_trace source_maps source_span stack_trace stream_channel test_api vm_service yaml]
- typed_data 1.4.0 [collection]
- vm_service 15.4.0
- watcher 1.2.1 [async path]
- web 1.1.2
- web_socket 1.0.1 [web]
- web_socket_channel 3.0.3 [async crypto stream_channel web web_socket]
- webkit_inspection_protocol 1.2.1 [logging]
- yaml 3.1.4 [collection source_span string_scanner]
```

## Handoff

The library marker and smoke test were implemented by the CLI worker. Separate reviewers verified the workspace/standalone boundary and audited the exact dependency licenses. The lead ran both final sequences and checked the scope. No architectural deviation was introduced. G1 remains open for mixed Dart/Flutter resolution, SDK compatibility CI, CLI behavior and workspace enforcement. P1.1b, mixed workspace enrollment in reviewed layers, is the recommended next task after owner review. [Approved task graph](../decisions/phase-1-3-task-graph.md)
