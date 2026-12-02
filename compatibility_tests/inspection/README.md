# Inspection feasibility checks

The P3.5 probe uses the pinned Flutter 3.50.0 and Dart 3.14.0 toolchain, the installed VF CLI launch plan and Flutter's VM Service or DWDS path. The probe source is installed only in the outside-workspace acceptance application. See the [acceptance fixture](../../integration_tests/mvp/README.md).

```sh
dart run integration_tests/mvp/prepare_consumer.dart --add-inspection-probe "$VF_ACCEPTANCE"
dart run compatibility_tests/inspection/attach_probe.dart --target "$VF_TARGET" --device "$VF_DEVICE" --project "$VF_ACCEPTANCE" --env "$VF_ENV"
dart run compatibility_tests/inspection/mcp_stdio_client.dart --json
dart run compatibility_tests/inspection/p3_5_fixtures_test.dart
```

The STDIO fixture checks real MCP initialization, discovery and a read-only call against a separate Dart process. The DevTools fixture checks stock extension discovery from a fresh Flutter consumer with the asset carrier declared only under `dev_dependencies`. Those checks establish the candidate packages and framing. The integrated live clients have separate acceptance gates.

Open the announced Web origin using Playwright and wait for the snapshot marker to match the displayed value. Click **Emit marker** once after the host subscribes. On iOS an already-running simulator without an accessible UI can use `--ios-headless true` to emit the fixture event from the correctly authorized read. The headless pass verifies VM Service attachment and event delivery. Native gesture verification is a separate application test.

Use the same fixture source and environment for release exclusion checks.

```sh
vf build web --env=dev --debug --target lib/inspection_probe.dart
rg --no-ignore -l --fixed-strings 'ext.vf.probeSnapshot' build/web -g '*.js'
vf build web --env=dev --release --target lib/inspection_probe.dart
rg --no-ignore -l --fixed-strings 'ext.vf.probeSnapshot' build/web -g '*.js'
```

The first lookup must find a registration in the debug bundle. The second must find no registration. Record release artifact checks separately from live attachment, UI interaction and DevTools or MCP session agreement. The probe runs only in debug development and staging builds, and the production and release paths use the normal starter entry point.
