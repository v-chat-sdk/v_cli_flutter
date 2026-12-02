# vf_mcp

**Status:** P6.4a read-only STDIO MCP server implemented. Live end-to-end session parity against installed `vf mcp serve` and platform targets is verified in P7.1a.

Classification: Host-only AI tooling.

## Responsibility

Local, strictly read-only STDIO MCP server exposing bounded diagnostic snapshots and events from an injected `vf_contracts` `VfDiagnosticReader`, complementary to the official Dart/Flutter MCP server.

## Dependency boundary

- Runtime dependencies: `dart_mcp ^0.5.2`, `vf_contracts ^0.1.0-dev.1`.
- Pure Dart host tooling only: no Flutter SDK dependency and no dependency on `vf_cli`.
- Session discovery, local `.vf/sessions` validation, loopback VM Service/DWDS transport, and per-call runtime authorization are supplied by the host caller (lead-owned `vf_cli` `mcp_command.dart`) via an injected `VfDiagnosticReader`.

## Public API

- `VfMcpServer.serveStdio({required VfDiagnosticReader reader, VfMcpServerConfig config, Stream<List<int>>? input, StreamSink<List<int>>? output, Sink<String>? protocolLogSink})`
- `VfMcpServer.stdio({...})`
- `VfMcpServerConfig` (server name/version, optional bound `sessionId`, strict request/response/incoming-frame byte caps, event page caps, `toolTimeout`, optional `errorMapper`)
- `VfMcpToolError` and `VfMcpErrorMapper`
- `VfInspectionTools`

## Exposed tools

Every tool declares `readOnlyHint: true`, `destructiveHint: false`, `idempotentHint: true`, `openWorldHint: false`, and `additionalProperties: false`.

| Tool | Arguments | Output |
|---|---|---|
| `vf_snapshot` | `{}` | Version 1 `VfDiagnosticSnapshot` JSON for the selected authorized session. |
| `vf_events` | `{sessionId?, after?, limit?}` | Version 1 bounded event page `{version, sessionId, identity?, status, nextSequence, after, limit, truncated?, events}`. `sessionId` is optional when bound at server startup (and must match if supplied), and required otherwise. `after` is `0..9007199254740991` (default `0`); `limit` is `1..100` (default `50`). |

## Security, bounds, and limitations

- **Read-only only:** No mutations, arbitrary eval, shell execution, raw filesystem access, or arbitrary remote endpoint inputs. Unknown tools return a sanitized JSON error (`unknown_tool`).
- **Per-call authorization & production denial:** Each tool call delegates to the injected `VfDiagnosticReader`. In addition to CLI/runtime policy enforcement, `vf_mcp` rejects `prod`/`production` snapshot and event identities (`mcp_denied`) and enforces bound `sessionId` agreement (`stale_session`).
- **Strict STDIO framing & bounds:** Stdout carries only newline-delimited JSON-RPC 2.0 frames. Incoming STDIO lines are capped (`maxIncomingFrameBytes`, default 64 KiB), tool arguments are capped (`maxRequestBytes`, default 4 KiB), responses are sanitized and capped (`maxResponseBytes`, default 64 KiB), and reader calls time out cleanly (`toolTimeout`, default 10s) without unhandled errors or stack traces.
- **Redaction:** Defense-in-depth redaction strips ANSI/control characters, debug `ws://`/`wss://` URIs, loopback URLs, URL paths/queries, JWTs, `Bearer`/`Basic` auth values, and sensitive keys before serialization.
- **Scope limits:** Expanded filtering, views, exports, and multi-session switching remain Post-MVP. Live platform attachment and cross-client parity are verified via `vf_cli` and P7.1a, not by package unit tests alone.
