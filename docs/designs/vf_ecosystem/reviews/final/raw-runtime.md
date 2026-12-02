# EGM Design Critic Goldfish Review — VF 1.0 Formal Design (Core DI, Async Lifecycle, Account Transitions, and Resource Ownership)

- **Persona:** `egm-design` (Design Critic Goldfish)
- **Mode:** `REVIEW`
- **Target Standard:** feature-spec-standard.md (local evidence `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/feature-spec-standard.md`)
- **Primary Document:** [design_draft.md](../../design_draft.md) (Sections 1–6)
- **Supplied Files Read Status:** All 20 supplied design, governance, research, and MVP evidence documents plus all source and test files under `packages/vf_core/lib`, `packages/vf_core/test`, `packages/vf_contracts/lib`, `packages/vf_flutter/lib`, and `packages/vf_state/lib` (and corroborating source/test files in `vf_storage`, `vf_router`, `vf_http`, `v_cli_flutter`, `rfcs/0001`, `rfcs/0005`, `vf_flutter/test`, and `vf_state/test`) were read in full. Zero supplied files were unread.

---

## Standard Compliance Audit (`feature-spec-standard.md`)

| Standard Rubric | Status | Assessment & Gap Summary |
| --- | --- | --- |
| **Problem Statement** | Pass | Clearly framed in [design_draft.md](../../design_draft.md#L13-L16) (full/custom composition drift, missing session authority, replaceable engine seams). |
| **Goals & Non-Goals** | Pass | Explicit goals and deferred boundaries in [design_draft.md](../../design_draft.md#L17-L26) and [ROADMAP.md](../../../../../ROADMAP.md#L38-L60). |
| **Proposed Architecture** | **Fail (Blockers)** | Contains unresolved architectural contradictions between the proposed 1.0 contracts and actual `vf_core`/`vf_state`/`vf_flutter`/`vf_storage` invariants (CRIT-01 through CRIT-08). |
| **The Alternatives Rule** | **Fail (Gaps)** | Strong in §§1.9 and 2.5 (GetIt, Drift/SQLite/IndexedDB, Mason/Mustache, `connectivity_plus`), and partially satisfied for `find`/`findAsync` (§1.3). **Fails** for (a) multi-owner crash-takeover vs. live competing-tab lease arbitration (CRIT-04), (b) sync-throw async-disposer rollback in `find<T>()` (CRIT-03), and (c) Web offline local-unlock vs. `HttpOnly` cookie offline-logout semantics (CRIT-06). |
| **Risks & Limits** | **Fail (Blockers)** | Omits concrete mitigations for sequential unbounded `VfScope.close()` stalling B1 teardown (CRIT-02), ancestor-cancellation non-propagation leaking retired writes/requests (CRIT-01), out-of-transaction native Keychain/Keystore late repopulation & `readAll()` secret ingestion (CRIT-05), first-frame UI/focus/semantics leakage on custom hosts (CRIT-07), and cross-origin redirect credential leakage (CRIT-13). |

---

## Findings

### CRIT-01 — Ancestor logical cancellation does not propagate to child scopes, `VfController`, `VfDioHttpClient`, or in-flight `VfScope.resolve` waiters
- **Severity:** `Blocker`
- **Category:** `Implementation blocker` *(existing source defect + architectural contradiction)*
- **Affected Scope / Locator:**
  - [vf_scope.dart](../../../../../packages/vf_core/lib/src/vf_scope.dart#L38-L39) (`VfScope.isOpen`), [vf_scope.dart](../../../../../packages/vf_core/lib/src/vf_scope.dart#L166-L171) (`VfScope.close`), [vf_scope.dart](../../../../../packages/vf_core/lib/src/vf_scope.dart#L199-L208) (`_cancelWork`)
  - [vf_controller.dart](../../../../../packages/vf_state/lib/src/vf_controller.dart#L126-L129) (`VfController.isActive`), [vf_controller.dart](../../../../../packages/vf_state/lib/src/vf_controller.dart#L225-L236) (`watch`), [vf_controller.dart](../../../../../packages/vf_state/lib/src/vf_controller.dart#L319-L323) (`runGuarded`)
  - [vf_async_write_guard.dart](../../../../../packages/vf_state/lib/src/vf_async_write_guard.dart#L44-L48) (`VfAsyncWriteGuard.runLatest`)
  - [dio_http_client.dart](../../../../../packages/vf_http/lib/src/dio_http_client.dart#L135-L145), [dio_http_client.dart](../../../../../packages/vf_http/lib/src/dio_http_client.dart#L271-L309) (`_handleResponse`)
  - [scope_inspection.dart](../../../../../packages/vf_flutter/lib/src/diagnostics/scope_inspection.dart#L133-L136) (`_pruneOwners`)
  - [route_instance.dart](../../../../../packages/vf_router/lib/src/route_instance.dart#L54-L60) (`RouteInstance.remove`)
  - [design_draft.md](../../design_draft.md#L135-L137), [design_draft.md](../../design_draft.md#L154-L158), [design_draft.md](../../design_draft.md#L413)
- **Affected Packages:** `vf_core`, `vf_state`, `vf_http`, `vf_flutter`, `vf_router`
- **Finding & Consequence (Counterexample):**
  `design_draft.md` §1.4–1.5 and §3.2 assume logical cancellation of an owning scope (e.g., parent route removal during exit animation via `binding.scope.cancellation.cancel()`, or B1 session retirement stopping admission before cleanup) immediately fences and cancels all descendant work. In actual source:
  1. `VfScope.cancellation` is a standalone `VfCancellationSignal` that is only cascaded to `_children` and `_cancelWork()` inside `VfScope.close()`, **not** when `parent.cancellation.cancel()` is invoked directly. Consequently, calling `parent.cancellation.cancel()` sets `child.isOpen == false` (via recursive `parent?.isOpen`), while leaving `child.cancellation.isCancelled == false` and leaving in-flight `child.resolve(...)` waiters and `VfResolution` attempts uncancelled until `close()` eventually runs.
  2. `VfController.isActive` checks `!(_scope?.cancellation.isCancelled ?? false)` instead of `(_scope?.isOpen ?? true)`. `VfController.runGuarded()`, `VfAsyncWriteGuard.runLatest()`, and `VfOfficialModuleSet._stateModule` ([official_module_set.dart](../../../../../packages/v_cli_flutter/lib/src/official_module_set.dart#L110-L112)) only subscribe to `scope.cancellation`.
  3. `VfDioHttpClient` only listens to `_scope.cancellation` for in-flight requests, and `_handleResponse` checks only `binding.isSettled`, not `_scope.isOpen`.
  - **Concrete failure:** Parent route or session scope calls `parent.cancellation.cancel()` while awaiting exit animation or durable retirement. A child-scope `VfController` still reports `isActive == true`, continues running `watch()` effects, admits new `writeIfActive`/`runGuarded`/`runLatest` mutations, and an in-flight `VfDioHttpClient` request on the child scope delivers its response into the retired generation. Directly breaks B1, `GX-SESSION-01`, `GX-STATE-04`, and `GX-HTTP-01`.
- **Smallest Resolution:**
  1. Add a first-class synchronous `VfScope.cancel()` (or hook `VfScope`'s internal cancellation) that recursively cancels every descendant's `cancellation` signal and runs `_cancelWork()` across the entire subtree synchronously, without starting disposal yet. Stop exposing an unhooked mutable `cancellation.cancel()` path that bypasses subtree propagation (expose a read-only cancellation view on `VfScope` or attach parent-to-child propagation inside `VfScope._`).
  2. Change `VfController.isActive` to check `_scope?.isOpen ?? true`, and check `_scope?.isOpen ?? true` at `VfDioHttpClient._handleResponse` / `_handleError` before delivery.
  3. Fix `VfScopeInspection._pruneOwners()` to check `owner.target?.isOpen != true`.
- **Acceptance Condition:**
  Controlled test in `vf_core`, `vf_state`, and `vf_http`: open `session -> parentRoute -> childRoute` with an in-flight `childRoute.resolve(...)`, a live `VfController` (with active `watch`, `runGuarded`, `VfAsyncWriteGuard`), and an in-flight `VfDioHttpClient` request; cancel `session` (without calling `close()` yet). Assert synchronously that `childRoute.isOpen == false`, `childRoute.cancellation.isCancelled == true`, `controller.isActive == false`, the resolve waiter fails with `cancelled`, the HTTP `CancelToken` is cancelled, and completing the underlying Dio/task future produces zero `onValue`, `watch`, or state-write invocations.

---

### CRIT-02 — Sequential unbounded `VfScope.close()` deadlocks B1 bounded teardown and leaves remaining account cleanup unstarted
- **Severity:** `Blocker`
- **Category:** `Implementation blocker` *(architectural contradiction)*
- **Affected Scope / Locator:**
  - [vf_scope.dart](../../../../../packages/vf_core/lib/src/vf_scope.dart#L216-L256) (`_finishClose`)
  - [owned_resource.dart](../../../../../packages/vf_core/lib/src/owned_resource.dart#L82-L100) (`_disposeResources`)
  - [design_draft.md](../../design_draft.md#L137), [design_draft.md](../../design_draft.md#L158), [design_draft.md](../../design_draft.md#L238), [design_draft.md](../../design_draft.md#L248), [design_draft.md](../../design_draft.md#L253)
- **Affected Packages:** `vf_core`, `vf_contracts`
- **Finding & Consequence (Counterexample):**
  `design_draft.md` §1.5 and §2.1 mandate bounded teardown (`cleanupDeadline`, candidate 10s), no indefinite waiting on arbitrary network/socket work, and transitioning to a recoverable `cleanup-pending` state if a participant stalls or fails. Section 1.4 (`line 137`) also states cleanup *"returns bounded typed causes"*.
  In actual `vf_core`:
  1. `VfScope._finishClose()` awaits children **strictly sequentially** (`for (final child in _children.toList().reversed) { ... await child._closing!.future; }`) and `_disposeResources()` awaits each owned resource **strictly sequentially** (`while (remaining.isNotEmpty) { ... await resource._dispose(); }`) with **zero deadline support**.
  2. **Counterexample:** Session scope `A` owns child `socketScope` (whose disposer awaits a stalled socket/network close that never resolves) and child `accountDataScope` (plus parent-level credential/cache disposers). Even if the session authority wraps `sessionScope.close()` in `Future.timeout(cleanupDeadline)`, `VfScope._finishClose()` remains blocked forever on `socketScope._closing!.future` — `accountDataScope` and all remaining session resources **never even start disposing**, `_closed` never becomes `true`, and `sessionScope` remains attached to `root._children` forever!
  3. `failures` in `_finishClose()` (`vf_scope.dart:217, 236`) accumulates every child/resource error with no cap, violating the *"bounded typed causes"* contract in §1.4 and risking oversized diagnostic payloads.
- **Smallest Resolution:**
  1. Add an optional `Duration? deadline` (and injected clock/timer seam for deterministic testing) to `VfScope.close()` / session participant teardown, OR define explicit bounded-close semantics where independent children/participants in the same topological wave are dispatched concurrently (or timed per-wave/per-disposer) so one hung disposer is marked `cleanup_timed_out` while all non-dependent sibling scopes and remaining resources still execute their disposers.
  2. Cap `failures` in `cleanup_failed` context (e.g., max 16 causes + `omittedFailureCount`), preserving deterministic count and bounded payload size.
- **Acceptance Condition:**
  Controlled test in `vf_core`: attach two sibling child scopes under a session scope — Child 1's disposer returns a never-completing `Completer<void>().future`, Child 2 and the session scope own credential/cache disposers. Close with a deterministic deadline (no real sleeps). Assert: (a) close settles with a typed timeout/cleanup-pending failure, (b) Child 2 and session-level non-dependent disposers **did run**, (c) when Child 1's disposer later completes or throws, it is recorded as a late outcome with no unhandled async error, and (d) 100 failing disposers produce a bounded `failures` list plus `omittedFailureCount`.

---

### CRIT-03 — Section 1.3 sync `find<T>()` / `findAsync<T>()` split contradicts async-disposer rollback, `VfResolution` context tracking, and startup-time detection of async dependencies
- **Severity:** `Blocker`
- **Category:** `Required contract clarification` *(architectural contradiction + Alternatives Rule gap)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L85-L101), [public-api.md](../../public-api.md#L8), [public-api.md](../../public-api.md#L25-L26)
  - [registration.dart](../../../../../packages/vf_core/lib/src/registration.dart#L3-L55), [vf_scope.dart](../../../../../packages/vf_core/lib/src/vf_scope.dart#L57-L60), [resolution_attempt.dart](../../../../../packages/vf_core/lib/src/resolution_attempt.dart#L34-L51), [resolution_attempt.dart](../../../../../packages/vf_core/lib/src/resolution_attempt.dart#L302-L323)
  - [async_ownership_test.dart](../../../../../packages/vf_core/test/async_ownership_test.dart#L497-L530)
- **Affected Packages:** `vf_core`, `vf_contracts`, `vf_flutter`
- **Finding & Consequence (Counterexamples):**
  Section 1.3 introduces `bind.value`, `bind.lazy`, `bind.lazyAsync`, synchronous `find<T>()`, and asynchronous `findAsync<T>()` while claiming *"Keep key visibility, cycle detection, resource handoff and the selected binding in core for both APIs"*. Three unresolved contradictions emerge against `vf_core`:
  1. **Counterexample A (Sync-throw rollback of async disposers):** In `vf_core`, `VfResourceDisposer<T>` returns `FutureOr<void>` ([resource_disposer.dart](../../../../../packages/vf_contracts/lib/src/resource_disposer.dart#L3)), and `VfResolution._creationFailure` awaits `_rollback()` before propagating failure ([resolution_attempt.dart](../../../../../packages/vf_core/lib/src/resolution_attempt.dart#L306), verified by [async_ownership_test.dart](../../../../../packages/vf_core/test/async_ownership_test.dart#L497-L530)). If a sync `bind.lazy<A>` acquires a resource with an async disposer via `ctx.own(...)` (or resolves a sync factory with an async disposer) and then throws synchronously, synchronous `find<A>()` **cannot await** the async rollback before throwing — leaving an unawaited background disposal racing with an immediate retry or `scope.close()`.
  2. **Counterexample B (Initializer parameter type `(scope) => ...`):** The design example ([design_draft.md](../../design_draft.md#L87-L88)) passes `(scope) => ProductFormatter(scope.find<AppClock>())`. If this parameter is `VfScope` rather than a dedicated `VfSyncResolution` attempt handle, `vf_core` loses dependency edge tracking (`_OwnedResource._dependencies`), disposal ordering (dependents before dependencies), cycle detection (`_checkCycle`), module-private visibility (`_moduleId`), and attempt-scoped rollback.
  3. **Counterexample C (Unsupported assumption on startup-time detection):** `design_draft.md:100` states: *"An async dependency in a sync initializer produces a typed configuration failure."* Because `bind.lazy` is an unexecuted Dart closure and §1.3 requires *"zero lazy activation"* at setup/inspection, VF **cannot** detect an async dependency referenced inside a lazy sync closure at configuration time — it can only fail at first resolution time with `async_resolution_required`.
- **Smallest Resolution:**
  1. Specify distinct typed resolution contexts: `VfSyncResolution` (exposing `find<T>()`, sync `own<T>()` with sync disposer or explicit policy) for `bind.lazy`, and `VfResolution` (exposing `find<T>()` and `findAsync<T>()`) for `bind.lazyAsync`.
  2. Explicitly specify rollback semantics when a sync initializer throws after acquiring an async-disposable resource: either (a) restrict sync-acquired rollback disposers or (b) attach the unawaited rollback future to the scope's pending-cleanup set so `scope.close()` MUST await it (as `VfScope._finishClose` already shares `_OwnedResource._cleanup` when resources remain tracked until disposed), and document that sync `find<T>()` throws immediately while `scope.close()` awaits pending rollback. Weigh both options per the Alternatives Rule.
  3. Clarify `design_draft.md:100` that resolving a `lazyAsync` key inside a `lazy` sync initializer fails at **resolution time** with `async_resolution_required` (not startup configuration time), unless statically declared via capability/dependency metadata.
- **Acceptance Condition:**
  Contract update in §1.3 + `vf_core` tests verifying: (1) sync cycle `A -> B -> A` throws `resolution_cycle` with path; (2) sync `A` resolving sync `B` records disposal order `A` before `B`; (3) sync `A` resolving `lazyAsync B` throws `async_resolution_required` without starting `B`; (4) sync `A` acquiring an async-disposable resource then throwing rolls back cleanly and `scope.close()` does not finish before that rollback completes; (5) sync `find<A>()` and `findAsync<A>()` share the exact same singleton instance.

---

### CRIT-04 — B1 multi-owner writable lease lacks crash-takeover vs. live-competing-owner disambiguation
- **Severity:** `Blocker`
- **Category:** `Required contract clarification` *(architectural contradiction + Alternatives Rule gap)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L141), [design_draft.md](../../design_draft.md#L154-L156), [design_draft.md](../../design_draft.md#L193), [design_draft.md](../../design_draft.md#L251), [design_draft.md](../../design_draft.md#L277), [design_draft.md](../../design_draft.md#L345)
- **Affected Packages:** `vf_contracts`, `vf_core`, `vf_storage`
- **Finding & Consequence (Counterexample):**
  Section 1.5 (`line 141`) states: *"The proposed baseline rejects a competing writable session with an actionable outcome."* Section 2.1 (`line 251`) adds: *"Use one durable writer fence per app/environment store. Transactional writes check both generation and writer token at commit... A replacement writer after a crash or lease loss uses a fresh token. A competing runtime or tab that cannot prove ownership stays out of private work."*
  - **Architectural contradiction:** The specification defines **no liveness/lock primitive** to distinguish a **crashed previous process/tab** (which left its writer token persisted in the control record and MUST be replaced on restart) from a **still-live competing process or browser tab** (which MUST cause the newcomer to be rejected).
  - **Counterexamples:**
    1. If startup always mints a new writer token via CAS, Tab 2 silently fences Tab 1 instead of being rejected — violating *"rejects a competing writable session"*.
    2. If startup refuses to overwrite an existing persisted writer token, any OS kill or browser crash leaves a stale token that **permanently bricks** future restarts.
    3. If startup relies on a wall-clock lease TTL without OS/Web Locks, a backgrounded/frozen browser tab (`design_draft.md:277, 345`) fails to renew its lease, loses ownership silently, or races during takeover; furthermore, wall-clock skew breaks TTL safety.
  - No alternatives (e.g., browser Web Locks API `navigator.locks` + native advisory OS file lock / SQLite exclusive lock vs. heartbeat lease with takeover policy vs. single-tab leader election) are evaluated as required by the Alternatives Rule.
- **Smallest Resolution:**
  Specify the exact per-platform liveness/arbitration mechanism alongside the durable monotonic fencing token:
  - **Web:** Use the browser Web Locks API (`navigator.locks.request(lockName, {ifAvailable: true})`) for live-tab mutual exclusion (auto-released by the browser on tab crash/close without wall-clock TTL), paired with a monotonic `writerEpoch` in the IndexedDB control record checked inside every read-write transaction (so even a frozen/resumed tab whose lock dropped cannot commit stale writes). Define explicit fallback behavior if Web Locks is unavailable.
  - **Native (Android/iOS/Desktop):** Use an OS-released advisory lock (e.g., lock file / SQLite single-writer lock held for the lifetime of the store handle) to detect live competing processes, paired with a monotonic `writerEpoch` in the SQLite control record bumped atomically whenever a new owner acquires the OS lock (automatically recovering after process crash).
  - **Same-process multi-runtime:** Use an isolate-local registry keyed by canonical store identity to reject a second writable runtime targeting the same `(appId, environment)` store.
  - Document the rejected alternatives (pure TTL leases, unconditional takeover) in §2.5.
- **Acceptance Condition:**
  Multi-owner conformance tests: (1) Two live tabs in Playwright (and two runtimes targeting the same store path on native) — second claimant receives typed `session_owner_conflict` and performs zero writes; (2) kill Tab 1 / close process abruptly without graceful `close()` — Tab 2 / restarted process acquires ownership immediately with `writerEpoch + 1` and resumes any `cleanup-pending` record; (3) suspended/stale Tab 1 attempts a transaction with old `writerEpoch` — backing store atomically rejects it.

---

### CRIT-05 — Out-of-transaction native credential adapters allow late post-clear repopulation, lack async drain, and ingest all secrets via `readAll()`
- **Severity:** `Blocker`
- **Category:** `Implementation blocker` *(security & cross-account failure)*
- **Affected Scope / Locator:**
  - [native_secure_storage_adapter.dart](../../../../../packages/vf_storage/lib/src/native_secure_storage_adapter.dart#L108-L149), [native_secure_storage_adapter.dart](../../../../../packages/vf_storage/lib/src/native_secure_storage_adapter.dart#L176-L182), [native_secure_storage_adapter.dart](../../../../../packages/vf_storage/lib/src/native_secure_storage_adapter.dart#L238-L259)
  - [flutter_secure_storage_backend.dart](../../../../../packages/vf_storage/lib/src/flutter_secure_storage_backend.dart#L43-L46)
  - [preferences_adapter.dart](../../../../../packages/vf_storage/lib/src/preferences_adapter.dart#L87-L109), [preferences_adapter.dart](../../../../../packages/vf_storage/lib/src/preferences_adapter.dart#L152-L158)
  - [vf_storage.dart](../../../../../packages/vf_contracts/lib/src/vf_storage.dart#L3-L7)
  - [design_draft.md](../../design_draft.md#L38), [design_draft.md](../../design_draft.md#L156), [design_draft.md](../../design_draft.md#L251), [design_draft.md](../../design_draft.md#L280)
  - [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L18), [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L34)
- **Affected Packages:** `vf_contracts`, `vf_storage`, `vf_core`
- **Finding & Consequence (Counterexamples):**
  1. **Late write repopulation after `clear()`:** `VfNativeSecureStorageAdapter.close()` (`line 176`) and `VfPreferencesAdapter.close()` (`line 152`) are synchronous (`void close()`) and track zero in-flight platform-channel writes. `_runBackend()` (`line 244-257`) only checks `_requireReady()` *after* `await action()`. If a token refresh submits `_backend.write(genA_key, tokenA)` just before `switchTo(B)` starts, `close()` flips `_closed = true`, `clear()` deletes `genA_key`, and then the in-flight platform-channel write lands in Keychain/Keystore **after** `clear()` finished — leaving Account A's credential physically persisted on disk in violation of B1 (`design_draft.md:156, 251`).
  2. **Cross-namespace secret exposure during `clear()`/`keys()`:** `VfFlutterSecureStorageBackend.readKeys()` (`line 43-46`) calls `nativeClient.readAll()`, which decrypts and pulls **every secret value from every environment/namespace/session** into Dart heap memory solely to extract key names. While `vf-1.0-verification-matrix.md:34` flags this as an audit note, `design_draft.md` §§1.5 and 2.2 do not specify the required contract fix.
  3. **Missing portable contract surface:** `VfStorage` (`vf_storage.dart:3-7`) exposes only `read`, `write`, `remove` — it has no fenced/transactional port, no `clear`, and no `drainAndClose` contract for session participants.
- **Smallest Resolution:**
  1. Introduce a dedicated `VfCredentialStore` / `VfFencedStorage` port in `vf_contracts` (distinct from generic `VfStorage`) with: (a) serialized per-namespace write/delete queue and `Future<void> drainAndPurge(String generation)` so `purge` is guaranteed ordered strictly *after* all already-submitted local writes settle (bounded by `cleanupDeadline`), and (b) key tracking in the durable transactional store (key names only, never values!) so `purge(generation)` deletes exact known keys via `delete(key)` without ever calling `readAll()`.
  2. Record the retired `generation` and its tracked credential key names in the durable `cleanup-pending` control record *before* writing credentials, so a crash mid-write still deletes every possible key on restart.
- **Acceptance Condition:**
  Test with a controlled async `VfSecureStorageBackend` fake: hold a credential `write(genA, 'access_token', 'secretA')` in flight, trigger `switchTo(B)`, release the held write during teardown, then assert (a) `purge(genA)` does not complete until the held write settles and deletes it, (b) zero keys for `genA` exist physically in the backend afterward, (c) `readAll()` is called **0 times** across `write`, `keys`, `containsKey`, and `purge`, and (d) simulating crash mid-write followed by restart still deletes `'access_token'` for `genA` before publishing `B`.

---

### CRIT-06 — Web private offline restart, local-unlock threat model, and offline `signOut` with `HttpOnly` cookies lack a viable specified security boundary
- **Severity:** `Blocker`
- **Category:** `Required contract clarification` *(security & cross-account failure + unsupported assumption)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L164), [design_draft.md](../../design_draft.md#L274-L280)
  - [concepts_brief.md](../../concepts_brief.md#L140), [concepts_brief.md](../../concepts_brief.md#L146)
  - [vf-1.0-acceptance.md](../../vf-1.0-acceptance.md#L7), [vf-1.0-acceptance.md](../../vf-1.0-acceptance.md#L10)
- **Affected Packages:** `vf_core`, `vf_storage`, `vf_http`, `vf_flutter`
- **Finding & Consequence (Counterexamples):**
  `concepts_brief.md:140` requires offline restart restoring *"the local session, cart, favorites, preferences, language, theme, and pending mutations after full process termination"* in VF Commerce on Web. Meanwhile `design_draft.md:277-278` prohibits inferring local identity from an IndexedDB row or origin access alone, forbids credentials in Web preferences or ordinary IndexedDB, and proposes evaluating `HttpOnly` cookies and user-unlocked encryption — leaving the entire mechanism undefined.
  - **Counterexample A (Cross-account `HttpOnly` cookie replay after offline `signOut()`):** User A signs in using a backend-managed `HttpOnly` cookie. Network drops. User A calls `VF.session.signOut()`, purging local IndexedDB for `genA`. Because JS/Dart **cannot delete `HttpOnly` cookies offline**, the browser still holds User A's cookie! When the device reconnects (or User B navigates to an endpoint with `withCredentials: true`), the browser automatically attaches User A's `HttpOnly` cookie to the request — causing silent cross-account data read or mutation!
  - **Counterexample B (Zero-interaction offline restore vs. local unlock):** After full browser termination while offline, an `HttpOnly` cookie is unreadable by Dart and cannot unlock local encrypted IndexedDB. Therefore, private Web offline restart *requires* either (a) an interactive local unlock step (passphrase/PIN deriving an ephemeral WebCrypto key, or WebAuthn PRF where supported), or (b) deferring private offline restore on Web to online reauthentication. Pretending both zero-friction restore and Keychain-grade credential protection exist on Web is an unsupported assumption.
- **Smallest Resolution:**
  1. Explicitly define the Web offline security contract in §2.2 before implementation:
     - **Offline `signOut` / `switchTo` cookie fence:** Persist a durable `serverLogoutPending` marker in the app/environment control record whenever `signOut`/`switchTo` completes offline on Web; while set, block all credentialed/replay requests (and force an unauthenticated/explicit logout handshake or explicit account-identity header mismatch check on reconnect) until the server confirms cookie revocation.
     - **Web private offline unlock decision:** Specify the concrete baseline candidate (explicit user local-unlock passphrase -> WebCrypto PBKDF2/AES-GCM over IndexedDB private records, with documented same-origin XSS threat boundary while unlocked in memory) and explicitly state the fallback product policy (public/guest offline only; private data requires online reauthentication) if the prototype fails or the owner rejects passphrase UX.
- **Acceptance Condition:**
  Playwright Web test against deterministic backend: (1) Sign in as A (with `HttpOnly` cookie), go offline, call `signOut()`, verify local private IndexedDB is empty; reconnect and assert `serverLogoutPending` prevents any replay or private request carrying A's stale cookie until server logout succeeds; (2) offline full-browser-restart test proves private data is unreadable without the declared local-unlock boundary (or explicitly gates behind online reauth per approved fallback).

---

### CRIT-07 — First-frame private UI concealment has no owning Flutter boundary across root overlays/focus/semantics, and `VfGoRouterAdapter._didCommit` short-circuits when `_parent` is fenced
- **Severity:** `Blocker`
- **Category:** `Required contract clarification` *(architectural contradiction + existing source defect)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L111-L116), [design_draft.md](../../design_draft.md#L417), [design_draft.md](../../design_draft.md#L488), [design_draft.md](../../design_draft.md#L507)
  - [vf_app.dart](../../../../../packages/vf_flutter/lib/src/vf_app.dart#L114-L145), [vf_scope_binding.dart](../../../../../packages/vf_flutter/lib/src/vf_scope_binding.dart#L4-L113)
  - [go_router_adapter.dart](../../../../../packages/vf_router/lib/src/go_router_adapter.dart#L185-L197) (`_didCommit`), [route_instance.dart](../../../../../packages/vf_router/lib/src/route_instance.dart#L42-L71)
  - [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L14) (`QA-FLUTTER`)
- **Affected Packages:** `vf_flutter`, `vf_router`, `vf_core`
- **Finding & Consequence (Counterexamples):**
  `design_draft.md:417` requires: *"Account retirement closes visibility when local admission closes, before persistent cleanup or animation completion. A host replaces or covers retired private routes and overlays with an app-owned neutral surface for the first ensuing frame. It also removes old hit targets and semantics."*
  1. **Counterexample A (Custom host without `VfApp`):** The canonical custom example in `design_draft.md:106-116` mounts `VfScopeBinding(scope: started.runtime.root, child: MaterialApp.router(routerConfig: mount.routerConfig))`. Neither `VfScopeBinding` nor `VfApp` subscribes to session retirement or renders a privacy shield! Moreover, root-Navigator dialogs/sheets (`design_draft.md:488`) and `ScaffoldMessenger` snackbars paint in Flutter's root `Overlay` *above* individual page builders, and outgoing `CupertinoPageRoute` / `MaterialPageRoute` transitions continue painting private pixels until `visualRoute.completed`.
  2. **Counterexample B (Focus/Semantics/Async-stream leak):** If a privacy host reacts to an async `Stream` instead of a synchronous `ValueListenable`, the first frame after synchronous `switchTo()`/`signOut()` paints retired private UI. If it merely stacks a covering widget without `ExcludeSemantics` + `AbsorbPointer` + `FocusManager.instance.primaryFocus?.unfocus()`, screen readers and keyboard shortcuts still interact with retired private widgets underneath.
  3. **Counterexample C (`VfGoRouterAdapter._didCommit` short-circuit):** In [go_router_adapter.dart](../../../../../packages/vf_router/lib/src/go_router_adapter.dart#L186), `_didCommit()` starts with `if (!_parent.isOpen) return;`. If `_parent` is a session scope that gets fenced/cancelled on retirement, GoRouter's subsequent navigation reset to the public entry route is **silently ignored** by `_didCommit()`, so `RouteLifecycleObserver` never reconciles or retires the old `RouteInstance`s!
- **Smallest Resolution:**
  1. Define a single mandatory Flutter boundary widget (e.g., `VfSessionHost` / integrated into `VfApp` and `VfFlutterRouterMount.builder`) subscribed to a **synchronous** `ValueListenable<VfSessionVisualState>` on the session authority. On local retirement, synchronously flip to the neutral surface (unfocusing primary focus, wrapping any still-detaching underlying tree in `Offstage`/`Visibility(visible: false, maintainState: false)` or `ExcludeSemantics` + `IgnorePointer` + opaque neutral surface above root `Overlay` and `ScaffoldMessenger`) so the very next `pump()` frame paints zero private widgets, hit targets, or semantics.
  2. Specify that the router lives under the **app root** (not a retired session scope) OR that session-owned route reconciliation runs on session retirement without being blocked by `if (!_parent.isOpen) return;` in `_didCommit()`.
- **Acceptance Condition:**
  Widget test (`QA-FLUTTER` + `GX-SESSION-01`): mount a private route with a focused `TextField`, an open root-Navigator modal dialog, an active snackbar, and an ongoing exit transition animation. Trigger `switchTo(B)` with cleanup held on a `Completer`. Call a single `tester.pump()` (first ensuing frame, *before* cleanup or animation finishes). Assert: (a) zero private text widgets are hit-testable (`tester.hitTest` fails / hits neutral surface), (b) semantics tree contains zero private labels, (c) `FocusManager.instance.primaryFocus` is unfocused, and (d) modal dialog and snackbar are concealed and cannot receive taps.

---

### CRIT-08 — Platform target string casing mismatch (`'iOS'`/`'macOS'` vs `'ios'`/`'macos'`) breaks `requiresCapabilities` on Apple targets, and desktop storage eligibility is unmodeled
- **Severity:** `Blocker`
- **Category:** `Implementation blocker` *(active source defect + contract gap)*
- **Affected Scope / Locator:**
  - [flutter_bootstrap.dart](../../../../../packages/vf_flutter/lib/src/flutter_bootstrap.dart#L112) (`target: kIsWeb ? 'web' : defaultTargetPlatform.name`)
  - [capability.dart](../../../../../packages/vf_contracts/lib/src/capability.dart#L8) (`targets.contains(target)`)
  - [module_order.dart](../../../../../packages/vf_core/lib/src/module_order.dart#L127-L135)
  - [preferences_adapter.dart](../../../../../packages/vf_storage/lib/src/preferences_adapter.dart#L37-L40) (`targets: {'android', 'ios', 'web'}`)
  - [native_secure_storage_adapter.dart](../../../../../packages/vf_storage/lib/src/native_secure_storage_adapter.dart#L43-L46), [native_secure_storage_adapter.dart](../../../../../packages/vf_storage/lib/src/native_secure_storage_adapter.dart#L62-L65)
  - [flutter_secure_storage_backend.dart](../../../../../packages/vf_storage/lib/src/flutter_secure_storage_backend.dart#L24-L28) (`MacOsOptions`)
  - [vf-1.0-acceptance.md](../../vf-1.0-acceptance.md#L8), [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L34)
- **Affected Packages:** `vf_contracts`, `vf_core`, `vf_flutter`, `vf_storage`
- **Finding & Consequence (Counterexample):**
  1. `VfFlutterBootstrap.start` passes `defaultTargetPlatform.name` (`'iOS'`, `'macOS'`), while `VfPreferencesAdapter` and `VfNativeSecureStorageAdapter` declare lowercase `'ios'`. `VfCapability.supports(target)` does exact case-sensitive `Set.contains(target)`. The moment any 1.0 module (such as `VfSessionModule` or an app feature module) declares `requiresCapabilities: {'storage.preferences'}` or `{'storage.native_secure'}`, **startup fails on iOS with `capability_unsupported`**. (MVP missed this only because `official_module_set.dart` declares zero `requiresCapabilities`.)
  2. `vf-1.0-acceptance.md:8` requires macOS, Windows, and Linux to verify *"storage and caching ... account reset"*. Yet `VfPreferencesAdapter.preferencesCapability` omits `{'macos', 'windows', 'linux'}`, and `VfNativeSecureStorageAdapter.isSupported` hardcodes `android || iOS` (rejecting macOS/Windows/Linux even though `flutter_secure_storage_backend.dart:24-28` already configures `MacOsOptions`). Neither `design_draft.md` §1.5 nor §2.2 defines which credential/storage adapters are eligible on desktop targets.
- **Smallest Resolution:**
  1. Define a canonical `VfTarget` enum (or normalized lowercase token contract: `android`, `ios`, `web`, `macos`, `windows`, `linux`) in `vf_contracts` and normalize at `VfFlutterBootstrap.start` and `VfCapability.supports`.
  2. Explicitly specify per-target eligibility for `storage.preferences` (all 6 targets) and `storage.native_secure` (document exact Keychain/DPAPI/libsecret eligibility and entitlement requirements per desktop OS, or explicitly declare unsupported targets with their fallback credential provider contract) in `design_draft.md` §2.2.
- **Acceptance Condition:**
  Unit test in `vf_flutter` + `vf_storage` driving `VfFlutterBootstrap.start` with a module declaring `requiresCapabilities: {'storage.preferences'}` and `{'storage.native_secure'}` across all 6 simulated `TargetPlatform` values + `kIsWeb`; assert exact match on `TargetPlatform.iOS` and `TargetPlatform.macOS`, and deterministic `capability_unsupported` only for targets explicitly excluded from the adapter's declared support matrix.

---

### CRIT-09 — Ambiguous B1 retirement commit can wedge local admission without a deterministic recovery exit path
- **Severity:** `Major`
- **Category:** `Required contract clarification` *(unmitigated risk)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L154), [design_draft.md](../../design_draft.md#L246-L247)
- **Affected Packages:** `vf_core`, `vf_contracts`, `vf_storage`
- **Finding & Consequence (Counterexample):**
  Section 1.5 (`line 154`) and §2.1 (`line 247`) state: if the retirement compare-and-update reply is lost, reread the durable control record; *"Seeing the previous record while a write can still commit leaves the outcome unresolved"*, and *"keep local admission closed while the durable state is unknown"*. Meanwhile `line 246` states *"A second switch sees an in-progress failure."*
  - **Counterexample:** The retirement transaction times out (e.g., storage worker stalled or reply dropped), reread still sees `active == genA` because the write was dropped or delayed. Local admission for `genA` is closed, the switch returns `unresolved`, and if the authority still considers the switch in-progress (or has no way to fence the possibly-in-flight retirement write), the user is **permanently wedged** in a deadlocked state until they force-kill the app!
- **Smallest Resolution:**
  Mandate that the backing store serializes all control-record mutations on a single ordered writer queue (or rotates `writerEpoch` before retrying). An idempotent retry of the *same* `transitionId` (`WHERE activeGen == genA OR lastTransitionId == T`) then deterministically either observes `T` already committed or commits `T` itself while fencing any stale delayed write via `writerEpoch`. Keep `unresolved` explicitly retryable via `switchTo`/`signOut` (not blocked as `switch_in_progress`) once the previous call settles.
- **Acceptance Condition:**
  Fault-injection test in `vf_core` (`GX-SESSION-01`): inject (a) dropped reply *after* durable commit and (b) dropped write *before* durable commit. In both cases, assert local admission stays closed, then invoke retry without process restart and assert deterministic convergence to retired + purged + new generation active.

---

### CRIT-10 — Isolate-local `VF` default runtime slot omits close/reset API, conflicts with `VfApp` ownership on mid-startup unmount, and restricts parallel same-isolate tests (`GX-TEST-01`)
- **Severity:** `Major`
- **Category:** `Required contract clarification` *(contract gap + unmitigated risk)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L79-L117)
  - [public-api.md](../../public-api.md#L8), [concepts_brief.md](../../concepts_brief.md#L38), [concepts_brief.md](../../concepts_brief.md#L42)
  - [vf_app.dart](../../../../../packages/vf_flutter/lib/src/vf_app.dart#L7-L28), [vf_app.dart](../../../../../packages/vf_flutter/lib/src/vf_app.dart#L68-L71), [bootstrap_test.dart](../../../../../packages/vf_flutter/test/bootstrap_test.dart#L245-L282)
- **Affected Packages:** `vf_flutter`, `vf_core`, `vf_testing`
- **Finding & Consequence (Counterexamples):**
  1. **Missing close API on `VF`:** `design_draft.md:102` states the default runtime *"becomes unusable immediately when close begins, and releases its slot after cleanup"*, yet `public-api.md:8` lists only `VF.initialize`, `runtime`, `find`, `findAsync`, `isRegistered` — omitting `VF.close()`. If a caller closes via `VF.runtime.close()`, a second concurrent caller cannot even read `VF.runtime` to await completion because `VF.runtime` throws once close begins.
  2. **Mid-startup unmount race with `VfApp`:** If an app invokes `VF.initialize` inside `VfApp(start: ...)` and `VfApp` unmounts before readiness ([vf_app.dart](../../../../../packages/vf_flutter/lib/src/vf_app.dart#L68-L71)), `VF.initialize` publishes the default slot *before* `VfApp._prepare` sees `!mounted` and closes it — briefly exposing a ready default runtime to isolate code for an already-unmounted widget tree.
  3. **Same-isolate test concurrency (`GX-TEST-01`):** `design_draft.md:102` makes the default slot **isolate-local**. In Dart/Flutter test suites, tests in a file share one isolate. Any generated page or controller calling static `VF.router.*` / `VF.dialog.*` / `VF.logger.*` (as shown in `design_draft.md:94-95, 366-370, 480-481`) cannot be tested concurrently in the same isolate, and an uncaught test failure before teardown leaves the isolate slot wedged for subsequent tests.
- **Smallest Resolution:**
  1. Add `Future<void> VF.close()` (idempotent, returns the active closing future while closing, no-op when uninitialized) and specify the exact error code (`default_runtime_closing` vs `default_runtime_duplicate`) when `VF.initialize()` races with an ongoing close.
  2. Specify whether generated pages/controllers inject scoped handles (`route`, `presentation`, `logger`) rather than calling static `VF.*`, and document in `vf_testing` that `VF` facade tests must register `addTearDown(VF.close)` and run sequentially per isolate (or support an explicit test-only `Zone`-scoped override if parallel facade tests are required).
  3. Clarify that `VfApp(start: ...)` is for non-default or explicit bootstrap ownership, while `VF.initialize` apps mount `VfApp.runtime(runtime: VF.runtime, transferOwnership: false)` (or pass a cancellation signal into `VF.initialize` so unmount aborts before slot publication).
- **Acceptance Condition:**
  Tests in `vf_flutter` / `vf_core`: (1) concurrent `VF.initialize()` calls fail the second with `default_runtime_duplicate`; (2) `VF.initialize()` called during an in-flight `VF.close()` fails with documented error and succeeds immediately after `await VF.close()`; (3) failed `VF.initialize()` releases slot only after rollback completes; (4) `VfApp` unmount during startup never publishes a usable default slot.

---

### CRIT-11 — B3 indivisible group replacement, module-ID dependencies, and `VfRuntime.require<T>` vs. `VfScope.find<T>()` override semantics are underspecified
- **Severity:** `Major`
- **Category:** `Required contract clarification`
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L66-L67), [design_draft.md](../../design_draft.md#L110), [public-api.md](../../public-api.md#L9)
  - [module_order.dart](../../../../../packages/vf_core/lib/src/module_order.dart#L32-L85), [module_order.dart](../../../../../packages/vf_core/lib/src/module_order.dart#L113-L149)
- **Affected Packages:** `vf_core`, `vf_contracts`, `vf_plugin_sdk`
- **Finding & Consequence (Counterexamples):**
  1. **Indivisible group replacement edge cases:** Currently `module_order.dart:69, 84` removes the entire `displacedId` module when any single capability is replaced. Section 1.2 (`line 67`) says *"A group replacement explicitly covers every displaced member; the replacement has one owner and one disposal path."* Unclear: (a) if module `M` provides `{capA, capB}`, are two separate replacement modules `R1` (for `capA`) and `R2` (for `capB`) rejected even though together they cover all members? (b) What if the consumer explicitly disables `capB` while replacing `capA`? (c) What if another module depends on `M` via `module.dependencies` (`module_order.dart:115, 139`) instead of `requiresCapabilities`?
  2. **`VfRuntime.require<T>(VfCapabilityKey<T>)` vs. `VfScope.find<T>()`:** `design_draft.md:110` awaits `started.runtime.require(VfFlutterCapabilities.routerMount)` while §1.3 defines sync `find<T>()` and async `findAsync<T>()`. The spec does not state whether `VfCapabilityKey<T>` resolves through `root._bindings` (returning the exact same singleton instance as `VF.findAsync<T>()`), whether a child-scope override of `VfKey<T>` affects capability lookup, or whether sync capabilities have a synchronous `require` counterpart.
- **Smallest Resolution:**
  1. Specify explicitly in §1.2: a replacement of an indivisible multi-capability module `M` requires **one** replacement module declaring every non-disabled capability of `M` in `replaces`, and fails startup with `incomplete_group_replacement` otherwise; modules depending on replaceable providers must use `requiresCapabilities` (direct `dependencies` on a replaced module ID remains `module_missing`).
  2. Specify in §1.2–1.3 that each `VfCapabilityKey<T>` binds to a canonical `VfKey<T>` registered on `runtime.root`, so `runtime.require(capKey)` resolves that root binding (never child overrides) and returns the same instance as `root.findAsync<T>()`.
- **Acceptance Condition:**
  `vf_core` tests: (1) replacing one capability of a two-capability module fails before any `initialize` runs with `incomplete_group_replacement`; (2) two separate modules attempting to split-replace one indivisible module fail validation; (3) replacing separate preferences/secure storage declarations leaves the sibling active; (4) `runtime.require(capKey)` and `runtime.root.findAsync<T>()` return `identical` instances.

---

### CRIT-12 — `VfController.initialize()` runs `onInit()` on cancelled scopes, swallows rollback disposal failures, and `onReady` conflicts with `IndexedStack`/`Offstage` frame callbacks
- **Severity:** `Major`
- **Category:** `Implementation blocker` *(existing source defect + required contract clarification)*
- **Affected Scope / Locator:**
  - [vf_controller.dart](../../../../../packages/vf_state/lib/src/vf_controller.dart#L132-L165) (`initialize`), [vf_controller.dart](../../../../../packages/vf_state/lib/src/vf_controller.dart#L398-L404) (`_disposeIgnoringErrors`)
  - [design_draft.md](../../design_draft.md#L409), [design_draft.md](../../design_draft.md#L441)
- **Affected Packages:** `vf_state`, `vf_flutter`, `vf_router`
- **Finding & Consequence (Counterexamples):**
  1. **Existing bug in `VfController.initialize()`:** Line 133 checks `if (isDisposed)` — which only checks `_lifecycle`, **not** `isActive` (`_cancellation.isCancelled` or `_scope?.isOpen`). If a scope cancels between controller construction and `initialize()`, `onInit()` **still executes** and performs side effects before line 155 notices `!isActive`.
  2. **Silent disposal failure swallowing:** `_disposeIgnoringErrors()` (`vf_controller.dart:398-404`) catches and drops `VfFailure` without emitting a diagnostic event or attaching rollback causes to the thrown error, violating §1.4 and §5.1 (*"recorded cleanup failures"*).
  3. **`onReady` vs. `IndexedStack` / `Offstage` tabs:** `design_draft.md:409` uses `StatefulShellRoute.indexedStack` and `line 441` requires *"Hidden retained tabs defer their first ready callback until eligible."* In Flutter, `IndexedStack` wraps inactive children in `Offstage`, where `WidgetsBinding.instance.addPostFrameCallback` **still fires** on mount! Without binding `onReady` to the router/shell's explicit visibility signal (rather than just `addPostFrameCallback`), preloaded hidden tabs will fire `onReady` while invisible.
- **Smallest Resolution:**
  1. Check `if (!isActive)` at the top of `VfController.initialize()` before transitioning to `initializing` or calling `onInit()`.
  2. Report rollback disposal failures in `_disposeIgnoringErrors()` via diagnostics/context rather than silently dropping them.
  3. Specify in §3.3 that `onReady` waits for **both** `onInit()` completion and an explicit `visible == true` signal from its route/shell binding (or widget mount when unbound), followed by one post-frame callback that rechecks `isActive && visible` immediately before invoking `onReady()`.
- **Acceptance Condition:**
  Tests in `vf_state` + `vf_router`: (1) cancel scope before `controller.initialize()` — assert `onInit()` runs 0 times and throws `controller_disposed`; (2) `onInit()` throws while an owned disposer also throws — assert primary error propagates AND disposal failure is recorded in diagnostics; (3) mount a two-tab `StatefulShellRoute.indexedStack` with Tab 2 preloaded — assert Tab 2's `onReady` count is `0` while hidden, becomes `1` on first visible frame when Tab 2 is selected, stays `1` on re-selection, and stays `0` if retired before selection (`GX-STATE-04`).

---

### CRIT-13 — B2/HTTP refresh and durable journal edge cases: cross-origin redirect credential leakage, wall-clock jumps, `Error`-subclass queue wedging (`GX-SYNC-01`), and `VfCache` vs. durable projection drift
- **Severity:** `Major`
- **Category:** `Required implementation or verification task` *(unmitigated risks)*
- **Affected Scope / Locator:**
  - [design_draft.md](../../design_draft.md#L272), [design_draft.md](../../design_draft.md#L295-L299), [design_draft.md](../../design_draft.md#L320-L324)
  - [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L17) (`QA-HTTP`), [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L55) (`GX-SYNC-01`)
  - [getx-issue-coverage.json](../../../../research/getx-issue-coverage.json#L453-L476)
- **Affected Packages:** `vf_http`, `vf_core`, `vf_cache`, `vf_storage`
- **Finding & Consequence:**
  1. **Cross-origin redirect credential leakage:** Dio enables `followRedirects: true` by default and copies `Authorization` headers across redirects unless explicitly intercepted/disabled. `design_draft.md:295-296` mentions *"including redirect handling"*, but `QA-HTTP` ([vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L17)) has no negative test asserting cross-origin 301/302/307/308 redirects strip or refuse credentials.
  2. **Clock-jump detection for deduplication window:** `design_draft.md:321` states *"If a clock change or long outage makes the deduplication window uncertain, use the app reconciliation port and surface `uncertainDelivery`."* Without persisting a high-water-mark UTC timestamp (or comparing server `Date` headers), a client cannot detect backward or forward wall-clock jumps across process restart.
  3. **Unclassified Dart `Error` wedging the single dispatch slot (`GX-SYNC-01`):** `GX-SYNC-01` specifically stems from catching `Exception` instead of `Object` and leaking the active dispatch lock. §2.4 must require `try { ... } on Object catch ... finally { releaseSlot(); }` so even a `StateError`/`TypeError` in an app handler releases the slot and records a terminal failure.
  4. **`VfCache` vs. durable projection drift:** §2.2 places ordinary cache in `vf_cache` (subject to eviction and SWR refresh) while §2.4 stores journal + durable authoritative snapshot in the transactional store. Without specifying that SWR/cache reads never overwrite uncommitted journal projections (only updating the authoritative base and re-folding accepted records), an offline edit can visually disappear on a stale cache refresh or eviction.
- **Smallest Resolution:**
  1. Enforce per-hop redirect audience validation in `vf_http` (disable implicit cross-origin redirect header forwarding in Dio or strip `Authorization`/cookies on origin mismatch) and add a negative redirect test to `QA-HTTP`.
  2. Persist `lastObservedUtc` in the journal control record; if `now < lastObservedUtc` or `now - attemptStart > dedupWindow`, classify as `uncertainDelivery` and invoke reconciliation.
  3. Require `on Object` catch + `finally` slot release in the serial journal dispatcher.
  4. State explicitly in §2.2/§2.4 that UI state for mutable offline entities reads from the journal's folded projection (authoritative base + pending records), and SWR/network fetches update only the authoritative base before re-folding.
- **Acceptance Condition:**
  (1) `QA-HTTP` test: 302 redirect from authorized `api.example.test` to unauthorized `other.example.test` strips `Authorization` (or fails safely); (2) `QA-CORE` test (`GX-SYNC-01`): handler throws `StateError` (a Dart `Error`, not `Exception`) — dispatch slot releases, item transitions to terminal `failed`, and subsequent eligible work or explicit blocked state is observed; (3) `QA-CORE` test: simulate backward clock jump across restart during in-flight dispatch — item surfaces `uncertainDelivery` instead of blindly replaying; (4) `QA-CACHE` + `QA-CORE` test: evicting ordinary `VfCache` or receiving an older SWR response never drops an accepted pending mutation from the folded view.

---

### CRIT-14 — Unbounded internal tracking maps in `vf_core` and minor `feature-spec-standard.md` documentation gaps
- **Severity:** `Nit`
- **Category:** `Non-blocking improvement`
- **Affected Scope / Locator:**
  - [vf_runtime.dart](../../../../../packages/vf_core/lib/src/vf_runtime.dart#L11-L15) (`_liveClaims`, `_claimedObjects`)
  - [design_draft.md](../../design_draft.md#L194-L196)
- **Affected Packages:** `vf_core`
- **Finding & Consequence:**
  `VfRuntime._liveClaims` is an unbounded `HashMap.identity()` and `_resources` is unbounded per scope. While legitimate live disposables must be tracked for cleanup, §1.8 specifies durable work bounds (1,000 records / 10 MiB) and 100-cycle route teardown checks without stating whether a diagnostic warning or sanity threshold applies to runaway active-resource counts in long-lived scopes (e.g., root scope owning leaked factory instances).
- **Smallest Resolution:**
  Document in §1.8 that long-lived scope resource growth is surfaced via `activeResourceCount` in `vf.scopes` diagnostics and verified by the 100-cycle baseline-return assertion, and verify `_liveClaims.isEmpty` after `runtime.close()` in `vf_core` tests.
- **Acceptance Condition:**
  In `vf_core` teardown tests, assert `runtime.root.snapshot().activeResourceCount == 0` and verify via a 100-cycle open/resolve/close loop that retained `_liveClaims` entries return to exact baseline.

---

## Existing Evidence Limitations (Real Checkout Tests vs. 1.0 Design Claims)

Direct inspection of checkout tests confirms the following hard evidence boundaries — none of these 1.0 contracts have executed evidence yet:

1. **`packages/vf_core/test/`** ([async_ownership_test.dart](../../../../../packages/vf_core/test/async_ownership_test.dart), [runtime_lifecycle_test.dart](../../../../../packages/vf_core/test/runtime_lifecycle_test.dart), [scope_resolution_test.dart](../../../../../packages/vf_core/test/scope_resolution_test.dart), [scope_tree_snapshot_test.dart](../../../../../packages/vf_core/test/scope_tree_snapshot_test.dart)):
   - **Covered:** Future-only `VfScope.resolve`, two parallel runtimes, explicit overrides, cycle detection, late disposal, `VfOwnership` handoff, and lexical topological module order.
   - **Absent:** Sync `find<T>()` / `findAsync<T>()`, setup-only `register` builder, isolate-local default `VF` slot, `VfCapabilityKey<T>` / `runtime.require<T>()`, indivisible group replacement rejection, bounded `close()` deadlines, bounded `cleanup_failed` causes, ancestor `cancellation.cancel()` propagation to child waiters/attempts, and **100% of B1 session authority and B2 durable journal behavior**.
2. **`packages/vf_flutter/test/`** ([bootstrap_test.dart](../../../../../packages/vf_flutter/test/bootstrap_test.dart), [scope_binding_test.dart](../../../../../packages/vf_flutter/test/scope_binding_test.dart)):
   - **Covered:** Single bootstrap validation, `VfApp` mount/unmount, `VfScopeBinding`, `VfRouteScopeBinding`.
   - **Absent:** `VfFlutterRouterMount`, `TargetPlatform.iOS`/`macOS` capability matching (why CRIT-08 went undetected), first-frame private UI masking on retirement, and owned presentation hosts (`VF.dialog`/`sheet`/`snackbar`).
3. **`packages/vf_state/test/`** ([signal_behavior_test.dart](../../../../../packages/vf_state/test/signal_behavior_test.dart), [watch_lifecycle_test.dart](../../../../../packages/vf_state/test/watch_lifecycle_test.dart)):
   - **Covered:** `.obs`, equality modes, `batch`, basic `VfController` `onInit`/`onDispose`, `writeIfActive`, `VfAsyncWriteGuard`, `VfWatch` on separate signals.
   - **Absent:** `onReady` visible-frame deferral (including `IndexedStack`/`Offstage`), `VfWatch.select` on shared `MapSignal`, `ownedAsyncState`, replaceable stream subscriptions, `watchDebounced`/`watchThrottled`, and ancestor-scope cancellation fencing (why CRIT-01 went undetected).
4. **MVP Integration Evidence** ([mvp-verification.md](../../../../testing/mvp-verification.md), [required_cases.json](../../../../../integration_tests/mvp/required_cases.json)):
   - All 78 accepted D30 cases substantiate the MVP iOS simulator / Playwright Web / macOS host slice only; 53 Android/IDE cases remain deferred from D30, and zero cases cover B1 account switches, B2 durable journals, Web offline private restart, desktop targets, or the 1.0 `VF` facade.

---

## Deferred Functionality

Consistent with [design_draft.md](../../design_draft.md#L24-L26) and [ROADMAP.md](../../../../../ROADMAP.md#L38-L60), the following remain appropriately deferred outside VF 1.0 (no blocking critique):
- GetX migration tooling, backward compatibility, and API cloning (`rfcs/0003-getx-migration-deferral.md`).
- Experimental-version `vf upgrade`, versioned source migrations, and three-way merge tooling.
- General-purpose distributed sync engine, state time travel, universal state-engine replacement, remote executable generator hooks, and production interactive debugging / production MCP.

---

## Rubric Coverage Summary (Assigned Lens)

- **Core DI:** Audited — **Blockers** (CRIT-03) and **Majors** (CRIT-10, CRIT-11).
- **Async activation / disposal & failed cleanup:** Audited — **Blockers** (CRIT-01, CRIT-02) and **Majors** (CRIT-12).
- **B1 generation invalidation & concurrent owners:** Audited — **Blockers** (CRIT-01, CRIT-02, CRIT-04, CRIT-05) and **Major** (CRIT-09).
- **Retired writes or observers:** Audited — **Blockers** (CRIT-01, CRIT-05) and **Major** (CRIT-12, CRIT-13).
- **Private UI at first ensuing frame:** Audited — **Blocker** (CRIT-07).
- **Native / Web eligibility & cross-account security:** Audited — **Blockers** (CRIT-05, CRIT-06, CRIT-08) and **Major** (CRIT-13).
- **Real tests & contracts comparison:** Audited — documented in findings and *Existing Evidence Limitations* above. No rubric passed without findings; every assigned vector surfaced concrete design or checkout defects.

---

## Scope Verdict

**HOLD — DO NOT AUTHORIZE VF 1.0 PRODUCT IMPLEMENTATION YET.**

The six-section design establishes strong architectural direction (B1–B4, package DAG discipline, redaction, and explicit verification rules), but **8 Blocker findings** (4 implementation-blocking checkout contradictions in `vf_core`/`vf_state`/`vf_flutter`/`vf_storage` and 4 unresolved contract/security contradictions in `design_draft.md`) must be resolved in the formal design and reflected in the implementation task graph before implementation begins:
1. Resolve **CRIT-03, CRIT-04, CRIT-06, CRIT-07** (and Majors **CRIT-09, CRIT-10, CRIT-11**) in `design_draft.md` and `public-api.md` so implementers do not invent incompatible concurrency, multi-tab locking, Web offline security, sync-DI rollback, or first-frame UI privacy semantics.
2. Assign explicit Milestone 1–2 implementation blockers and negative tests for **CRIT-01, CRIT-02, CRIT-05, CRIT-08** (and **CRIT-12, CRIT-13**) before building Session Authority, Routing, or Offline Sync on top of the current `vf_core`, `vf_state`, `vf_flutter`, `vf_router`, and `vf_storage` baseline.
