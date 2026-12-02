# VF 1.0 local verification

Use the pinned SDK and a new output directory outside the checkout. The runners write evidence without installing a release alias or publishing artifacts.

- `run_consumers.dart --out <directory>` uses the actual `vf create` command, stages unpublished packages, resolves offline, and runs the Commerce framework journey. The app remains in the evidence directory for Playwright.
- `host_command_matrix.dart --host <macos|windows|linux> --out <directory>` builds the standalone CLI and uses it from a Unicode path with the SDK off PATH.
- `run_primary.dart --target <target> --out <directory>` requires an independently generated, offline-resolved `VF_PROJECT`, absolute `VF_BINARY`, and the selected `VF_FLUTTER`. Android requires `--device <physical-id>`. Unsigned iOS uses `--lane simulator-unsigned --device <booted-id>`.
- `prepare_android_fixture.dart <absolute-app-path>` adds the Android acceptance scenario to a disposable full app that already has a connected `checks` route. Run the resulting `integration_test/vf_android_acceptance_test.dart` with `vf test --integration --device <physical-id> --env dev`. The account data and HTTP handler are synthetic. The device uses native preferences, a real SQLite store, loopback HTTP, the generated controller and the live diagnosis registry.
- [Windows and Linux wrappers](../../docs/testing/vf-1.0-desktop-hosts.md) run the native CLI, framework, generated consumer and release checks and write one structured host report.
- `ide_workflows.dart` inventories generated entries. With `--watch staging --target web` and `VF_BINARY` set to the absolute preview path, it waits for the selected launcher, verifies the live router snapshot and matching identity, then waits for shutdown and restoration of the session registry. A Make run needs the pinned CLI and SDK in its invocation environment. Use the exact published Web origin.
- `verify_session_parity.dart <trace-id> <cli> <devtools-gateway> <mcp> <logs>` compares the exact role-aware identity, sequence, correlation, and safe event fields. All inputs must contain the trace. A partial page can be useful evidence without supporting parity.

Build receipts and browser or device runtime receipts are independent. Exit 78 indicates a blocked lane. Signed iOS, Windows ACLs, IDE sessions, and native physical credential custody require their own evidence.

## Browser navigation and locale fixtures

- Generate a disposable minimal Web app with `vf create`. Stage `vf_router` and `vf_state` with `compatibility_tests/standalone_cli/stage_local_sources.dart`. Point the generated app's `vf_flutter`, `vf_contracts`, `vf_core`, `vf_router`, and `vf_state` dependencies at those staged packages. Use [the route history probe](route_history_probe.dart.template) as its `lib/main.dart` and move the stock starter widget test aside in the disposable copy. Resolve offline and run `vf run dev --device web-server`.
- Open the app's loopback address in the named Playwright MCP server. Run [the Playwright check](route_history_playwright.js) in that tab. It checks cold nested admission, the exact owner scopes, both transient result IDs and settlement reasons, Back and Forward, and addressable replacement and reload.
- For script-qualified locale checks, copy [the locale probe](script_locale_probe.dart.template) into a staged Commerce app as `lib/script_locale_probe.dart`. Give the disposable project a local CJK font under the `ProbeCjk` family. Run the probe with `vf run dev --device web-server --target lib/script_locale_probe.dart`. In Playwright, check both Chinese script choices, reload after each, and verify that Arabic still applies right-to-left direction.

```sh
dart integration_tests/vf1/verify_evidence.dart \
  --cases integration_tests/vf1/cases.json --evidence "$VF_EVIDENCE_ROOT" --release-gate
```

The evidence root must contain `candidate.json` with the reviewed `sourceSha256`. Place one receipt per case at `cases/<id>.json`. Passing receipts name the same source digest, runner, SDK, and at least one relative artifact path and SHA-256. A P1 owner acceptance also needs the recorded decision artifact. Keep original evidence and its candidate binding intact. The verifier checks provenance and digest agreement. Review the recorded behavior against each assertion before issuing a pass receipt.
