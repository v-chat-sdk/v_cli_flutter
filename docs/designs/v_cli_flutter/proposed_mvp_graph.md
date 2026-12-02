# Proposed MVP task graph and acceptance

**Status:** Historical proposal from the independent EGM Brainstorm review. The [current MVP execution specification](v_cli_flutter.md#detailed-implementation-plan) defines the reconciled task order and acceptance evidence. Retained here as reviewer-to-design provenance. [Review record and primary source checks](reviews/execution-and-source-checks.md)

The reviewers agreed that generation, toolchain access and inspection need an earlier integrated proof. Keep P1.1b as the first proposed implementation task after approval, with all 18 existing package boundaries. Move risky cross-platform proofs ahead of engine expansion. Grow one CLI-generated consumer outside the workspace into the final acceptance fixture.

```mermaid
flowchart TD
    approval[Final EGM design approval and task authorization] --> workspace[P1.1b mixed workspace and focused Flutter test member]
    workspace --> cli[P1.2 P1.3 and focused local P1.4 checks]
    cli --> contracts[P2.1 controlled ownership prototype and portable contracts]
    cli --> generated[Early CLI generated debug consumer and environment shells]
    generated --> attachment[P3.5 authorized native and Web attachment and event read]
    contracts --> runtime[P2.2 through P2.6 runtime foundation and contract tests]
    runtime --> engines[Explicit MVP state router HTTP and service slices]
    generated --> engines
    attachment --> inspection[Host JSONL marker proof then persistent logging]
    inspection --> parity[Actual CLI DevTools and MCP parity per target]
    engines --> evidence[Generated app and release evidence for Android iOS and Web]
    parity --> evidence
```

## Proposed checkpoints

| Checkpoint | Lowest-cost proof and exit | Original tasks and dependencies |
|---|---|---|
| Workspace foundation | Enroll all packages as inert skeletons in reviewed layers. Include one real Flutter smoke member using the SDK's `flutter_test`, so the mixed solve tests the intended SDK pins. Preserve `test 1.32.0` and the P1.1a record. Check the real mixed graph and independent pure-Dart CLI resolution. No default engines enter the skeleton solve. | P1.1b, then P1.2/P1.3 and focused local checks from P1.4. Full G1 keeps its existing evidence. |
| Portable runtime rules | Before freezing the first signatures, prove ownership and delivery with a disposable deterministic behavior model. Carry identical cases into `vf_core`. Keep Flutter-type-free contracts in `vf_contracts`, and put any essential shared widget-facing seam in an engine-free library in `vf_flutter`. The reference adapter must compile and resolve independently. Resolve concrete dependency edges when used. | P2.1 before P2.2–P2.6. Narrow P3.1/P3.2 proofs can challenge provisional state or route-specific surfaces before they widen. No new package without demonstrated need. |
| Early generated consumer | Generate an outside-workspace app through an actual standalone activation. Use a minimal development variant for the first proof, with runnable public settings, native flavor/scheme shells and stable local test origins. Keep the user-facing default a small app with full composition as agreed. Add fixture-only marker and test code in a disposable generated copy. After first proof, reuse this path for the full acceptance app. | Early portions of P5.1/P5.3/P5.4 alongside foundation work. Reuse Flutter creation, run and build where possible. P1.2 CLI activation and consumer dependency resolution are separately verified. |
| Early inspection feasibility | Through the intended debug launch path, prove one authorized session, one bounded snapshot, and one sequenced event reaching host JSONL on the generated fixture. For Web the Playwright-observed page and the inspection reader must share an instance marker. Prove Android and iOS separately. Check DevTools discovery from a development-only consumer package and release endpoint absence as the proof grows. Check the candidate MCP STDIO handshake in an isolated host fixture before adopting a package edge. Log a blocker for any unavailable required path. | P3.5 after minimal debug bootstrap and a provisional bounded payload. Prototype session selection and event retrieval before P6.2 persistence. Candidate discovery uses existing Flutter machine events. Final multi-client parity follows in P6. |
| Engine cooperation and composition | Use GoRouter for matching and guards, Signals for reactivity and Dio for transport and cancellation. VF supplies ownership, delivery and common contracts. Add isolated preferences, native secure storage, cache and key-based locale fallback. Prove the same feature API on all targets and full, minimal and custom outside-workspace consumers. Test a small reference adapter omitting the official GoRouter implementation and its exclusive closure. | MVP portions of P3.1–P3.4 and P4.1–P4.8. Keep the full engine matrix, typed or advanced generation, nested tabs and auth refresh work at their already planned later milestones. |
| End-to-end acceptance | Use approved local fixtures for unpublished VF dependencies. Exercise one additive, deterministic feature scaffold with dry-run, explicit conflict reporting and no edits to existing app source. Complete `vf create`, `vf run`, `vf build`, IDE and Makefile paths. Connect real CLI, DevTools and MCP consumers to the same verified inspection session and validate persistent JSONL and release exclusion per platform. | MVP portions of P5.1–P5.6, P6.1–P6.5 and P7.1–P7.3. Keep full project/dependency tooling, tooling publication and full-phase gates distinct. |

## Proposed MVP evidence gates

| Gate | Evidence that closes the gate |
|---|---|
| Runtime ownership | Use controlled futures for cancellation before delivery, cancellation after factory completion but before managed callback, and both sides of caller-owned handoff. Fence the closing subtree before awaiting child cleanup. Verify child waiters can cancel without cancelling a shared root-owned creation, and exercise dependent cleanup, independent async cycle detection, and late failure reporting after scope closure. Use the smallest attempt and wait tracking needed. Keep configurable shutdown and full graph analysis later. |
| Navigation | Define result and event order for the portable `go`, `push`, `pop` and `replace` operations. Prove VF-owned opaque instance IDs for repeated paths, rejected guards, cancelled iOS swipes and actual platform Back. Fence managed writes at committed removal and prove the safe visual detach/disposal point. For Web, prove a declarative URL-backed flow with URL, Back/Forward, direct entry and refresh. Document separately what pending in-memory results mean within a live runtime and what a fresh launch can reconstruct from the URL. |
| Composition | Run a standalone Dart CLI and independent full, minimal and custom consumers. Use disposable test-only sources for unpublished sibling packages. Check the actual resolved graph. Derive the manifest, facade and module wiring from one selected module set. A dependency-excluding installation uses the engine-free composition rather than the full umbrella. Keep native escape hatches explicit. |
| Environments | Verify development, staging and production at each target through the agreed entry points. Generated output uses configurable native identities and separate Web origins, with public settings and typed validation. Keep `vf.yaml` for the environment mapping and the approved `.env.*` files for public per-environment settings. Try Flutter's existing define-file mechanism, app-flavor value and native IDE launch support before adding custom tooling. Fail invalid mappings before services initialize and compare selected versus actual identities. Exercise side-by-side mobile installs, native secure storage, independent browser data and a credential isolation case in one browser profile. Ports can separate browser storage origins while cookies need separate host scoping or an explicitly tested cookie policy. |
| Inspection and logs | Use one redacted protocol and one default host JSONL path per application, environment and running instance. Keep the app's console and injectable logger sinks. A standalone on-device file sink can follow after MVP. Prove authorized development and staging debug attachment and log isolation on all three targets. Use a small session listing and bounded snapshot/event read surface. DevTools discovery and actual client parity require real consumer and session evidence. Check production MCP denial, debug-only registration and release endpoint absence. Record reconnection behavior on supported paths. |

### Platform evidence matrix

Use the same application fixture and record the target, actual environment, mode, launch or build command, observed result and artifact. A runnable debug session and an artifact are separate evidence.

| Target | Required runnable evidence | Required build and isolation evidence |
|---|---|---|
| Android | Physical device or authorized emulator, system Back, live runtime and authorized inspection | Debug and release APK artifacts. Verify all environment IDs and side-by-side storage and session behavior. |
| iOS | Authorized simulator, Cupertino navigation with committed and cancelled gestures, live runtime and authorized inspection | Debug simulator build and an unsigned device release artifact where supported. Verify side-by-side variants and Keychain isolation. Separate simulator runtime evidence from the device release artifact and report missing signing or entitlements as applicable. |
| Web | Playwright-observed history, direct links and refresh. Match a live browser marker from the authorized debug reader and the host JSONL. | Debug and release Web artifacts, separate environment origins, independent browser data and credential isolation. Keep the live debug attachment check separate from the Web debug build. |

Progress remains blocked for a required verification path when its tooling, authorization or device is unavailable. The early proofs surface these limits before final integration. Consultation is required if a failed proof implies changing the allowed inspection boundary, a package boundary, an approved environment policy or one of the three platform outcomes.

## Keep outside the MVP critical path

- Typed Slang generation, AST-based source mutation, a second production router, advanced state and routing features, auth refresh and retries beyond the approved HTTP slice.
- A new debug broker or transport until P3.5 demonstrates why the existing path is insufficient. Full tool catalogs, rich dashboards, standalone device file persistence and advanced discovery can follow the host-persisted, read-only MVP.
- Release publication, desktop app support, optional virtual-device setup, SDK changes and new dependencies have separate constraints and evidence requirements. None is implied by the review.
