# P1.1b verification — mixed Dart and Flutter workspace

Date 2026-11-25. Flutter 3.50.0 (`ab2912035e`) and Dart 3.14.0 on macOS arm64.

The lead enrolled the 17 remaining package skeletons in two layers. The workspace now has 18 explicit members and one root lock. `vf_flutter` is the only member with an SDK runtime edge. Its `flutter_test` development edge exercises the real Flutter SDK test graph. Other new members have only the existing `lints 6.1.0` development dependency.

| Check | Actual result |
|---|---|
| `flutter pub get --offline` at both enrollment layers | Completed from the installed cache. The first layer added 12 resolved packages including `flutter`, `flutter_test`, and `sky_engine` from the SDK. The second retained that solve. |
| `dart pub workspace list` | Listed the root and 18 named members. |
| `flutter pub deps --json` and `flutter pub deps --no-dev` in separate commands | The full workspace graph contained 81 nodes, including the root, 18 members, and 62 SDK or hosted nodes. `vf_cli` had zero runtime edges. `vf_flutter` had only `flutter` as a direct runtime edge. No optional framework engines resolved. |
| `find packages -type f` for nested lock, package config, and override files | No matches. |
| `dart fix --apply`, `dart format .`, then `dart analyze` or `flutter analyze --no-pub`, from each member | All 18 sequences exited 0. |
| `flutter test --no-pub test/package_smoke_test.dart --reporter expanded` in `vf_flutter` | The initial test failed before its required library existed. After the change, the host widget test passed (1 of 1). |
| `dart test test/package_smoke_test.dart --reporter expanded` in the workspace `vf_cli` | Passed (1 of 1). |
| `dart pub get --offline`, `dart fix --apply`, `dart format .`, `dart analyze`, and the same Dart test in an outside-workspace copy | All exited 0. The isolated cache was seeded from the recorded P1.1a packages. |
| Separate `dart pub deps --json` and `dart pub deps --no-dev` in the standalone CLI copy | The graph had only `vf_cli` and the 50 established dev/transitive packages. The runtime-only tree listed only `vf_cli`. The SDK header says Flutter because the local Dart executable ships with Flutter. There was no Flutter SDK package in the standalone graph. |

The mixed and standalone solves retained `test 1.32.0`, `test_api 0.7.14`, and `matcher 0.12.20`. The standalone lock differs from the archived workspace lock only in labeling `lints` and `test` as direct dev dependencies. The original lock has SHA-256 `14b9dda8572db07ebb01f7f27c9116a392e548da03c4aa373b61760c1c53bbbd` and is preserved with the original verification. The `vf_cli` package manifest, library marker and smoke test were byte-for-byte unchanged during P1.1b. [P1.1a evidence](p1-1a-verification.md)

The independent Antigravity review is tracked in STATUS.md. P1.2 owns executable activation. Platform and hosted CI gates require their own evidence.
