## Design Critic review

Mode: REVIEW. Standard: feature-spec-standard.md. Lens: one inspection protocol and its trust boundary across CLI, DevTools, MCP, and host JSONL.

Section 5 states the right end state, and `DECISIONS.md` VF1-A16 matches it: one canonical record, authorize every reader from effective role, build mode, and verified identity. The section is not yet one contract. Two sentences authorize opposite readers, the handshake schema is unnamed, and the retained parity oracle cannot prove the new rules. Those are design contradictions. The redaction copies, name-based host checks, inspector cap, and Windows early-returns are implementation work the text already points at.

### Standard compliance

The feature-spec standard requires a fresh engineer to see the behavior, the rejected alternatives, and the mitigations. Section 1.9 rejects a second diagnostic broker. Section 5 does not reject a fallback. It both tells old readers to ignore new fields and tells privileged readers to fail closed when role is missing. Windows storage says "compare a native implementation before selecting a dependency" without a rejection. Risks are named. Several mitigations are not decidable from the text.

### Findings

**DC-OBS-01 — Required contract clarification — Blocker**

Locator: `docs/designs/vf_ecosystem/design_draft.md` lines 608 and 672; `AGENTS.md` line 19; `docs/observability/README.md` lines 21–23 and 35; `packages/vf_contracts/lib/src/diagnostic_identity.dart` lines 1–30; `packages/vf_flutter/lib/src/diagnostics/debug_inspection_registration.dart` lines 102–108; `packages/vf_cli/lib/src/inspection/session_protocol.dart` lines 63–71 and 213–216.

Affected packages: `vf_contracts`, `vf_flutter`, `vf_cli`, `vf_mcp`, `tool/vf_devtools_app`.

The design contradicts itself and the repo rules. Line 608 says additive fields may be ignored by old readers, then says a negotiated version is required before privileged readers accept role. Line 672 says missing, unknown, or mismatched role fails closed, and that a client label, environment name, path, or editable descriptor never grants access. `AGENTS.md` line 19 forbids production debug endpoints. Section 5.5 allows an explicit local CLI/DevTools opt-in on production-role debug, with MCP and default JSONL off. The boundary note lists production debug endpoints as deferred (README line 23) and also says production debug is off by default (line 35). README line 21 still says reads use "the existing environment policy."

Current form: `VfDiagnosticIdentity` is `appId`, `environment`, `instanceId`, `sessionId` at protocol version 1. `VfSessionHandshake` is that identity plus `mcpAllowed`. `SessionClientRole` is only `cli` or `mcp`. There is no `devtools` reader. A missing `client` parameter becomes `cli` (`debug_inspection_registration.dart` line 102). DevTools calls `ext.vf.snapshot` and `ext.vf.events` with no `client` (`tool/vf_devtools_app/lib/src/vm_service_inspection_gateway.dart` lines 122–160). Production MCP denial runs only when `isMcp` is true (`inspection_dispatcher.dart` lines 35–38). Omitting `client` therefore takes the CLI grant. Host denial uses the environment string `prod` or `production` (`isProductionEnvironment`), not `VfEnvironmentRole`.

Counterexample: a custom environment named `live` with role `production` does not match `isProductionEnvironment`. The runtime already stores the real role on the `vf.flutter` section (`flutter_bootstrap.dart` lines 200–216) and refuses MCP from that role (`debug_inspection_registration.dart` lines 55–57). The handshake the host trusts does not carry the role, so a version-1 reader that "ignores" a new field keeps the name check.

Consequence: CLI, DevTools, and MCP cannot implement one fail-closed grant. An opt-in production debug endpoint violates `AGENTS.md` until the owner changes that rule.

