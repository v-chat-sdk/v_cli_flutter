# VF 1.0 release case disposition

Use the [case catalog](../../integration_tests/vf1/cases.json) as the assertion source and the [six-card handoff](vf-1.0-local-followup.md) for verification commands. The table covers the 39 cases that were open at the start of the local pass.

The November 28 stabilization evidence includes a generated Web navigation fixture, a full Chrome-process offline reopen, new Web profile artifacts, and the earlier same-session diagnostic comparison and release inspection refusal. The earlier release packet retains its source digest and verdict. New navigation receipt (local evidence `$VF_EVIDENCE_ROOT/navigation-web.5jwTse/navigation-receipt.json`) · Offline process receipt (local evidence `$VF_EVIDENCE_ROOT/navigation-web.5jwTse/offline-process-receipt.json`) · Stabilization receipt (local evidence `$VF_EVIDENCE_ROOT/stabilization.hXIIN3/stabilization-receipt.json`)

## Locally verified

| Cases | Evidence |
| --- | --- |
| GX-NAV-01, GX-NAV-03, GX-NAV-04, GX-NAV-06, GX-DI-01 | Route reset uses a fresh scope, nested disposal respects parent ownership, guarded destinations wait for authorization, rapid same-URI reentry keeps the new controller independent before the old route detaches, and a sibling widget keeps its own dependency after teardown. |
| GX-NAV-02, GX-NAV-05, GX-NAV-07 | Chrome authorized the cold nested chain before binding and disposed the child before its ancestor. Real browser Back settled the exact two same-URI results once with `historyRemoved` and disposed both controllers. Forward rebuilt a fresh addressable route. Back skipped the replaced address, and reload restored the replacement. Rapid return also created a fresh owner chain while the old one was still cleaning up. |
| GX-STATE-03, GX-STATE-04, GX-STATE-06 | Subscriber counts, reentrant callbacks, pre-detach admission and deferred callback withdrawal. |
| GX-UI-01, GX-UI-02, GX-THEME-01 | Injected presentation, exact overlay disposal and typed theme restoration. |
| GX-SESSION-01, GX-STORE-01 | Portable held-work fencing, native SQLite recovery, typed corruption refusal, A → B → A isolation and retired queue discard. The Keychain provider has a separate physical case. |
| GX-I18N-02 | Both Chinese scripts remained visible as distinct choices, rendered their own translations, and restored their exact locale tags after reload. Simplified did not borrow the Traditional-only string. Arabic restored its right-to-left direction. Locale receipt (local evidence `$VF_EVIDENCE_ROOT/navigation-web.5jwTse/locale-receipt.json`) |
| GX-CLI-01, GX-CLI-03, GX-CLI-04 | Installed CLI on generated code, including reviewed route rename and removal, outside-reference refusal, rollback, stale approval, unique retry, preserved extension type, formatter-clean output and invalid configuration with zero writes. |
| app.android.runtime | Physical integration tests plus actual generated UI, selected runtime identity, live correlation, and retained follow. |
| app.web.runtime, app.web.artifacts | The generated Commerce app rendered and exercised navigation, offline recovery, and account switches in Chrome. A separate Web profile build and the release artifact have distinct digests. The release omitted VF debugger methods and CLI inspection returned `session_not_found`. Web build receipt (local evidence `$VF_EVIDENCE_ROOT/navigation-web.5jwTse/web-modes-receipt.json`) |
| observability.parity | Same-session Web CLI, rebuilt and rendered DevTools UI, read-only MCP, and closed capture agreed on a route event. Cross-target qualification remains separate. |
| desktop.macos.app | Both debug and release bundles built and started as native macOS applications. |
| ide.intellij, ide.make | Actual launch with the selected environment, matching runtime session and shutdown. |

## Open

| Cases | Qualification | Missing assertion |
| --- | --- | --- |
| GX-SDK-01, GX-CLI-02, GX-CLI-05 | Separate SDK and host systems | Newer stable compatibility and native Windows/Linux Unicode paths, no-prompt exit, and CLI behavior on the selected hosts. |
| desktop.cli.windows, desktop.cli.linux, desktop.windows.app, desktop.linux.app | Windows and Linux | Real standalone AOT, native debug/release runtime and the Windows opened-handle permission witness. Use the [host wrappers](vf-1.0-desktop-hosts.md). |
| credentials.physical, app.ios.signed | iPhone and signing | Matching signed synthetic Keychain fence and actual signed application archive/runtime. Provide the device development and application signing resources described in the handoff. |
| ide.vscode | Editor and manual launch | VS Code with Dart and Flutter extensions, generated launch entry, exact session and shutdown. |
| regression.benchmarks | Owner disposition | Retain the raw matched measurements and record the release budget decision. Widget navigation p50/p95 moved from 2,218.39/2,455.92 µs to 2,413.63/3,392.30 µs. |
| release.package-provenance | Owner approval and host evidence | Copyright, license and dependency notices, independent native host resolution, and exact release archives for the common candidate. |

On the installed CLI ledger, CLI-26 and CLI-48 are now passed. CLI-46 retains the outstanding native host run matrix, CLI-47 retains the remaining host and signed artifact matrix, and CLI-49 retains the Windows ACL assertion.

## Queued physical navigation checks

Keep the current release case IDs and attach these interaction results to the
selected physical-device run. Record device, OS, navigation mode and route
owner and result IDs.

| Target | Required observation | Research |
| --- | --- | --- |
| Android | Load two tabs and open detail in the active tab. With the pop veto active, use system Back and confirm the detail owner and result remain active. Allow pop and repeat. Back closes only the detail, settles its result once, and leaves both tab owners and the foreground app active. Record gesture and button modes that the device supports. | [Nested Back report](https://github.com/jonataslaw/getx/issues/2542), [Pop veto report](https://github.com/jonataslaw/getx/issues/3216) |
| iPhone | Use the default platform transition. Start with an allowed swipe to confirm the gesture works, then reopen the detail. Enable the pop veto and exercise the app Back button and screen-edge swipe. Verify the same route and owner remain active with a pending result. Re-enable departure and verify one teardown and one result. | [Edge-swipe report](https://github.com/jonataslaw/getx/issues/3140), [Related report](https://github.com/jonataslaw/getx/issues/3021) |
