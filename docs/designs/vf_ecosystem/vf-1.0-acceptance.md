# VF 1.0 acceptance policy

All six Flutter application targets are required for the first stable release. The host running the CLI and the Flutter target being generated, built, or run are separate support claims.

| Application targets | Required acceptance |
| --- | --- |
| Android, iOS, Web | Comprehensive VF Commerce through the installed CLI and documented VF APIs. Cover connected generation, unit/widget/integration/end-to-end tests, authentication and session reset, navigation and deep links, online and offline behavior, data isolation, English/Arabic and RTL, logging, runtime inspection, DevTools, read-only MCP, and debug and release builds. Use a deterministic backend. Close the deferred Android cases and exercise the generated VS Code and IntelliJ entry points in their applicable lanes. |
| macOS, Windows, Linux | Generate a real consumer with the installed standalone CLI, run it in debug, and produce a release build on the appropriate host. Run a meaningful VF Commerce smoke journey or a smaller generated acceptance app using public APIs. Verify core runtime, DI and disposal, reactive state and controllers, typed navigation, HTTP and cancellation, storage and caching, locale and theme changes, account reset, environment isolation, structured logging, inspection, DevTools, read-only MCP, and basic generators. Add deeper platform cases when a specific risk warrants them. |

Native and Web capabilities such as biometrics, secure credential storage, and native gestures have explicit per-target claims and evidence. Use Flutter abstractions, conditional imports and adapters so application contracts stay consistent. Surface unsupported capabilities and document appropriate alternatives. A secure credential request must only use an adapter that provides the claimed security guarantees. Release builds must preserve existing release inspection restrictions.

On every app target, verify authorized development inspection and host-owned JSONL capture from the installed CLI. Match the running instance, diagnostic session and a correlated event across JSONL, CLI inspection, DevTools and local read-only MCP. Verify redaction, bounded retention and explicit capture interruption, including detectable gaps on supported reconnect. Confirm profile and release endpoint omission and production MCP denial. This is a six-target app check under the [shared inspection boundary](../../observability/README.md#vf-10-inspection-boundary).

## Standalone CLI host support

On macOS, Windows and Linux verify activation and version/help, interactive and noninteractive creation, cancellation and EOF, JSON output, paths with spaces, Windows path and subprocess semantics, generation, dry-run and conflict behavior, Flutter subprocess execution, logging, inspection and MCP. Keep the host CLI independent of Flutter SDK package dependencies. Document the Flutter executable and native tooling requirements for each command and target separately from the Dart-only activation path.

Keep local Flutter 3.50.0 and Dart 3.14.0 fixed. Use appropriate separate runners or authorized CI for Windows, Linux and newer SDK checks. Adding tools, changing the local SDK, provisioning external services and publishing require owner authorization. A required lane without a usable runner or runtime is **BLOCKED**. Record the host, target, SDK, build mode, command, behavior observed and evidence location for each support claim.

## Release gates and evidence

- Pass every mandatory platform and CLI-host lane. Verify outside-workspace full, minimal and custom installations, exact dependency exclusion and replacement claims, and independent adapters, inspectors, generators and templates. Use the full composition for Commerce and capability-appropriate consumers for minimal and custom.
- Use the [32-finding GetX community tracker](../../research/getx-issue-coverage.json) as a release input. Map every in-scope finding to an implementation or verification task, its VF owner, an assertion and actual regression or consumer evidence. Every P0 requirement must pass. Each P1 requirement needs passing evidence or an explicit documented release decision. Record justified scope exclusions and deferrals and preserve mandatory platform and security gates.
- Prioritize route identity, nested scopes and result settlement, lifecycle and session isolation, durable queue correctness, and safe connected CLI generation. Reactive collections and selective observation, presentation, localization, SDK/platform work and reproducible performance evidence follow in dependency order where possible. Test the public shared-map behavior before granting coverage for the upstream map-specific concern.
- Verify security, resource cleanup and isolation, demonstrate reproducible benchmarks, and update public docs and AI skills to match the verified contracts. Audit the approved SDK matrix, public API, semantic versioning and deprecation policy before the release candidate decision. Treat publication and external setup as separately authorized work.

The concepts review confirms product scope. Use the section-approved EGM implementation specification to assign exact commands, owners, task IDs, file boundaries and evidence handoffs. Historical MVP records retain their original scope.