Smallest resolution: Pick one product rule. Either production-role inspection is impossible in every build, or the local debug opt-in is explicit and `AGENTS.md` plus the deferred-endpoint sentence are amended. Then set protocol version 2 as required. Put `environmentRole` (`development`, `staging`, `production`), `buildMode` (`debug`, `profile`, `release`), and `client` (`cli`, `devtools`, `mcp`) on the handshake. Missing client, missing role, unknown role, or a role that disagrees with the live runtime is denial before any snapshot or event read. Do not infer role from `identity.environment`. Do not let a version-1 reader remain privileged. MCP discovery lists only sessions that this reader may open.

Acceptance: A version-1 handshake is rejected. A `live` / `production` / `debug` session with inspection left at the default has no `ext.vf.session`. The same session with the documented opt-in, if that rule is kept, answers CLI and DevTools and denies MCP and automatic JSONL. An events call with no `client`, and an empty event page, are denied before the buffer is read.

**DC-OBS-02 — Required contract clarification — Major**

Locator: `design_draft.md` lines 632–636 and 653; `packages/vf_flutter/lib/src/flutter_bootstrap.dart` lines 35–45; `packages/vf_flutter/lib/src/flutter_diagnostic_log_sink.dart` lines 10–16; `packages/vf_diagnostics/lib/src/redaction_policy.dart` lines 261–279; `packages/vf_cli/lib/src/inspection/jsonl_capture.dart` lines 347–349 and 410–416; `packages/vf_mcp/lib/src/mcp_sanitizer.dart` lines 22–66 and 249–267; `integration_tests/mvp/verify_session_parity.dart` lines 53–55 and 352–365.

Affected packages: `vf_contracts`, `vf_diagnostics`, `vf_logger`, `vf_flutter`, `vf_cli`, `vf_mcp`, DevTools.

"One portable redaction policy" is not specified tightly enough to unify the copies, and one sentence still treats the log API as undecided. Line 634 says to evaluate a static label. Line 636 says unclassified free text, stacks, bodies, credentials, endpoints, private ids, query values, cache contents, and overlay text cannot enter shared records, with patterns only as a second defense.

Current copies disagree:

- `VfRedactionPolicy` keeps a non-loopback `http(s)` host and port and drops the rest of the URI. Depth 4, 32 entries, 256-character strings, 4096-byte payload.
- `VfMcpSanitizer` uses the same host/port keep, and also redacts `endpoint` and `debug_uri`. Depth 6, 128 entries, 1024-character strings. No allowlist.
- JSONL redacts every `scheme://` value and keys containing `uri`, `url`, `endpoint`, or `address`.
- The parity checker, with `diagnostic: true`, rejects any `://` string. Its own comment says payload text is not compared across exporters.

The logger path puts caller prose into the shared stream. Bootstrap allowlists `message`. `_FlutterDiagnosticLogSink.write` stores `record.message` under that key. `_sanitizeLogText` pattern-scrubs the string. Prose that does not match the token patterns stays in the retained event.

Consequence: A shared fixture cannot "compare safe fields" until the canonical value grammar exists. Unifying on today's diagnostics policy would keep public hosts that JSONL and the parity checker both reject.

Smallest resolution: Move one allowlist-and-type policy into `vf_contracts` and delete the private copies. Shared values are opaque ids, counters, enumerations, and booleans. Free text, including `message`, is console-only and is not a diagnostic field. Every absolute URI is redacted in shared records. The CLI launch URL stays a separate public locator and is not copied into events, snapshots, JSONL, or MCP. Patterns remain a second pass, not the contract.

Acceptance: One fixture seeds a credential, a bearer token, a loopback debugger URI, a public `https` URL, overlay text, and an unknown inspector key. Before retention and again at console, JSONL, CLI, DevTools, and MCP, the safe fields are identical and the seeded secrets and URLs are absent. A log line's prose is absent from the event `data` object.

**DC-OBS-03 — Required contract clarification — Major**

Locator: `design_draft.md` lines 657–662; `packages/vf_diagnostics/lib/src/event_buffer.dart` lines 141–198; `packages/vf_mcp/lib/src/inspection_tools.dart` lines 364–448; `packages/vf_mcp/lib/src/mcp_config.dart` lines 18–31.

