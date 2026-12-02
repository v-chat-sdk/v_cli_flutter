# VF Playground

Run a **Clean batch** or **Mixed batch** with three synthetic records. The home screen reports how many records the runner accepted or rejected. Open **Inspect activity** to view the actual VF diagnostic records for the current run. Select **Warnings** to see batches with rejected records. Returning home preserves the previous result until the runtime closes.

## Composition

The standalone Flutter app uses `vf_flutter`, `vf_router`, and `vf_state`. The local `PlaygroundBatchRunner` interface is a typed VF capability. `PlaygroundLab.declare()` binds `SyntheticBatchRunner` through the public `VfModule` API, and the app resolves the selected capability at startup. The screen uses the same provider to run its local fixture. VF owns the runner binding and disposes the lab's signals with the app. The generated `/activity` route owns the warning filter controller separately from the app.

The app approves only the synthetic fixture code and the two counts for its batch event. The development runtime retains at most 64 admitted VF events in memory. The timeline reads from that registry and filters it to batch events. Production inspection is disabled. The app uses synthetic in-memory inputs and makes no backend calls.

## Run on Web

Use Flutter 3.50.0 and Dart 3.14.0. Resolve dependencies from a hosted candidate cache, or use an isolated staging copy of the checked-out VF packages for verification before the candidate is published. Keep any temporary dependency overrides and their lockfile in that staging copy. The delivered manifest uses normal version constraints.

```sh
flutter pub get --offline
flutter run --no-pub --no-web-resources-cdn -d web-server \
  --web-hostname 127.0.0.1 --web-port 8433 \
  --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:8433
```

The checked-out VF package versions were absent from the hosted cache during this example's verification. Verification used an offline resolution with the exact staged local sources. The repository's `compatibility_tests/standalone_cli/stage_local_sources.dart` helper stages the dependency closure in a separate directory.

## Focused verification

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub --machine test/playground_flow_test.dart
```

The behavior test runs both batches, opens the generated route, filters the real timeline, and returns home. This example targets Web. Native targets, host CLI diagnostics, MCP, DevTools, release builds, and benchmarks are outside this example's verification.

## Generation provenance

The checked-out `vf create` generated the custom `state,router` Web project. A reviewed `vf generate page activity --path /activity --parent home --dry-run --json` plan added the typed route. The app adapts the generated shell, facade, feature page, and controller after plan application. The route and aggregate registration remain generated. Replay the generation commands on a fresh starter when reproducing those artifacts.
