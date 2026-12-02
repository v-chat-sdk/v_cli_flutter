# VF1-2.03 session fence fixture

This standalone QA-STORAGE and QA-CORE fixture compares raw SQLite on the
authorized iOS simulator with IndexedDB and Web Locks in the installed Chrome
engine. Both adapters apply the same action oracle from `lib/main.dart` inside
provider transactions. The host tests cover the oracle, rollback, stale epochs,
metadata-only cleanup and typed rejection of malformed control metadata.

The native driver submits a journal and projection update before publishing a
barrier. It uses a different process to contend for the guard database, then
terminates only the fixture app. Two launches confirm rollback, durable
retirement, takeover with a new epoch, retired backing-row absence and public
row retention. SQLite's system dynamic library supplies the native implementation.
The opaque credential key and stored value are synthetic SQLite records. Native
Keychain write completion and drain across process death require separate provider evidence.

The Web driver builds Flutter's release entry point with local renderer assets.
A fixture service worker precaches the public bundle and leaves authentication
requests on the network. A dedicated persistent Chrome profile runs the two-tab
test and then closes and reopens through the installed `playwright` MCP server.
The driver checks the old PID exited, the profile nonce survived, and neither
the shell origin nor the API is reachable during offline boot. Passphrase proof
authenticates only the encrypted current-generation fixture record. The PBKDF2
key is derived on demand, and the decrypted value is scoped to that owner
runtime. The probe covers a locked shared profile, independent live tabs and
browser restart. Threats involving hostile same-origin code, browser eviction,
quota and production-grade secret recovery require separate evaluation.

Same-origin fixture endpoints use generation-specific HttpOnly cookie names and
paths. The driver holds A's refresh response through B activation and verifies
that Chrome applies the response to A's cookie channel while protected calls
continue to use B's. A later offline retirement exercises the durable
reauthorization fence against a stale cookie when the origin comes back. The API
issues synthetic identities for deterministic replay. Production authentication
and credential-channel eligibility require implementation-specific evidence.

## Run

Use installed Dart 3.14.0 and Flutter 3.50.0. Use a new outside-workspace
`VF_EVIDENCE_ROOT/VF1-2.03` destination, the card-authorized booted simulator
`3C2B23D6-5303-4C19-92A1-2E29C2B3B6C9`, and free loopback ports 8789 and 8790.
The SDK-only host driver can run by file path, which avoids resolving the
parent workspace from the exclusive task copy.

```sh
dart compatibility_tests/session_fence/run_probe.dart --prepare-only --out "$VF_EVIDENCE_ROOT/VF1-2.03"
```

From the staged `VF_EVIDENCE_ROOT/VF1-2.03/fixture` directory, run the checks
in order.

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/fence_conformance_test.dart
```

Run the drivers from the checkout root. Keep the native and Web builds
sequential because they share a staged fixture.

```sh
dart compatibility_tests/session_fence/run_probe.dart --lane native --target ios --device "$VF_IOS_SIMULATOR" --out "$VF_EVIDENCE_ROOT/VF1-2.03/native"
dart compatibility_tests/session_fence/run_probe.dart --lane web-release --target web --device web-server --browser playwright-mcp --out "$VF_EVIDENCE_ROOT/VF1-2.03/web"
```

The driver stages with `flutter create --no-pub --platforms=ios,web` and
`flutter pub get --offline`. The native driver fixes the bundle identifier to
`com.example.vf1SessionProbe`. For the card's separate manual replay, use a new
scaffold and overlay these probe files. Native barriers appear under
`Documents/vf1-2.03-manual/barrier.json` in the fixture app's data container.
The `--serve-only --port 8789 --root <release-build>` option serves the actual
Web artifact and fixture API for manual replay. Use a task-owned persistent
Playwright MCP profile and keep the automation browser process lifecycle and
offline origin checks in the evidence.

## Candidate inventory

| Candidate | License | Scope |
| --- | --- | --- |
| `sqlite3` 3.9.1 and system SQLite | MIT wrapper, SQLite public domain upstream | The build hook dynamically loads `/usr/lib/libsqlite3.dylib`. The host and simulator use their installed system library. |
| `web` 1.1.2, IndexedDB, Web Locks and Web Crypto | BSD-3-Clause Dart Web bindings | Chrome supplies the storage, liveness lock and cryptography. |
| Drift 2.35.2 | MIT | Cached candidate reviewed. The fixture uses direct SQL. Drift would add a DSL and its package closure without replacing the underlying transaction and liveness requirements. |

`stage/resolved-closure.log` holds the exact offline Pub graph. Per-lane
`footprint.log` records the actual outputs. `disposition.json` records the
observed lane result or typed `blocked` outcome. Provider selection and
activation are separate lead decisions per provider and target.