Affected packages: `vf_contracts`, `vf_diagnostics`, `vf_cli`, `vf_mcp`, DevTools.

Paging rules conflict once a row cannot shrink. Line 659 requires a too-large first row to return a narrowing error and a stable cursor. Line 662 says trimming must not skip an unreturned match. Event filters (namespace, owner, operation, category, level) do not make one record smaller. The event payload ceiling is 4 KiB and the MCP response cap is 64 KiB, so one admitted event fits, but a 50-by-4 KiB page does not. A snapshot section has no per-section ceiling under that 64 KiB cap.

Current MCP behavior: if later events do not fit, `nextSequence` becomes the last kept event's sequence and `truncated` is set. That continuation does not skip. If the first encoded body does not fit, the result is `response_too_large` with no cursor (`inspection_tools.dart` lines 426–448). Snapshot trimming drops later sections and sets a whole-document `truncated` flag, with no section cursor and no name for the dropped section (`inspection_tools.dart` lines 322–361). An omitted section looks empty, which line 621 forbids.

`VfEventBuffer.readEvents` returns `retentionGap` and the later retained events in the same page. `nextSequence` is the last returned sequence. The missing range is not a field. A client that treats `retentionGap` as "discard this page" stops early. A client that ignores status continues without showing the gap.

Smallest resolution: Admit an event or section only when its encoded form fits the smallest reader cap (64 KiB). An indivisible oversize row returns `oversized` and the same cursor. It does not advance. State that a gap page includes `gapAfter` and `gapThrough`, and that retained records after the gap are in that same page. Bind the cursor to session identity, filter, and snapshot revision. A mismatched filter is `stale_cursor`, not a silent reread. Name every section omitted for size. Do not report it as empty.

Acceptance: A page that exceeds 64 KiB resumes at the last returned sequence with no missing match. A one-row oversize response repeats the same cursor. A read whose `after` is below the eviction watermark reports the skipped sequence range and the records that are still retained. Two filtered reads do not accept each other's cursor.

**DC-OBS-04 — Required implementation or verification task — Major**

Locator: `packages/vf_diagnostics/lib/src/snapshot_registry.dart` lines 111–114 and 152–195; `packages/v_cli_flutter/lib/src/official_module_set.dart` lines 261–275; `packages/vf_flutter/lib/src/diagnostics/scope_inspection.dart` lines 47–70; `packages/vf_flutter/lib/src/flutter_bootstrap.dart` lines 193–196; `design_draft.md` lines 619 and 658.

Affected packages: `vf_diagnostics`, `vf_flutter`, `v_cli_flutter`, `vf_logger`.

Inspector work is not isolated to the budget the design states. `registerInspector` throws `StateError` at 32 inspectors. Official module init calls that method from `_inspect`, so a full composition that exceeds the cap fails startup. Scope inspection breaks out of the loop instead. Bootstrap skips `vf.flutter` and reports nothing. The design says an optional inspector cannot fail startup and that omitted namespaces are reported with reasons.

`capture` runs every inspector through `Future.wait` with no cap. The design's initial cap is two. On timeout the future is left running, and the next `capture` starts the inspector again. The design forbids restarting work that is still outstanding. A synchronous inspector runs on the calling isolate before the 250 ms timer can fire. The design already says a deadline cannot preempt that. `VfLogger.log` still awaits every sink in order (`vf_logger.dart` lines 58–63), so one slow sink holds the log future. The design says a sink must not block the UI path or re-enter on its own error.

This is not a sandbox gap. Third-party app code is already trusted to run. The defect is startup failure, piled-up work, and silent omission.

Smallest resolution: Registration returns a recorded omission instead of throwing. `capture` keeps at most two inspector calls in flight, shares an outstanding call for the same namespace, and does not start another until that call finishes or the owner is disposed. Official projections stay within the 32-inspector and 64 KiB section budgets, or the omitted official names fail the composition test. Log dispatch does not wait on a slow sink.

