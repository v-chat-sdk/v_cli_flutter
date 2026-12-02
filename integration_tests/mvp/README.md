# Generated MVP acceptance application

The acceptance application starts outside the Pub workspace and uses the standalone installed `vf` executable from the staged CLI source. Activate that copy using the [standalone recipe](../../docs/designs/v_cli_flutter/v_cli_flutter.md#verification-commands-and-evidence).

```sh
dart run integration_tests/mvp/prepare_consumer.dart "$VF_EXECUTABLE" "$VF_FIXTURE_PARENT"
```

The parent must be a writable directory outside this checkout. The script runs
`vf create vf_acceptance` and reserves the newly generated full composition for
integration. Record the generator inputs, selected Flutter SDK, generated file
hashes and exact integration overlay. Stage unpublished packages with
version-checked sources. Fix generator defects in `vf create` and replay.

## Early scaffold evidence

The P5.1a replay compared the generated `pubspec.yaml`, Android settings and wrapper properties, iOS base Debug and Release configs, Xcode workspace contents and `web/index.html` against a direct invocation of `flutter create --no-pub --platforms=android,ios,web --org com.example --project-name vf_acceptance`. These seven Flutter-owned files matched byte for byte. Targeted native edits provide environment identities and display names. On Android the generated manifest reads the flavor's `appName` placeholder. On iOS it reads `APP_DISPLAY_NAME` from the selected build configuration.

The generated app passed offline resolution, formatting, static analysis and the generated widget smoke test. On iOS, `xcodebuild -list -project ios/Runner.xcodeproj` found the three environment schemes with Debug, Profile and Release configurations. See [STATUS.md](../../STATUS.md) for platform preflights and the mandatory acceptance gate.

## Run the acceptance scenarios

Run and test the untouched starter before adding the scenarios. For local
verification, stage `v_cli_flutter` with the Standalone recipe and point the
disposable app's existing VF dependency at the staged package. Build the
DevTools carrier per its [package guide](../../packages/vf_devtools/README.md)
and add it to the disposable app under `dev_dependencies` for live inspection.

```sh
dart run integration_tests/mvp/prepare_consumer.dart --add-acceptance-flow "$VF_ACCEPTANCE"
dart run integration_tests/mvp/fixture_server.dart
```

The overlay adds only `lib/acceptance_*.dart`, `test/acceptance_*.dart`, and
`integration_test/acceptance_flow_test.dart`. The fixture uses `dio: ^5.11.1`
and `flutter_web_plugins` from the Flutter SDK. Its tests use `integration_test`
from the SDK and `shared_preferences_platform_interface: ^2.4.2`. Declare
these in the disposable app only. Set `VF_API_URL=http://127.0.0.1:8787` in the
three generated public environment files. For the exact Web release artifact
checks, set `VF_WEB_ORIGIN` to `http://127.0.0.1:5171` for dev,
`http://localhost:5172` for staging, and `http://[::1]:5173` for prod. Preserve
the original files and record both public input changes. The fixture server returns environment-specific responses,
requires the interceptor marker for the successful check, and only accepts the
three local Web origins from the default generated workflows.

From the disposable app, resolve and analyze, then run
`flutter test --no-pub test/widget_test.dart test/acceptance_flow_test.dart`.
Use `flutter test --no-pub --no-uninstall -d "$VF_DEVICE" --flavor dev
--dart-define-from-file=config/.env.dev integration_test/acceptance_flow_test.dart`
for a selected native target. A connected Android device needs a route to the
local fixture, for example `adb -s "$VF_DEVICE" reverse --no-rebind tcp:8787 tcp:8787`
if that port has no existing mapping. Check actual system Back separately in
the regular app with `adb -s "$VF_DEVICE" shell input keyevent KEYCODE_BACK`.
Run the Web app with `vf run dev --device web-server --target lib/acceptance_main.dart`
and exercise the rendered routes in Playwright. The **Try guarded detail**
action must leave the home route visible with zero active detail controllers.
Use the same entry point for
`vf build` and verify the emitted artifact independently of the runtime run.

## Evidence verification

The [internal MVP closeout decision](../../DECISIONS.md#product-scope-decisions-after-phase-0)
requires the iOS simulator and Playwright Web cases and the shared host cases.
Run the verifier from the workspace root against the retained evidence directory.

```sh
dart run integration_tests/mvp/verify_artifact.dart \
  --cases integration_tests/mvp/required_cases.json \
  --evidence "$VF_EVIDENCE" --scope internal-ios-web
```

The closeout scope selects 78 cases from the checked-in 131-case catalog. Android,
VS Code and IntelliJ cases (53 total) are deferred for wider verification.
Omit `--scope` to verify the complete catalog. The verifier applies the same
case definitions and provenance checks to the selected records and returns a
nonzero exit if any required evidence is missing or invalid. Use
`verify_session_parity.dart` with separately captured installed CLI, actual
DevTools, independent STDIO MCP and host JSONL files. The verifier tests use
controlled inputs to check the validator's behavior.
