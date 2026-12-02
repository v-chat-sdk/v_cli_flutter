# VF 1.0 formal design

The runtime plugin authoring scope in this design baseline was superseded by [RFC 0007](../../../rfcs/0007-community-adapters.md). Current community providers use ordinary packages and typed module declarations.

- **Author** Hatem Ragab
- **Date** 2026-11-26
- **Status** All six sections are approved at the architectural level. Goldfish contract corrections and readiness findings are resolved in the reviewed specification. Product implementation requires final independent review, formal design approval and explicit authorization.

[Approved concepts brief](concepts_brief.md) · [Independent concepts review](reviews/concepts/synthesis.md) · [VF 1.0 acceptance policy](vf-1.0-acceptance.md) · [Final Goldfish report](reviews/final/consolidated_review_report.md) · [Implementation specification](implementation-plan.md)

## Overview

VF helps developers create a Flutter app, add a feature that already works, and see which resources own its behavior. The full installation offers one application-facing API. Minimal and custom installations keep the same ownership rules and choose their capabilities. A standalone Dart CLI generates consumers of the documented public contracts.

## The problem

The internal MVP proved that scoped Flutter apps, an installed CLI, and shared debugging can work together. Full and custom scaffolds already describe the same modules separately. They now differ in controller and module inspection. If later features build on those two paths, the same VF API can acquire different behavior depending on how the app was generated. Session recovery, connected generation and replaceable engines need shared authorities and testable public boundaries.

## Goals

- Use one canonical composition model for direct installers, full and custom generated apps, and third-party providers.
- Give app-wide calls a concise facade while keeping lifetime, cancellation, account and route ownership explicit.
- Establish session retirement, durable acceptance and replay, and host generation authority before designing their dependent workflows.
- Use the six-target release policy, the separate CLI host matrix, and actual independent consumer and regression evidence to substantiate support.

## Non-goals

The approved scope defers GetX compatibility, migration and API cloning, experimental-version upgrades, production interactive debugging, remote executable generator hooks, and a general distributed sync engine. Keep the full persistent offline and community authoring capabilities approved for VF.

## Section 1. Core Architecture, Package Boundaries, Canonical Composition, and Public Contracts