Acceptance: With `maxInspectors` below the official set, startup succeeds and the snapshot lists each omitted namespace and `inspector_limit`. A slow inspector yields one `unavailable` section, and a second read does not enter that callback again while the first call is outstanding. A throwing sink does not produce a second diagnostic record.

**DC-OBS-05 — Required contract clarification — Major**

Locator: `design_draft.md` lines 668–674 and 680–688; `DECISIONS.md` D09; `packages/vf_cli/lib/src/commands/run_log_capture.dart` lines 22–40; `packages/vf_cli/lib/src/inspection/jsonl_capture.dart` lines 245–248; `packages/vf_cli/lib/src/inspection/session_store.dart` lines 352–388.

Affected packages: `vf_cli`, generated app docs, `vf_mcp`.

Generated skills can walk around the MCP boundary the design just defined. D09 and line 668 keep official Dart/Flutter MCP beside VF MCP, and line 680 tells project guidance to describe them together. VF MCP has no shell, eval, mutation, or raw VM Service. The debug service still treats a missing `client` as `cli`. An agent that follows the Dart tooling can call `ext.vf.*` as the CLI reader and can evaluate expressions the redaction layer never sees. Line 672 correctly says VF does not sandbox a process that already holds debugger credentials. The skill text does not say that.

Windows protection is testable only after the allowlist is named. Line 674 allows "explicitly authorized system principals" without SIDs. The proof uses a second ordinary user. An implementation can grant `Administrators` and still pass that proof. Current source does not implement the boundary: `JsonlCapture._openCaptureDirectory` throws on every Windows path, while `SessionStore` returns before the 0700/0600 checks on Windows. Descriptors can be written with inherited ACLs. `RunLogCapture.attach` starts capture for any published summary and does not consult role, so a production-role debug opt-in, if DC-OBS-01 keeps it, still persists JSONL on POSIX.

Smallest resolution: Generated `AGENTS.md` and skills may name `vf inspect`, `vf logs`, and `vf mcp serve` as the only VF inspection tools. They must say that Dart VM evaluation and raw `ext.vf.*` calls are outside redaction and are not a substitute for a denied MCP read. Name the Windows ACL: owner SID plus `SYSTEM` only, or document an elevated administrator as accepted. Apply that check to descriptors, manifests, segments, and replacement files on the opened object. Refuse the path if the check cannot be made. If production-role JSONL stays off, `RunLogCapture` must not open a capture for that role.

Acceptance: The AI fixture fails when generated guidance tells the agent to evaluate an expression or to call `ext.vf.snapshot` itself. On a real Windows runner, the owner can capture, rotate, and recover a spaced non-ASCII path. A second ordinary user cannot read or replace it. A junction swapped in before the read is refused without a byte returned. POSIX keeps the same refusal for a non-owner. Production-role debug, under the rule chosen in DC-OBS-01, does not create `.vf/logs/<session>`.

**DC-OBS-06 — Required implementation or verification task — Major**

Locator: `integration_tests/mvp/verify_session_parity.dart` lines 167–191 and 352–365; `design_draft.md` lines 684–690 and 724; `packages/vf_flutter/lib/src/flutter_bootstrap.dart` lines 125–131; `packages/vf_config/lib/src/config_validator.dart` lines 31–38.

Affected packages: `vf_flutter`, `vf_cli`, `vf_mcp`, `integration_tests/mvp`, six app targets and three CLI hosts.

The historical parity program cannot discharge the Section 5 proofs. It requires `buildMode == debug`, `effectiveMcpEnabled == true`, a nonempty untruncated page, and `status == current`. It maps role with `environment == 'dev' ? development : staging`. It does not compare event `data`. Section 6.3 cites this file next to the new six-target checks for gaps, canonical redaction, role denial, production MCP denial, and profile/release absence. Using it unchanged fails a renamed environment, a gap, an empty authorized page, and a profile build, and it passes metadata-only captures whose payloads differ.

