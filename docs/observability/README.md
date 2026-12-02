# Unified logging, runtime inspection, DevTools and MCP

The [VF Observability implementation plan](expansion.md) covers the unified event pipeline, community bridges, and the separate generated-app Vector proof.

## Data model

A diagnostic event carries schema version, session/runtime ID, timestamp/sequence, level, category, event kind, optional module/controller/scope/resource IDs, trace/parent IDs and sanitized payload. Snapshot providers expose explicitly registered, bounded JSON-compatible summaries. Unknown data is marked unavailable; no arbitrary field enumeration or full private heap/state guarantee.

Inspect app metadata, modules, DI graph, scope tree, owned resources, registered reactive state and updates, widget rebuild counters where instrumented, routes/guards, HTTP metadata, registered WebSocket/background jobs, cache metrics, safe storage metadata, locale/fallback counts, performance available from platform, logs/errors/traces and sanitized config. Third-party adapters participate via public inspector and event ports.

Dependency inspection explains which registration a scope can resolve, who owns it, and where an override or conflict occurred. The CLI, DevTools and MCP use the same bounded snapshot and event model for dependency keys, resolution paths, lifecycle state and VF-observed relationships. [Dependency inspection contract](../../rfcs/0005-di-scope-overrides.md#dependency-inspection)

## VF 1.0 inspection boundary

An authorized local debug session must let developers and AI agents identify who owns a resource, follow what happened to its work, and see whether it closed, failed or recovered. CLI, DevTools, local read-only MCP and structured logs use the shared diagnostic model. Official and community adapters expose bounded, explicitly registered metadata through the public diagnostic ports. The [Section 5 design](../designs/vf_ecosystem/design_draft.md#section-5-observability-diagnostics-devtools-and-ai-tooling) specifies canonical redaction before retention, effective-role authorization, targeted reads and secure Windows capture. [Goldfish observability findings](../designs/vf_ecosystem/reviews/concepts/codebase-details.md)

| Required view | What developers can see |
|---|---|
| Ownership and lifecycle | Scope ancestry, dependency declarations and observed resolutions, managed instances, route and controller lifecycles, registered timers, subscriptions and connections, reactive activity and instrumented widget rebuilds |
| Operations and recovery | Correlated outcomes for navigation and guards, HTTP requests and cancellation, token refresh, session reset, storage and cache activity, and synchronization progress, failures and conflicts |
| Inspection health | Provider availability, bounded counts and histories, redacted errors, and explicit empty, unsupported, unavailable, stale, truncated, interrupted and retention-gap results |

Reads use the existing local attachment and environment policy. They leave lazy services uninitialized and application state untouched. Views and retained logs exclude credentials, private user content and raw operation payloads. Local debug HTTP previews admit explicitly approved fields. Runtime MCP stays read-only and is denied for production roles. Profile and release builds omit the inspection endpoints. The six-target live verification matrix and measurable performance and resource budgets remain release evidence. [VF 1.0 acceptance policy](../designs/vf_ecosystem/vf-1.0-acceptance.md)

Deferred capabilities include arbitrary private-state or heap reflection, state time travel, a remote inspection broker, production debug endpoints and distributed tracing infrastructure. Reproducible benchmarks, memory and resource-disposal checks, and locally correlated diagnostics are part of VF 1.0 acceptance. [Goldfish synthesis](../designs/vf_ecosystem/reviews/concepts/synthesis.md#deferred-functionality)

## Storage and transport

The runtime keeps a bounded event buffer and offers a no-op disabled mode. The logger provides console, bounded memory and injectable sinks. The original MVP host `vf run` capture scope covered Android, iOS and Web, with the retained evidence limits in the [MVP record](../testing/mvp-verification.md#internal-closeout). VF 1.0 requires host capture on all six app targets. The host persists authorized development events as JSONL beneath `.vf/logs/<session>/`. Record app, environment, running instance and diagnostic session identity with restrictive access, rotation, retention, size limits and a generated ignore rule. Show when capture is connected, disconnected or interrupted and report detectable gaps across supported reconnects. Standalone app-side native file persistence and richer persisted reports are later work.

### View VF events in Vector and Logdy

On the qualified Apple Silicon macOS host, run `vf run dev` in the app project
and use `vf inspect --list --json` to find its exact session ID. From the same
app directory, stream the authorized capture through Vector to Logdy. Point
`VF_OBSERVABILITY_DIR` to this checkout's `integration_tests/observability`
directory and `VF_SESSION` to the exact session ID.

```sh
set -o pipefail
vf logs --session "$VF_SESSION" --follow --event-jsonl \
  | vector --config "$VF_OBSERVABILITY_DIR/vector-local.toml" \
  | logdy --config "$VF_OBSERVABILITY_DIR/logdy-local.json" \
      --ui-ip 127.0.0.1 --port 8080 --no-analytics --no-updates
```

Open `http://127.0.0.1:8080` and filter by severity, category, operation, or
the module and trace IDs when the producer supplies them. Use a closed capture
and omit `--follow` for CI. Check the export exit code before replay or archival.
Keep output files and Vector checkpoints outside `.vf/logs/`, which is reserved
for VF's private capture. [Configuration and replay examples](../../integration_tests/observability/README.md)

Apps can use `VfLogger` for app messages and `VfEventEmitter` for approved
package events. The app owns one optional `VfEventSink` for canonical records.
In fresh starters `log_console` defaults off in production. `log_export`
defaults off and enables the custom sinks the app supplies. Use reviewed
`vf env set` plans to change either flag or the `log_level` admission threshold.
The production log level defaults to `warning`. Debug inspection and HTTP
previews keep their role and build checks. Production transport is a separate
milestone. [Managing the logging switches](../../packages/vf_cli/README.md#inspect-a-local-session-and-read-retained-logs)

### Emit events from a community package

A community package can depend on `vf_contracts` and `vf_core` and expose a
`VfModule`. Give the module a stable ID such as `community.orders`. In the
registration factory, inject `context.scope.diagnosticWriter` and
`context.scopeId` into the service that owns the operation. After an actual
failure, the service can emit this event using the injected writer.

```dart
writer?.record(
  category: 'orders',
  severity: VfLogLevel.warning.name,
  operation: 'refresh.failed',
  moduleId: 'community.orders',
  scopeId: scopeId,
  data: {'errorCode': 'orders_unavailable', 'durationMs': elapsedMs},
);
```

Mount the package with `createApp(additionalModules: [ordersModule()])` and
run `vf run dev` to collect its events alongside the application's events.
`moduleId` becomes the package filter in Logdy. The runtime applies its
severity and field policies to the event. Use stable operation names, error
codes, and duration or count fields. Keep request bodies, tokens, and exception
text out of the record. A standalone runtime without a writer can run the
package normally. [Diagnostic writer](../../packages/vf_contracts/lib/src/diagnostic_writer.dart) · [Example community module](../../community/vf_http/lib/vf_http.dart)

For a custom event schema, use an injected `VfEventEmitter` from the scope's
`VfEventEmitterFactory`. The app approves each `namespace/event` and its fields
in `VfDiagnosticsConfig.approvedEvents` at bootstrap. The emitter can skip
building its payload when the event is disabled. [Emitter API](../../packages/vf_contracts/lib/src/event_emitter.dart) · [Admission policy](../../packages/vf_diagnostics/lib/src/diagnostic_registry.dart)

### Current package coverage

| Package | What it contributes today |
| --- | --- |
| `vf_core`, `vf_flutter` | Runtime, module, scope and DI lifecycle, session retirement, sync progress, and selected Flutter lifecycle and presentation failures. |
| `vf_state`, `vf_router` | Scoped controller lifecycle, value-free reactive counts, and selected route, guard and cleanup events. |
| `vf_dio`, `community/vf_http` | Selected request start, completion, cancellation and failure events. Community HTTP can add allowlisted development-debug previews. |
| `vf_storage`, `vf_cache` | Preferences and secure-storage operation outcomes, cache readiness and snapshot counters. SQLite and IndexedDB transaction events need an explicit bridge. |
| `vf_i18n`, `vf_config` | Module readiness through runtime composition, and redacted configuration metadata. Translation lookup and fallback have no general event stream. |
| `vf_contracts`, `vf_logger`, `vf_diagnostics`, `v_cli_flutter` | Shared contracts, app log admission, the event registry, sink dispatch and composition. |
| `vf_cli`, `vf_devtools`, `vf_mcp`, `vf_testing` | Authorized readers, host capture, tooling output, and test support. |

Stable module IDs support package filtering when the producer supplies them.
Raw Flutter, native and third-party logger output requires its own source or
bridge. The Vector workflow forwards VF events admitted by the runtime's
field and severity policies. [Official module wiring](../../packages/v_cli_flutter/lib/src/official_module_set.dart) · [Coverage expansion plan](expansion.md#implementation-order)

### HTTP traces in Vector

Enable [HTTP previews on the selected `vf_http` adapter](../../community/vf_http/README.md#trace-requests-in-a-local-debug-session) in a development debug build. Run the app with `vf run dev` and use the retained capture for that exact session. The `vf.http_trace` events share the normal VF envelope and correlate by `requestId` and `adapter`.

From this repository, pass the selected session's canonical event file to the
[local Vector configuration](../../integration_tests/observability/vector-local.toml):

```sh
vector --config integration_tests/observability/vector-local.toml \
  < /path/to/selected-session/events-0000000000000000001.jsonl
```

The same input accepts app, HTTP, storage, and runtime events. Keep the HTTP
preview allowlists limited to public fields and synthetic fixture values.

## MCP

Run the local host server via STDIO (`vf mcp serve`, without `--json`/`--jsonl`). Bind one authorized local debug session with `--session <id>` or use explicit project-scoped discovery (`--discover`) with `--project`, `--env`, or `--instance`. The server exposes strictly read-only schema-validated tools backed by the same role-aware v2 reader used by CLI and DevTools: `vf_snapshot`, `vf_events`, and `vf_sessions` (in `--discover` mode). Require explicit session selection when ambiguous, enforce schema validation, timeouts, and response/concurrency bounds, and report excluded or unsupported coverage. MCP is denied for production roles and non-debug builds, and exposes no arbitrary eval, shell execution, project mutation, raw filesystem access, or raw VM Service/DWDS endpoints. Complement official Dart/Flutter MCP (SDK analysis and tooling) with VF MCP (framework ownership, scopes, and diagnostic events).

## Composition-aware AI guidance

Generate and verify project-local agent guidance through `vf ai init [--profile <id>] [--llms] [--dry-run] [--json]` and `vf ai check [--json]` (`CLI-56`). `vf ai init` produces a write-free v2 reviewed plan by default (initial supported profile: `default`), published through `vf plan apply <plan.json> --approve <plan-id>`. `vf ai check` is read-only and reports `current`, `missing`, `edited`, or `stale` outputs using relative paths and no private data.

The fixed managed output set is `AGENTS.md`, `docs/vf/usage.md`, `docs/vf/architecture.md`, and `.agents/skills/vf-project/SKILL.md`, plus deterministic `llms.txt` only when `--llms` is enabled. Provenance is tracked in `docs/vf/guide-manifest.json` beside the generated docs; an existing stock root `AGENTS.md` is adopted only when its bytes match the stock starter renderer, and hand-edited files are preserved and reported rather than overwritten. Generated guidance is rendered from validated project facts (`composition`, `template`, `featureRoot`, declared `targets`, `environmentRoles`, resolved declared `capabilityTargets`) and a bounded safe projection of the discovered public `vf commands --json` schema. It covers mandatory VF foundation usage, owned controllers/scopes, connected vs standalone generation, explicit device/test/inspect/MCP flows, absent capabilities with reasons and remedies, and omits dotenv values, credentials, secrets, raw tool endpoints, private APIs, and external link requirements.

## Privacy and release

Default request/response body capture is off. Redact auth headers, tokens, cookies, credentials and sensitive fields at ingestion and output. Keep private user content and secure storage values out of inspection. Authorized inspection is local, release builds omit debug endpoints, production debug inspection is off by default and production MCP is disabled. Verify sensitive fixtures, session confusion, oversized events, third-party inspector failures and release endpoint absence. Actual live Flutter role-registration and same-app v2 inspection/failure-trace proofs remain gated on `VF1-7.02`; do not claim unverified live target lanes. [Environment inspection policy](../../rfcs/0006-environment-isolation.md#logs-and-inspection)

## Prototype gate

P3.5 proves native VM Service and Web DWDS attachment on the early generated app. Require the same authorized running instance marker, bounded live snapshot and sequenced host JSONL event, plus an attachment negative control. On Web, correlate the actual Playwright-observed page with the debug session. Verify DevTools discovery in an outside-workspace consumer. On every target, prove equivalent reads of the same authorized session from separately launched CLI and MCP processes and the discovered DevTools extension, through proved local authorization. Check hot reload, reconnect where supported and endpoint absence in release. Report unavailable required paths as blockers. See the [MVP execution specification](../designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).
