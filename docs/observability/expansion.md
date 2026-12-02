# VF Observability implementation plan

The first milestone is one correlated journey in a generated Flutter app, independently observed in VF CLI, the Flutter DevTools extension, read-only MCP, host JSONL, and a real local Vector process. This proof is tracked here. The [VF 1.0 acceptance matrix](../designs/vf_ecosystem/vf-1.0-acceptance.md) and its [outstanding qualifications](../testing/vf-1.0-local-followup.md) retain their existing scope and evidence requirements.

## Reuse the current foundation

`VfLogger` already filters app logs and isolates sinks with bounded mailboxes. `VfDiagnosticWriter` feeds role-aware local inspection. Flutter currently mirrors app logs into the inspector when it is enabled, while official modules often write to the registry directly. Some useful HTTP and storage metadata fails the default field allowlist. Navigation and HTTP also use different identities for correlation. Start by joining these paths at admission and preserving the existing producer APIs. [Logger](../../packages/vf_logger/lib/src/vf_logger.dart) · [Flutter bootstrap](../../packages/vf_flutter/lib/src/flutter_bootstrap.dart) · [Route observer](../../packages/vf_router/lib/src/route_lifecycle_observer.dart)

| Owner | Responsibility |
| --- | --- |
| `vf_contracts` | Portable event, correlation, policy and sink contracts. Extend the existing diagnostic event and field-policy model. Keep engine and vendor types out. |
| `vf_diagnostics` | Validate approved event definitions and fields. Own the bounded local event and snapshot views, cursor and gap behavior, and reader authorization. |
| `vf_logger` | Adapt the ordinary logging API to the runtime's event admission path. Route admitted records to configured sinks with isolated, bounded queues and visible loss counters. Maintain compatibility for existing `VfLogSink` callers. |
| `vf_core`, `vf_flutter`, `vf_config`, `v_cli_flutter` | Carry operation and ownership context, compose one pipeline per runtime, select the validated environment policy, and bind the official modules to it. Eligible debug builds register the authorized inspection service. |
| Official feature packages | Emit safe observations at their own operation boundaries. Continue to own provider semantics, cancellation, disposal, and actual results. |
| Community packages | Use the public contracts for scoped emission, operation context, and ownership. Declare providers with a regular `VfModule`. |
| `vf_testing` | Provide a deterministic collector, test-run and case correlation, event expectations, conformance checks and sanitized failure artifacts. Ordinary tests use in-process collectors. |
| `vf_cli`, `vf_mcp`, `vf_devtools` | Reuse the authorized protocol, command schema, existing read-only tooling and host capture. The CLI owns explicitly selected host exports and reviewed generator recipes. |

