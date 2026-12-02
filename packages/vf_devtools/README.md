# vf_devtools

**Status:** P6.5a basic read-only DevTools extension implemented. Carrier package stays zero-dependency in `packages/vf_devtools/`; unpublished Flutter web builder lives in `tool/vf_devtools_app/`.

Classification: Development tooling (asset carrier). Planned work: P6.5.

P3.5 proves discovery from a generated consumer. P6.5a delivers bounded, read-only namespaces and diagnostic events for an authorized debug session using VF diagnostic protocol v1. Rich timelines and performance dashboards are Post-MVP. See the [Detailed Implementation](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Responsibility

Development-only Flutter DevTools extension asset carrier and protocol metadata consuming the shared read-only VF diagnostic protocol (`ext.vf.session`, `ext.vf.snapshot`, `ext.vf.events`).

## Architecture and dependency boundary

- `packages/vf_devtools` is a pure zero-dependency Dart asset carrier (`extension/devtools/config.yaml` and built `extension/devtools/build/` assets when packaged). Declaring `vf_devtools` in a consumer's `dev_dependencies` adds **zero** DevTools UI, `devtools_extensions`, `devtools_app_shared`, `devtools_shared`, `vm_service`, `dtd`, or VF host packages to the consumer solve or runtime closure.
- `tool/vf_devtools_app` is the unpublished Flutter web extension builder outside the 18-member workspace. It depends on `devtools_extensions 0.5.1`, `devtools_app_shared 0.5.1`, `vm_service ^15.4.0`, and local `vf_contracts`. Its widgets use the SDK Material library supplied by the DevTools extension wrapper so they share its theme and localizations.
- Connection bootstrap uses `DevToolsExtension` and `serviceManager` from `package:devtools_extensions/devtools_extensions.dart` (the parent DevTools app's authorized Flutter VM Service connection). The UI never prompts for or renders a raw VM Service URI or auth token.
- No runtime implementation may depend on `vf_devtools` or DevTools UI.

## Packaging into `extension/devtools/build/`

Build assets are kept outside source control / task copies until packaging or integration. From the repository root using pinned Flutter 3.50.0 / Dart 3.14.0:

```sh
(cd tool/vf_devtools_app && flutter pub get --offline)
(cd tool/vf_devtools_app && flutter build web --release --no-pub --no-tree-shake-icons --no-web-resources-cdn --output=../../packages/vf_devtools/extension/devtools/build)
(cd tool/vf_devtools_app && dart run devtools_extensions validate --package=../../packages/vf_devtools)
```

Notes:

- `tool/vf_devtools_app/web/index.html` intentionally omits `<base href="/">` so DevTools can serve the built assets under `/devtools_extensions/vf_devtools_0.1.0-dev.1/`.
- Compiled web output is ~44 MB (including Flutter CanvasKit assets).
- Before publication, run `dart pub publish --dry-run` from this package and confirm that `extension/devtools/build/index.html`, its compiled script, and `extension/devtools/build/assets/NOTICES` appear in the archive inventory.
- Verify stock discovery against a consumer declaring `vf_devtools` under `dev_dependencies` only:

```sh
dart run compatibility_tests/inspection/verify_devtools_discovery.dart \
  --project <consumer_path> \
  --extension vf_devtools \
  --expected-marker VF-DEVTOOLS-EXTENSION-v1 \
  --json
```

## Runtime protocol

The VF 1.0 builder uses the parent's authorized debugger connection and the named `devtools` client. The v2 handshake and pages bind reads to the role-aware identity. The header displays the negotiated protocol. Overview displays bounded namespace rows. Ownership shows selected scope, dependency, controller, and state rows. Operations displays retained events, exact retention gaps, and oversized-page feedback.

The view projects safe fields and keeps raw VM Service URIs out of its output. Demo Fixture mode is visibly labeled. Keep the historical v1 checks as evidence for their original carrier.

### Flutter Web Server connection

The bundled DevTools 2.61.0 discovers this extension from an app's
`package_config.json`. For the externally connected Flutter Web Server target,
its embedded tab is hidden because the debugger reports `WebSocketDebugProxy`.
On the same localhost DevTools server, the SDK can load the discovered extension
directly at `/devtools_extensions/vf_devtools_0.1.0-dev.1/index.html`. Its supported
`uri` query parameter takes the authenticated Flutter Service connection from
that local run. Open this URI only in the local browser session and omit it from
logs and evidence. `appId` and `environment` can select the VF runtime in the
direct view. Android and iOS use the embedded tab.

## Verification status

- [x] `packages/vf_devtools`: `dart fix --apply`, `dart format .`, `dart analyze`, `dart run test/config_smoke_test.dart`, and `dart run tool/workspace_check.dart`.
- [x] `tool/vf_devtools_app`: `dart fix --apply`, `dart format .`, `flutter analyze`, and `flutter test --no-pub test/inspection_view_test.dart` (10 unit and widget UI tests covering protocol validation, `VmServiceInspectionGateway`, disconnected/unavailable/live/stale/demo states, bounded display, and `devtools_shared` config parsing).
- [x] External-directory release web build, `devtools_extensions validate`, and outside-workspace consumer discovery with zero leaked packages in `pubspec.lock`.
- [ ] Live DevTools host loading and same-session CLI/MCP/DevTools parity on Android, iOS, and Web (lead integration / P7.1a).