The owner approved the Section 1 architecture, including B1–B4, and the DI API refinement in Section 1.3. Examples use candidate signatures. Checkout evidence comes from source and explicitly named retained runs. Prototype verification is pending. Use the [decision register](../../../DECISIONS.md#vf-10-formal-design-decisions), [API inventory](public-api.md), [package graph](package-dependency-graph.md), and [requirements matrix](requirements-traceability.md) as the cross-section records.

### 1.1 Checkout baseline and risks

| Area | Checked evidence | Gap for VF 1.0 |
| --- | --- | --- |
| Runtime | `VfRuntime.start` validates and orders modules, binds root data before initialization, and cleans acquired work on failure. Child scopes own their declarations and resources. [Runtime](../../../packages/vf_core/lib/src/vf_runtime.dart) · [Scope](../../../packages/vf_core/lib/src/vf_scope.dart) | Explicit default-runtime installation, session authority and replacement conformance across all capabilities need design and proof. |
| Composition | The umbrella builds official modules. The CLI emits separate declarations for custom consumers. Full passes controller inspection and eagerly resolves HTTP during module initialization. Generated custom state uses a bare controller and its HTTP registration is lazy. Generated navigation also casts to GoRouter. [Full composition](../../../packages/v_cli_flutter/lib/src/official_module_set.dart) · [Generator](../../../packages/vf_cli/lib/src/project/project_generator.dart) | Canonical provider declarations, independent exclusion checks, parity for shared capabilities and a Flutter mount interface. |
| Sessions and storage | Storage namespaces can include a session. Individual storage calls and the memory cache do not supply a journal transaction. The storage adapters recheck their scope after awaited backend calls. That can suppress delivery even if the backend already wrote. HTTP has its own late-delivery guard. [Storage port](../../../packages/vf_contracts/lib/src/vf_storage.dart) · [Preferences adapter](../../../packages/vf_storage/lib/src/preferences_adapter.dart) · [Secure adapter](../../../packages/vf_storage/lib/src/native_secure_storage_adapter.dart) · [HTTP package](../../../packages/vf_dio/README.md) | Durable retirement, handling already-submitted writes, transaction-backed queue and projection, and lost acknowledgement recovery. |
| Host tools | The Dart CLI delegates base projects to Flutter. VF has checked file writes and a transaction for its own changes. Local CLI, DevTools, and read-only MCP share bounded diagnostics on the retained MVP lanes. [File transaction](../../../packages/vf_cli/lib/src/project/generated_file_transaction.dart) · [Closeout](../../testing/mvp-verification.md#internal-closeout) | One public declarative plan, explicit file and subprocess outcomes, richer metadata, and separate six-target and three-host proof. |

### 1.2 Package ownership and canonical composition

**Canonical composition decision (B3, P0).** Start with the 18 existing packages. A proposed package split or addition requires solved dependency-graph evidence of a meaningful benefit and owner approval. Arrows show dependency direction. The [package graph](package-dependency-graph.md) records direct VF edges and the proposed placement of optional behavior.

```mermaid
flowchart TD
    Full["v_cli_flutter full consumer"] --> Foundation["vf_flutter"]
    Full --> Modules["Selected official feature packages"]
    Custom["Generated or direct custom consumer"] --> Foundation
    Custom --> Modules
    Custom --> External["Independent adapter packages"]
    Minimal["Minimal consumer"] --> Foundation
    Foundation --> Core["vf_core runtime and opt-in session orchestration"]
    Core --> Ports["vf_contracts"]
    Modules --> Ports
    Modules --> Core
    External --> Ports
    External --> Core
    Foundation --> Flutter["Flutter SDK"]
    Host["vf_cli host authoring and mutation"] --> Ports
    Host --> MCP["vf_mcp read-only inspection"]
    Custom -. "dev dependency" .-> Dev["vf_devtools development assets"]
```

1. **The module owner declares its provider once.** Each official module exposes a public declaration through its owning package. Official and community declarations use the same existing core resolution context, lifecycle and diagnostic ports. A declaration supplies dependencies, targets, DI bindings, readiness, disposal and its diagnostic contributions. Feature packages that currently depend only on `vf_contracts` can reference the pure Dart `vf_core` declaration type when needed. The full umbrella selects the foundation plus state, router, HTTP, localization, storage and cache. Session authority and durable synchronization require explicit configuration even in full. Minimal selects the mandatory foundation. Custom selects requested modules and explicit replacements. Direct apps and generated apps pass the selected declarations to the same bootstrap and provider registry. The CLI emits imports, configuration and selection. The starter's widgets and theme live in the generated application.
2. **One selected provider per capability.** Use a typed capability descriptor with a stable namespaced ID and typed service binding. Core uses the validated provider table to select the existing DI registration. Registration, lookup and disposal continue through the same runtime scope. Capability discovery exposes availability, target and provider metadata without creating services. A required missing, disabled or target-unsupported capability fails startup before callbacks. An optional one stays unavailable and reports a specific reason when requested.
3. **Replace at the declared activation boundary.** An activation unit owns its registrations and initializer. Make independently replaceable capabilities independent declarations. For example, preferences and secure storage get separate declarations in the same storage package. If a third-party activation unit intentionally owns an inseparable group, replacing one member alone fails validation. A group replacement explicitly covers every displaced member; the replacement has one owner and one disposal path. This avoids the existing behavior where replacing a capability can remove the whole provider module and silently remove siblings. Use explicit dependency checks and deterministic initialization order, fail before any side effects, and preserve a useful diagnostic error. [Existing resolver](../../../packages/vf_core/lib/src/module_order.dart)
4. **Composition and installation each have a contract.** Full resolves the umbrella and six feature packages. Disabling or replacing a provider there still leaves the installed package graph. Minimal resolves the Flutter foundation and its portable services. Custom installs selected official packages or independent replacements. Exact exclusion requires the feature package and exclusive engine dependencies to leave the supported consumer's resolved graph. Attribute shared dependencies to an actual retained edge. Keep the chosen generated template toolkit independent from the portable facade.
5. **Separate portable behavior from native access.** The engine-free navigation contract stays in `vf_contracts`. `vf_flutter/navigation_adapter.dart` owns a Flutter mount capability that supplies `RouterConfig<Object>` alongside the same selected route authority. The default adapter exposes the native GoRouter by an explicit adapter import. Verify the adapter mount against Flutter's router surface and prove a replacement whose type does not come from GoRouter.

Quick Start keeps the full starter and its UI. Custom app authors select modules explicitly. The runtime performs no network discovery or automatic engine install. Independently distributed runtime plugins use the same registry and public API as official modules.

For CLI-managed composition, the project selection has a versioned data projection of provider ID, capabilities, static dependency keys, platform IDs and registration contributions needed by generators. The host reads descriptors and checks managed plans without running provider Dart. Official providers and third-party providers derive their descriptor and runtime declaration from the same declaration inputs, with conformance comparing both projections. The compiled runtime validates its real graph before callbacks. Direct handwritten apps can use public declarations without the CLI. If a required planning fact is unavailable or disagrees with a managed registry, the CLI stops before writes with the unresolved provider or declaration. A deployment that uses a portable router and a Flutter mount resolves both from the same activation and disposer. Optional advanced operations declare their own support.

Provider factories receive validated constructor inputs, such as public HTTP base URI and storage namespace, plus a portable inspector registrar and existing safe writer. State receives the existing injectable controller observer. Use these narrow ports so state, HTTP and cache do not acquire a dependency on `vf_flutter` or Flutter bootstrap internals. Provider customization uses ordinary explicit inputs and test fakes.

### 1.3 Public contracts and developer ergonomics

Use audited stable role names in the [API inventory](public-api.md). Helpers and examples below use proposed signatures. The exact app-layer type packaging remains subject to validation before freezing names.

```dart
// Design example. Full starter wiring is supplied by the generated project.
await VF.initialize(
  config: config,
  modules: VfOfficialModuleSet(
    routes: AppRoutes.all,
    catalog: translations,
  ).declarations(),
  register: (bind) {
    bind.value<AppClock>(appClock);
    bind.lazy<ProductFormatter>((scope) => ProductFormatter(scope.find<AppClock>()));
    bind.lazyAsync<ProductRepository>((scope) => openProducts(scope));
  },
);

final formatter = VF.find<ProductFormatter>();
final repository = await VF.findAsync<ProductRepository>();
VF.logger.info(AppEvents.started);
final product = await VF.router.push(const ProductsRoute(category: 'books'));
```

`register` receives a setup-only builder. Its calls add declarations to the current startup and use the same binding validation as explicit scope registrations. A retained builder rejects calls after setup. Supplied values are borrowed by default, and managed lazies use their declared owner. Root `put` and `lazyPut` helpers are omitted from this proposal.

`find<T>()` returns a value directly and may activate a declared synchronous lazy. For a declared asynchronous binding it throws `async_resolution_required` with the remedy `findAsync<T>()`, even if that binding is already ready. The error path starts no work and preserves nearest-binding visibility. `findAsync<T>()` supports either kind, shares singleton activation with other callers, and accepts caller cancellation. Required async services can opt into startup readiness, which `initialize` awaits. Sync initializers can resolve sync dependencies. An async dependency in a sync initializer produces a typed configuration failure. Keep key visibility, cycle detection, resource handoff and the selected binding in core for both APIs. Test sync and async calls on the same sync singleton, coalesced async activation, late disposal, closed builders, and zero lazy activation by `isRegistered` or inspection. A single Future-returning lookup preserves the current uniform signature at the cost of `await` at ordinary call sites. A ready-only getter makes a lazy's usability depend on startup order. The proposed split uses the binding's declared kind for predictable call sites.

Use explicit registrations for independent runtimes. The default is explicit and isolate-local. A start reserves the default slot during initialization. A concurrent second install fails, and a failed start releases its reservation after rollback. A published default is available once ready, becomes unusable immediately when close begins, and releases its slot after cleanup. Root helpers resolve from the root. Scoped code uses explicit scope handles or constructor injection.

```dart
// Design example. A custom consumer selects one provider per capability.
final started = await VfFlutterBootstrap.start(
  config: config,
  modules: [VfStateModule.declare(), CompanyRouterModule.declare(AppRoutes.all)],
);
final mount = await started.runtime.require(VfFlutterCapabilities.routerMount);
runApp(
  VfScopeBinding(
    scope: started.runtime.root,
    child: MaterialApp.router(routerConfig: mount.routerConfig),
  ),
);
// The app host owns startup and closes started.runtime when it shuts down.
```

The portable types cover DI descriptors and errors, lifecycle, navigation and service operations. Integrations can expose native APIs from explicit libraries in the owner package. Declare which native calls keep VF's route observation and lifetime guarantees. The built-in state developer experience keeps Signals primitives, `.obs` and scoped observers. Alternative state libraries bridge ownership and diagnostics through small contracts and keep their own state semantics.

The synchronous binding context supports sync lookups and records acquisitions, dependency edges and synchronous rollback. Acquire resources requiring async initialization or async rollback through a lazy async binding. An indirect unlisted async binding fails at lookup without activation. An explicitly declared prerequisite is checked at startup. Sync and async entry points resolving the same sync binding share one instance. Close or failed start clears the explicitly installed runtime slot only after its own cleanup outcome. Widgets dispose runtimes they created. The host releases a late successful mount it owns after unmount; independent handles and tests need no default.

### 1.4 Resource ownership and runtime lifetime

```mermaid
stateDiagram-v2
    [*] --> configuring
    configuring --> starting: validate and bind
    starting --> active: required initialization succeeds
    starting --> closing: startup error
    active --> closing: host or parent closes
    closing --> closed: owned cleanup settles
    closed --> [*]
```

An owner admits work only while open. Qualify DI keys by type and optional name. Resolve the nearest visible declaration by walking ancestors. Reject same-scope duplicates and require explicit inherited overrides. An inherited singleton resolves its dependencies at its owner. A managed factory instance belongs to its effective requesting scope. An object supplied by a caller is borrowed unless ownership is explicitly transferred. Track acquired resources by instance identity. Use the existing [DI ownership requirements](../../../rfcs/0005-di-scope-overrides.md) and prohibit observable shorter-lived dependencies captured by longer-lived managed instances.

Closing fences work before awaiting cleanup. Children close before parents. Owned dependents dispose before dependencies, and independent resources dispose in reverse acquisition order. Concurrent closes observe one completion. Cleanup continues after individual failures and returns bounded typed causes. Logically cancel an unfinished acquisition and settle its waiters without allowing a later result into the closed scope. Dispose a late owned result once. The route binder applies these rules per committed instance. Covering a route keeps its owner active. Committed removal fences the branch immediately, then releases UI resources after relevant detachment. Session or feature teardown settles any dropped navigation result once. Authorization and nested route details belong to the routing section.

Core closes effective admission for the affected subtree before callbacks can start, including owner-aware route and request gates, and promptly settles canceled waiters. Physical teardown acknowledges attachment removal separately. Flutter owns route and overlay attachments. It can conceal or detach private content and release results even if a normal transition callback never arrives. Logical removal is immediate. Private pixels, semantics, focus and hit targets are absent by the first ensuing rendered frame. Core waits for the affected host detach acknowledgement before disposing dependent owners and then their parents. On timeout, resume through the same serialized closure, record pending resources and prevent the next private session from publishing. No timeout is proof that cleanup finished. When the previous process is confirmed dead, there is no prior host attachment to acknowledge. Recover the outstanding physical writer proof and purge from the durable record. Disposing a participant is not a drain.

### 1.5 Session authority and persistence boundaries

An app that opts in installs one session authority in the runtime. The authentication provider supplies a trusted account reference and the application entry policy. The authority owns one active account generation, transitions and admission of session work. Route, request, credential, timer, socket, storage, overlay and sync participants receive a portable generation lease issued by core. The durable control record belongs to the app and environment, outside session-owned data. Each private namespace includes a fresh opaque generation, including when the same account returns. A distinct app/environment/runtime can operate independently. When multiple runtimes, processes or browser tabs share a persisted namespace, the backing boundary store enforces one active writable lease and rejects stale writes. The proposed baseline rejects a competing writable session with an actionable outcome. A target claiming writable resume must pass the actual multi-owner test.

```mermaid
flowchart LR
    A["Active generation"] --> B["Fence admission, withdraw private UI"]
    B --> R["Commit retirement or resolve unknown write"]
    R --> H["Acknowledge host detachment"]
    R --> W["Fence or drain physical writers"]
    H --> D["Purge, then dispose account resources"]
    W --> D
    D --> E["Create and publish fresh ready generation"]
    R --> P["Cleanup pending, resume after interruption"]
    D --> P
    P --> R
```

**Session reset decision (B1, P0).** Stop old local admission as soon as a switch starts. A transactional compare-and-update durably retires the active generation and records cleanup pending in one step. Commit is the retirement boundary. If the result is unknown, revoke or conclusively abort any suspect writer before using a fresh durable read to decide whether to retry. Do not purge or start a replacement before that decision. Report an unresolved transition and keep local admission closed while the durable state is unknown. A restart resumes from the durable record. Death before any transition commits leaves an uncommitted switch. After retirement, a same-account reopen can only use a new generation.

Finish previous namespace cleanup before publishing a replacement. An already-submitted write requires either a commit-time generation comparison or a verified writer drain before purge that holds across transition owners and restart. Generation namespaces isolate old writes while cleanup is pending. Prove physical deletion and the absence of namespace repopulation separately. A drain deadline or cleanup failure returns a typed, retryable outcome and keeps the retired session closed. Prepare a fresh generation only after cleanup and publish it after readiness. Clean interrupted preparation as an unpublished generation. A failed activation leaves the app signed out.

Stop dispatch and replay, cancel refresh and requests where possible, settle old route results, dismiss owned presentation, disconnect owned sockets, dispose descendants and clear account credentials, private data and the journal. Preserve app-owned config and preferences. Check the generation at request and callback delivery, credential and storage commit, and replay acknowledgement. Bound teardown without waiting indefinitely on arbitrary network work. One application-facing reset or switch call coordinates the transition. Competing switch calls receive an actionable in-progress result in the proposed baseline. Load authoritative data for the new account, since a canceled client request may have reached the server.

**Durable acceptance and replay decision (B2, P0).** Keep the mechanism optional, domain-independent and owned by the active session. The storage port provides generation-conditional, transactional metadata and journal operations. Commit the accepted operation before emitting a successful queued result or updating the visible cache. Maintain the view as a deterministic fold of a durable authoritative snapshot plus accepted records, or commit the projection with the record in the same transaction. A committed record carries a stable operation ID, sequence, generation and payload. Retry and same-session restart preserve identity and payload. Settle the record when a durable acknowledgement or authoritative reconciliation supports correct reconstruction. Reuse the idempotency key within the backend's declared deduplication window. If the previous effect is uncertain and safe deduplication is unavailable, expose that state and reconcile with authoritative data before deciding whether to replay. An expired window or non-replayable command has an explicit outcome. An exactly-once server guarantee requires a backend contract and corresponding evidence.

One active dispatch slot per generation gives ordered progress for the initial workload. Use injected storage, connectivity, transport and conflict ports. Applications supply their domain commands and conflict policy. Give dispatch a recoverable lease and durably represent a potentially applied operation before retry. Expose reactive queue progress, failed, conflict and uncertain-delivery outcomes through the public capability and safe diagnostics. Later entries advance according to the ordering and conflict policy. The journal owns a bounded retry budget and configurable backoff so HTTP retries do not multiply it. Distinguish request cancellation, one refresh for eligible same-session requests and terminal session loss. Switching accounts discards the old queue. Commerce checkout and other server-authoritative writes require an online decision. Section 2 defines detailed transitions and evaluates mature persistence and connectivity candidates before proposing infrastructure.

**Web offline boundary.** Test release-app shell and public-cache availability separately from private account data. Private access requires proof that local unlock exposes only the intended generation and that browser storage meets the claimed protection. Local unlock and server authentication are separate states. Prove online revalidation before replay and keep server-authoritative operations online. The current native secure adapter supports Android and iOS. Persist sensitive credentials only through an explicitly eligible provider. Browser preferences are ineligible for credentials. If private Web restart cannot meet the approved behavior and security together, present the prototype evidence and viable alternatives for owner approval.

### 1.6 Host generation authority

**Generation decision (B4, P0).** Keep the public declarative generation contract in Dart host tooling, with `package:vf_cli/generator.dart` as the proposed author entry point. Runtime plugins and apps remain free of host filesystem, rendering and process dependencies. Official commands and independent generators use the same plan engine. The CLI owns input and capability validation, dependency planning, typed route and DI registration, rendering, preview, conflict checks, approved writes, formatting, validation and recovery. Render to proposed bytes and paths without executing downloaded code or hooks. Bind approved plans to project inputs, destination identity and expected pre-images. Recheck them before applying.

Preview is read-only. Put authorized project writes through the existing path and conflict checks with command-scoped staged data and recoverable rollback. Bind rollback to known command-owned outputs and recognize concurrent external edits as conflicts. Local project validation and package resolution may run after approval under defined ownership. Pub cache, subprocess side effects and Git actions have distinct outcomes. Expose pending or partial recovery explicitly if the command cannot restore its own outputs safely. Use one command-owned recovery record for interrupted writes. Keep generation metadata separate from the postponed cross-version ownership and migration machinery. Design the exact schema, operation allowlist, trust checks and CLI output in the generation section.

AI and CI use the same typed command and plan model as interactive users. Publish machine-readable inputs, selected capability and target availability, structured errors and deterministic plans. Preserve local read-only runtime MCP. Generated AI guidance must describe the actual template and installed capabilities using public APIs. Verify a scripted consumer can detect an unavailable capability and recover from an invalid or stale plan without guessing a private file format.

Prove one built-in connected page, then run an independent declarative generator through the same public planner. Use `local_auth` to verify an external dependency, capability feedback and the generated feature wiring. For eventual current-project page rename and deletion, establish an editor-assisted workflow and evaluate a reference-aware impact preview with targeted edits to explicitly supported files and registries. Report ambiguous references and keep general-purpose Dart refactoring deferred. The CLI section will use the safety proof to propose the 1.0 command boundary.

### 1.7 Critical user journeys and failure behavior

| Scenario | Given and action | Observable outcome |
| --- | --- | --- |
| Independent composition | Create full and custom external consumers with the official HTTP provider, and a minimal consumer without HTTP. | Full and custom agree on the chosen provider's behavior and diagnostic fields. Minimal has no official HTTP engine in its resolved graph and returns an actionable missing-capability result. |
| Partial replacement | A replacement claims secure storage but leaves a separately selected preference adapter alone. | Preferences remain active. Replace a co-owned, inseparable group only if every displaced capability is covered. Invalid plans run zero callbacks. |
| Concurrent root startup | Initialize the default twice while the first startup awaits readiness, then close it. | One slot is reserved, one call fails with a duplicate result, and closed or failed owners do not leave a dangling default. Independent explicit runtimes keep working. |
| Route identity | Open the same route twice, commit removal of the first and deliver an old response during its exit animation. | Only that route's resources close and its old result cannot update the remaining instance. Settle its navigation result exactly once. |
| Account transition interrupted | Hold a credential write and a queued operation while switching A to B, then kill after durable retirement. | Resume cleanup, reject any retired generation's stale delivery and storage writes, and publish B only after cleanup and readiness. Switching back to A starts fresh. |
| Retirement outcome uncertain | Drop the storage response at the retirement boundary. Run once with a committed transaction and once without one. | Report the unresolved outcome and fence local admission. Read the control record before cleanup or replacement. Only a confirmed retirement permits cleanup. |
| Lost acknowledgement | Accept an offline edit, let the server apply it, then lose the reply and restart. | Recover the accepted projection, reuse its stable ID within the replay contract and observe one server effect, or report reconciliation under the documented fallback. |
| Generator failure | Preview a connected page, change the registry externally, then apply. Separately inject a late failure after an owned write. | Stale preview changes zero user files. Roll back written command-owned files after the injected failure, or report recoverable partial state if preservation of a concurrent edit prevents safe rollback. |

### 1.8 Non-functional requirements and evidence

| Dimension | Proposed Section 1 requirement |
| --- | --- |
| Concurrency | One default reservation per isolate, one active writable lease per shared session namespace, and at most one online refresh and one serial queue dispatch per generation in the first workload. Use controlled futures and restart checkpoints rather than sleeps in tests. Test both concurrent contenders and late non-cooperative completions. |
| Resource lifetime | In a test of 100 repeated route open/remove cycles with transactions and observers, live VF-owned scopes, controllers, timers, subscriptions and pending handles return to the exact starting count after full detachment and cleanup. Retention limits are explicit and measured. Bounded history and intentional caches are reported separately. |
| Performance | DI resolution walks ancestor depth only. Exact capability lookup uses the validated provider table and performs no network or filesystem I/O. Record fixed-mode, fixed-device p50/p95 startup, lookup, route and reset latency and retained resources. Use 10% p95 startup and 20% p95 lookup slowdown as initial candidate limits for the matched MVP workload. Measure the baseline before selecting release gates. |
| Durable work bounds | Enforce configured maximum records and bytes before acknowledging offline acceptance. Verify a prototype fixture at 1,000 pending records or 10 MiB, whichever limit is reached first, plus exact-limit and over-limit behavior. The final supported default and data horizon remain Section 2 decisions. |
| Security and privacy | Use opaque correlators with no raw account ID, token, body, cache value or private state in diagnostic records. Protect credentials through explicit target providers. Release target builds omit interactive runtime endpoints. Stable read-only host inspection uses existing authorized sessions and scoped metadata. Preview and untrusted generator input perform zero downloaded code execution. |
| Diagnostics budgets | Carry forward the existing 256 KiB diagnostic-response transport ceiling on the reviewed host path and account for lower client caps. The MCP default is currently 64 KiB. Bound provider work and retention, and distinguish unsupported, unavailable, empty, stale, truncated and interrupted results and retention gaps. Inspection activates zero lazy dependencies. Disabled inspection retains no per-object inspector state. [Host evidence](../../../STATUS.md#mvp-task-log) · [MCP configuration](../../../packages/vf_mcp/lib/src/mcp_config.dart) |
| Observability acceptance | In authorized development sessions on every Flutter target, correlate an observed event and runtime identity across host JSONL capture, CLI, DevTools and local read-only MCP. Include ownership and cleanup of registered timers, subscriptions and connections, instrumented widget rebuilds, and redacted operation traces. Demonstrate interruption, retention and release restrictions. Carry diagnostics in each feature milestone. [Inspection boundary](../../observability/README.md#vf-10-inspection-boundary) |
| Composition and platforms | Independently activate the CLI with Dart only. Resolve and run a full, minimal, custom and direct consumer and a replacement router. Check every official single-feature exclusion against its resolved graph. Preserve the separate six-target and three-host matrices, fixed local SDK and required **BLOCKED** evidence status when a runner is unavailable. [Acceptance policy](vf-1.0-acceptance.md) |

### 1.9 Alternatives considered and required prototypes

| Decision | Alternatives and trade-offs | Proposed approach and proof |
| --- | --- | --- |
| Ownership and DI | GetIt supplies scoped and asynchronous registration. It has its own scope and readiness model. Using it underneath VF would require verifying identity, cancellation, sibling scopes, disposal handoff and diagnostics across two container models. | Extend VF's existing runtime with a typed view of its active declarations. Check that scoped and default runtime use preserves current ownership. [GetIt documentation](https://pub.dev/packages/get_it/versions/9.3.0) · [Scope evidence](../../../packages/vf_core/lib/src/vf_scope.dart) |
| Canonical composition | One umbrella factory is easy for full consumers but requires the same umbrella in custom apps. Text-template factories can avoid that dependency and already drift. Runtime reflection complicates mobile AOT and independent validation. | One factory per provider package, used by the umbrella and app composition. Verify identical operation and diagnostics for the same provider outside the workspace. |
| Durable persistence | Preferences are suitable for small settings, and their package documents no guarantee of disk persistence on return. Native SQLite with a transaction layer such as Drift and browser IndexedDB transactions offer established primitives. Drift adds solver and Wasm/worker considerations. IndexedDB needs multi-tab and storage durability evidence. | Reuse a transactional engine behind a small storage port. Compare cached Drift/SQLite and IndexedDB tools against fencing, restart, retention and target evidence before proposing dependency changes. [Shared preferences](https://pub.dev/packages/shared_preferences/versions/2.5.6) · [Drift](https://pub.dev/packages/drift/versions/2.35.2) · [IndexedDB shim](https://pub.dev/packages/idb_shim/versions/2.11.3) |
| Optional sync placement | A new distributed package could isolate an implementation and add a public dependency and release obligation. Bundling a dispatcher with the cache provider entangles optional installation. | Test a transport-neutral library in `vf_core`, activated explicitly from composition, with no engine imports or default worker. Keep durable backend operations in the storage adapter and cache policy in `vf_cache`. Review placement with the owner if prototype data shows a material footprint or new package need. |
| Host generation | Mason or direct Mustache can render templates. GoRouter Builder demonstrates typed navigation code, with a build tool workflow and engine integration. Neither controls VF's project plan, scope or rollback. | Compare the tools using the same fixture. Use the installed Flutter CLI for platform scaffolds. Preserve direct CLI emission of connected pages and host-owned transactions. [Source comparison](generation-tools.md) |
| Facade and inspection | Ambient current scopes make callbacks depend on the route or zone. A separate diagnostic broker increases retention and trust surfaces. | One explicit default for root convenience and explicit scoped handles elsewhere. Keep the existing local diagnostic protocol and prove the same authorized metadata through each viewer. [Inspection RFC](../../../rfcs/0002-diagnostics-and-host-inspection.md) |

These are design-level dispositions of B1–B4. Evidence gates remain open. A failed prototype can change the proposed internal design. Changes to the approved product behavior, security guarantees, published package set or installation guarantees come back to the owner before adoption.

Two independent Paseo drafting advisors checked the checkout and cached upstream sources. Codex traced provider wiring, readiness and the replacement graph. Antigravity traced session namespace cleanup, late backend writes and the journal fault boundaries. Their source checks informed the proposed contracts above. Both inspections were read-only and ran no product verification.

### 1.10 Formal drafting order

Section 2 expands session authority, offline storage, refresh and synchronization using this contract. Later sections specify routing, controller and presentation behavior, CLI generation and extensions, inspection and AI, and platform and release verification. Each section checks the decisions, API inventory, graph and requirements matrix. The [delivery milestones](../../../ROADMAP.md#vf-10-delivery-milestones) define implementation sequencing from the retained MVP. Conduct the final independent architecture review after section approvals, then produce the dependency-aware Paseo implementation plan. Implementation requires separate owner authorization.

## Section 2. Session Authority, Offline Storage, Authentication Refresh and Synchronization

**Approved.** This section defines behavior and examples for the approved generation fence and optional journal. APIs are illustrative. The checkout has scope cancellation and disposal, Dio request cancellation, namespaced preferences and native secure storage, and an in-memory cache. Durable retirement, refresh, persistent cache and recovery are new contracts. Provider choices and limits require consumer evidence. [Scope](../../../packages/vf_core/lib/src/vf_scope.dart) · [HTTP](../../../packages/vf_dio/README.md) · [Storage](../../../packages/vf_storage/README.md) · [Cache](../../../packages/vf_cache/README.md)

### 2.1 Switch and restore a session

```dart
// Commerce supplies the identity and authentication integration.
await VF.session.switchTo(selectedAccount);
final session = VF.session.current;
await VF.session.signOut();

// Advanced composition selects adapters and the account entry policy once.
VfSessionModule.declare(
  store: companyStore,
  auth: CompanySessionAuth(),
  entry: accountEntryPolicy,
  cleanupDeadline: const Duration(seconds: 10),
);
```

`switchTo` resolves when the previous generation is cleared and the fresh one is ready. `signOut` uses the same retirement path and ends at the public entry. `current` exposes an explicit account owner for scoped capabilities. Guest access uses public resources without an account lease. The app supplies sign-in and entry policy. VF coordinates requests, refresh, storage, journals, route scopes and overlays through registered participants. Once admitted, the transition belongs to the runtime and survives the initiating widget's disposal. The app host handles pending deep links and presentation against the same authority's readiness and teardown decisions.

| Stage | Ownership and recovery |
| --- | --- |
| Close admission | Fence the old generation locally before awaiting anything. Stop new work and cancel waits, refresh, retries and dispatch. Settle route results and close old presentation. A second switch sees an in-progress failure. Readiness guards keep protected content out until authorization or local unlock is decided. |
| Record retirement | Assign a transition ID and compare-and-update the app/environment record to mark the expected generation retired and cleanup pending. After a lost reply, use a serialized reread or idempotent retry of the same transition. A definitive abort or a replacement epoch is required before interpreting the previous record as authoritative. A confirmed uncommitted switch returns a retryable failure and never reinstalls the locally fenced owner in that process. |
| Finish cleanup | After durable retirement, obtain host detach acknowledgement and physical writer proof in parallel. Keep storage and credential participants alive for that proof. Fence writes at commit or prove a bounded drain across submitted writes and restart. After both proofs, purge the journal, private cache, data and credentials, then dispose account-owned resources in dependency order. Retain app-owned preferences and shared services. A timeout or failed deletion leaves a recoverable cleanup-pending record and the app in a public state. |
| Activate or restore | Record a new opaque generation as preparing before opening its storage. Commit active after readiness, then publish to the app. A crash with preparation still recorded triggers clean-up of the unpublished generation. A crash after the active commit follows active restore and rechecks applicable local access and readiness. A switch back starts fresh, including a fresh journal. |

Use one durable writer fence per app/environment store. Transactional writes check both generation and writer token at commit. The authority's control record and journal must share that transactional fence. A replacement writer after a crash or lease loss uses a fresh token. A competing runtime or tab that cannot prove ownership stays out of private work. On resume, recheck ownership before presenting or acting on cached private state. Cross-tab notifications can accelerate local invalidation. The durable store remains authoritative. Recheck before dispatch and after async results. An already sent request can finish remotely, so a fresh session reloads authoritative state. A provider that can only hide stale data by changing its namespace must still prove physical deletion and absence of late repopulation before replacement activation.

Custom session adapters implement fenced store and credential ports. Participants receive the lease and cancellation signal, own their close callback, and report outcomes to the coordinator. The cleanup deadline is a prototype candidate. It bounds waiting and preserves recovery metadata when cleanup continues or needs a later retry. No unbounded wait for network work. Inspect generation and transition correlators, closure counts, participant outcomes and cleanup age through the shared development protocol. Exclude identity, credentials and raw resource data.

If retirement cannot be confirmed after admission closes, return `retirement_incomplete` or `retirement_unknown` and keep the private UI withdrawn. Retry the same transition. Never report sign-out or switch success before durable retirement. Recovery of an ambiguous write must obtain a definitive abort or a new writer fence before accepting an old revision as conclusive. After an interruption, last durable state and normal local unlock/revalidation govern a switch that never committed. No retired generation is eligible for restore or replay. Use liveness and fencing together: for the early Web prototype combine an origin-scoped Web Lock with a transactional IndexedDB epoch. On native, prove an OS-released lock plus the store epoch, including multiple isolates/processes. A live competitor receives `session_owner_conflict`; crash takeover rechecks the committed epoch. Unverified ownership stays blocked. Do not use elapsed wall time as the sole ownership authority.

The private storage port separates public admission from privileged cleanup. Before a nontransactional credential adapter writes, reserve the opaque key in the durable generation's key manifest. After retirement the cleanup path drains submitted writes where proven and attempts all owned deletes, retaining exact work still outstanding. A required physical drain must hold after process loss. If that proof fails, use a different provider or keep cleanup pending. Key enumeration for this path consumes only key metadata, never all stored values. A raw native credential handle is outside this fenced contract.

### 2.2 Persistent data, cache and Web access

```dart
// An app supplies its decoder and loader. The session owns the private cache.
final profile = await session.cache.load(profileKey, fetchProfile);

// Advanced policy and adapter selected during composition.
VfCacheModule.declare(
  store: companyPersistentCache,
  policy: VfCachePolicy(
    freshFor: const Duration(minutes: 5),
    staleFor: const Duration(hours: 12),
    revalidate: VfRevalidation.onRead,
  ),
);
```

Use three storage roles. App-scoped preferences and public cache can outlive a switch. Private data and cache always use the app/environment/generation namespace and owning lease. Credentials use a separate eligible secure provider or browser-managed authentication integration. A durable journal and its projection use the transactional fenced port. Generic preferences and the current memory cache lack the commit contract needed to accept offline edits. A custom persistent cache can use another engine if it preserves namespace ownership, fence, invalidation and recovery. Use typed keys, injected clocks and explicit serializers. Let applications supply content-specific TTL, size and invalidation policy. A stale-while-revalidate read returns eligible cached data and coalesces matching refreshes under the owner. A late load must pass its lease before delivery or commit. Storage eviction can remove ordinary cache entries. Protect journal records and the durable snapshots needed to reconstruct accepted work under a separate budget. A cache miss or expiry yields a typed availability result or fetch error. It never silently changes an edit from accepted to lost.

| Web boundary | Proposed behavior and proof |
| --- | --- |
| Public cache | Load a previously installed app shell and eligible public data with the origin and backend unavailable. Treat offline boot and browser data persistence as separate checks. Account transitions preserve app-owned public state. |
| Private offline data | Restore only the current generation after a local unlock or equivalent proven local-user boundary. Do not infer local identity from an opaque account marker, an IndexedDB row or origin access alone. Evaluate authenticated encryption with a user-unlocked key if the threat model requires it. Specify key lifetime, offline recovery and what same-origin scripts can access while unlocked. Probe shared profiles, locked and suspended tabs, quota and eviction. |
| Online authentication and authority | Revalidate the identity against the configured origin before replay after offline restore. A local unlock grants only local access. Keep credentials out of Web preferences, ordinary IndexedDB records and diagnostic data. Evaluate backend-managed, same-origin HttpOnly cookies where available. Checkout, administration and other authoritative decisions require an online server result. |

Private Web restart is an early release gate. If the proposed local-access provider cannot meet it, record the exact browser, storage, unlock and threat-model result. Present viable unlock or reauthentication alternatives to the owner before changing the approved experience. For native credential stores with an out-of-transaction write API, test the adapter's physical write drain or fencing after process interruption. Report persistence unavailable or cleanup pending when the required guarantees are absent. Cache diagnostics include hit, miss, stale, invalidation, eviction, load result and duration, with namespace and resource correlators and no key contents or values.

Run a small private Web prototype with a user-supplied unlock and authenticated encryption in browser storage, with credential material excluded and decrypted data limited to the active unlocked runtime. Also test a previously loaded release shell booting with the origin unavailable after closing the browser process. Measure explicit platform limitations and consider native browser authenticator keys only where supported. Do not enable an unsupported or weaker private restore. When using server cookies, retirement records a durable reauthorization fence for that origin. Until the previous cookie is revoked or the configured provider confirms the new identity, block ordinary authenticated requests and journal replay. The provider's dedicated reset/revalidation exchange is the only authorized auth path through that fence. Test offline retirement, reconnect with stale cookies, and identity mismatch in the actual browser.

Only admit a browser-managed credential provider to replacement-capable sessions if it proves a physically isolated credential channel or equivalent verified fence. Ignoring a late response in Dart does not stop the browser applying a cookie header. A held retired refresh must be unable to overwrite the replacement credential used for protected calls. Test the actual release shell's installation/update and offline fetch strategy as a Web deployment fixture, separate from database reopen.

### 2.3 Refresh credentials and replay an eligible request

```dart
final profile = await session.http.get(profileUri);

// Custom authentication and transport policy at composition.
VfHttpModule.declare(
  transport: companyTransport,
  refresh: companyAuth.refresh,
  authPolicy: VfAuthPolicy(audiences: {apiOrigin}, replay: VfReplay.safeOnly),
);
```

Bind session requests to the lease, request cancellation and the credential version used for dispatch. Default automatic credential policy is opt-in through the installed auth provider. The refresh callback returns a result to the same session authority's fenced credential store. A transport cannot maintain a second source of active credentials. Public requests and refresh itself use an explicit uncredentialed or provider-owned path, free of recursive refresh. Attach credentials only to configured audiences, including redirect handling. A transport or provider marks an eligible authentication rejection. Ordinary authorization denial, an unrelated error and a retired request do not start refresh.

Per active generation, concurrent eligible rejections join one refresh. A late rejection for a superseded credential version can use the replacement under the same replay rules. Recheck owner and credential version at refresh commit, replay and delivery. Caller cancellation drops only its waiter. Session retirement cancels or fences the shared refresh and every waiter. A provider must classify a permanent invalid session separately from transient connectivity. A permanent denial blocks authenticated dispatch and prompts the app's auth policy. It never authorizes replay under a different generation. Transient loss permits still-authorized local access and leaves eligible queued work recoverable. Require reauthentication or sign-out through the session authority when appropriate.

Allow one auth replay per logical request and only with repeatable input and an established safety contract, such as a safe read, known server rejection before execution, or supported idempotency. Treat ambiguous side-effect delivery as uncertain. Refresh is not a transport retry budget. One layer owns delayed retries. Foreground requests use the HTTP policy, and journal dispatch uses the journal scheduler. Preserve the operation key and count wire attempts across refresh and replay. Public provider and transport ports classify outcomes without leaking Dio, token or HTTP-body types into core. Record request and refresh correlators, joined waiter counts, safe replay or denial, cancellation and uncertain delivery with redacted timing and failure codes.

Expose public named clients by typed/qualified DI key. Each client has explicit audience, auth and interceptor policy. Only clients sharing the same auth authority and audience share refresh. Check redirects at each hop and never forward credentials outside their approved audience. Require reproducible bodies for auth replay. Portable transfer progress includes direction, bytes, optional total and attempt. It is monotonic per attempt and stops immediately at the owning cancellation or generation fence. Report transport certainty using portable metadata. Use the conservative potentially delivered outcome unless the transport can prove otherwise. The optional HTTP/cache bridge is configured by composition and adds no mandatory feature-to-feature dependency. For persistent cache, keep the memory fast path separate from async storage; coalesce revalidation and compare an invalidation version before writing the updated generation-scoped cache.

### 2.4 Accept, replay and reconcile offline work

```dart
// The application supplies a serializable command and owns its domain meaning.
// App intent storage keeps the stable ID if the call may be retried after restart.
final operationId = await pendingArticleIntent.idFor(articleId);
final receipt = await session.sync.submit(MarkArticleSaved(articleId), id: operationId);
final progress = session.sync.status;

// Advanced composition. Commands, projection and conflict policy are app code.
VfSyncModule.declare(
  journal: companyStore.journal,
  handlers: [ArticleSaveHandler(api: articles)],
  conflicts: ArticleConflictPolicy(),
  retry: VfRetryPolicy.exponential(maxAttempts: 4, maxDelay: Duration(seconds: 30)),
);
```

The optional coordinator owns one ordered dispatch slot for the active generation. It starts with a participant lease and stops on retirement, sign-out or shutdown. Connectivity signals wake the scheduler. Actual requests determine reachability. Wake on app resume, transport recovery or a backoff timer. Coalesce wakeups and suspend authenticated dispatch until online revalidation permits it. Resume pending work when the process opens the same authorized generation. Foreground delivery is the initial scheduler model.

1. Encode the app command with its type, payload and stable operation ID. Allow the caller to reuse an ID after an uncertain local enqueue result. The same stable ID and payload return its retained receipt. An older ID outside the declared retry horizon returns an explicit reconciliation requirement. Reject mismatched payload with the same ID. Keep the same idempotency key for every wire attempt.
2. Check capacity and lease, then commit the record and durable projection atomically, or commit a replayable record against a durable authoritative snapshot. Publish acceptance and reactive projection only after commit. When quota is exceeded, reject before success. Check the adapter after crash before deciding whether an interrupted submit was accepted.
3. Persist the dispatch attempt before sending. Recover an interrupted dispatch as potentially delivered. Reissue with the same key only if the server contract still guarantees deduplication or proves the earlier effect did not occur. If a clock change or long outage makes the deduplication window uncertain, use the app reconciliation port and surface `uncertainDelivery`. Client retries alone establish no server exactly-once guarantee.
4. On success, commit acknowledgement and authoritative state or its durable reconstruction before removing the accepted record. On retryable failure, persist attempts and the next eligible retry, with bounded backoff, optional jitter and explicit attempt and age ceilings. Recover schedules without resetting the budget after restart. On conflict, expose the state and let the app resolve, discard, or replace it with a new explicit operation. Hold dependent ordered work until resolution. Discard retired work only under the confirmed session cleanup fence.

Expose reactive `pending`, `syncing`, `synced`, `failed`, `conflict` and `uncertainDelivery` outcomes and bounded queue health. Authentication or connectivity can block dispatch while preserving the underlying operation state. Terminal records and receipts have explicit retention within configured limits. A permanently failed head is visible and can be resolved or canceled so the queue can advance under the app's ordering policy. The initial policy needs one serial queue per generation and one configurable conflict resolver. Record indexed queue depth, retry count, age, outcome and bounded correlation per operation. Keep payloads, private IDs and credentials out of diagnostics. The reference app supplies one deterministic conflict policy and explicit online-only actions.

Store the replay base and its authoritative revision in the same fenced authority as the journal. Reconciliation must establish which pending IDs the new base includes, then commit their dispositions and the base together before projecting remaining records. When coverage is unknown, defer the base update instead of applying an operation twice. Bind a submit receipt to canonical encoded payload bytes, command type and stable operation ID. Use bounded receipts with an explicit admission horizon. After pruning, an ID outside its supported retry horizon requires reconciliation and cannot silently re-enqueue. A backward clock, untrusted server-time window or expired dedupe horizon gets the same uncertain-delivery treatment. Persist retry ceilings and use an injectable jitter source. Keep scheduling foreground-scoped; OS background execution after process exit remains deferred.

Issue a durable generation-local operation ticket before the first recoverable attempt and let the application retain its ID with its pending intent. Its issuance ordinal lets the journal advance a durable receipt retention frontier once eligible terminal receipts are discarded. Unsettled operations remain tracked. A retry beyond the supported frontier returns `receipt_expired` or an uncertain result that requires reconciliation. Arbitrary caller time and map insertion order do not authorize re-enqueue.

### 2.5 Backing engines and compatibility proof

The installed Flutter cache metadata and Dart binary report Flutter 3.50.0 and Dart 3.14.0. Cached upstream manifests, source and direct licenses establish the candidate constraints. Five independent scratch manifests with SDK `>=3.14.0 <4.0.0` and exact candidate pins passed `dart pub get --offline --no-precompile` using the installed Flutter's Dart binary and `FLUTTER_ROOT` for the SDK dependency. Counting entries in each scratch package config, excluding the scratch package, gave 23 for `sqlite3`, 27 for Drift plus `sqlite3`, 7 for `idb_shim`, 1 for `web` 1.1.1, and 19 for Flutter plus `connectivity_plus`. These are isolated closures. A full consumer may already depend on some entries. The probe ran outside the workspace and changed no product manifest or lockfile. Native linkage, browser runtime behavior, transitive notices, shipped sizes and timings remain open.

| Candidate | Evidence and trade-off |
| --- | --- |
| Drift 2.35.2 with `sqlite3` 3.9.1 | Both directly MIT, Dart `>=3.10.0 <4.0.0`. Drift depends on `sqlite3 ^3.4.0`. SQLite offers transactions and indexed scans. Drift adds reactive queries and optional code generation. Native `sqlite3` introduces assets, hooks, FFI and toolchain dependencies. Inspect build-hook download and bundled binary notices before native builds. Compare a single-owner connection with explicit durability settings against equivalent Drift transactions for cold opening, atomic commit, indexed workloads and retained resources. Test process interruption on each supported native target. [Drift version](https://pub.dev/packages/drift/versions/2.35.2) · [SQLite binding version](https://pub.dev/packages/sqlite3/versions/3.9.1) |
| Drift Wasm storage | The source selects among worker-backed OPFS, shared-worker IndexedDB, unsafe multi-tab IndexedDB and memory. One OPFS mode requires cross-origin isolation. Require a verified persistent multi-owner mode with packaged Wasm and worker assets available offline. Reject unsafe or volatile fallbacks for the durable store. Measure extra bytes, startup and hosting-policy impact. [Drift package](https://pub.dev/packages/drift/versions/2.35.2) |
| Native IndexedDB via `package:web` or `idb_shim` 2.11.3 | IndexedDB supplies browsers' native transaction boundary without SQLite Wasm. `idb_shim` is directly BSD-2-Clause, Dart `^3.12.0`, and adds `sembast`, `synchronized` and other dependencies. Its source has a multi-store fallback that opens separate transactions. Keep control and journal/projection updates in one real read-write transaction over a single object store with keyed record groups, or use a direct browser adapter with proved atomic multi-store behavior. Verify completion semantics and strict durability controls where available, multi-tab fencing, browser quota and process-loss recovery. [IndexedDB package](https://pub.dev/packages/idb_shim/versions/2.11.3) |
| `connectivity_plus` 7.3.1 | Direct BSD-3-Clause. It declares all six Flutter targets with Dart `>=3.2.0 <4.0.0` and Flutter `>=3.7.0` in its manifest. Its README lists stricter SDK and build-tool floors, including Java 17, AGP 8.12.1, Gradle 8.13 and Xcode 26.1.1. Verify generated consumers and bundled notices, including the resolved `nm` and `dbus` MPL-2.0 dependencies. Treat signals as wakeup hints. Compare against a small injected provider and test captive portal, app resume, event flapping and listener disposal. [Connectivity package](https://pub.dev/packages/connectivity_plus/versions/7.3.1) |

Prototype raw transactional SQLite behind the native store port first. For Web, start with direct IndexedDB. Compare a small equivalent Drift fixture only where it can resolve a material trade-off. Use one conformance workload and stop comparing once the simplest passing option is clear. Keep blocking native database operations off Flutter's UI execution path. Prefer a mature connectivity adapter if SDK and platform compatibility, notices and resource ownership pass. Package selection follows prototype evidence. Record SDK, runner, build mode, lockfile, licenses, placed assets and exact commands. Apps that omit sync initialize no journal, scheduler, polling or connectivity listener on its behalf. The pure Dart runtime and CLI retain their engine-free closures.

Two Paseo advisors audited core and HTTP ownership, and cached persistence and connectivity sources. Their findings informed the ambiguous-commit and transaction guarantees. The Playwright load of upstream Drift Web documentation returned `ERR_CONNECTION_REFUSED`. Candidate Web behavior here comes from cached source and awaits the browser prototype.

### 2.6 Acceptance and evidence

| Gate | Required behavior |
| --- | --- |
| Session reset and routing | With A active, hold a physical write, refresh, request, delayed reaction, journal dispatch and overlay. Switch A → B → A. Assert local admission stops immediately, persisted retirement survives process death, no previous resource or entry survives, app defaults remain, and no stale write repopulates private data. Inject unknown commit, cleanup failure, failed new readiness, duplicate switches and a cold protected deep link. Test two claimants, suspended/resumed tabs and stale writer token. GX-SESSION-01, GX-NAV-04, GX-STATE-06. |
| Auth and cancellation | Release several eligible failures together. Assert one refresh, only eligible replay, independent waiter cancellation, no recursion or wrong-audience token, and no refresh commit, retry or UI delivery after reset. Simulate late responses and token version rollover. GX-HTTP-01, GX-HTTP-02. |
| Offline restart and recovery | Across deterministic kill points before and after enqueue commit, dispatch, remote application and local acknowledgement, assert projection recovery, stable IDs, no duplicate effect under declared server deduplication, or explicit uncertainty. Verify conflict, quota, backoff after restart, auth failure, offline/online Web, and account-switch queue discard. GX-STORE-01, GX-SYNC-01. |
| External consumer and diagnostics | Run the same conformance fixture with an independent store, auth, cache or scheduler integration from documented contracts. Compare installed CLI, DevTools, read-only MCP and host JSONL where required. Assert redaction, bounded histories and no lazy activation. Preserve the six-target and three-host gates. [Acceptance policy](vf-1.0-acceptance.md) |
| Performance and memory | Measure the existing MVP baseline before setting improvement or regression percentages. Pin workload, host/device, versions, mode, warmup and sample counts. Record raw samples and p50/p95 startup, sync/async lookup, lookup allocation, cache hit, durable enqueue/ack, recovery, reset, frame/rebuild counts and retained resources. Keep writes and storage opens off unrelated startup and UI paths. Include diagnostics disabled/enabled and release payload deltas. After the 100-cycle teardown candidate workload, compare live handles, journal owner resources and pending work against the pre-run count. Exercise representative empty, warm and near-capacity stores. Publish commands, data sizes, and results. [Benchmark policy](../../../benchmarks/README.md) |

Section 2 leaves storage and browser provider selection, exact public signatures and numeric limits open for conformance and measurement. Required proofs stay open until actual runs. The next section specifies typed routing, controllers and presentation using the approved lease, admission and teardown transitions.

## Section 3. Routing, Controllers, Reactive State and Presentation

**Approved with implementation clarifications.** API names are candidate signatures. VF uses GoRouter and Flutter to match routes and render pages, Signals to track reactive dependencies, and the approved scope and session contracts to own resources. The checkout resolves portable flat routes, tracks route instances, cancels on committed removal, and delays disposal until detachment. It has scoped controller primitives and focused rebuild tests. Nested ownership, retained shells, typed generated bindings, shared-map selection and owned presentation need the evidence below. The resolved versions are GoRouter 18.1.4, Signals Flutter 7.1.0 and Signals Core 7.0.0. [Router implementation](../../../packages/vf_router/lib/src/go_router_adapter.dart) · [Lifecycle observer](../../../packages/vf_router/lib/src/route_lifecycle_observer.dart) · [State contracts](../../../packages/vf_state/README.md) · [Dependency lock](../../../pubspec.lock)

### 3.1 Generate a page and navigate to it

```text
vf generate page product-details
```

The proposed recipe emits one connected page, its typed destination and registration, a controller binding, a reactive example and tests through the Section 1 host planner. The developer fills in product behavior. Settings such as a path parameter, parent branch, transition or existing repository are generation inputs or edits to the one route declaration. Exact flags, file layout and write validation belong to Section 4. The generated app can run and navigate after a single successful command. Resolve required capabilities before planning writes, using the app's selected providers.

```dart
await VF.router.go(const CatalogRoute());
await VF.router.goNamed('catalog');

// With a declared ProductId path parameter and ProductSelection result.
final selection = await VF.router.push(ProductDetailsRoute(id: product.id));
// Inside the generated page, its typed route handle owns the result.
await route.close(ProductSelection(product.id));
```

A generated destination carries a stable name, typed path and query fields and its result type. Name lookup and deep links converge on the same definition and codec. Prototype direct typed Dart emission from that declaration. GoRouter Builder is worth comparing for native integrations, but its ordinary workflow adds a build step and exposes engine-specific route types. The portable route seam remains useful with a community adapter. [Generation evidence and trade-offs](generation-tools.md)

- Encode path segments once and decode with typed validation. Preserve declared repeated values before canonicalizing query defaults. Accept external app links only from configured sources. A malformed, missing or incompatible value gives an actionable error or a safe error page on external entry. It creates no protected scope. Keep route paths and query values free of credentials or other secrets.
- Keep URL parameters and process-local arguments separate. A direct URL, reload or restored history can recreate only declared URL fields. Explicitly define a fallback or reject external entry for a route that requires an in-memory argument. Results and in-memory arguments expire with their command and instance.
- A typed `push` infers `Future<R?>` from the destination. The attached page receives a typed result handle for its own entry. A checked named call uses the registry and validates any requested result type. A native result of the wrong type reports a typed error. It still settles the caller once.

| Intent | Committed behavior |
| --- | --- |
| `go` / `goNamed` | Select the declared destination branch. Keep unchanged eligible ancestors and explicitly retained branches. The same location and equivalent declared inputs are a no-op unless an explicit reset is requested. |
| `push` | Add a fresh instance every time, including an identical destination. Use this for in-app flows awaiting a result. |
| `replace` | Replace the top entry in the selected navigator with a fresh instance. Preserve entries beneath it. GoRouter's native `replace` can reuse a page key. The adapter must prove it creates the required VF identity. |
| `resetTo` | Reset the selected navigation root to a declared destination, with explicit policy for retained shells. Session reset additionally retires all entry owners from the prior generation. |
| `pop` or typed page close | Remove the targeted current entry if Flutter commits it. A veto, a canceled gesture or an already superseded handle leaves unrelated entries alone. Platform Back and dismiss gestures enter the same commit path. |

Settle each pending push once at logical removal or rejection before commit. Returning without a value, stack replacement, guard denial, supersession, browser-driven removal, scope shutdown and adapter disposal all have an explicit terminal outcome. Common calls return `null` for a resultless close, deny or supersession. Invalid input, an incompatible result or an engine rejection complete with a typed failure. The adapter must also settle a rejected command when the engine emits no commit notification. Record the reason in diagnostics. Keep result completion independent of outgoing animation. A redirect may carry a pending typed result only when explicitly compatible with its contract. A sign-in redirect completes the original typed call without a value and can retain an approved URL destination for a later authorized intent. The MVP adapter replaces the stack for `go`, including the same URI. The proposed contract gives intentional resets their own operation to protect eligible ancestor lifetimes.

Keep the nullable result as the default. Evaluate a separate typed outcome call such as `pushOutcome<R>()` using the same command and settlement path. The candidate exposes returned value, closed without result, cancellation, denial and supersession. Test each outcome with the same cases as ordinary `push` before choosing its final public shape.

### 3.2 Nested routing, guards and browser history

```dart
// Advanced app-owned shell composition and entry policy.
VfRouteShell.tabs(
  id: 'shopping',
  branches: [catalogBranch, savedBranch],
  builder: (context, shell) => ShopTabs(shell: shell),
);
await shoppingShell.select(savedBranch.id);
await savedNavigator.push(ProductDetailsRoute(id: product.id));

// App-owned Flutter transition supplied to the one page declaration.
final details = ProductDetailsRoute.definition.withTransition(shopFade);
```

Use `StatefulShellRoute.indexedStack` and branch navigators for retained bottom tabs in the GoRouter provider. The app controls UI and branch selection. Keep a loaded tab's stack and controller state while its shell retains it. Lazily start a branch on first entry unless the author explicitly preloads it under the same guard rules. Treat tab retention as an in-process lifetime. Reload resolves the URL into a new owned tree. Use native restoration APIs only through documented adapter capabilities and require separate evidence for any stronger restoration claim. Removing a shell, resetting a branch or retiring its session closes the selected descendants. Ordinary tab selection updates visibility and preserves retained owners. For system Back, the mounted modal gets its native dismissal policy first, then the visible branch, then the containing navigator where eligible. An explicit VF page-pop call respects its own target and veto.

Use one ordered entry pipeline for typed calls, named calls, external URLs and session-driven redirects. Resolve the complete destination and its ancestor definitions. Wait for the applicable authorization readiness required by Section 2, including the distinction between local unlock and online authority. Evaluate guards top-down against immutable inputs and the captured session generation. Guards return allow, deny or a typed redirect and receive a cancellation signal. A newer unresolved intent supersedes the old one within the mounted router. Bound redirect loops. Recheck generation and intent at commit. Delay protected scope and controller construction until this gate passes. On cold launch show an unprivileged pending or fallback view. On deny or failure preserve a safe current route or enter the configured public fallback. The GoRouter prototype must handle cold denial without depending on an existing stack. Request authorization again when resuming a login continuation. Account retirement discards its private pending route intents.

Reconcile ownership from the committed engine tree, including shell matches and retained branches. Create ancestors before descendants even on cold nested links. Identify each lifetime by an opaque entry ID, parent, navigator or branch and owning runtime/session. Compare a retained parent's own matched inputs even if GoRouter supplies the leaf URI in its state. A URI, route name, widget key or engine match alone can repeat. Covering a page or starting a gesture leaves it active. Committed removal fences admission, pending async writes and `onReady` synchronously, then disposes the instance after its final visual attachment detaches. Separate outgoing and reopened entries. On router teardown, release attachments through the host and settle pending results even when the normal transition callback cannot arrive. The adapter observes commits and attachments. GoRouter and Flutter remain the sources of stack matching, rendering and gesture outcomes.

On Web, `go` and addressable branch selection track the canonical URL. `replace` updates the selected entry without adding a history step when used for an addressable page. An in-app result-bearing `push` is transient by default and keeps the canonical URL unchanged. In-app Back can close that entry directly. Browser Back/Forward follow the declared location history, reconcile outgoing owners and settle transient entries displaced by the committed move. A refresh or copied URL starts from its encoded destination. Treat GoRouter's persisted match list as a history input. In the default VF policy, rederive the addressable branch from its typed URL and exclude restored transient matches and old result handles. Require a fresh entry decision before any restored page can commit. Test initial addressable navigation, replacement, two Back/Forward cycles, reload, stale-session history and transient removal against observed browser state. GoRouter's `optionURLReflectsImperativeAPIs` is static and defaults off. Keep VF defaults free of a global toggle. An adapter may offer shareable imperative history after proving per-host routing and isolation. [GoRouter source package](https://pub.dev/packages/go_router/versions/18.1.4) · [Adapter capability RFC](../../../rfcs/0004-replaceable-engine-contracts.md)

Account retirement closes visibility when local admission closes, before persistent cleanup or animation completion. A host replaces or covers retired private routes and overlays with an app-owned neutral surface for the first ensuing frame. It also removes old hit targets and semantics. Use an exit transition only if it cannot paint a retained or snapshotted private surface. Otherwise end that transition immediately. Verify individual frames while an old route and modal are still attached, and verify old notifications cannot be revealed when switching tabs or revisiting a history entry.

Select Flutter page transitions in the declaration or through the explicit engine adapter. A custom transition supplies the adapter's entry key and supports the same attach, commit and detach notifications. Community routers declare which portable and advanced behaviors they support and pass the same relevant conformance cases. Expose native GoRouter, Flutter Navigator and transitions through explicit imports. Native operations outside the declared route tree keep their native lifetime contract. Route diagnostics report redacted definition and entry IDs, owner, phase, active branch, guard outcome, removal cause and result settlement. They exclude URL values, arguments and results.

Bind the navigation admission ticket to the actual destination chain, selected navigator and current generation. Verify immediately before any protected parent or child binds. A public pending surface exists with no prior stack. Foreground navigation supersedes preload. On Web retain the last accepted addressable base under URL-neutral push entries. Replacing a transient top uses the base URL until an explicit addressable navigation changes the base. An addressable replace changes the current browser entry rather than stacking a new address. Restore the last accepted path on history denial without granting or constructing the denied branch. Test the mixed sequence in Playwright before freezing the adapter. Explicitly settle typed errors and portable results on engine rejection even with no commit callback.

The selected router owns one pending sign-in continuation for the current authorization context. The public waiting surface renders it indirectly. A newer foreground intent replaces it, a completed sign-in consumes it once under fresh authorization, and retirement clears it before that session can resume navigation.

### 3.3 Controllers and scoped readiness

```dart
final class ProductController extends VfController {
  ProductController(this.repository, this.productId);

  final ProductRepository repository;
  final ProductId productId;
  late final count = ownSignal(0.obs);

  @override
  void onInit() => count.value = 1;
}

// Generated binding, installed once per committed product page.
bind.controller((scope) => ProductController(scope.find(), route.id));
```

The generated page receives its controller through the generated route binding and a constructor argument. Its author writes no controller registration or lookup. Use the approved `find` or `findAsync` for dependencies inside a registered factory. Core owns the binding and exactly one disposer. Advanced apps can bind a controller explicitly to a feature or widget scope through the same API. They can inject an app-owned service into many controllers while keeping each instance's mutable state and subscriptions private to its owner. The router can invoke portable registration hooks without importing the state engine. Keep build callbacks free of controller creation and repeated initialization.

`onInit` runs once at owned activation. If acquisition or initialization is asynchronous, the generated binding shares one attempt and a safe local loading or error view with its descendants. `onReady` runs once after successful init and the first eligible visible frame, with an admission and generation recheck immediately before invocation. `onReady` and visual attachment are separate from auth approval. Hidden retained tabs defer their first ready callback until eligible. Link owner cancellation to scheduled effects and owned tasks at logical removal, even when visual detachment and the disposer are still pending. `onDispose` runs once, then remaining owned subscriptions, timers, effects and signals close in reverse acquisition order. Attempt the rest of cleanup if a disposer fails. Test teardown during async readiness and initial frame scheduling, and repeated close, rebuild or route reactivation. Diagnostic metadata includes instance and scope, phase, wait duration, reason, and bounded owned-resource counts. [Controller baseline](../../../packages/vf_state/lib/src/vf_controller.dart) · [Scope ownership](../../../rfcs/0005-di-scope-overrides.md)

### 3.4 Reactive state, collections and scheduled work

```dart
final count = controller.count; // The generated controller owns its 0.obs signal.
VfWatch(builder: (_) => Text('${count.value}'));

// The controller owns one map. Each widget selects its own field.
VfWatch.select(
  source: controller.fields,
  select: (fields) => fields['email'],
  builder: (_, email) => Text(email ?? ''),
);
```

Keep `.obs`, `VfWatch`, computed, effects, `batch`, and list, map and set primitives on Signals. Prototype `VfWatch.select` using a stable computed and a subscription confined to its selected value. Native `MapSignal` reads the full backing signal. A selector can reevaluate after an unrelated key changes. An equal selection should leave that widget unchanged. The current Flutter builder can also track reads inside an unprimed computed on its first build. The selector path must isolate those inner reads from the widget subscription. Count rebuilds from the first mount for two widgets reading different keys, including insertion, removal, an unchanged update and remount. Track membership explicitly when a nullable field distinguishes absent from present-null. Measure selector work and retained observers before considering per-key signal storage. A public collection replacement helper materializes finite input before writing so a self-aliased or throwing iterable cannot leave a partial update. Publish one coherent update in a synchronous `batch`. Engine-native mutations keep their documented behavior. [Signals Flutter](https://pub.dev/packages/signals_flutter/versions/7.1.0) · [Signals Core](https://pub.dev/packages/signals_core/versions/7.0.0) · [Known first-build behavior](../../../packages/vf_state/README.md#native-signals-interop-and-limits)

```dart
// Advanced controller behavior with a scoped task and timing policy.
late final results = ownedAsyncState<List<Product>>();

@override
void onInit() {
  watchDebounced(
    searchTerm,
    const Duration(milliseconds: 250),
    (term) => results.runLatest((cancel) => repository.search(term, cancel)),
  );
}
```

Prototype the async example over Signals' existing typed async values and VF's `VfAsyncWriteGuard`. Cover initial loading, data, refresh, and typed error, with explicit retry. Only the latest still-owned attempt can publish. Cancellation can release work or suppress delivery. Use a small replaceable subscription handle to cancel the prior subscription, release its reference and fence stale events by a binding epoch. Detaching the last widget observer releases its subscription. Keep controller-owned signals alive until scope disposal, including when the widget count reaches zero. A supported stream bridge detaches its signal subscription at zero listeners and resubscribes when a new listener arrives. Keep debounce and throttle as small owned wrappers over Signals effects. Debounce runs the latest value after a quiet interval. Throttle runs at most once per window, leading by default and trailing only when requested. Stop handles cancel pending callbacks. Recheck admission immediately before a scheduled effect updates state or requests presentation, including callbacks deferred to a valid Flutter frame. Test with a controlled clock and independent scopes. [Async guard](../../../packages/vf_state/lib/src/vf_async_write_guard.dart) · [Controller ownership](../../../packages/vf_state/lib/src/vf_controller.dart)

Community state code can retain its native primitives, inject explicit scopes, and register cleanup, guarded writes and safe diagnostic contributions through public hooks. State adapters need conformance evidence for the portability they advertise. Preserve native Signals interop for apps using the installed provider. Diagnostics sample explicitly observed rebuild, subscription, task, signal and lifecycle counts. Keep raw state, selected keys and error payloads out of exported metadata.

### 3.5 Context-free and owned presentation

```dart
final accepted = await VF.dialog.show<bool>(buildConfirmDialog);
VF.snackbar.show('Saved');

// Advanced feature calls receive an owner and host through injection.
final sheet = routePresentation.sheet.open<Shipping>(buildShippingSheet);
final shipping = await sheet.result;
```

The facade targets an explicit application-owned Flutter host. The app chooses native widgets and styles. Account or page presentations use an explicit session or route owner, including when the visual host is the root Navigator. Make that path a normal injected `presentation` handle in generated scoped examples, so a page can write `presentation.snackbar.show('Saved')` without finding a host or passing an owner manually. Dialogs, sheets and snackbars are separate capabilities with their own completion or close handles. Navigation `pop` targets the selected page and respects a covering modal or veto. Use Flutter-native keyboard, barrier, system Back and gesture dismissal through the mounted presentation host. If a host is absent or no longer ready, return an actionable failure. Do not queue a request on behalf of a closing scope.

Dialogs and sheets have distinct overlay IDs and optional child scopes. The native host keeps the specific `Route` handle so owner teardown can close a covered entry without popping another route. User dismissal, owner close and host removal converge on one result and disposal path. Release overlay resources when its visual attachment ends and leave underlying pages and sibling overlays active. For snackbars, keep a small per-host owned pending queue and dispatch at most one VF snackbar to its messenger at a time. Cancel pending entries by owner; remove the active entry only after confirming the associated handle. Flutter's `ScaffoldFeatureController` closes the active Snackbar and does not provide arbitrary queued-item removal. Prefer a dedicated `ScaffoldMessenger` for the VF queue within a host or an adapter that can prove isolation when native calls coexist. Native snackbars, dialogs and sheets remain available through ordinary Flutter APIs. [Flutter integration boundary](../../../packages/vf_flutter/README.md)

Support independently injected presentation hosts for widget tests, replacement UI and advanced navigators. Preserve native Flutter `Theme`, `ThemeExtension`, theme mode and inherited state through dialogs, sheets and routed pages. Theme preference is app-owned and restorable where persistence is selected. Generated examples use semantic widgets with accessibility labels, focus behavior and existing localization. Record type, host and owner IDs, lifecycle events and dismissal reason through shared diagnostics. Omit messages, arguments and results.

### 3.6 Developer experience and acceptance evidence

| Common work | GetX baseline from the pinned 4.7.3 documentation | Proposed VF workflow |
| --- | --- | --- |
| Navigate from app code | `Get.to(NextScreen())` or `Get.toNamed('/details')` | `VF.router.push(ProductDetailsRoute(id: id))` or `VF.router.goNamed('catalog')`. The CLI prepares a declaration usable from a typed call, URL or registered name. |
| Rebuild part of a view | `.obs` with `Obx` | `.obs` with `VfWatch`. Generated bindings inject the controller. A stable selector narrows a shared collection read. |
| Present a confirmation or message | Context-free convenience through `Get` | `VF.dialog.show`, `VF.sheet.show` and `VF.snackbar.show` for the app. Inject a scoped presenter when the route or account must close the entry. |

VF's ordinary path keeps one typed navigation call and a narrow reactive builder. Declaring a route once makes the same page available to deep linking, scoped DI, diagnostics and tests. Use direct Flutter navigation for local native flows outside the declared VF tree. [GetX 4.7.3 package documentation](https://pub.dev/packages/get/versions/4.7.3)

| Tracker input | VF contract | Required regression proof |
| --- | --- | --- |
| GX-NAV-01, GX-NAV-05, GX-NAV-06 | Distinct lifetimes and terminal results | Push the same destination twice, replace/reset during the first exit animation, and reopen before detachment. Assert independent controllers and exactly one completion for each affected caller, including non-pop removal, guard supersession and adapter close. |
| GX-NAV-02, GX-NAV-03, GX-NAV-04, GX-SESSION-01 | Ancestor-first activation, readiness and visibility fencing | Cold-load a nested protected Web URL with held auth. Assert no protected builder or binding runs while pending. Admit parent before child, remove a child and switch tabs. Assert the retained parent and sibling survive. Repeat with denial, redirect loop and session retirement. Hold an exit animation and verify that retiring the owner removes private visuals, semantics and hit targets on the first ensuing frame. |
| GX-NAV-07 | Browser and in-app navigation converge on commit | From a generated Web app, record addressable locations and controller IDs through browser Back/Forward, history replacement, reload and a transient push displaced by history. Pair with app Back, Android system Back, iOS committed and canceled gestures, and desktop equivalents where supported. Assert the documented URL, active branch, scope and result outcomes. |
| GX-STATE-01, GX-STATE-05, GX-PERF-01 | Selective read and alias-safe update | Count rebuilds for two keyed views sharing one map. Replace from a lazy iterable of the same collection. Verify batch hides intermediate values. Record selector/rebuild work and retained state under the agreed benchmark method. |
| GX-STATE-02, GX-STATE-03, GX-STATE-04, GX-STATE-06 | Cancellation, resubscription and readiness | Replace an owned stream, detach the last subscriber and reattach to the still-live source. Lose the first of two async requests. Cancel init, scheduled readiness, debounce and throttle during disposal or account reset. Assert no stale effects or presentation and resource counts return to baseline. |
| GX-UI-01, GX-UI-02, GX-THEME-01, GX-DI-01 | Presentation owner isolation | Inject two hosts and use nested overlays with a covered entry. Close one scope while another has a queued snackbar. Verify exact modal dismissal, other entries and original page remain valid, no leaked timers, and native theme extensions update and restore. |
| GX-CLI-03, GX-CLI-04 | Connected generation through the shared writer | Run the installed CLI from an external app with a typed path and query. Verify the declaration, codec, controller DI, build and CLI result. Inject invalid inputs and collisions before writes. Section 4 owns file transaction and fuller CLI cases. |

Run portable cases through `vf_testing`, the GoRouter adapter and an independent adapter fixture for advertised capabilities. Run generated-app live checks under the approved six-target policy and compare owner counts across transitions, tabs, account switching and disposal. Exercise bounded diagnostics with the same authorized session across CLI, DevTools, host JSONL and read-only MCP. Current source and retained tests inform the design. Newly specified cases await implementation and recorded execution. [Tracker](../../research/getx-issue-coverage.json) · [Traceability](requirements-traceability.md) · [Acceptance policy](vf-1.0-acceptance.md)

Two read-only Paseo advisors checked nested GoRouter behavior, Signals subscriptions and Flutter host ownership. Their findings informed the history restore, rejected-command settlement, first-build selector and exact snackbar dismissal tests.

### 3.7 Localization and platform configuration

Use one validated six-target identifier at Flutter bootstrap, CLI and public config boundaries. The environment's configuration carries explicit role, app identity, native bundle/application ID, Web origin and allowed public values, with deterministic override order and safe redaction. Unknown target IDs or a build/runtime mismatch fail before module activation. An optional app-supplied public configuration source is injected with explicit validation, deadlines and failure policy; a fully local default needs no network.

Locale selection is app-owned and preference-backed. Merge module catalogs under explicit namespaces, with deterministic duplicate handling and script-sensitive fallback. Pluralization and bidirectional layout use Flutter locale/Intl behavior rather than application-specific case logic. Keep ordinary keyed translations available without generation. Compare Slang with CLI-emitted typed keys in one small consumer before selecting an opt-in path. Verify extraction, dynamic locale changes, locale restoration, RTL, Arabic plurals and distinct Hans/Hant variants in `QA-I18N`. Scope most UI integration to widgets, using `BuildContext` as normal.

## Section 4. CLI, Generators, Templates and Community Extensions

**Architecture and workflows approved.** The standalone Dart CLI is a primary VF product. A developer can create, configure, extend, run, test, build and inspect an app through documented workflows. VF Commerce remains one acceptance consumer. The [command inventory](cli-command-inventory.md) distinguishes existing, expanded, new, proof-gated and deferred commands. All 56 command rows received a design audit and individual proof IDs. Final grammar and support require parser and consumer evidence. Keep ordinary commands discoverable with sensible defaults. Generated code uses public VF APIs and stays readable and editable.

The checkout already dispatches through `args`, validates a project and environment selection, delegates platform scaffolds to Flutter, and applies guarded file writes. Today `vf generate feature` adds a page and widget test. It does not connect a destination or controller. Existing creation can run Flutter directly in the destination, and the overlay's rollback stores pre-images in memory. The 1.0 plan reuses these seams and extends their safety and authoring contracts. [Runner](../../../packages/vf_cli/lib/src/cli_runner.dart) · [Creation](../../../packages/vf_cli/lib/src/project/project_generator.dart) · [Feature scaffold](../../../packages/vf_cli/lib/src/project/feature_scaffold.dart) · [File transaction](../../../packages/vf_cli/lib/src/project/generated_file_transaction.dart)

### 4.1 Setup and command execution

```sh
vf create
vf create inventory --interactive --setup custom
vf create inventory --config project.yaml --non-interactive --dry-run --json
vf doctor --project ./inventory --target web --json
```

Quick Start is the interactive default. Derive display name and destination from the app name, offer `com.example` as an editable organization, and ask for confirmation after showing the project plan. Defaults select full VF, the official feature-first modular template, Android/iOS/Web, dev/staging/prod, light/dark/system theme modes, initial English with Arabic and RTL support, VS Code and IntelliJ entries, a Makefile, working tests, DevTools, local read-only MCP, and app-specific AI guidance. Local Git initialization is an explicit opt-in. The starter runs without backend credentials.

Custom Setup groups identity, architecture, platforms, providers, environments, localization, theme and tooling. Show single or multiple selections with capability requirements and validated defaults. Offer search for long option lists. Allow returning to prior choices without discarding unrelated answers. Bare `vf` remains a help entry point. Menus belong to workflows such as setup and descriptor-driven recipe input. Offer desktop targets as their support is verified. A project can declare its intended targets on a host that cannot build every target. Report local tool availability independently.

TTY input, flags and a config file normalize to the same creation model. Explicit flags override file values and defaults. Track which flags the caller supplied and report incompatible combinations after normalization. Bare `vf create` expects a TTY. A named command uses scriptable defaults unless `--interactive` is chosen. Noninteractive and machine modes never prompt. Validate the fields before showing a replayable preview. EOF or Ctrl-C before confirmation cancels without writes. During execution, interruption enters the recovery path. Show useful progress, selected SDK, current step and a remedy without printing private inputs. After creation, show the path, selected capabilities and environments, available tools, validation and next commands.

Keep the underlying `args` command runner, YAML reader, process and I/O injection. Compare a small injected line reader with Mason Logger for actual menu, multi-select, search, Ctrl-C, EOF and TTY restoration behavior on macOS, Windows and Linux. Use list or line prompts when advanced terminal menus are unavailable. Use direct Mustache rendering for the first template fixture and compare restricted Mason only if richer brick features reduce author effort. Evaluate `yaml_edit` for preserving comments on supported patch paths and the Dart formatter for deterministic output. Bring in an AST library only when a checked registry edit or reference proof requires it. Drafting introduces no selected package. [Tool comparison](generation-tools.md) · [Standalone host policy](vf-1.0-acceptance.md#standalone-cli-host-support)

A first-time flow uses the installed Dart CLI and one explicit Web launch.

```sh
dart pub global activate vf_cli
vf create inventory --non-interactive
cd inventory
vf generate page products
vf run dev --device web-server
# In a second terminal at the project root:
vf inspect --list --json
vf inspect --overview --session <id>
```

For a page with the generated `/products` URL, open that path in the running Web app. Another ordinary choice is calling `VF.router.push(const ProductsRoute())` from a starter button. Generation updates route and DI registration, independent of whether the app chooses a menu entry. The hosted activation example depends on release. Before publication, acceptance uses an independently staged local package.

### 4.2 Connected generation

```sh
vf generate page products
vf generate page product-details --feature catalog --path '/products/:id'
vf generate feature inventory --dry-run --json
```

The default page recipe emits a page widget, scoped controller, typed destination and codec, a canonical route and DI registration, a small reactive example, and controller and widget tests. The second command targets an existing feature. Custom parameter types, results, repository inputs, guard and transition selections use typed inputs or extensions to the same declaration. A successful command leaves a page ready to compile and navigate through its generated route. The widget receives the controller via its constructor. A generated scoped presentation handle is the easy path when that recipe uses dialogs, sheets or notifications.

Use one authoritative route declaration and a host-managed aggregate or a narrow structured edit to register it. The host must detect route names, canonical patterns and DI collisions against actual selected declarations. Generate typed calls and link decoding from the same inputs. The recipe composes the same page, controller, registration and test primitives as the individual generators. Dart emission is the first prototype. Keep GoRouter Builder available for a separately evaluated native integration. Ordinary VF generation includes its complete wiring in one command.

Match the project template and selected capabilities before editing. In a minimal or custom project, an unavailable connected prerequisite fails with a concrete remedy such as using an installed compatible provider or asking for a supported standalone scaffold. Explicitly selecting a guard, replacement provider, dependency, native patch or menu placement results in an inspectable plan. Generated pages must work for a typed call, a named call and a declared deep link. Opening the same page twice creates independent scopes and disposing one leaves the other active. [Route and scope contract](design_draft.md#section-3-routing-controllers-reactive-state-and-presentation)

Use one declarative operation catalog with stable operation IDs, field types, prerequisites and authority. The first proof covers additive files, route and binding registration and dependency proposals, and rejects unknown operations. Templates, first-party recipes and independent bundles compose the same operations. Existing projects with unverifiable registrations require an explicit descriptor or a read-only impact report before any connected write.

A connected page requires a Flutter mount, typed routing and the generated controller's state contract. A custom router qualifies through the same typed route and mount capability. A different state provider qualifies when the selected template can generate its public binding. Minimal projects can request an explicitly supported native/no-router or no-controller recipe without installing a missing engine. The project preflight names the unsatisfied capability and supported remedies.

### 4.3 Public authoring and independent distribution

Use the Section 1 public plan surface in the existing `vf_cli` host package. Official, team and independent extension authors declare inputs, defaults, schema and content versions, namespace, compatible templates and targets, required capabilities and explicit dependencies. They compose typed operations from a common catalog. App runtime authors use `vf_plugin_sdk` for static plugins and adapters, and the public diagnostic contracts for bounded inspectors. Keep the host CLI and authoring dependencies outside the Flutter app graph.

```sh
vf template add ./company-template
vf generator add ./local-auth-recipe
vf generator info local-auth --json
vf generate use local-auth --input feature=security --dry-run --json
```

Support declaring files, tests, docs, skills, assets, typed routes, DI bindings, modules, guards, middleware, locale entries, public settings and package dependencies. Native and IDE changes invoke named host patchers with validated anchors and explicit review. The source of a template or generator is data. Validate package identity, version, supported operations, size and a content digest. Reject unsafe bundle entries and executable hooks. Render using bounded local content with typed escaping. A bundle cannot choose an arbitrary filesystem path, run a subprocess or mutate a project. Native platform and dependency changes go through the same plan confirmation as first-party operations. Development commands remain separate from runtime MCP.

Start with one independent local company layout and one externally authored generator. Then prove the same public contract with a pinned independently distributed data artifact and test that the same artifact and inputs produce the same project plan. Fetch only when explicitly selected and use already validated bytes for preview and replay. Keep runtime package installation on the normal app solver with static declarations. Publish/distribute a public release only with separate authorization. A separate SDK package, registry service or author process requires evidence of a real boundary need. [Extension scope](concepts_brief.md#community-generator-contracts)

Treat preview, file apply, dependency resolution and application execution as distinct trust decisions. Preview parses and renders pinned data without running authored Dart, application code, scripts or package hooks. Apply writes the exact reviewed source and manifest changes. A third-party plan lists proposed packages, sources and known build hooks, and calls out unresolved transitive execution risk. Dependency fetching and resolution require an explicit approved step for that content. Builds, tests and runs require the developer to trust the generated code and resolved dependencies, including asset or build hooks that the toolchain may execute. An apply that stages files without an approved resolve reports that readiness is pending. These checks keep the normal first-party path short while making the third-party boundary visible in the same command schema and result.

Use `local_auth` as the first independent dependency recipe. It generates a small device-auth feature with an injectable adapter, owned controller and typed route. The cached `local_auth` 3.0.0 manifest declares Android, iOS, macOS and Windows with Flutter 3.35 and Dart 3.9 minimums. Inspect the solved graph, native dependencies and platform permissions before claiming support. Preview required Android activity, permission or style changes and iOS usage text through named patchers. A mixed-target app has an explicit unavailable path for Web and other unsupported targets. A Web-only configuration requesting mandatory native authentication fails before writes. Show typed cancellation, unavailable, enrollment, lockout and runtime errors in the feature and suppress late results after owner retirement. Device verification exercises the adapter. Server authentication and access to private offline data remain within the Section 2 contracts. [Candidate package](https://pub.dev/packages/local_auth/versions/3.0.0) · [Session and Web boundaries](design_draft.md#section-2-session-authority-offline-storage-authentication-refresh-and-synchronization)

### 4.4 Plan, apply and recover

Normalize one request to an ordered, deterministic plan. Include schema version, recipe and template identity, selected providers, target, validated inputs, resolved content digests, safe intended paths, expected file pre-images or absence, and allowlisted host steps. A dry run lists exact proposed changes where possible. A Flutter-created scaffold preview identifies checks conditional on materialization, such as native anchors. Dry run has no writes, terminal confirmation, Flutter/Pub launches, downloads or Git work. Any replayed plan is untrusted input. Validating its ID alone never authorizes it.

Use the existing write transaction as the single file executor. Resolve project root and ancestors and recheck identity before writing. Reject traversal, symbolic links, unsafe aliases, case collisions and nonregular destinations with an actionable path. Check both the file set and semantic registrations before applying. Coordinate cooperating VF processes with a project lock. Revalidate the actual inputs and pre-images at the mutation boundary. File identity checks and a VF lock do not control external editors. Prove safe replace and install operations on each host before enabling a write mode that depends on them.

Create in a command-private sibling stage with installed `flutter create --no-pub` and literal arguments. Validate actual scaffold anchors, resolve approved package intents and materialize the overlay before publishing into a still-eligible new destination. Default to a new destination. Prove a safe empty-directory mode separately if retained. An occupied directory or unexpected scaffold stays intact and returns a revised preview or explicit failure. For edits to existing projects, use checked writes from the materialized plan. Include intended lockfile changes in the validated write set. Stage tool outputs where possible. Never label dependency resolution, caches, or native subprocess side effects as rolled back simply because the file transaction rolled back.

Keep a bounded, command-private recovery record with known pre-images, post-images and a commit marker. Individual file publication must be safe and recoverable across interruption. Report visibility of intermediate project state during a multi-file transaction. Recovery restores only command-owned bytes whose post-image still matches. Preserve competing edits and list unrecovered paths with a remedy. Remove only directories the command created that are still empty. The command distinguishes rejection before write, rolled back, recovery pending, committed and subsequent optional-step failures. Validate against process death after journal preparation, partial publish and commit. Section 4 expects proof of the host filesystem boundary, not a claim of universal atomic project edits.

A dry-run intent ID binds its normalized request, recipe/template and known inputs, target and toolchain identity, destination preimages, and allowed effects. It makes no assertion about bytes an unrun Flutter tool will generate. After intent approval, materialize privately and record a separate realized digest and preflight the exact output. Publish only effects within the approved intent. Changed inputs or new effects require a new review. Distinguish fetching independent source, applying files, resolving dependencies, and executing generated code. Bundled default creation can use the documented trusted Flutter and official dependencies with disclosed effects; an independent dependency or tool step needs its own affirmative selection. Failure reports retain separate write, readiness and subprocess outcomes.

An ordinary read-check-rename cannot prove that an editor did not replace a file between the check and publication. A host may publish an existing file only through a verified step that either conditionally replaces the expected object or preserves the displaced bytes and reports a recoverable conflict. Use the same rule for rollback. Create absent managed files with exclusive no-clobber publication. An unsupported host/path fails before mutation and offers the preview. Find a passing supported method for normal connected generation on all three hosts before release. Test with an independent writer saving exactly at the publication and rollback boundaries.

### 4.5 Current-project maintenance and AI

Provide a read-only impact report and editor-assisted workflows for rename and removal of a generated page or feature. Locate the declaration, binding, codec, affected generated registries, menu paths and statically identifiable references. Report unresolved dynamic and external-link possibilities. A file-list search cannot establish every reference. Offer guarded write plans only for supported paths where the fixture proves ownership and affected references. Ambiguous references or developer edits block automation. Preserve developer-owned source and avoid recursive feature deletion. Capability and provider changes use the same preview and validation against app requirements. An actual package exclusion requires an independently resolved dependency check. Cross-version upgrade and source migration remain deferred.

The same command registry supplies interactive help, machine-readable arguments and defaults, selected recipe schema, project capabilities, environment mappings and plan errors. `vf config show --json`, `vf commands --json`, `vf generator info <id> --json`, and preview/apply expose the developer workflow without private parser or registry knowledge. Stream ready/URL/error events for running processes. `vf inspect --list --json` and the authorized diagnostic readers expose runtime sessions within the Section 5 policy. Runtime MCP has no project mutation commands. Generate project-local `AGENTS.md`, selected skills, architecture and usage examples from actual template and capabilities. A checked automation fixture uses only that guidance and public commands to create, modify, run, test and inspect an independent app.

In a project terminal, save an inert preview with `vf generate use local-auth --dry-run --json > plan.json`, then run `vf plan apply plan.json --approve <plan-id>` after review. Stale inputs return an error before mutation. `vf project recover` lists a command-owned recovery record after interruption. Explicit `--resume --transaction <id>` verifies and resumes only that record. JSON identifies the plan/transaction, file outcome, readiness outcome and actionable error. A failed optional resolver never disguises already committed files. Warnings about user-owned edits identify the exact affected paths. Current-VF project maintenance stays in scope. Conversion of arbitrary pre-existing Flutter projects stays outside VF 1.0.

### 4.6 Verification and trade-offs

| Proof | Minimum acceptance |
| --- | --- |
| CLI contract and scaffolding · GX-CLI-02, GX-CLI-05 | Activate independently and create through Quick Start, Custom Setup, config and flags. Compare normalized plans. Exercise paths with spaces, missing/unsupported SDK, invalid platform, EOF and Ctrl-C. Test JSON mode before and after an invalid option, a missing option value and the `--` terminator. Assert zero writes and child calls on dry run, one clean JSON result and no prompts in automation. Check interactive, redirected and noninteractive lanes on each supported host. |
| Connected generator and registry · GX-CLI-03 | Generate into an existing feature and new feature. Analyze and run the produced consumer and focused tests. Navigate to typed, named and linked destinations and compare independent controller scopes. Seed valid future-facing Dart syntax supported by the pinned SDK, a duplicate route and a failed second write. Check complete graph and error results. |
| Model and localization · GX-CLI-04 | Generate a model from synthetic mixed numeric, nullable and nested samples. Reject invalid/ambiguous input before writes. Check deterministic types, formatter-clean output, round-trip serialization, repeatable localization merges, namespace collisions, fallback and RTL. |
| Planner, maintenance and recovery · GX-CLI-01, GX-CLI-03 | Seed a generated page with typed, string and dynamic callers and manual edits. Compare read-only impact against real references. Verify preview of the supported rename/remove subset and block unknown ownership. Inject stale inputs, symlink/case alias, concurrent edits, occupied destination, failed package resolution, interrupted publication and conflict during recovery. Preserve unrelated files exactly. |
| Independent extension and developer loop | Prove two independent artifacts through the same engine, one layout and one `local_auth` recipe. Verify local and distributed identity, target-specific preflight, no hooks, replacement and exclusion, and machine-readable outcomes. Exercise generated run/build/test guidance, IDE/Makefile handoff and selected diagnostic clients in their acceptance lanes. |

The first integrated workflow activates VF, creates a runnable app, generates a connected page and composed feature, configures environments and providers, runs/tests/builds, inspects the runtime, then creates and consumes independent generators and templates. Deliver each through the smallest reusable planner operations it needs. The baseline Get CLI research values one-command connected pages and flexible layouts. Sampled reports justify explicit SDK delegation, terminal failure handling, deterministic model generation, preview and recoverable wiring with real consumer checks. Read-only Paseo preparation mapped the host transaction and recipe APIs. A second audit traced the CLI grammar and identified early parse failures that bypass JSON today. Product prototypes and exact assigned task commands follow final review and authorization. [Get CLI research](../../research/getx-cli-analysis.md) · [GetX tracker](../../research/getx-issue-coverage.json) · [Host and target policy](vf-1.0-acceptance.md)

## Section 5. Observability, Diagnostics, DevTools and AI Tooling

**Approved with implementation clarifications.** Developers and agents use one local evidence model to see what ran, what owns it, why it failed, and what closed. The current packages provide structured logging, a bounded registry, debug service extensions, a DevTools carrier, read-only STDIO MCP, and host JSONL on retained MVP lanes. Some official event fields fall outside the bootstrap allowlist. Full composition registers providers differently and can hit the inspector cap during startup. Host filters still use environment names. Exporters have diverged in redaction. Windows capture is rejected and Windows session files skip permission verification. These are implementation requirements, not verified fixes. [Diagnostic registry](../../../packages/vf_diagnostics/lib/src/snapshot_registry.dart) · [Bootstrap](../../../packages/vf_flutter/lib/src/flutter_bootstrap.dart) · [Composition](../../../packages/v_cli_flutter/lib/src/official_module_set.dart) · [Host reader](../../../packages/vf_cli/lib/src/inspection/session_reader.dart) · [Capture](../../../packages/vf_cli/lib/src/inspection/jsonl_capture.dart) · [Session storage](../../../packages/vf_cli/lib/src/inspection/session_store.dart)

### 5.1 One protocol and one ownership model

Reuse VF's debug service handshake, snapshot and event methods. Keep portable envelopes, field validation and reader ports in `vf_contracts`. Keep record admission, provider schemas, sequence allocation, buffering and snapshots in `vf_diagnostics`. Flutter owns live attachment and registration. The host owns capture and authorized reads. Logging, CLI, DevTools and MCP use the same canonical safe records. Use a new role-aware handshake revision for required authorization fields. Additive information is optional only where ignoring it cannot broaden a grant.

| Surface | What a developer or agent can inspect |
| --- | --- |
| Runtime and composition | App, environment, effective role and build mode, running instance and diagnostic session. Installed modules, providers, replacement and declared-but-unavailable capabilities. |
| DI, scopes and resources | Scope ancestry, binding declaration and registration/effective owners, override and resolution outcomes, pending activations, managed instance counts and recorded close results. Typed resource markers for registered timers, subscriptions, WebSockets, connections and background work. |
| Controllers and state | Controller owner, readiness, activity and disposal. Counts and labels for registered signals/effects and explicitly instrumented widget rebuilds and selector activity. Exclude state values. |
| Navigation and presentation | Active and retained routes, branch and scopes, bounded route history, guard or redirect outcome, result settlement reason, and active or dismissed dialogs, sheets and notifications. |
| Networking and data | Request status, duration, cancellation owner and reason, retries, refresh and late suppression. Session transitions, storage and cache counters, and queue status, backoff, conflict and blocked reasons. |
| Failures and correlation | Safe VF error codes, recorded cleanup failures, bounded operation traces, retention and coverage health. Report when instrumentation is unavailable for an external adapter. |

Use a runtime owner ID, locally opaque operation/parent IDs, and session-local sequence. Propagate those IDs explicitly across dispatch, guard, request/refresh, queue, and disposal. Keep diagnostic sessions distinct from private account identifiers and generation leases. Project safe owner and outcome fields during the lifecycle event. Never resolve a dependency, activate a lazy binding or call an application service to satisfy a read. Official modules and community inspectors register bounded projections through the same provider declaration. Reject unsafe field classes up front. If capacity is exhausted, report omitted namespaces and reasons. An optional inspector cannot fail normal application startup.

Return the selected identity, observation time and coverage stamps on each read. Section availability distinguishes populated, empty, excluded, unsupported and unavailable. A view can also be stale, truncated, interrupted or affected by a retention gap. An empty section requires a successful bounded observation. At a new snapshot revision a previous cursor is stale. App-wide tools must show when no evidence is available for an owner or lifetime. [Protocol RFC](../../../rfcs/0002-diagnostics-and-host-inspection.md) · [DI observation contract](../../../rfcs/0005-di-scope-overrides.md#dependency-inspection)

### 5.2 Scoped structured logging and redaction

```dart
// Application events have stable, declared labels and safe fields.
VF.logger.info(AppEvents.catalogLoaded, fields: {'itemCount': 12});
final log = VF.logger.scoped(category: 'catalog', owner: routeScope);
log.warn(AppEvents.refreshDeferred, fields: {'reason': 'offline'});
```

Keep `debug`, `info`, `warn` and `error` over the existing levels. Allow category and severity filters, console text or structured JSON, configurable host JSONL rotation/retention and injected sinks. Module and integration writers include owner, operation and correlation automatically. Applications can declare a small set of typed safe fields and static labels. The scope handle supplies metadata without consulting a global current scope. Off mode skips work before constructing a payload where practical. Dispatch only immutable safe records to sinks. Bound queued writes and prevent one slow or throwing sink from blocking the UI path or recursively reporting its own error.

Evaluate a one-line static label for ordinary logging and a helper such as `log.failure(failure, operation: operationRef)` that exports the registered failure code and safe fields. A scope and operation reference are optional for ordinary app logs and inherited where already set. Use declarations for custom field schemas or reusable labels. Keep them small and offer a CLI authoring recipe if repetitive. Treat native logs, raw Flutter `print`, and subprocess output as separate sources. VF's privacy guarantees cover records admitted through its controlled interfaces. Host and tool output handling still must prevent raw child output from contaminating JSON, MCP or retained VF records.

Define one portable redaction policy for all VF emitters and receivers. Use the existing package graph by sharing the small record schema, field policy and canonical normalization logic through the common portable contract. The runtime registry applies it before buffering or constructing an external snapshot. The logger applies it before console or custom sinks. Host JSONL, CLI, DevTools and MCP validate it again before export. One shared fixture covers every path. Default inputs use approved field names and value types, approved diagnostic IDs, bounded counters and enumerated reasons. Unclassified free text, arbitrary object strings, error stacks, request/response bodies, credentials, network/auth endpoints, private identifiers, query values, cached content and overlay text cannot enter shared records. Add pattern checks as a secondary defense. An approved app display URL used in the CLI launch result is a separate public locator and carries no debugger credentials. Community inspectors use the same safe projection and admission rules. Third-party app code retains its normal application privileges, so assess its execution trust under Section 4.

### 5.3 CLI workflows, targeted reads and limits

```sh
vf inspect --list --json
vf inspect --overview --session <id>
vf inspect di --session <id> --scope <id> --limit 25 --json
vf inspect sync --session <id> --json
vf trace <operation-id> --session <id> --json
vf logs --session <id> --follow --jsonl
vf diagnose --session <id> --section sync --json
vf report --session <id> --json
```

These proposed forms extend the CLI inventory. Select within the current project by app, environment, running instance and session. An exact selection or one unambiguous authorized match is required. Offer views for scopes, DI, controllers, routes, state, HTTP, cache, sync and the other registered sections. Filter by exact safe namespace, owner, operation, category or level, with optional sequence/cursor limits. Prefer a bounded overview as the default; fetch details on demand. A trace returns correlated records within the selected session and shows any gap. Persisted logs use the checked capture identity. `report` writes a small selected, redacted evidence summary to stdout. Finite JSON and streaming JSONL inherit Section 4's output and exit contract, including early errors, timeouts and cancellation. Subprocess and progress output cannot appear on machine stdout. Cancel a follow without affecting the running app.

`diagnose` derives explanations from observed data and includes a limitation when evidence is absent. A sync owner can report `auth_revalidation_required` and link to its recorded event. A DI failure can report the requester, expected binding/capability, examined ancestors, outcome and ownership or lifecycle restrictions without triggering resolution. Include a safe remediation code and relevant documentation link where one is known. Apply the same evidence path to navigation, controller disposal, HTTP cancellation, refresh and queue failures. An instance remaining after a recorded close is a possible retention symptom when the observation is fresh and complete. Label that finding as a heuristic and show the facts it uses, including detachment completion and whether disposal was observed. Ordinary retained branches, capture gaps and resource detachment can explain observations. This surface provides no general leak detector.

| Boundary | Initial budget and failure behavior |
| --- | --- |
| Event admission and retention | Carry forward the source defaults of 200 records and 256 KiB retained encoded event bytes, with a 4 KiB safe record payload ceiling. Bound field depth, count and lengths. Disabled inspection creates no live attachment, inspector registrations or inspection buffer. Application logging follows its own configured filters and the shared safe policy. |
| Snapshot providers | Keep the current source defaults of 32 registered inspectors and a 250 ms provider deadline as prototype inputs. Use targeted pages and a bounded number of concurrent reads, initially two. Slow or failed providers return a scoped unavailable result. Do not restart a timed-out provider repeatedly while its work is still outstanding. Provider contracts require bounded synchronous work and cancellation at safe boundaries. |
| Wire and host | Measure candidate runtime snapshot and event pages against the existing 256 KiB VF host response ceiling and the 64 KiB MCP response default. Start with a 50-record page and a hard count limit of 100 alongside byte limits. Retain separate connect and RPC deadlines. A too-large first row gives an actionable narrowing error and a stable cursor. |
| Capture and delivery | Bound each segment, total retained bytes, age, and reader backlog. Use size/age rotation and explicit dropped-data counters. A slow client can resume from a cursor or observe a gap. Sink or client shutdown releases owned buffers and in-flight queries. |

Bind cursors to identity, filter and snapshot revision or scan progress. Give pageable sections record-level continuation in the shared reader. Budget the full encoded envelope. Return a distinct oversized outcome for an indivisible row. Advance only through returned matches and proven scanned nonmatches. Trimming cannot skip an unreturned matching record. If pagination resumes after the retention frontier, emit a gap and the safe next starting point. When snapshot membership changes, let the client restart the filtered read. Measure payload bytes, provider work, latency, startup and retained allocations with diagnostics enabled and disabled before selecting release limits. A deadline cannot interrupt arbitrary synchronous Dart. Require small bounded projections and verify their actual work across repeated reads. Closing an owner removes its live projection. Retain only bounded historical records with no object references. [Reader contract](../../../packages/vf_contracts/lib/src/diagnostic_reader.dart) · [Buffer](../../../packages/vf_diagnostics/lib/src/event_buffer.dart) · [Host transport](../../../packages/vf_cli/lib/src/inspection/vm_service_session.dart) · [MCP limits](../../../packages/vf_mcp/lib/src/mcp_config.dart)

Shared fields use an allowlisted portable grammar of bounded identifiers, enumerations, counts, Booleans and approved structured metadata. Static developer-friendly event labels can be rendered from declared IDs; arbitrary prose and absolute URLs are outside the shared record. Raw debugger locators, terminal output and local app print have separate trust and privacy boundaries. Page by session, exact filter and revision or scan cursor. A retention-gap page gives the skipped sequence range and the valid records that follow. A mismatched cursor is stale. Size omission names the affected section; an indivisible row stops at the same cursor and calls for a narrower projection or supported byte budget.

### 5.4 Live DevTools and read-only MCP

Extend the existing Flutter DevTools extension. Keep the static carrier development-only and the UI build in its existing unpublished tool location. Use three views. Overview shows identity, available capabilities and capture health. Ownership shows modules, DI, scopes, controllers, retained routes, reactive activity and resources. Operations groups navigation, network, storage/cache, sync and error/log traces. Reuse a section detail panel and a single paginated event list. Provide loading, unavailable, stale, detached and reconnect status. Display safe owner references and outcome text. Use the parent DevTools authorized connection and the existing local direct view for the verified Web debugger path where the embedded tab is hidden. Verify the live entry point before making a target claim. Keep raw service locators out of UI and exports. [Existing DevTools extension](../../../packages/vf_devtools/README.md)

Keep `vf mcp serve` local STDIO with read-only schema-validated tools. A single authorized session remains the ordinary launch path. In explicit project-scoped discovery mode, expose a bounded `vf_sessions` list of verified authorized identities and require an exact session for later reads. Targeted snapshot sections and event/trace filters serve the same readers used by CLI and DevTools. Validate project and session at every read, enforce time/size/concurrency limits, and report excluded or unsupported coverage. Unknown tools and fields fail with bounded protocol errors. Project writes use the CLI. Runtime MCP carries no shell, evaluation, mutation, arbitrary filesystem or raw VM Service access. Official Dart/Flutter MCP continues to provide Dart and Flutter tooling. VF provides owner, event and framework state evidence. [Existing inspection tools](../../../packages/vf_mcp/lib/src/inspection_tools.dart)

### 5.5 Explicit authorization and Windows host storage

Generate explicitly assigned roles for all environments, including the starter defaults. The active role comes from validated project/runtime configuration. Carry its portable value and the actual build mode in the handshake. Treat the local descriptor as a locator and upper bound on grants. Verify its project, identity and role on the same authenticated live connection before publishing or accepting data. Authorization precedes even a request that returns an empty page. A client label, environment name, local path or editable descriptor never grants access. Invalid, unknown, mismatched or missing role evidence fails closed. Production-role MCP is always denied, including renamed environments. In development/staging debug, only a verified local authorized runtime with inspection enabled can be read. Production debug inspection defaults off. An explicit local CLI/DevTools opt-in can allow live inspection under the existing policy, with MCP and default development JSONL still off. The authenticated local debugger is a trust boundary. VF's client policy does not sandbox another process already holding equivalent debugger credentials. Profile and release artifacts omit VF inspection endpoints. Clean stop removes the live selector. A stale instance remains distinguishable from an active session.

Share one checked host storage boundary for descriptors, manifests, segments and temporary replacements. On POSIX verify private directory/file creation, ownership and modes. On Windows verify the actual user SID as owner, protected access controls limited to the owner and Windows SYSTEM, and handle checks against unsafe reparse points and unauthorized replacement of the capture subtree. Reject unsupported path aliases. Verify permissions on the object actually opened before exposing bytes, then on reopen, append, rotation and recovery. Reject filesystems or paths that cannot prove the required permissions. Keep the native mechanism behind the host seam. The cached binding does not establish the full ACL contract. Compare the smallest host-only native implementation before selecting a dependency. Return a typed capture limitation without reading or writing the unsafe path. Report interruption through the CLI when an unsafe capture path can no longer hold a manifest update, so the Flutter app can keep running. Preserve single-writer ownership and distinguish clean stop, recoverable interruption and permanently incomplete capture.

Run the Windows proof on a real runner using paths with spaces and non-ASCII names, a restricted current user and a second ordinary user, unsafe inherited ACLs and a reparse-point fixture. Prove the owner can capture, read, rotate and recover while the second user cannot read or replace the protected files. Inject process interruption around segment and manifest publication. Recovery must preserve valid prefixes, reverify identity and access, identify missing ranges and avoid reusing a stale runtime identity. Hot reload keeps a verified session. Restart may create a new instance/session, with separate manifests. Mark the Windows lane **BLOCKED** without that evidence. [Session reader](../../../packages/vf_cli/lib/src/inspection/session_reader.dart) · [Capture source](../../../packages/vf_cli/lib/src/inspection/jsonl_capture.dart)

The changed authorization envelope requires a negotiated role-aware protocol version. Reject legacy or unknown handshakes for VF 1.0 privileged reads. One shared rule derives grants from verified project/session identity, environment role, actual build mode, and explicit local reader policy. The named client is required and is not an authentication credential. A locally opted-in production-role debug session can support CLI and DevTools. MCP and automatic host capture are denied in every production-role configuration. All profile and release artifacts omit VF endpoints. Resolve this terminology in the decision record and generated guidance; debug credentials are outside VF's security boundary. Persist only validated capture eligibility and identity, binding the manifest, segment IDs and sequence bounds at publication. For retained logs, reverify those facts and opened files before exposing records even if the app is no longer live. Windows opens require the verified owner SID and protected ACL limited to that owner and Windows SYSTEM. The opened file and its protected parent chain must meet the reparse policy.

### 5.6 Composition-aware AI guidance and acceptance

Generate project-local `AGENTS.md`, selected skills, architecture and examples from the installed command schema, chosen template and actual capabilities. Include feature creation, automatic scoped DI and controllers, reactive UI, typed navigation, HTTP/storage, account reset, testing and inspection. Explain which guidance applies when a capability is absent. Show exact public setup, launch device and diagnostic session arguments. Describe VF MCP alongside official Dart/Flutter tools. Record actual failure and remedy fields so an agent can act on bounded evidence. Preserve developer-owned docs through the Section 4 generator plan.

| Proof | Acceptance |
| --- | --- |
| Redaction and authorization | Seed synthetic credentials, endpoints, private payload and unknown inspector fields. Inspect before retention and through console, JSONL, CLI, DevTools and MCP. Compare safe fields. In renamed production debug, verify default endpoint absence. With explicit local debug opt-in, verify role in the authorized handshake, deny MCP and leave automatic capture off. Test unknown and mismatched roles, empty event pages, two project sessions, missing scope and closed runtime. Check profile/release artifact and live endpoint absence on every target. |
| Ownership and diagnosis | Exercise a lazy registration, two route instances, held refresh, a retired account with active owners and blocked sync. Verify that diagnostic reads leave lazy bindings uninitialized, correlations match outcomes, closed instances lose live projections, and any possible retention finding is labeled and evidence-linked. |
| Budget and interruption | Use low provider limits, oversize/slow/failed sections, filtered event pages, rotation, disconnect, restart and two readers. Check bounded partial data, explicit gaps, cursor accuracy, no skipped matching records, clean startup and no residual provider work. Record enabled/disabled resource and latency measurements. |
| Six target and three host lanes | From standalone CLI, demonstrate live DevTools, CLI and local read-only MCP for the same authorized app session and match the same event and safe fields to host JSONL on Android, iOS, Web, macOS, Windows and Linux. Compare a bounded common slice when client limits differ. Verify target-specific runtime and host capture constraints separately, including real Windows ACLs. Preserve comprehensive primary-target and desktop smoke evidence under the approved matrix. |
| Independent AI workflow | From a clean generated app, have an independent agent use only project-local guidance, public commands and authorized runtime tools to create and modify a feature, run the app and tests, find an observed scoped failure or cleanup, and report a trace. Exercise full plus minimal/custom guidance. Compare steps and results against the actual command schema and runtime evidence. |

The retained MVP results apply to their documented session and platform lanes. Parallel Paseo checks supplied evidence on trust, DevTools and MCP targeting, Windows storage and release-lane dependencies. New numbers, role behavior, coverage, UI and Windows acceptance require the authorized implementation and actual evidence. [Six-target policy](vf-1.0-acceptance.md) · [Benchmarks](../../../benchmarks/README.md) · [Retained evidence](../../../STATUS.md)

## Section 6. Verification, Performance, Compatibility and Release Readiness

**Approved for final review.** Verify VF and the standalone CLI as products. Commerce proves that the parts work together under a realistic workload. Package suites, independent consumers and failure fixtures prove the individual contracts needed by other applications. Use the [package and public API audit](vf-1.0-verification-matrix.md), the [CLI command audit](cli-command-inventory.md#command-by-command-verification-audit), and the [GetX regression audit](vf-1.0-verification-matrix.md#getx-regression-evidence) to carry scope into the final review and implementation plan.

### 6.1 Retained baseline and evidence rules

D30 accepted 78 of 78 internal cases: 36 iOS simulator, 30 Playwright Web and 12 shared host. The closeout reused 65 existing records and added 13 replays. Its 131-case catalog left 53 Android and IDE cases deferred under D30. The earlier full-matrix run recorded 83 accepted and 48 open. Keep those verdicts separate. Android dev physical checks, unsigned iOS release artifacts, the Web release-browser run, and recorded IDE preflights or partial runs each retain their original scope. The MVP verified a working baseline for future regression comparisons. [MVP evidence](../../testing/mvp-verification.md#internal-closeout) · [Recorded status](../../../STATUS.md#mvp-task-log)

Keep a result per case, product revision, SDK, host, runner, target, environment and mode. Record the commit or an immutable source snapshot digest, lockfile identity, exact command, expected and observed behavior, output and exit, artifact and evidence path or hash, and final verdict. Redact logs and captures. Classify source inspection, synthetic tests, package tests, resolved dependency graphs, native builds, attached runtime and device/browser behavior separately. Mark unexecuted work as pending. Mark an unavailable required runner, runtime or tool **BLOCKED**. A passing build alone establishes build evidence. A passed focused assertion does not pass a broader lane.

### 6.2 Verify packages, consumers and community contracts

| Evidence level | Required assertions |
| --- | --- |
| Package and portable contract | Independently verify all 18 package rows. Exercise public convenience APIs and low-level contracts, initialization and disposal, valid and failing calls, configuration and capability boundaries, cancellation and negative privacy cases. Verify projected diagnostics with the behavior that emits them. |
| Independent consumer | Stage sources in disposable locations outside the workspace. Compile or activate against documented public entry points using normal dependency resolution. Verify direct, full, minimal and custom generated consumers, with and without each supported optional feature. Compare actual runtime and test/development closures and check the provider selected in the running consumer. |
| Replacement and community | Exercise an independent runtime plugin, router and additional capability replacement, plus independent templates and generators using public APIs. Use the replacement contract's applicable conformance cases. Verify local authoring first and then a pinned independent artifact with identical plans. Use the `local_auth` proof for external dependencies and documented target limitations. Test incompatible providers, unsupported targets, errors, resource ownership and exact exclusion. |
| Integrated applications | Use a small counter/state fixture and a developer playground for specific contracts, a deterministic chat fixture for burst updates and teardown, a desktop smoke consumer, and Commerce on the primary targets for end-to-end evidence. Exercise CLI creation, connected feature generation, running, testing, locating the session, inspecting it and building the artifact. An independent agent repeats a bounded public workflow only from generated guidance and actual CLI/MCP evidence. |

Reuse `vf_testing`'s isolated runtime, controlled completion, test clock, scope assertions and router suite. Extend reusable conformance for provider availability, public behavior, typed failures, cancellation, ownership and teardown. Give tests injectable fake transports, stores, clocks and diagnostic readers. Exercise parallel runtimes with independent registrations and session identities. A fake advances only under test control. Actual adapter and target claims also require real implementation evidence. Keep portable testing free of Flutter dependencies and expose Flutter integration fixtures at the appropriate boundary. [Testing package](../../../packages/vf_testing/README.md) · [Composition graph probe](../../../compatibility_tests/composition/verify_consumer_graphs.dart) · [Standalone staging](../../../compatibility_tests/standalone_cli/stage_local_sources.dart)

Keep pure conformance in `vf_testing`. Flutter-compatible adapters and helpers can be imported explicitly through `package:vf_flutter/testing.dart` without importing `flutter_test` there. Widget and integration harnesses that actually depend on Flutter test libraries live in consumer development fixtures. Verify that both the pure Dart test closure and application production closure remain clean.

For Commerce, install from a generated full app and keep test logic in the consumer. The deterministic local API has seeded account/catalog/cart/orders, monotonic revisions, stable idempotency receipts, and controlled loss or conflict points. An injected clock and a test-only authenticated transport fixture control expiry and fake responses. Runtime evidence still uses the actual HTTP, storage, routing and browser or native stack.

| Journey | Required consumer proof |
| --- | --- |
| Install, create, develop, test and build | Verify untouched starter first, then public connected recipe, environments/IDE/Makefile, unit/widget and integration tests, debug and release. Inspect real runtime. |
| Online guest and authenticated flows | Exercise browse/search/filter/sort/paging, login/registration, refresh, protected and nested routes, details, cart/favorites, simulated checkout and prior orders. Validate prices and fulfillment only against authoritative fixture responses. |
| Offline, termination and reconnect | Terminate the process, reopen public resources and authorized current-session private data, then recover cart, favorites, locale/theme and eligible queued work. Use deterministic duplicate, lost-response, conflict, expired-auth and account-switch scenarios. Checkout remains online. |
| Host and scope separation | Primary targets run the full table. Desktop smoke verifies each framework capability in the acceptance policy and its host boundaries using this consumer or a thin equivalent. Fixtures prove mandatory public APIs Commerce does not use. |

### 6.3 Platform, host and tooling acceptance

| Required app target | Evidence still required for VF 1.0 |
| --- | --- |
| Android | Comprehensive Commerce on the chosen physical device. Verify system Back, request cancellation, secure storage where supported, account reset, dev/staging/prod isolation, live diagnostic parity and profile/release artifact restrictions. Close deferred applicable Android and IDE cases using the agreed device workflow. |
| iOS | Comprehensive Commerce with recorded simulator/device and signing provenance. Verify gestures, secure storage and account cleanup on eligible targets, environments, diagnostic parity and release artifacts. Treat simulator runs, unsigned builds and signed-device behavior as separate claims. |
| Web | Comprehensive Commerce in Playwright, including typed direct links, Back/Forward/refresh, environment origin isolation, offline restart, private access and revalidation under Section 2, dev/staging inspection and exact profile/release artifact restrictions. |
| macOS | Installed-CLI generated desktop app or Commerce smoke. Exercise debug runtime and core contracts, shell/theme/locale, cleanup and real desktop release build. |
| Windows | The desktop smoke with real runtime and release artifacts. Verify secure live session discovery and owner-restricted JSONL on a real Windows runner. |
| Linux | The desktop smoke with real runtime and release artifacts. Verify native tooling, eligible persistence and permission-restricted capture on a real Linux runner. |

Across six targets, verify an actual authorized debug action against CLI inspection, discovered DevTools, independent local read-only MCP, and host JSONL using the full runtime identity and correlated event. Check capture interruption and gaps, canonical redaction, role-based authorization, lazy neutrality, production MCP denial and profile/release endpoint absence on each target. Test failure controls as well as success. Primary targets exercise the full Commerce user and developer journeys; the desktop fixture covers every desktop acceptance capability and explicitly reports unsupported native capabilities. Exercise generated VS Code, IntelliJ and Makefile entries where applicable, and verify actual dev/staging/prod app or origin separation with persisted markers. [Acceptance policy](vf-1.0-acceptance.md) · [Historical parity verifier](../../../integration_tests/mvp/verify_session_parity.dart)

Separately require installed CLI evidence on macOS, Windows and Linux. First activate with Dart alone in a fresh test-owned Pub cache and verify the Dart-only package graph. Then drive Flutter commands with the chosen SDK and selected targets. Include menus, noninteractive/machine stdout, early parse failures, paths with spaces and Unicode, process cancellation, generation, conflicts, preview/recovery, testing, build, live inspection, logs and MCP. Windows requires a real cross-user permission test for both reader and writer, unsafe path refusal, rotation and recovery after interruption. Attach the Windows evidence to both applicable acceptance dimensions without treating an app run as standalone host verification. Use fixed local Flutter 3.50.0 and Dart 3.14.0. Use approved independent runners for other hosts or future SDKs, and qualify the declared minimum and current stable claims separately. Mark any unavailable required lane **BLOCKED**.

Keep iOS simulator debug, exact profile/release artifact inspection, and live negative attachment to the actual mode artifact as separate evidence. The physical/signed path is `BLOCKED` while the destination or approved signing resource is missing. Extend the historical evidence pattern with a separate VF 1.0 case catalog and oracle. Verify explicitly negotiated role, identical canonical safe fields, gap pagination, empty and denied pages, reconnect, and artifact identity. Observe exact build endpoint omission before any compatibility claim.

### 6.4 GetX regressions and performance

The [GetX tracker](../../research/getx-issue-coverage.json) has 32 cases: 14 P0, 17 P1 and one P2. Keep the tracker and its upstream context. The verification matrix supplies owners, stable acceptance IDs and scenarios. Each case maps to implementation or verification tasks after independent review, then records an expected result, actual test execution, evidence and disposition. Each P0 passes. Each P1 passes or has an explicit documented release decision that preserves mandatory platform and security criteria. The P2 current-project maintenance case includes an editor-assisted and impact workflow, with automation subject to Section 4's safety proof. Historical successes such as the pinned-SDK scaffold and single-request cancellation retain their recorded scope. Run the applicable broader cases before treating them as VF 1.0 coverage.

Use the [benchmark suite specification](../../../benchmarks/README.md). Capture the existing MVP source and lockfile identity before product edits, then measure it where the behavior exists. Add candidate-only baselines for new capabilities and matched comparisons with GetX, Riverpod, Bloc and Provider only where APIs can deliver equivalent behavior. Run the same workload, hardware, SDK, build mode, renderer and dependencies per comparison. Report raw samples, warmup and repetitions, p50/p95, retained resource counts and measurement limits. Separate framework, network, database and rendering costs where practical. Compare debug diagnostics enabled and disabled separately from release timings and size. Establish numeric release thresholds after measured baselines. Comparative claims require equivalent workload evidence and explicit exclusions from comparisons.

### 6.5 Integration and release gates

Use the [ten delivery milestones](../../../ROADMAP.md#vf-10-delivery-milestones) with incremental contract, fixture, diagnostics and regression evidence. Integrate from canonical composition and owned runtime boundaries into connected CLI and typed routing, standalone engines, durable sync, independent authoring and full diagnostic/target verification. Qualify physical session fencing and Web private access before promising offline restart. Add feature-specific safe diagnostic outcomes with the capability. Keep baseline behavior and evidence in place where the new work can extend it.

After section approval, the final independent EGM review checks the six-section design, API and CLI audits, package graph and requirement/evidence mapping. Resolve blocking findings before producing the final Paseo implementation specification. Each task card includes an ID, objective, owning package and file allowlist/exclusions, prerequisites, public contract decisions, implementation requirements, acceptance and exact verification commands, expected evidence, relevant GetX cases and integration/review handoff. Parallelize ready work on distinct owners and use lead integration for shared contracts and manifests. Add diagnostics and focused regression execution in the relevant task. Release integration retains a separate platform, dependency and artifact verdict.

Before a stable release, pass required package, consumer, security, host, app and P0/P1 gates. Reconcile public entry points, documented behavior, API stability, reproducible measurements, version/SDK bounds, licenses/notices, package ordering, changes and candidate artifacts, IDE examples, AI guidance and the actual hosted distribution plan. Review SemVer, deprecation and a practical post-stable upgrade policy. Keep staged-source candidate evidence distinct from authorized hosted verification. Product implementation, release-candidate verdict, external setup and publication each require their applicable approval. No new product benchmark, target run or release verification occurred during drafting. [Release checklist](../../release/README.md)

## Risks and mitigations

| Risk | Early decision or proof |
| --- | --- |
| The platform cannot prove crash-safe private cleanup or browser restart. | Qualify small transactional, credential fencing and browser boot/unlock fixtures in milestone 2 before implementing a full offline app. Keep the affected support claim blocked until a provider passes. |
| CLI mutation could lose concurrent user edits. | Prove same-volume staging, no-clobber create and replacement/recovery on every host. Refuse unprovable operations with impact preview and an actionable path. |
| Portable modules introduce optional dependencies or policy drift. | Round-trip descriptors into compiled runtime, verify actual independent graph isolation, and run equivalent policy fixtures on each surface. |
| New diagnostics or persistence undermines resource limits. | Measure pinned baseline before edits. Keep budgets provisional until representative constrained and failure workloads have raw evidence. |
| Release runner is missing. | Record a blocked lane, continue independent work, and qualify live target/host/mode separately. |

*Drafted with EGM*
