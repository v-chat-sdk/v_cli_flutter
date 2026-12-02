# V CLI Flutter MVP verification

The acceptance run uses Flutter 3.50.0 and Dart 3.14.0. The lead activates `vf`
from version-checked sources in a disposable Pub cache, generates one full
consumer outside the workspace, and records the generator output and hashes.
Use the [acceptance workflow](../../integration_tests/mvp/README.md) to prepare
the consumer and [STATUS.md](../../STATUS.md) for current gate status.

## Verified development scenarios

| Target | Observed application behavior | Observed inspection |
|---|---|---|
| Physical Android | The native integration test exercised a denied navigation, real Dio and secure storage. The system Back key removed only the second route scope, cancelled its in-flight request and suppressed the late write. The first route counter stayed at one. | The installed CLI, independent STDIO MCP client and host JSONL agreed on the cancellation record. The stock embedded extension displayed the same instance, session and event. |
| Booted iOS simulator | The on-target Flutter integration test passed in dev, staging and prod. It covered denied navigation, cancelled and committed Cupertino swipes, Dio cancellation, preference and secure storage retention, and locale direction. | The embedded extension matched the independently read development and staging sessions. The checked-in parity verifier also passed against the staging startup marker. Production debug exposed no VF endpoint and refused MCP. |
| Playwright Web | The full fixture verified denied navigation, CORS and Dio, separate route owners, cancelled requests, direct links, Back and Forward, and preference retention after refresh. The process-local cache reset on refresh. | The stock-served extension, installed CLI, independent STDIO MCP and host JSONL passed parity against the staging interceptor event and the development guard-denial event. The canonical development refresh created a different instance and session for the same app. |

The pinned DevTools server discovers the Web package, and its embedded tab is
hidden for the external Web Server debugger. The SDK's direct extension view
uses the same discovered assets and authorized runtime. The full Web isolate's
discovery response measured 294,021 bytes. The host permits up to 1 MiB for
debugger discovery and keeps the VF diagnostic response limit at 256 KiB.

## Evidence handling

Retain raw CLI and independent STDIO results, the DevTools render and its VF
WebSocket results, and the host JSONL segments. Use the selected app,
environment, instance and session to correlate them. Save only the VF snapshot
and event payloads from the debugger wire. Omit authenticated transport URLs
from the evidence bundle.

The initial resolved starter and additive scenarios each passed their Flutter
host checks. The standalone CLI analysis and 125 automated tests passed after
the Web transport fix. The artifact verifier tests exercise controlled inputs.
Final acceptance depends on the full live and build matrix recorded in the
[reviewed design](../designs/v_cli_flutter/v_cli_flutter.md#mandatory-final-evidence-matrix).

## Build and workflow evidence

All 18 builds passed for the complete acceptance entry point. Android APKs,
iOS simulator debug and unsigned device release apps, and Web bundles were
preserved separately for dev, staging and prod. Each archive has a SHA-256
record. All nine release artifacts omit the VF service-extension symbols.
Playwright loaded each exact Web release bundle, sent its environment-specific
request, and observed zero debugger WebSocket connections. The local hostnames
kept the synthetic dev and staging cookies out of production, and staging
could not read the development preference.

GNU Make launched the generated Web and iOS starters in all three environments.
IntelliJ's native Flutter entries launched development on physical Android and
staging on the already-running iOS simulator. IntelliJ's Web Shell Script
entries launched all three environments with the isolated VF executable and
Flutter on the terminal `PATH`. Playwright incremented the counter in each run.
VS Code configuration and command checks passed. Its live check requires access
to an installed VS Code with the Flutter extension. The physical Android staging
and production install prompts prevented the corresponding runtime verification
from starting.

The native storage probe used the same fresh key across dev, staging and prod.
Each iOS environment saw an empty value initially and then read back its own
preference and secure storage value. The Android development probe also passed.

The exact Android development release APK also ran on the attached device.
It rejected the guarded route, reached the fixture API, and remained in release
mode during a bounded Flutter debugger attach attempt. The attach did not
discover a debugger endpoint. The independent storage and native integration
tests used the existing devices and did not launch another simulator.

The original full matrix accepted 83 actual case records and reported 48 open.
Android staging and prod installs needed approval on the device. The live VS
Code checks needed an installed editor and Flutter extension. This is historical
evidence for the broader compatibility matrix.

## Internal closeout

[D30](../../DECISIONS.md#product-scope-decisions-after-phase-0) selects 36 iOS
simulator cases, 30 Playwright Web cases and 12 shared host cases. The 53 Android
and IDE cases are deferred for wider verification. The verifier matched 65 of
78 scoped records before the closeout replays. Use the [scoped verifier
command](../../integration_tests/mvp/README.md#evidence-verification) for the
gate result.

The final run on 2026-11-26 exited `0` and verified all **78 required cases**.
Verification reused the 65 accepted records and added 13 actual cases.

- The untouched iOS simulator and Web starter entry points rendered and their
  counters advanced from 0 to 1. The iOS replay used the already booted iPhone
  18 Pro and Maestro. The Web replay used Playwright in its automation profile.
- The generated Make targets ran for dev, staging and prod on both targets.
  Each rendered the expected app identity and settings and exited `0` after the
  selected VF child stopped.
- iOS dev passed the independent four-source parity check. Installed CLI,
  stock DevTools, STDIO MCP and host JSONL agreed on the same runtime session
  and startup marker.
- iOS and Web dev and staging passed the live inspection lifecycle probe.
  It exercised ownership and file modes, bounded and redacted reads and writes,
  retention gaps, rotation and eviction, clean stop, a recoverable transport
  interruption, hot reload, restart and a controlled writer failure. The
  supplemental probe ran in the disposable consumer. The starter, acceptance
  sources, Makefile and environments matched the overlay ledger after testing.

Scoped `dart fix --apply`, `dart format`, `dart analyze integration_tests/mvp`
and `dart run integration_tests/mvp/evidence_tools_test.dart` passed. The
closeout evidence directory contains the scoped verifier transcript and the
independent captures.

The Makefile launches the default starter, which renders its effective API base.
The full CLI acceptance app makes a real fixture request under that base. The
verifier compares the effective public settings and target identity across the
two workflows and keeps the real HTTP request evidence in the full app case.

The closeout is an internal delivery milestone. Full framework and ecosystem
development continues under the [roadmap](../../ROADMAP.md#post-mvp).