Vector runs on the host or behind an application-owned production ingestion endpoint. The existing package boundaries support this split without a new mandatory dependency. The canonical event model can map to OpenTelemetry log records later. Correlating events with a trace ID creates an operation timeline. Distributed spans, sampling propagation, metrics aggregation and trace export each require their own contracts and evidence. A future metrics path can reuse validated resource attributes, operation context and policy selection while keeping metric types and aggregation semantics independent. [OpenTelemetry logs data model](https://opentelemetry.io/docs/specs/otel/logs/data-model/) · [W3C Trace Context](https://www.w3.org/TR/trace-context/)

## Public contract and policy

The following JSON illustrates the proposed versioned export. The first implementation keeps the existing inspection authorization handshake and cursor semantics. The runtime supplies event identity and scope ownership. A host export only preserves approved fields from a checked session.

```json
{
  "schemaVersion": 1,
  "eventId": "run_a17.24",
  "timestamp": "2026-11-28T09:15:00.123Z",
  "runtimeSequence": 24,
  "appId": "vf_observability_probe",
  "appVersion": "0.0.1",
  "environment": "dev",
  "environmentRole": "development",
  "runtimeInstanceId": "run_a17",
  "namespace": "example.orders_http",
  "category": "http",
  "severity": "warning",
  "eventName": "request.failed",
  "traceId": "4bf92f3577b34da6a3ce929d0e0e4736",
  "operationId": "op_24",
  "parentOperationId": "op_17",
  "scopeId": "scope_3",
  "ownerId": "owner_7",
  "durationMs": 37,
  "outcome": "failed",
  "errorCode": "upstream_unavailable",
  "metadata": {"method": "GET", "endpoint": "order_detail", "statusCode": 503, "attempt": 1}
}
```

- Generate an event ID once from a runtime-issued opaque identity and its sequence. Preserve it across reads, export and retries. Use the runtime sequence for within-runtime ordering and a monotonic clock for elapsed time. Trace and operation IDs link related work across controller, request, retry and database boundaries. Route, request and scope identifiers keep their own meanings. Bind test-run and case references through the test harness. Omit context and outcome fields on events where they do not apply.
- Keep one immutable event after admission. A reader or sink receives an authorized projection. Add any wire fields compatibly and use a shared projection in runtime and host readers so approved fields survive revalidation. If an output intentionally filters events, preserve its cursor semantics and report retention or delivery loss separately from policy exclusions. Compare the common approved fields in parity tests.
- Reuse `debug`, `info`, `warning`, and `error`. Compile a policy for the selected environment. A global off switch and matching explicit exclusions take precedence. Resolve level thresholds from event, package, category and environment default, in that order. Exporter rules further restrict admitted events. Sampling may reduce high-frequency events and should preserve selected operation groups where feasible. Disable sampling in parity tests. Testing uses a dedicated policy and run identity without changing the trusted environment role in the inspection handshake.
- Check admission before allocating a metadata map, formatting a message, reading payloads or creating export work. Keep app calls such as `logger.info('orders_refresh_requested')`, with a declared label, and keep the existing `VfDiagnosticWriter.record` compatibility surface. An opt-in bridge needs a scoped handle with an enabled check, explicit operation context propagation and a structured emit call. Keep the sink interface focused on admitting a safe event. Batching and transport are implementation details.
- Reserve first-party namespaces. Approve a community namespace and its closed field definitions at composition. A definition such as `example.orders_http / request.failed` can admit a method enum, endpoint enum, status and attempt counters, and the typed outcome. Redact before buffering and revalidate at each trust boundary. Exclude private state, identifiers derived from accounts, raw exception text, sensitive URLs, headers, bodies, SQL, parameters and rows.

A VF-aware adapter can begin on the existing writer surface. This example is called after a transaction returns a committed result. The shared operation context supplies `traceId`. The new policy admits only the declared outcome and numeric duration for this event. Registration, transaction semantics, and optional provider selection stay independent of the bridge.

```dart
context.recordDiagnostic(
  operation: 'transaction.committed',
  severity: 'info',
  traceId: traceId,
  allowedKeys: const {'outcome', 'durationMs'},
  data: {'outcome': 'committed', 'durationMs': elapsedMs},
);
```

## Implementation order

1. **Unify local admission.** Add compatible event correlation and metadata projection. Adapt app logging and framework writes to a single runtime-owned path. Preserve legacy sink behavior, independent runtime isolation, and all release and MCP restrictions. Prove filter precedence, absence of disabled payload construction, sink failure isolation and identity stability in portable tests.
2. **Instrument the journey and ship two public-contract examples.** Add startup and shutdown, module readiness, DI resolution, scope and controller lifecycles, route changes, reactive transitions, HTTP failure and retry, and SQLite commit and rejection. Wrap `package:http` in a disposable independently resolved consumer and keep its result, cancellation and errors intact. Wrap `VfFencedDocumentStore.compareAndTransact` in the same consumer, delegate once, and emit its settled outcome. The engine continues to own transactions, writer fencing and stale-write behavior. The bridges can accept an optional emitter and run without VF installed as an application framework. [Extension SDK](../../packages/vf_plugin_sdk/README.md) · [Fenced store](../../packages/vf_contracts/lib/src/fenced_store.dart) · [Native SQLite](../../packages/vf_storage/README.md#ordinary-fenced-data)
3. **Run the local Vector proof.** Extend the [existing session parity runner](../../integration_tests/vf1/verify_session_parity.dart) to compare a selected, complete export with real Vector output. Keep the packaged DevTools UI witness alongside its machine-readable observations. Add a bounded test collector that identifies missing events, declared expected failures, unexpected failures, incomplete capture and sink drops. Failed-test artifacts include the safe event sequence, counters and expected versus observed outcomes. Give each test run and case a harness-issued reference. Existing CLI and read-only MCP views expose the selected live session. Retained evidence remains available through host logs and the test artifact.
4. **Expand instrumented operations and author tools.** Cover module registration, dependency failures, guards and redirects, aggregate reactive writes and rebuilds, HTTP cancellation and authentication refresh, storage outcomes, cache activity, session retirement and cleanup, offline sync, timers, subscriptions, registered background work, and error and resource disposal paths. Each producer observes actual outcomes, including cancellation and rejection. Reuse `vf generate inspector` and the existing reviewed generator engine. Evaluate `vf generate bridge` and `vf generate event` once the examples establish a useful template. Prefer a small host workflow for configuration, doctor, status, export and an optional Vector recipe. Continue using `vf trace`, `vf logs`, and `vf diagnose` for investigation. Keep proposed command names provisional until checked against `vf commands --json`.
5. **Qualify additional capabilities and external delivery after the proof.** Prioritize Persistent Storage and Realtime, using SQLite/IndexedDB and real realtime integrations to find shared behavior. WebSockets, Socket.IO and Centrifugo can contribute bridges before sharing a capability. Follow with background work, connectivity, auth, external state and crash-reporting bridges as real consumers justify them. Provide a reviewed Vector configuration recipe and an optional pinned Docker Compose example with Vector, Loki and Grafana. Keep tenant, app and environment labels low cardinality. Keep trace, event, runtime and operation IDs in the record or supported structured metadata. [Loki label guidance](https://grafana.com/docs/loki/latest/get-started/labels/) · [Loki structured metadata](https://grafana.com/docs/loki/latest/get-started/labels/structured-metadata/)

### Production delivery boundary

Enable external telemetry explicitly per application. Use asynchronous batches with byte, count, age and retry limits, an exporter-only transport, out-of-band health counters, and a shutdown deadline. Preserve event IDs through retry and accept that process death can lose queued records. The first exporter stays memory-only. Boot, navigation, requests, database results and disposal complete independently of the collector. Keep all interactive inspection out of production releases and deny production MCP.

The application-owned endpoint validates untrusted input, request size and schema, authenticates and binds the tenant on the server, enforces quotas, and forwards only approved data to private Vector. Give any pre-login events a separately limited admission policy. Keep privileged credentials on the server. Record queue admission, gateway acceptance, Vector delivery or durable buffering, and downstream queryability as distinct observations. Acknowledgements and retries depend on the selected topology and permit duplicates. [Vector HTTP source](https://vector.dev/docs/reference/configuration/sources/http_server/) · [Vector delivery guarantees](https://vector.dev/docs/architecture/guarantees/)

## Local Vector proof

Use a disposable Android-only full consumer from a candidate `vf`, the pinned Flutter SDK, and an authorized physical Android device. Android provides a real SQLite path. Reuse the existing independent-consumer and native fixture approach. Keep bridge code in the disposable consumer and use only public package imports. Start the generated app with `vf run` so automatic capture and all readers observe the same run. A fixture-only user action starts the controlled journey. Keep that run live while the CLI, actual DevTools UI and separate MCP process read it. Read the finalized retained capture after capture completes. [VF 1.0 runner guide](../../integration_tests/vf1/README.md) · [DevTools packaging](../../packages/vf_devtools/README.md)

The installed CLI accepts `vf create ... --platforms android --composition full` and `vf generate feature orders --path /orders`. Use `vf inspect --list --json` to select the exact development session, then `vf trace <operation-id> --session <id> --json`, `vf logs --session <id> --json` and `vf mcp serve --project <app> --session <id>`. Follow bounded pages as required. The parity runner extracts only selected approved records from the capture, with its identity and coverage checked, and supplies those records as JSONL to Vector. A gateway, broad log-directory tail and production exporter are unnecessary for this proof.

Minimal configuration for the first proof, pending validation against the authorized Vector binary. Pass the selected JSONL through STDIN and retain the console sink's JSONL separately from process diagnostics. Record the executable version and pin, configuration hash, input and output hashes and exit status. [Vector stdin source](https://vector.dev/docs/reference/configuration/sources/stdin/) · [Vector console sink](https://vector.dev/docs/reference/configuration/sinks/console/) · [Vector CLI](https://vector.dev/docs/reference/cli/)

```toml
[sources.vf_selected_events]
type = "stdin"
framing.method = "newline_delimited"
decoding.codec = "json"

[sinks.vf_proof_output]
type = "console"
inputs = ["vf_selected_events"]
target = "stdout"
encoding.codec = "json"
framing.method = "newline_delimited"
```

```sh
"$VF_VECTOR" validate --no-environment "$VECTOR_CONFIG"
"$VF_VECTOR" --config "$VECTOR_CONFIG" < "$SELECTED_JSONL" \
  > "$VECTOR_OUTPUT" 2> "$VECTOR_DIAGNOSTICS"
```

| Acceptance | Required witness |
| --- | --- |
| Real journey | App startup, generated navigation, controller initialization and DI resolution, loading, one expected HTTP failure and a successful retry, a real SQLite commit with read-back, success state, route removal, controller disposal and completed scope disposal. The bridge HTTP server and database hold only synthetic data. Assert the final UI outcome and cleanup as well as emitted events. |
| Correlation and parity | The run identity links startup to the selected case. The operation trace links the route, controller, two distinct HTTP attempts and transaction with the correct owners. CLI, DevTools, MCP, retained JSONL and real Vector output contain the expected event IDs and identical shared approved fields. The DevTools extension visibly displays the selected trace. Capture and read every required page, and record known exclusions. |
| Safety and failure | Plant secret canaries at the HTTP and SQLite boundaries and search every artifact and sink output for them. Declare the one expected error by operation and code and reject unexpected failures. Verify global off and category/event filtering, a stalled sink with bounded queues and counted drops, interrupted capture, and deliberately missing telemetry. A gap, drop or missing required event prevents an unconditional parity pass. Reject a wrong-session read. |
| Performance and isolation | Compare the same candidate and input with instrumentation disabled and enabled on the same target. Report raw samples, median and p95 for startup and the journey, frame timing where observable, and peak telemetry queue bytes. A disabled path must skip payload builders and sink work. Holding a slow sink open must allow the journey and disposal to finish within the fixture deadline, while retaining bounded telemetry memory. |
| Receipt | Preserve the candidate and CLI identity, SDK and target, commands, run/case identity, exact assertions, Vector version and matching artifacts in a new observability evidence directory. Emit an incomplete or blocked verdict when a prerequisite or witness is missing. |

### Local preflight

An isolated official Vector 0.61.0 macOS arm64 binary matched the publisher's archive SHA-256 and accepted the configuration and a JSONL smoke event. The application was generated with a locally compiled candidate `vf`. The Android debug APK built and the device returned `INSTALL_FAILED_USER_RESTRICTED` during installation. The generated macOS fallback ran the real application and SQLite journey.

CLI, bound read-only MCP, host JSONL and Vector agreed on the IDs and canonical fields of 46 correlated events. Replay rejected missing and gapped evidence, and the actual captures contained none of the planted canaries. A controlled interruption of the disposable capture surfaced `interrupted`, preserved the prior rows and left the same live app readable. The [fixture and verifier](../../integration_tests/observability/README.md) document reproduction. The full local gate remains open for the rendered DevTools witness. Playwright reported that its Chrome automation profile was already in use. The live exporter and production delivery are subsequent milestones. Local replay receipt (local evidence `$VF_EVIDENCE_ROOT/observability.hUuEe6/replay-receipt.json`) · Capture interruption receipt (local evidence `$VF_EVIDENCE_ROOT/observability.hUuEe6/interruption-receipt.json`) · [Official Vector release](https://github.com/vectordotdev/vector/releases/tag/v0.61.0)

A separate macOS debug build ran the same fixture with observability off and on. It recorded 20 fresh process launches per mode after two warmups, alternating paired order. Startup to the first app build measured 94.19/96.45 ms median/p95 off and 108.62/110.73 ms on. The journey including its fixed wait measured 1,383.49/1,673.06 ms off and 1,396.87/1,684.59 ms on. These measurements apply to the native debug fixture. Frame and queue-memory profiles are separate. Matched timings (local evidence `$VF_EVIDENCE_ROOT/observability.hUuEe6/matched-macos-summary.json`)
