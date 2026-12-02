# Connected generation verification

VF1-3.05 exercises the installed standalone Dart CLI in three fresh Flutter apps outside the source checkout. It uses Dart 3.14.0 and Flutter 3.50.0, the existing standalone source stager, and a private Pub cache seeded from available local package sources and checksums.

From the repository root:

```sh
flutter --no-version-check pub get --offline --enforce-lockfile
dart fix --apply compatibility_tests/connected_generation
dart format compatibility_tests/connected_generation
dart analyze compatibility_tests/connected_generation
dart run compatibility_tests/connected_generation/verify.dart --out "$VF_EVIDENCE_ROOT/VF1-3.05"
```

The evidence output must be outside the checkout. Each invocation creates a fresh child and records command arguments, working directories, exit codes, stdout, stderr, hosted manifests, resolved locks, and lane dispositions. The cache source defaults to `PUB_CACHE` or the user's default Pub cache. Set `VF_CONNECTED_CACHE_SEED` to use another local cache with the same packages and checksum receipts.

The driver runs these lanes:

- **Full** creates an umbrella starter and generates a connected details page with a typed ID. Generated and mounted widget tests prove the ordinary app entry point, official `routerConfig`, escaped path parameter, separate counters for two entries of the same URI, Back behavior, and controller disposal.
- **Custom** creates the same page with `--include state,router`. The tests run through the same public APIs. The resolved graph confirms the omitted VF engines stay absent.
- **External recipe** creates another full app, generates the same details page, pins the [device authentication recipe](../../ecosystem/local_auth_recipe/README.md), saves the CLI's exact dry-run JSON to `plan.json`, and applies its returned plan ID. The driver checks the additive paths and single hosted dependency, compares committed bytes with the preview, and checks that the CLI reports dependency resolution pending. It then records the already authorized cached dependency separately and runs offline Pub. The app repeats the generated navigation tests after resolution and exercises the emitted authentication route through a second public composition. The native adapter is tested with an injected `LocalAuthentication` double.

The CLI sees the original hosted manifests for all planning and file application. Only disposable consumer manifests are mapped to staged, unpublished VF sources afterward. The external fixture also declares the pinned Flutter SDK's cached Roboto font so CanvasKit can lay out text without a CDN. `local_auth` remains a hosted dependency and resolves from its cached version. No runtime app resolves `vf_cli`.

## Web evidence

Use the external consumer and its private Pub cache from `driver-disposition.json`. Run from the external app directory with the designated installed Flutter executable and an available loopback port:

```sh
PUB_CACHE=<private-cache> CI=true flutter --no-version-check run --no-pub \
  -d web-server --web-hostname 127.0.0.1 --web-port <slot-port> \
  --no-web-resources-cdn --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:<slot-port> \
  -t lib/device_auth_probe.dart
```

Use the assigned `playwright` MCP session. Restrict HTTP traffic to the loopback origin before navigation, including renderer font requests. Open the details page, increment its counter, and return home. Open device authentication and verify the Web-unavailable message and disabled verification action. Return home, then close the owned tab and stop the owned server. Record the live result separately from the driver's widget evidence. The driver keeps generated apps under its fresh evidence child for this follow-up. They can be removed after the Web server stops and the evidence is captured.

Physical authentication requires a native host with the plugin configuration and appropriate hardware or credentials. The driver records this lane as **BLOCKED** and runs the injected native-adapter checks on the host.
