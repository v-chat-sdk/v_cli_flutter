# vf_diagnostics

**Status.** VF1-7.01 verified the bounded readers and shared redaction policy in the workspace. Runtime transport and host clients have separate verification gates.

Classification: Foundation / pure Dart (`vf_contracts` only; no Flutter, `dart:io`, or host tooling dependencies).

## Responsibility

Bounded diagnostic event ring buffer (accounting for full encoded JSON record bytes including metadata), per-session monotonic sequence assignment, cursor status reporting (`current`, `retentionGap`, `staleSession`), explicit payload allowlisting and two-stage redaction/deep-freezing (before retention and again at export), owner-scoped allowlisted snapshot inspectors with explicit key projection and failure/timeout isolation, and zero-retention no-op mode.

## Public API

- `VfDiagnostics`: common interface implementing `VfDiagnosticReader` and `VfDiagnosticWriter`, plus `registerInspector`, `unregisterOwner`, `isEnabled`, and `dispose`.
- `VfDiagnosticRegistry({required VfDiagnosticIdentity identity, VfDiagnosticsConfig? config, VfRedactionPolicy? retentionPolicy, VfRedactionPolicy? exportPolicy, DateTime Function()? clock})`: active bounded registry.
- `VfDiagnosticsConfig({...})`: positive bounded limits for `maxEvents`, `maxBufferBytes`, `maxPayloadBytes`, `maxEnvelopeFieldLength`, `maxNestingDepth`, `maxEntriesPerCollection`, `maxStringLength`, `maxPageSize`, `maxInspectors`, `inspectorTimeout`, explicit `allowedEventDataKeys` (empty by default), optional `allowedNamespaces`, and `additionalRedactedKeys`.
- `VfNoOpDiagnostics({required VfDiagnosticIdentity identity, DateTime Function()? clock})`: disabled implementation that retains no events, payloads, or inspector closures.
- `VfRedactionPolicy`, `VfEventBuffer`, `VfSnapshotRegistry`, `VfInspectorRegistration`, `VfSnapshotInspector`.

## Privacy and ownership guarantees

- Structured event payloads default to an empty allowlist (`allowedEventDataKeys: const {}`) and opt-in snapshot inspectors default to an empty key projection (`allowedKeys: const {}`).
- Payloads are projected, redacted, bounded, and deeply frozen before retention and again at export; sensitive keys are redacted even if allowlisted.
- Sensitive keys (bodies, tokens, authorization, credentials, cookies, headers, secure storage, private data), inline secrets (Bearer/Basic, JWTs), and absolute URLs are sanitized: ordinary external URLs are reduced to origin-only (`scheme://host[:port]`), while WebSocket (`ws://`, `wss://`) and loopback/service URLs (including path-embedded Flutter debugger auth tokens) are fully replaced with `[REDACTED]`.
- Arbitrary non-JSON objects are replaced with `[UNSUPPORTED]` without invoking `toString()`.
- Event buffer byte bounds cover full encoded JSON records (including metadata); invalid or oversize envelope fields are rejected before mutating sequence or evicting unrelated valid history.
- Snapshot inspectors are namespaced, optionally allowlisted, scoped to an `ownerId`, and isolated so throws or timeouts mark only that namespace unavailable (`partial: true`) without leaking error details or blocking other inspectors.
- Disposing an inspector handle or calling `unregisterOwner(ownerId)` removes the inspector and suppresses in-flight results from disposed owners.

## Role-aware reads

Privileged readers use the version 2 `VfDiagnosticHandshake`. Evaluate it against
the authenticated local connection, expected project, full runtime identity,
and the allowed client set. Profile and release peers are denied. Production
debug requires local CLI or DevTools opt-in. Production MCP and automatic
capture are denied. Retained event and legacy snapshot encodings stay on
version 1 with additive role and build-mode identity fields.

`VfRoleAwareDiagnosticReader` binds event continuations to session identity,
filter, and scanned sequence. Snapshot continuations bind a frozen revision.
Bounded snapshot projections expose omissions with `truncated`, including on
the final page. A busy inspector read preserves existing healthy cursors. A
timed-out provider remains fenced from duplicate invocation until its earlier
work settles.

## Limitations

- Pure Dart in-memory implementation; transport attachment (VM Service, DWDS), DevTools extension, and host JSONL persistence belong to `vf_flutter`, `vf_cli`, and `vf_devtools` in later phases.