Profile and release omission is already the source shape: `registerDebugInspection` runs only inside `kDebugMode`, and `effectiveInspectionEnabled` requires `buildMode == debug`. Service extensions are not unregistered after dispose (`debug_inspection_registration.dart` lines 65–66). A later call fails from the empty live map, but the RPC name remains on that isolate. A negative test that treats RPC presence as "endpoint shipped" is wrong for a debug process that previously registered, and it is the right check for a profile or release artifact that never registered.

Smallest resolution: Add a new oracle. Keep `verify_session_parity.dart` labeled as the retained debug dev/staging lane. The new oracle takes role and build mode from the handshake, compares the canonical safe field set, accepts an explicit gap page, denies production-role MCP before an empty page, and checks profile and release artifacts plus a live attach for absence of `ext.vf.session`. Do not treat a debug process that once registered the extension as a release artifact.

Acceptance: On each of the six targets, one authorized debug session matches identity and one safe event across JSONL, CLI, DevTools, and MCP. Separate cases pass for unknown role, mismatched role, empty page, two sessions in one project, a closed runtime, renamed production default-off, production MCP denial, and profile/release artifact and live absence. The Windows and Linux host lanes record a real runner or **BLOCKED**. No new product run was claimed for this review.

**DC-OBS-07 — Deferred functionality — Nit**

Locator: `design_draft.md` lines 195–196 and 686; `design_draft.md` lines 730–732; `benchmarks/README.md` lines 3 and 14.

Affected packages: benchmark fixtures, `vf_diagnostics`, app targets.

Diagnostic release limits are intentionally unchosen. Section 1.8's 10% p95 startup and 20% p95 lookup caps are candidate DI numbers, not an inspection budget. `benchmarks/README.md` says the suite is pending. Section 6.4 says numeric thresholds come after measured baselines. That is an honest deferral. It becomes a false gate if the DI percentages are reused as the diagnostics pass.

Smallest resolution: Keep one benchmark row for the same workload with inspection disabled and enabled. Report raw samples, p50, p95, retained counts, and the measurement limits. Set the release number only from that row.

Acceptance: A VF 1.0 performance claim cites that row. It does not cite the DI candidate percentages as inspection evidence.

### Rubrics with no separate finding

Lazy-read neutrality is specified at `design_draft.md` line 619 and is the current registration shape. Official snapshot closures are taken after the adapter exists. `VfNoOpDiagnostics.registerInspector` does not retain the callback. Disabled inspection does not install the debug extension. No design contradiction showed up there.

Hot reload keeping the session, and restart creating a new session, agrees with extensions that are installed once per isolate and with identity created in bootstrap. The leftover RPC name is a test constraint under DC-OBS-06, not a second protocol.

Read-only MCP tool shape, unknown-tool failure, and the absence of shell or eval on the VF server match lines 668 and the current `VfInspectionTools` annotations. The hole is the adjacent Dart VM path in DC-OBS-05, not a write tool inside `vf_mcp`.

### Evidence limits

This review used local source and the listed design files. It did not execute tests, run a device or browser, or modify the tree. `concepts_brief.md`, `PLAN.md`, `ROADMAP.md`, `STATUS.md`, `docs/research/getx-issue-coverage.json`, `docs/testing/mvp-verification.md`, `reviews/concepts/synthesis.md`, and `integration_tests/mvp/required_cases.json` were not read end to end. `AGENTS.md`, `DECISIONS.md`, `ARCHITECTURE.md`, the verification matrix, the CLI inventory, and the public API inventory were searched and cited where they control this lens. No supplied path was unreadable.

### Scope verdict

Section 5 does not yet pass the feature-spec bar for this lens. Close DC-OBS-01 before implementation, or the role, opt-in, and version rules will be implemented twice. DC-OBS-02 and DC-OBS-03 must name the field grammar and the cursor before the shared fixture is meaningful. DC-OBS-04 through DC-OBS-06 are then verification against the current counterexamples. DC-OBS-07 stays deferred until a real baseline exists. Retained MVP parity is not VF 1.0 inspection acceptance.
