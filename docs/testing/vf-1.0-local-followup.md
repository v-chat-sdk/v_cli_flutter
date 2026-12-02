# VF 1.0 qualification handoff

The local candidate uses Flutter 3.50.0 and Dart 3.14.0. The Xiaomi accepted the previously built integration APK and the installed CLI completed the test. The broader physical suite passed SQLite reopen, same-session recovery, account switch and queue discard, native preferences isolation, loopback HTTP, generated navigation, controller disposal and correlated diagnostics. The regular app reached ready, incremented its counter and exposed the same route event through live inspection and retained logs. Separate Android profile and release builds succeeded. The generated app also passed the iOS simulator integration test. IntelliJ and Make reached their selected Web sessions and restored their session registries on shutdown. [Case-by-case disposition](vf-1.0-outstanding-cases.md)

| Card | Missing assertion and resource | Command and expected result |
| --- | --- | --- |
| VF1-2.04 | Signed iPhone conditional-write fence, retirement restart and exact interrupted purge. The signing precheck found no installed profile for `com.example.vf.synthetic.fixture` and its private Keychain group. | Supply the development profile listed below. Run the [synthetic fixture](../../compatibility_tests/native_credential_fixture/README.md). Expect exit 0 with three verified phases. The production provider also needs its own held-write, fresh-epoch and exact-delete witness before activation. |
| VF1-9.01 | Signed iOS archive and actual execution on the selected iPhone. The Android runtime, unsigned simulator lane, and local Web interaction, build modes, and release diagnostic refusal have evidence. | Use a profile for the generated app bundle and signing identity, then run the iOS steps below. Expect a distinct signed release artifact and a real physical app launch. See the Web verification receipt (local evidence `$VF_EVIDENCE_ROOT/navigation-web.5jwTse/web-modes-receipt.json`) for the local Web result. |
| VF1-9.02 | Windows and Linux native CLI and app runtime, Windows opened-handle/ACL proof, and a separate newer stable SDK. | Use the [transferable host wrappers](vf-1.0-desktop-hosts.md) and compatibility runner. Expect native Unicode argv, debug and release artifacts, actual startup and the applicable permission result in the structured host report. A real Windows ACL witness requires a qualified Windows storage implementation. |
| VF1-9.03 | VS Code with the Dart and Flutter extensions, plus remaining applicable native editor/target combinations. | Start the observer below, select the generated environment entry in the editor, and stop it after inspection. Expect one matching debug identity and restoration of the project session registry. |
| VF1-10.02 | Complete provenance, notices, independent host resolution and exact artifact records for the release matrix. The repository's MIT license is a proposal pending copyright and dependency review. | Confirm the copyright holders and approve the package license and notices. Run candidate review after the outstanding receipts arrive. Expect an exact source pin and matching artifact digests. Keep the candidate local. |
| VF1-10.03 | One exact candidate packet with the required P0/P1, platform and security receipts, plus recorded P2 and performance disposition. | Run the evidence verifier below. Exit 78 means required proof is still missing. Exit 0 requires the complete set. |

## Device and host commands

Set `VF_EVIDENCE_ROOT` to a task-owned output root. Set `VF_PROJECT` to an independently generated and resolved app. Use absolute paths for `VF_BINARY` and `VF_FLUTTER`. Run the direct `vf` commands from the generated app.

```sh
adb -s "$VF_ANDROID_DEVICE" install -r "$VF_ANDROID_APK"
vf test "$VF_ANDROID_INTEGRATION_TEST" --integration --device "$VF_ANDROID_DEVICE" --flutter "$VF_FLUTTER" --json
vf run dev --device "$VF_ANDROID_DEVICE" --flutter "$VF_FLUTTER" --jsonl

dart integration_tests/vf1/run_primary.dart --target android --device "$VF_ANDROID_DEVICE" --out "$VF_EVIDENCE_ROOT/android-artifacts"
dart integration_tests/vf1/run_primary.dart --target ios --lane physical-signed --device "$VF_IOS_PHYSICAL" --out "$VF_EVIDENCE_ROOT/ios-signed-artifact"
dart integration_tests/vf1/host_command_matrix.dart --host "$VF_HOST" --out "$VF_EVIDENCE_ROOT/cli-$VF_HOST"
dart integration_tests/vf1/run_desktop.dart --target "$VF_HOST" --out "$VF_EVIDENCE_ROOT/app-$VF_HOST"
dart integration_tests/vf1/run_compatibility.dart --sdk-lane "$VF_SDK_LANE" --host "$VF_HOST" --out "$VF_EVIDENCE_ROOT/sdk-$VF_SDK_LANE-$VF_HOST"
dart integration_tests/vf1/ide_workflows.dart --ide vscode --out "$VF_EVIDENCE_ROOT/vscode-staging" --watch staging --target web
dart docs/release/verify_candidate.dart --evidence "$VF_EVIDENCE_ROOT" --out "$VF_EVIDENCE_ROOT/candidate-review"
dart integration_tests/vf1/verify_evidence.dart --cases integration_tests/vf1/cases.json --evidence "$VF_EVIDENCE_ROOT" --release-gate
```

On Xiaomi, check **Settings → Additional settings → Developer options → Install via USB** if an approval prompt never appears. On Windows use PowerShell environment values such as `$env:VF_HOST` and the installed Flutter SDK's absolute `bin\flutter.bat`. On Linux use the absolute `bin/flutter`. Prepare the workspace's locked dependencies before the host runner. For `newer-stable`, invoke the runner with Dart bundled in the separate selected SDK. Leave the current SDK selected for the pinned lane.

For the physical credential fixture, provide a development provisioning profile that lists the chosen iPhone and authorizes the private group `$(AppIdentifierPrefix)com.example.vf.synthetic.fixture.probe`. Set `VF_FIXTURE_BUNDLE_ID=com.example.vf.synthetic.fixture`, `VF_FIXTURE_TEAM` to the matching Apple team, and `VF_FIXTURE_PROFILE` to that profile's name. Pair and unlock the device with Developer Mode enabled. An authorized alternative isolated bundle ID under `com.example.vf.synthetic.*` also works when its matching group is in the profile.

For Web, use `vf run qa --device web-server --jsonl` from the generated QA app and open the exact `webOrigin` in Playwright. A mapped IPv6 address and an IPv4 address can reach the same listener while referring to different browser origins. Navigate through the generated feature, observe its visible state, and inspect its exact session before stopping the run. The accessibility locator timed out in the latest browser run. The CLI did confirm the QA role and the entered route.

For VS Code, provide the installed editor with its Dart and Flutter extensions. Run the observer above, launch the generated **Staging (Web)** configuration, verify router attachment, then stop that launch. Use the transferred evidence scripts and the separate SDK lane for host qualifications. Keep the pinned SDK and credential policy unchanged.
