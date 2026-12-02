# vf_logger

**Status.** VF1-7.01 verified the bounded logger and redaction policy in the workspace. Host capture has its own VF 1.0 verification gate.

Classification: Foundation / portable + platform sinks. Planned work: P2.3.

P2.3b delivers portable structured logs with console, bounded memory and injected sinks. Host-side JSONL is the default persistent development log. Standalone native file sinks are Post-MVP. See the [Detailed Implementation](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Responsibility

Portable structured logging with console, bounded memory, injected sinks and diagnostic correlation.

## Dependency boundary

`vf_contracts` is the only runtime dependency. Portable sinks use an injected writer for console output and have no native IO dependency.

Follow ../../ARCHITECTURE.md. Do not add dependencies or change public contracts without coordinating with the lead agent. Candidate engines must be verified during Phase 0.

## Implementation sequence

1. Define approved level filtering, record fields, correlation IDs, bounded buffering and safe sink failure handling.
2. Implement console, bounded memory and injectable sinks. Disabled collection retains no payloads.
3. Coordinate logs with diagnostic event IDs; avoid recursive logging and duplicate events. Preserve errors without printing credentials or unredacted bodies.
4. P6.2a writes JSONL on the developer host and owns permission checks, rotation, retention and capture state. Check app, environment, instance and diagnostic session identifiers and report interrupted capture and detectable gaps. Standalone native JSONL storage follows after the MVP.

## Using structured logs

`VfLogger` filters by level and sends admitted `VfLogRecord` values to injected `VfLogSink` instances. Declare stable labels at logger construction and pass diagnostic session identity and correlation IDs when available. Undeclared text uses the fixed `log` label. `VfDiagnosticFieldPolicy` lets an app declare bounded custom field types. Sensitive aliases are filtered at the shared diagnostic boundary.

```dart
final logger = VfLogger(declaredLabels: {'request_complete'});
await logger.log(
  VfLogLevel.info,
  'http',
  'request_complete',
  fields: {'code': 'ok', 'durationMs': 42},
);
```

Awaiting `log()` confirms queue admission. Each sink has one active write and a bounded waiting queue. Slow or throwing sinks leave the other queues able to progress. `droppedWrites` reports full-queue drops. A local error callback can report sink failures outside the structured export chain. `VfConsoleLogSink` emits one JSON line per admitted record by default. `VfMemoryLogSink` evicts older records at its configured record and byte limits.

Flutter bootstrap also accepts `eventSinks: [VfEventSink(writeEvent)]`. An event sink receives the immutable admitted `VfDiagnosticEvent`, including its stable `eventId`, from both app logs and framework instrumentation. The sink's policy can narrow delivery independently. `logger.filteredFor(sink)` counts intentional sink exclusions. `logger.lostFor(sink)` counts queue overflow, failed writes and work dropped during shutdown. Existing `VfLogSink` implementations continue to receive app log records. Configured event sinks can receive approved events with interactive inspection disabled.

## Acceptance tests

- [x] Structured records, level filtering, bounded memory, diagnostic identity and correlation, sink failure isolation, and safe default field omission. Five focused tests passed against the workspace and standalone package.
- [ ] P6.2a checks host JSONL parseability, access controls, rotation, retention, and collection state from live sessions.

## Definition of done

Read ../../AGENTS.md and ../../PLAN.md before work. Follow the task authorization and prerequisites in the final implementation plan. Document public API, limitations, ownership/error behavior, supported platform evidence and engine escape hatches where relevant. Add unit/negative tests and applicable integration tests. Register safe diagnostic events/snapshots when participating in the runtime. Run format, analyze and relevant tests, and report real results. Update changelog and README once initialized.

