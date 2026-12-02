# VF 1.0 implementation specification

The HTTP package paths in the original task cards use the former official
package name. For current paths and imports, see [RFC 0008](../../../rfcs/0008-dio-package-name.md).

The community plugin SDK and command scope in this design baseline was superseded by [RFC 0007](../../../rfcs/0007-community-adapters.md). Current authoring uses ordinary adapter packages and typed module declarations.

**Status** Reconciled after independent implementation-readiness review. The owner authorized the reviewed design and product implementation. See the task manifest for live execution state. Publication and Git checkpoints remain separate.

[Formal design](design_draft.md) · [Decision register](../../../DECISIONS.md#vf-10-formal-design-decisions) · [Public API](public-api.md) · [Verification matrix](vf-1.0-verification-matrix.md) · [CLI acceptance cases](cli-command-inventory.md#command-by-command-verification-audit) · [Runner inventory](reviews/final/runner-inventory.md) · [Task manifest](implementation-tasks.json)

## Current execution

The owner authorized direct lead implementation and verification. The lead runs independent local commands concurrently when outputs are isolated. The previous worker and independent review choreography below remains part of the historical plan.

The task manifest records portable implementation dependencies separately from integration and physical qualification. VF1-2.04 remains a physical credential-provider gate. VF1-4.03, VF1-4.04, and VF1-5.01 use the verified portable custody and retirement contracts while that gate remains blocked. VF1-7.02 may deliver runtime attachment before the durable sync projection is integrated. Platform, security, and release assertions still require their original evidence.

## Execution protocol

- Capture the immutable runnable MVP baseline before product edits. This checkout has no commit. Record source and lockfile digests, test it from an isolated baseline, and record the exact SDK and original claim. A Git checkpoint requires its own authorization. Each integration patch carries verified checkout base and touched-file pre/post-image hashes. Preserve incoming and existing bytes before publication. If integrated cases fail, restore only task-owned paths still matching their post-images. Report conflicts and leave later user edits intact.
- The lead owns cross-package contracts, shared exports, manifests, dependencies and integration. Verify the saved Paseo profiles before each new launch. Reserve CodexImplement for complex implementation and integration seams. Use OpenCode Qwen4 Max High through Alibaba Token Plan for scoped implementation and fixtures, Antigravity and Grok 4.7 High for independent review, and Codex GPT-6.1 Terra Ultra for focused verification and source review. Supply the relevant owner requirements, code paths, permitted edits and acceptance commands. Keep in-flight agents on their existing settings. On a provider limit, retain its evidence and reassign the same bounded work to another approved profile.
- Keep the existing Paseo project and workspace. Give code writers exclusive task-owned local copies and one writer per shared file group. Serialize intersecting allowlists. Use Git worktrees and commits only with separate owner approval. Start ready independent work automatically within the authorized scope.
- Start with a failing behavior test. Run fix, format and analysis before the named checks. Review auto-fix output and omit any changes outside the allowlist. Application driver commands must capture their Flutter subcommands, generated inputs, executable and SDK identity, raw results, and fixture provenance. Record actual output and replay steps. Commands for a new test/driver are post-change commands.
- `VF_EVIDENCE_ROOT` is a task-owned absolute output root. Use explicit `VF_IOS_SIMULATOR`, `VF_IOS_PHYSICAL` and `VF_ANDROID_DEVICE` identifiers for their separate lanes. Set `VF_HOST` to the actual host `macos`, `windows` or `linux` and `VF_SDK_LANE` to a qualified `pinned` or `newer-stable` lane. Set `VF_D30_EVIDENCE` to the read-only historical archive when available. Set `VF_DEVTOOLS_CONSUMER` to the staged independent app with the sealed carrier in its dev closure. In PowerShell set equivalent variables and pass their values as literal arguments. Do not select devices or install SDKs implicitly. Use Playwright MCP for actual Web UI.
- On handoff, the worker supplies patch paths, package and public-contract decisions, actual commands, evidence locations and blockers. The lead and an independent reviewer verify and integrate in dependency order, recheck the focused tests, and update [STATUS.md](../../../STATUS.md). A failed test stays open. Fix in-scope failures, or mark unavailable mandatory resources `BLOCKED` and advance independent cards. Material architecture/security/scope changes and irreversible or external actions go to the owner.
- Prefer narrow real prototypes. The lead qualifies dependencies with closure, platform, security and transaction evidence. A failed prototype preserves the requirement and blocks affected activation or acceptance until there is an approved solution.

## Integrated checkpoints and parallel lanes

| Milestone | Integrated outcome | Safe overlap with approved prerequisites |
| --- | --- | --- |
| 1. Canonical composition | One provider and scope path with direct/generated full, minimal and custom consumers. | Independent provider declarations and graph fixtures after public ports. |
| 2. Session ownership | Restart-proof retirement and actual credential purge, with first-frame private content removed. | Core ordering, isolated storage/Web prototypes and Flutter attachment proof. |
| 3. Connected routes and generation | One working typed page and independent local_auth recipe through the installed CLI. | Router, controller and host planner proceed independently once the route contract is settled. |
| 4. Engines | Reactive state, presentation, HTTP, storage/cache, config and localization. | Distinct Flutter, data and CLI package paths. |
| 5. Durable same-session sync | One journal, a verified projection and safe recovery through a deterministic backend. | Transaction fault proofs and independent transport/consumer fixtures. |
| 6. CLI and extensions | Installed CLI supports creation, generation, environments, lifecycle and independent bundles. | Independent commands after the shared parser and planner. |
| 7. Observability and AI | Role-aware live evidence across CLI, DevTools, MCP and private JSONL. | Protocol can start early. Distinct host, runtime, UI and guidance paths follow the shared contract. |
| 8. Consumers | Reusable pure and Flutter conformance, independent extensions, Commerce. | Narrow public fixtures and deterministic backend progress as engine prerequisites settle. |
| 9. Platform and hosts | Separate app, CLI host, SDK mode and IDE evidence. | Separate qualified devices, hosts and tools. Continue available lanes if another is blocked. |
| 10. Release | Actual regression dispositions, reproducible measurements and candidate reports. | Local benchmarks and focused tests before the integrated platform gate. |

## Early public contract freeze

- **VF1-1.01–1.02.** Descriptor v1 has `schemaVersion`, `providerId`, `targets`, `provides`, `requiresCapabilities`, `moduleDependencies`, `routeIds` and `bindingIds`. Targets are the six canonical lowercase IDs. A provided capability carries stable ID and typed registration key identity. In Dart, use `VfCapabilityKey<T>(id)` in portable contracts and bind it to `VfKey<T>` in core. Validate descriptor/compiled parity, unsupported target, missing capability, conflicts and incomplete group replacement before any callbacks. Use stable typed error codes `provider_descriptor_invalid`, `capability_unsupported`, `capability_missing`, `capability_conflict` and `provider_replacement_incomplete`.
- **VF1-1.02.** Keep the existing runtime path for explicit async `resolve` callers. Distinguish sync values, sync lazies, and async activation in the shared declaration metadata. The setup builder offers `value<T>`, `lazy<T>`, and `lazyAsync<T>`. Keep generic existing `FutureOr` factories on the async path and migrate official sync factories as their cards integrate. No runtime type guess after starting a factory. Sync `find<T>` returns a value or `async_resolution_required` before activation. `findAsync<T>` shares activation/ownership. The typed sync factory receives lookup and sync rollback only.
- **VF1-2.01.** The portable fenced store exposes `claimWriter(storeIdentity)`, `readControl(writer)`, conditional `commitControl(writer, expectedRevision, transitionId, nextState)`, and fenced `transact(writer, generation, batch)`. Commit returns a revision, a definitive rejection, or an unknown outcome. Recovery requires a verified abort or replacement writer epoch before an authoritative old-revision read. A credential adapter exposes `closeAdmission(generation)`, `proveDrainOrFence(generation, deadline)`, and `purge(generation, proof)`, with bounded typed failures. A Flutter attachment participant provides immediate withdrawal and an async detach acknowledgement. The authority never treats disposal as either proof. The lead freezes detailed Dart declarations in the owning card before dependent implementation.

## Detailed implementation plan

### VF1-1.00 · Pin runnable MVP baseline

**Milestone 1 · Owner** lead. **Prerequisites** None after implementation authorization.

**Allowed files** Modify `benchmarks/README.md`, Create `benchmarks/baseline-mvp.md`, Create `benchmarks/run_mvp_baseline.dart`, Create `benchmarks/mvp_baseline_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `MVP reproducibility`. GetX `GX-PERF-01`.

**Requirements** Snapshot original sources, lockfile and fixtures by content digest before product diffs, preserve original runner and command, capture reproducible startup/DI/nav sample.

**Acceptance** On the existing macOS arm64 host with Dart 3.14.0 / Flutter 3.50.0, create checkout/ and source-manifest.json under mvp/. The driver captures sorted path/byte SHA-256 and resolved lockfile, refuses a changed manifest, and records pure runtime cold startup, warmed sync-value baseline lookup via the existing scope API, and controlled widget push/pop using the existing router fixture. Record 10 warmups and 30 measured trials with fixed 100-operation loops for lookup and navigation cohorts, raw units, host/SDK/mode and retained owners. Replay the exact unchanged existing tests below from the snapshot. Controlled Flutter test evidence stays separate from device benchmarks. Attach the local D30 archive with VF_D30_EVIDENCE pointing to its owner-supplied read-only root. Run the existing catalog verifier for internal-ios-web. Expect exit 0 and all 78 scoped records accepted if the archive is intact. If the archive is unavailable, record archival replay BLOCKED and preserve the documented historical verdict. The independent controlled benchmark baseline and unchanged checkout replay still complete on their own evidence.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-1.00/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
git ls-files --cached --others --exclude-standard -- packages examples templates ecosystem integration_tests compatibility_tests tool pubspec.yaml pubspec.lock
dart --version
sw_vers
uname -m
```

From `.`.

```sh
dart run benchmarks/run_mvp_baseline.dart --out "$VF_EVIDENCE_ROOT/VF1-1.00/mvp"
dart run benchmarks/mvp_baseline_test.dart
```

From `$VF_EVIDENCE_ROOT/VF1-1.00/mvp/checkout/packages/vf_core`.

```sh
dart pub get --offline
dart test test/runtime_lifecycle_test.dart test/scope_resolution_test.dart
```

From `$VF_EVIDENCE_ROOT/VF1-1.00/mvp/checkout/packages/vf_router`.

```sh
flutter pub get --offline
flutter test --no-pub test/navigation_contract_test.dart
```

From `.`.

```sh
dart run integration_tests/mvp/verify_artifact.dart --cases integration_tests/mvp/required_cases.json --evidence "$VF_D30_EVIDENCE" --scope internal-ios-web
```

### VF1-1.01 · Public provider and owner primitives

**Milestone 1 · Owner** lead. **Prerequisites** [VF1-1.00](#vf1-100--pin-runnable-mvp-baseline)

**Allowed files** Modify `packages/vf_contracts/lib/vf_contracts.dart`, Modify `packages/vf_contracts/lib/src/capability.dart`, Create `packages/vf_contracts/lib/src/provider_descriptor.dart`, Create `packages/vf_contracts/test/provider_descriptor_test.dart`, Modify `packages/vf_contracts/lib/src/vf_http_client.dart`, Modify `packages/vf_contracts/lib/src/vf_cache.dart`, Modify `packages/vf_contracts/lib/src/vf_storage.dart`, Create `packages/vf_contracts/lib/src/capability_key.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONTRACTS`. No direct community case.

**Requirements** Add canonical target IDs, versioned inert descriptor and explicit missing/unsupported outcomes. Freeze keys, activation, and observation DTOs before downstream tasks. Use the early public contract freeze in the execution protocol. The lead owns the portable HTTP request progress/attempt and delivery-certainty fields required by VF1-4.03.

**Acceptance** Round-trip official and independent descriptors. Reject malformed and ambiguous claims without activation.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-1.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_contracts`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/provider_descriptor_test.dart
dart test
```

### VF1-1.02 · Composition registry and sync/async DI

**Milestone 1 · Owner** runtime. **Prerequisites** [VF1-1.01](#vf1-101--public-provider-and-owner-primitives)

**Allowed files** Modify `packages/vf_core/lib/src/module_order.dart`, Modify `packages/vf_core/lib/src/vf_runtime.dart`, Modify `packages/vf_core/lib/src/vf_scope.dart`, Modify `packages/vf_core/lib/src/resolution_attempt.dart`, Modify `packages/vf_core/lib/src/resolution_waiter.dart`, Create `packages/vf_core/test/provider_resolution_test.dart`, Modify `packages/vf_core/lib/vf_core.dart`, Modify `packages/vf_core/lib/src/registration.dart`, Modify `packages/vf_core/lib/src/module_declaration.dart`, Modify `packages/vf_core/lib/src/dependency_key.dart`, Create `packages/vf_core/lib/src/binding_builder.dart`, Create `packages/vf_core/lib/src/sync_resolution.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CORE`. GetX `GX-DI-01`, `GX-TEST-01`.

**Requirements** Validate graph once before callbacks. Index by typed capability and explicit DI key; share sync activation under both calls and reject unsupported/hidden dependencies. Keep setup-only registration and rollback.

**Acceptance** Cycles and failures side-effect-free, one instance, wrong factory not activated and scope isolation. Run current scope and ownership suites as well as the new conformance. Explicitly fail sync access to an async declaration before invoking its factory.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-1.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_core`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/provider_resolution_test.dart
dart test
```

### VF1-1.03 · Flutter composition host and facade

**Milestone 1 · Owner** runtime. **Prerequisites** [VF1-1.02](#vf1-102--composition-registry-and-syncasync-di)

**Allowed files** Modify `packages/vf_flutter/lib/vf_flutter.dart`, Modify `packages/vf_flutter/lib/navigation_adapter.dart`, Modify `packages/vf_flutter/lib/src/flutter_bootstrap.dart`, Create `packages/vf_flutter/lib/src/vf_flutter_router_mount.dart`, Create `packages/vf_flutter/lib/src/vf_facade.dart`, Create `packages/vf_flutter/lib/src/flutter_capabilities.dart`, Modify `packages/vf_flutter/lib/src/vf_app.dart`, Create `packages/vf_flutter/test/canonical_bootstrap_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-FLUTTER`. GetX `GX-DI-01`, `GX-TEST-01`.

**Requirements** Publish one explicit default runtime, no silent reinstall. Normalize target and require an exact same-owner router/mount. Neutral bootstrap/error handling; close late startup once. Expose VF.initialize, runtime, find, findAsync, isRegistered and close from the public Flutter library. Use default_runtime_duplicate, default_runtime_not_initialized and default_runtime_closing for the default slot. An independent VfFlutterBootstrap.start does not publish a default. An already-open explicit runtime mounts directly. The Flutter adapter entry point exposes VfFlutterRouterMount with RouterConfig<Object> and the VfFlutterCapabilities keys. Use navigation for the portable VfRouter and navigation.flutter_mount for its Flutter companion. Require the same active owner when the mount is selected. A legacy portable-only application continues to work unless it requires the typed mount. Keep Flutter target normalization explicit and verify failure for unsupported targets.

**Acceptance** Independent runtimes, duplicate default, unmount during pending start, and wrong combined providers rejected before callbacks.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-1.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/canonical_bootstrap_test.dart
flutter test --no-pub
```

### VF1-1.04 · Official and external declarations and dependency exclusion

**Milestone 1 · Owner** lead. **Prerequisites** [VF1-1.03](#vf1-103--flutter-composition-host-and-facade), [VF1-1.05](#vf1-105--canonical-official-provider-declarations), [VF1-4.05](#vf1-405--typed-configuration-and-environment-ids)

**Allowed files** Modify `packages/v_cli_flutter/lib/src/official_module_set.dart`, Modify `packages/v_cli_flutter/lib/v_cli_flutter.dart`, Modify `packages/vf_cli/lib/src/project/module_selection.dart`, Modify `packages/vf_cli/lib/src/project/project_generator.dart`, Modify `tool/workspace_check.dart`, Modify `tool/workspace_check_test.dart`, Modify `compatibility_tests/composition/verify_consumer_graphs.dart`, Modify `packages/v_cli_flutter/test/full_composition_test.dart`, Modify `packages/vf_cli/test/module_selection_test.dart`, Modify `packages/v_cli_flutter/lib/src/full_app.dart`, Create `compatibility_tests/composition/run_graph_matrix.dart`, Create `compatibility_tests/composition/graph_fixture_expectations.json`, Modify `packages/vf_flutter/lib/src/flutter_bootstrap.dart`, Modify `packages/vf_flutter/lib/src/vf_facade.dart`, Modify `packages/vf_flutter/test/canonical_bootstrap_test.dart`, Modify `packages/vf_cli/test/generated_workflow_test.dart`, Modify `packages/vf_cli/test/project_generator_test.dart`, Modify `packages/vf_state/lib/src/state_module.dart`, Modify `packages/vf_state/test/official_declaration_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-UMBRELLA`, `QA-SDK`. GetX `GX-SDK-01`.

**Requirements** Move registration into owning provider cards under the lead's module map; umbrella selects; CLI emits static declarations from descriptors. Check identical runtime facts and allowed dependencies. Freeze per-owner declaration locations before dispatch. The unomitted custom fixture selects foundation plus state/router/HTTP/preferences/secure/cache/i18n. Exact expected runtime package omissions for one-feature cases are state → vf_state, signals_flutter, signals_core, preact_signals; router → vf_router, go_router; HTTP → vf_http and Dio family; storage → vf_storage, shared_preferences and flutter_secure_storage families; cache → vf_cache; i18n → vf_i18n plus separately chosen optional typed runtime if it has no other owner. Apply these absences only to their exclusive edges and assert each retained dependency path. A preferences-only case still retains vf_storage. Full retains the umbrella and does not claim package exclusion through runtime disable. Generate explicit VfEnvironmentRole assignments for all starter environments. Keep full-composition and generated acceptance fixtures explicit about their roles when they request inspection. Add the optional synchronous declareModules callback to the Flutter host and explicit facade. It receives the exact validated config, diagnostics registry and policy and runs once within startup rollback before core activation. Existing prebuilt declarations remain supported. Reuse one policy-checked inspector bridge for full and custom composition. Keep inspection reads activation-free and isolate inspector registration failures. Resolve the optional scoped controller observer through existing async creation when it needs a foundation inspector. Preserve ordinary state declaration and DI ergonomics.

**Acceptance** Outside-workspace full/minimal/custom, each defined exclusion, separately selected replacement, and actual graph isolation. Negative edge fixtures fail. The staging driver creates those exact independent app directories. Its manifest verifies each additional omission and replacement under the candidate graph policy.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-1.04/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/v_cli_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/full_composition_test.dart
flutter test --no-pub
```

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/module_selection_test.dart
dart test
```

From `.`.

```sh
dart run tool/workspace_check_test.dart
dart run tool/workspace_check.dart
dart run compatibility_tests/composition/run_graph_matrix.dart --out "$VF_EVIDENCE_ROOT/VF1-1.04/graphs"
```

From `.`.

```sh
dart run compatibility_tests/composition/verify_consumer_graphs.dart "$VF_EVIDENCE_ROOT/VF1-1.04/graphs/full" "$VF_EVIDENCE_ROOT/VF1-1.04/graphs/minimal" "$VF_EVIDENCE_ROOT/VF1-1.04/graphs/custom-no-http-router"
```

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/canonical_bootstrap_test.dart
flutter test --no-pub
```

From `packages/vf_state`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/official_declaration_test.dart
flutter test --no-pub
```

### VF1-1.05 · Canonical official provider declarations

**Milestone 1 · Owner** lead. **Prerequisites** [VF1-1.03](#vf1-103--flutter-composition-host-and-facade)

**Allowed files** Create `packages/vf_state/lib/src/state_module.dart`, Create `packages/vf_router/lib/src/router_module.dart`, Create `packages/vf_router/lib/src/go_router_mount.dart`, Create `packages/vf_http/lib/src/http_module.dart`, Create `packages/vf_i18n/lib/src/localization_module.dart`, Create `packages/vf_storage/lib/src/preferences_module.dart`, Create `packages/vf_storage/lib/src/secure_storage_module.dart`, Create `packages/vf_cache/lib/src/cache_module.dart`, Modify `packages/vf_plugin_sdk/lib/vf_plugin_sdk.dart`, Create `packages/vf_plugin_sdk/test/provider_declaration_test.dart`, Modify `packages/vf_state/lib/vf_state.dart`, Modify `packages/vf_router/lib/vf_router.dart`, Modify `packages/vf_http/lib/vf_http.dart`, Modify `packages/vf_i18n/lib/vf_i18n.dart`, Modify `packages/vf_storage/lib/vf_storage.dart`, Modify `packages/vf_cache/lib/vf_cache.dart`, Create `packages/vf_state/test/official_declaration_test.dart`, Create `packages/vf_router/test/official_declaration_test.dart`, Create `packages/vf_http/test/official_declaration_test.dart`, Create `packages/vf_i18n/test/official_declaration_test.dart`, Create `packages/vf_storage/test/official_declaration_test.dart`, Create `packages/vf_cache/test/official_declaration_test.dart`, Modify `packages/vf_cache/pubspec.yaml`, Modify `pubspec.lock`, Modify `packages/vf_plugin_sdk/lib/src/plugin_registration.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-STATE`, `QA-ROUTER`, `QA-HTTP`, `QA-I18N`, `QA-STORAGE`, `QA-CACHE`, `QA-SDK`. GetX `GX-SDK-01`.

**Requirements** Use existing implementations with public canonical factories. Keep their engine deps, diagnostics and optional choices scoped. Preferences and secure storage receive separate declarations and tests. Export only designated public libraries as an explicit lead substep. For the cache declaration, the approved pure Dart cache-to-core edge is lead-owned and conditional on the actual standalone closure. Keep the old cache port free of that engine. Preserve native engine public exports and compare the external plugin conversion with an independent consumer. Export owner declarations from each public package entry point. All return VfModule. Use VfStateModule.declare({VfControllerObserver? observe}), VfRouterModule.declare({required Iterable<VfRouteDefinition> routes, String initialLocation = "/", VfNavigationGuard? guard, VfDiagnosticWriter? diagnostics}), VfHttpModule.declare({required Uri baseUri, String? qualifier, VfDiagnosticWriter? diagnostics}), VfPreferencesModule.declare({required VfStorageNamespace namespace, VfDiagnosticWriter? diagnostics}), VfSecureStorageModule.declare({required VfStorageNamespace namespace, VfDiagnosticWriter? diagnostics}), VfCacheModule.declare({String namespace = "default", int maxEntries = 128, VfDiagnosticWriter? diagnostics}) and VfLocalizationModule.declare({required TranslationCatalog catalog}). The Flutter host supplies verified activation and registrar context separately. Composition bootstrap adapts existing config and selects those exact declarations. Bind stable module IDs state, router, http, storage.preferences, storage.native_secure, cache and i18n. Bind capability IDs state, navigation, navigation.flutter_mount, http, storage.preferences, storage.native_secure, cache and localization to their owner-library keys. Preserve the existing DI keys. A qualified HTTP client derives its module, capability and binding identity from the same validated qualifier. The state capability binds a VfControllerFactory that delegates to the existing per-request controller registration and its disposal. Both router capabilities resolve through the same GoRouter provider. The mount holds a borrowed adapter and the router binding alone owns its disposer. Contribute the explicit route names to descriptor metadata. Preferences select all six targets declared by the existing shared_preferences integration. Native secure storage selects Android and iOS only. The two storage module factories may accept their existing backend interfaces for conformance. The canonical plugin registration passes typed fields and descriptor through to VfModule and retains the legacy path for legacy declarations. Keep package exports and diagnostics within their owner boundaries.

**Acceptance** Compile existing fixtures with portable input and accepted closure, compare inert descriptor/runtime projection; no automatic auth or sync in full.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-1.05/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_plugin_sdk`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/provider_declaration_test.dart
dart test
```

From `packages/vf_state`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/official_declaration_test.dart
flutter test --no-pub
```

From `packages/vf_router`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/official_declaration_test.dart
flutter test --no-pub
```

From `packages/vf_http`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/official_declaration_test.dart
dart test
```

From `packages/vf_i18n`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/official_declaration_test.dart
flutter test --no-pub
```

From `packages/vf_storage`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/official_declaration_test.dart
flutter test --no-pub
```

From `packages/vf_cache`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/official_declaration_test.dart
dart test
```

### VF1-2.01 · Session, attachment and persistence contracts

**Milestone 2 · Owner** lead. **Prerequisites** [VF1-1.02](#vf1-102--composition-registry-and-syncasync-di)

**Allowed files** Modify `packages/vf_contracts/lib/vf_contracts.dart`, Create `packages/vf_contracts/lib/src/session_authority.dart`, Create `packages/vf_contracts/lib/src/fenced_store.dart`, Create `packages/vf_contracts/lib/src/owner_attachment.dart`, Create `packages/vf_contracts/test/session_contract_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONTRACTS`, `QA-CORE`. GetX `GX-SESSION-01`.

**Requirements** Publish explicit local admission, durable transition outcomes, writer acquisition/epoch, cleanup and attachment acknowledgement. Align session credential and resolver ports. Use the early session contract freeze in the execution protocol. Storage and credential participants remain live until the drain/commit fence and physical purge are proved. Freeze portable signatures as Future<VfWriterClaim> claimWriter(VfSessionStoreId store), Future<VfControlRecord> readControl(VfWriterLease writer), Future<VfControlCommit> commitControl(VfWriterLease writer, int expectedRevision, String transitionId, VfControlState next), and Future<VfBatchCommit> transact(VfWriterLease writer, VfGenerationId generation, VfSessionBatch batch). VfControlCommit and VfBatchCommit distinguish committed, rejected and unknown. The credential port exposes void closeAdmission(VfGenerationId generation), Future<VfFenceProof> proveDrainOrFence(VfGenerationId generation, Duration deadline), and Future<VfPurgeResult> purge(VfGenerationId generation, VfFenceProof proof). A writer lease identifies one app/environment store and acquired epoch. The writer spans generation transitions. Each account generation and writer proof carries the store, generation and current epoch. The control record exposes revision, last applied transition ID, phase and the generation when present. The durable phases are idle, preparing, active and retiredCleanupPending. The writer claim reports an active owner conflict separately from inability to establish ownership. A validated conditional commit reports the resulting revision, definitive rejection (including verified abort versus changed revision or lost writer), or unknown outcome. Identical transition retries preserve identity. An authoritative old-revision recovery read requires a verified abort or fresh writer epoch. Expose writer release/renewal as needed for that recovery and eventual liveness lock release. Require active generation plus live epoch for an ordinary batch commit. Keep a privileged retirement path for proof and purge separate from ordinary writes. Include a fence-checked reservation and metadata-only read for opaque credential keys before nontransactional credential writes. The credential participant continues to accept proof and purge after public admission closes. The attachment exposes void withdraw() plus Future<VfDetachResult> detach(). Detachment reports confirmed detach or an explicit pending/failure result. The coordinator may recognize a confirmed dead prior process as having no live attachment while it continues storage recovery. Keep the types inert and Flutter-free. Use a typed session_owner_conflict for a live competing writer, retirement_unknown or retirement_incomplete for ambiguous and confirmed uncommitted retirement, and cleanup_pending for incomplete physical cleanup.

**Acceptance** Controlled conformance can express lost acknowledgement, forbidden active publication and suspend/restart without storage-specific APIs. Prove the same live writer can span generations, that the control record can distinguish a lost reply from conflict and verified abort, that proof is bound to the correct epoch and generation, and that closeAdmission and withdraw leave only the appropriate privileged cleanup steps usable. Prove wrong-generation, missing detach and unconfirmed ownership outcomes prevent private publication.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-2.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_contracts`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/session_contract_test.dart
dart test
```

### VF1-2.02 · Scope fences and account transition coordinator

**Milestone 2 · Owner** runtime. **Prerequisites** [VF1-2.01](#vf1-201--session-attachment-and-persistence-contracts), [VF1-1.03](#vf1-103--flutter-composition-host-and-facade)

**Allowed files** Modify `packages/vf_core/lib/src/vf_scope.dart`, Modify `packages/vf_core/lib/src/resolution_attempt.dart`, Modify `packages/vf_core/lib/src/resolution_waiter.dart`, Create `packages/vf_core/lib/src/session_authority.dart`, Create `packages/vf_core/lib/src/session_generation.dart`, Create `packages/vf_core/test/session_authority_test.dart`, Modify `packages/vf_core/lib/vf_core.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CORE`. GetX `GX-SESSION-01`, `GX-DI-01`.

**Requirements** Fence local admission and withdraw private UI, commit retirement or close the ambiguous writer. Then obtain host detachment and writer proof in parallel while participants remain alive. Purge, then dispose in dependency order. A confirmed crashed host is detached, but its writer still needs proof. Expose a lazily allocated scope close-settlement signal that completes after actual close and disposal bookkeeping, including a reported cleanup failure. Logical cancellation alone does not settle it. Close callers still receive the cleanup outcome.

**Acceptance** Crash before/after commits, held work, reentrant and competing switch, unknown commit, no queue replay and no request from retired generation. Include a mutual cross-close between two independently closing sibling scopes. Select and report a bounded failure for the cyclic dependency and prove that independently eligible resources still dispose. Verify that logical cancellation does not signal physical close and that normal and failed cleanup both settle the close observer exactly once.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-2.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_core`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/session_authority_test.dart
dart test
```

### VF1-2.03 · Minimal physical-store and Web restart prototypes

**Milestone 2 · Owner** data. **Prerequisites** [VF1-2.01](#vf1-201--session-attachment-and-persistence-contracts)

**Allowed files** Create `compatibility_tests/session_fence/README.md`, Create `compatibility_tests/session_fence/pubspec.yaml`, Create `compatibility_tests/session_fence/lib/native_fence_probe.dart`, Create `compatibility_tests/session_fence/lib/web_fence_probe.dart`, Create `compatibility_tests/session_fence/test/fence_conformance_test.dart`, Create `compatibility_tests/session_fence/integration_test/web_restart_test.dart`, Create `compatibility_tests/session_fence/run_probe.dart`, Create `compatibility_tests/session_fence/lib/main.dart`, Create `compatibility_tests/session_fence/integration_test/native_crash_test.dart`, Create `compatibility_tests/session_fence/web/index.html`, Create `compatibility_tests/session_fence/web/probe_service_worker.js`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-STORAGE`, `QA-CORE`. GetX `GX-SESSION-01`, `GX-STORE-01`.

**Requirements** Compare small SQLite/Drift native and IndexedDB/Web Locks fixture with same transaction oracle. Prove lock and epoch, credential writes, release shell/local unlock and reconnect fence; record candidate license, closure and footprint. No production provider dependency from this card. Stage the fixture outside the workspace. Use the already running iOS simulator for the selected native lane. Prototype cached raw SQLite first and direct IndexedDB with Web Locks for Web. Consider Drift only if the thin comparison demonstrates material benefit. Reuse one fault script, gate activation separately per certified provider and target, and record a typed blocked result for unproven features. Prepare one staged outside-workspace fixture with the scaffold command below, overlay the declared probe files and approved package constraints, then resolve the pinned SDK offline. The native driver installs the built Runner.app into the already booted, explicitly authorized simulator. Open with its known test bundle id com.example.vf1SessionProbe, hold the write at the fixture barrier, terminate and relaunch the app in that simulator. Never boot a simulator implicitly. The Web driver serves the exact release bundle at a fixed task-owned loopback origin, loads via Playwright MCP and verifies the shell installs. Stop the task-owned origin and API. Shut down only the dedicated Playwright automation browser with profile retention, reopen the same stored profile and navigate to the same origin. Verify the previous process exited and the profile nonce persisted. Closing a page is insufficient. If the approved MCP session cannot preserve a profile or separate the task browser, record WEB_RESTART BLOCKED and keep the gate open. The driver invocations are the automated path. The explicit commands that follow are a separate manual replay in a fresh fixture, with the same pins and bundle ID. Do not execute both paths against one destination. Set the bundle ID explicitly in the staged fixture if the Flutter scaffold varies.

**Acceptance** Process/tab kill, live competitor, late write, offline browser reopen, stale cookie revalidation. Report results and select a provider via lead only if guarantees hold. Load lib/main.dart from the actual Web release fixture, install the public shell, end the browser process, and reopen offline with both the origin and API unreachable. Verify private data locked until local proof. Hold a retired credential response through account replacement and verify it cannot overwrite the active credential. Native probe proves already submitted writes, process restart, metadata-only key purge, physical absence and safe reopen.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-2.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `compatibility_tests/session_fence`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/fence_conformance_test.dart
```

From `.`.

```sh
dart run compatibility_tests/session_fence/run_probe.dart --lane native --target ios --device "$VF_IOS_SIMULATOR" --out "$VF_EVIDENCE_ROOT/VF1-2.03/native"
dart run compatibility_tests/session_fence/run_probe.dart --lane web-release --target web --device web-server --browser playwright-mcp --out "$VF_EVIDENCE_ROOT/VF1-2.03/web"
```

From `.`.

```sh
flutter create --no-pub --platforms=ios,web --org com.example --project-name vf1_session_probe "$VF_EVIDENCE_ROOT/VF1-2.03/fixture"
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
flutter pub get --offline
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
flutter build ios --simulator --debug --no-pub
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
xcrun simctl install "$VF_IOS_SIMULATOR" build/ios/iphonesimulator/Runner.app
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
xcrun simctl launch "$VF_IOS_SIMULATOR" com.example.vf1SessionProbe
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
xcrun simctl terminate "$VF_IOS_SIMULATOR" com.example.vf1SessionProbe
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
xcrun simctl launch "$VF_IOS_SIMULATOR" com.example.vf1SessionProbe
```

From `$VF_EVIDENCE_ROOT/VF1-2.03/fixture`.

```sh
flutter build web --release --no-pub
```

From `.`.

```sh
dart run compatibility_tests/session_fence/run_probe.dart --serve-only --port 8789 --root "$VF_EVIDENCE_ROOT/VF1-2.03/fixture/build/web"
```

With Playwright MCP, navigate to `http://127.0.0.1:8789/` and confirm shell readiness and the profile nonce. Stop the manual fixture origin and backend, then use the approved persistent automation profile process-restart method. Reopen the same URL and check that the public shell runs offline, private data remains locked and the nonce persists. Proceed only with a task-owned automation browser.

### VF1-2.04 · Fence credential writes and physical cleanup

**Milestone 2 · Owner** data. **Prerequisites** [VF1-2.02](#vf1-202--scope-fences-and-account-transition-coordinator), [VF1-2.03](#vf1-203--minimal-physical-store-and-web-restart-prototypes), [VF1-1.05](#vf1-105--canonical-official-provider-declarations)

**Allowed files** Modify `packages/vf_storage/lib/src/native_secure_storage_adapter.dart`, Modify `packages/vf_storage/lib/src/flutter_secure_storage_backend.dart`, Modify `packages/vf_storage/lib/src/preferences_adapter.dart`, Create `packages/vf_storage/lib/src/session_credential_store.dart`, Create `packages/vf_storage/test/fenced_credentials_test.dart`, Modify `packages/vf_storage/lib/vf_storage.dart`, Create `compatibility_tests/session_fence/credential_probe/README.md`, Create `compatibility_tests/session_fence/credential_probe/keychain_cas_probe.swift`, Create `compatibility_tests/session_fence/credential_probe/run_ios_probe.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-STORAGE`. GetX `GX-SESSION-01`, `GX-STORE-01`.

**Requirements** Prove backend transaction or drain, generation-owned safe key metadata, retry partial purge and preserve preferences. Raw escape hatch stays separate. Lead records chosen adapter status per target. Use a scoped native qualification fixture to exercise a token-matched, update-only Keychain candidate. Record actual target, wrong-token rejection, competing mutations, process-loss recovery and exact-key absence. Keep the provider ineligible until the full physical proof passes.

**Acceptance** Zero old keys after held write and process restart, no global secret enumeration and non-eligible providers precisely reported.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-2.04/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_storage`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/fenced_credentials_test.dart
flutter test --no-pub
```

### VF1-2.05 · Flutter teardown and private visibility

**Milestone 2 · Owner** routing. **Prerequisites** [VF1-2.02](#vf1-202--scope-fences-and-account-transition-coordinator)

**Allowed files** Create `packages/vf_flutter/lib/src/session_visibility_host.dart`, Modify `packages/vf_flutter/lib/src/vf_app.dart`, Create `packages/vf_flutter/test/session_visibility_test.dart`, Modify `packages/vf_flutter/lib/vf_flutter.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-FLUTTER`. GetX `GX-SESSION-01`, `GX-UI-01`, `GX-NAV-06`.

**Requirements** Integrate private owner attachment acknowledgement and detach/containment fallback in the existing host. Extend modal and route fixtures with no transition completion.

**Acceptance** Next frame no old pixels/semantics/focus, safe sibling scope and exact release acknowledgement.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-2.05/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/session_visibility_test.dart
flutter test --no-pub
```

### VF1-3.01 · Typed navigation and controller wiring contract

**Milestone 3 · Owner** lead. **Prerequisites** [VF1-2.01](#vf1-201--session-attachment-and-persistence-contracts), [VF1-1.03](#vf1-103--flutter-composition-host-and-facade)

**Allowed files** Modify `packages/vf_contracts/lib/src/vf_router.dart`, Modify `packages/vf_contracts/lib/src/vf_route.dart`, Create `packages/vf_contracts/lib/src/navigation_outcome.dart`, Modify `packages/vf_flutter/lib/navigation_adapter.dart`, Modify `packages/vf_flutter/lib/src/route_definition.dart`, Create `packages/vf_router/test/typed_destination_test.dart`, Modify `packages/vf_contracts/lib/vf_contracts.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-ROUTER`. GetX `GX-NAV-04`, `GX-NAV-05`, `GX-CLI-03`.

**Requirements** Define typed URL/memory/result codecs, selected mount, entry and intent identities, async guard decision and one settlement boundary. Freeze generated contract before planner writes.

**Acceptance** Public fixtures compile typed calls, validate bad inputs before build and support compatible replacement mount without GoRouter casts.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-3.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_router`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/typed_destination_test.dart
flutter test --no-pub
```

From `packages/vf_contracts`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test
```

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub
```

### VF1-3.02 · GoRouter route and guard ownership

**Milestone 3 · Owner** routing. **Prerequisites** [VF1-3.01](#vf1-301--typed-navigation-and-controller-wiring-contract), [VF1-2.05](#vf1-205--flutter-teardown-and-private-visibility), [VF1-1.05](#vf1-105--canonical-official-provider-declarations), [VF1-1.04](#vf1-104--official-and-external-declarations-and-dependency-exclusion)

**Allowed files** Modify `packages/vf_router/lib/src/go_router_adapter.dart`, Modify `packages/vf_router/lib/src/route_lifecycle_observer.dart`, Modify `packages/vf_router/lib/src/route_instance.dart`, Modify `packages/vf_router/lib/src/navigation_guard.dart`, Create `packages/vf_router/test/nested_navigation_test.dart`, Create `packages/vf_router/test/navigation_settlement_test.dart`, Modify `packages/vf_router/lib/src/go_router_mount.dart`, Modify `packages/vf_router/test/official_declaration_test.dart`, Create `packages/vf_flutter/lib/src/route_visibility.dart`, Modify `packages/vf_flutter/lib/navigation_adapter.dart`, Modify `packages/v_cli_flutter/lib/v_cli_flutter.dart`, Modify `packages/vf_router/README.md`, Modify `packages/v_cli_flutter/test/full_composition_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-ROUTER`. GetX `GX-NAV-01`, `GX-NAV-02`, `GX-NAV-03`, `GX-NAV-04`, `GX-NAV-05`, `GX-NAV-06`, `GX-NAV-07`.

**Requirements** Authorize actual chain before binds; own parents, tabs and exact exit; settle result once on rejection, replace or cancel. Validate history with separate real Web lane and preserve native escapes. The canonical Flutter mount uses VF’s URL-only history configuration. Native engine access remains explicit. Attach a portable Flutter VfRouteVisibility inherited marker to committed entries, using a stable ValueListenable<bool> updated by real entry attachment, covering route and selected branch. Generated consumers obtain visibility through the public navigation adapter without an engine cast. Lead updates the umbrella public exports so full and custom generators share VfRouteVisibility and the URL and memory codecs.

**Acceptance** Retained parent/tab IDs, wrong-type/native failure, repeated URI, cold protected links, Browser Back/Forward and content-free retirement.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-3.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_router`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/nested_navigation_test.dart test/navigation_settlement_test.dart
flutter test --no-pub
```

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub
```

From `packages/v_cli_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub
```

### VF1-3.03 · Owned controller binding and simple reactive page

**Milestone 3 · Owner** state. **Prerequisites** [VF1-3.01](#vf1-301--typed-navigation-and-controller-wiring-contract), [VF1-2.02](#vf1-202--scope-fences-and-account-transition-coordinator)

**Allowed files** Modify `packages/vf_state/lib/src/vf_controller.dart`, Modify `packages/vf_state/lib/src/vf_watch.dart`, Modify `packages/vf_state/lib/src/vf_async_write_guard.dart`, Create `packages/vf_state/test/owned_controller_test.dart`, Create `packages/vf_state/lib/src/owned_watch.dart`, Create `packages/vf_state/lib/src/owned_signal_effect.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-STATE`. GetX `GX-STATE-04`, `GX-NAV-01`, `GX-NAV-06`.

**Requirements** Keep simple .obs. Share init, emit ready once at eligible visible frame with owner still admitted, route cancels init and disposes exactly once after detachment. Preserve the legacy VfWatch widget type and lifecycle enum. Fence every presentation callback after admission closes. Route late initializer failures to the bounded diagnostic writer captured during acquisition. Fence already-subscribed computed reads at invalidation, including between admission closure and the next frame.

**Acceptance** Two generated route owners, async init held across close, hidden branch, readiness after disposal prevented.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-3.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_state`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/owned_controller_test.dart
flutter test --no-pub
```

### VF1-3.04 · Intent plan transaction and connected page generator

**Milestone 3 · Owner** CLI. **Prerequisites** [VF1-1.04](#vf1-104--official-and-external-declarations-and-dependency-exclusion), [VF1-3.01](#vf1-301--typed-navigation-and-controller-wiring-contract), [VF1-4.06](#vf1-406--modular-translations-and-typed-localization)

**Allowed files** Modify `packages/vf_cli/lib/src/project/generated_file_transaction.dart`, Modify `packages/vf_cli/lib/src/project/feature_scaffold.dart`, Create `packages/vf_cli/lib/src/project/generation_plan.dart`, Create `packages/vf_cli/lib/src/project/page_recipe.dart`, Modify `packages/vf_cli/lib/src/commands/generate_command.dart`, Create `packages/vf_cli/test/connected_generation_test.dart`, Create `packages/vf_cli/lib/generator.dart`, Create `packages/vf_cli/lib/src/commands/generator_command.dart`, Create `packages/vf_cli/lib/src/commands/plan_command.dart`, Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/project/project_generator.dart`, Modify `packages/vf_cli/lib/src/project/module_selection.dart`, Modify `packages/vf_cli/test/project_generator_test.dart`, Create `packages/vf_cli/lib/src/project/host_file_publication.dart`, Create `packages/vf_cli/test/reviewed_file_transaction_test.dart`, Modify `packages/vf_cli/pubspec.yaml`, Modify `pubspec.lock`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CLI`, `CLI-17`, `CLI-44`, `CLI-45`. GetX `GX-CLI-03`.

**Requirements** Validate shared declarative catalog and refs statically. Bind intent/pre-images/permissions, stage safely, compare realized digest, restore only command-owned writes. Page recipe uses approved typed route and DI operation. Add the initial local declarative loader and public generator entry point here. Support a local descriptor through the installed CLI before VF1-3.05. Broader distribution and authoring expansion stay in VF1-6.03. Local generator descriptor v1 is YAML with schemaVersion: 1, qualified id, input descriptors, required capability IDs, target IDs, and ordered operations. The initial closed operation tags are file.create (relative path and safe template), route.register (declared route ID/path/codec), binding.register (stable key and owner route), and dependency.propose (validated package and constraint). Unknown fields or tags, unsafe paths, unresolved capabilities and opaque hooks fail preflight. This small schema is the same for official and local extension recipes. Assign generated starter wiring to this card so the normal create entry point emits a managed route aggregate and versioned inert provider selection for planning. Bind that planning input to compiled starter source. Reject a drifted or unprovable selection before connected writes. Isolate host publication and recovery within the existing transaction executor. The lead pins the already-resolved pure Dart crypto and FFI dependencies for plan digests and native publication. A host without a proven mechanism returns a typed preflight failure for that mutation.

**Acceptance** Deterministic inert preview, fault-injection retry, no edits on unverifiable input, analyze generated page and no duplicate registration. Kill the writer after preparation and partial publish. A competing write at publication and rollback must preserve the other value with an explicit conflict. Bind intended effects and realized bytes independently.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-3.04/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/connected_generation_test.dart test/reviewed_file_transaction_test.dart
dart test
```

### VF1-3.05 · Integrated connected page and local_auth recipe

**Milestone 3 · Owner** quality. **Prerequisites** [VF1-3.02](#vf1-302--gorouter-route-and-guard-ownership), [VF1-3.03](#vf1-303--owned-controller-binding-and-simple-reactive-page), [VF1-3.04](#vf1-304--intent-plan-transaction-and-connected-page-generator)

**Allowed files** Create `compatibility_tests/connected_generation/README.md`, Create `compatibility_tests/connected_generation/verify.dart`, Create `ecosystem/local_auth_recipe/generator.yaml`, Create `ecosystem/local_auth_recipe/README.md`, Create generated output `ecosystem/local_auth_recipe/templates/**`, Create generated output `ecosystem/local_auth_recipe/examples/**`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`, `CLI-17`, `CLI-31`. GetX `GX-CLI-03`.

**Requirements** Install a staged standalone CLI, produce and exercise a page in full and compatible custom apps. Independently use the same public recipe catalog for a real but injectable external capability. The fixture driver activates the staged CLI and records these ordinary steps in the disposed external consumer: vf generator add <absolute-local-bundle>; vf generate use local-auth --dry-run --json; vf plan apply plan.json --approve <returned-plan-id>. The driver captures the exact plan in plan.json and records dependency resolution separately after the fixture dependency is explicitly allowed. Re-run the connected navigation test with the resolved public API.

**Acceptance** Native/test double and Web unsupported capability, no hooks, no implicit module installation, typed route and independent controllers work.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-3.05/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run compatibility_tests/connected_generation/verify.dart --out "$VF_EVIDENCE_ROOT/VF1-3.05"
```

### VF1-4.01 · Reactive collections and ownership

**Milestone 4 · Owner** state. **Prerequisites** [VF1-3.03](#vf1-303--owned-controller-binding-and-simple-reactive-page), [VF1-1.05](#vf1-105--canonical-official-provider-declarations)

**Allowed files** Modify `packages/vf_state/lib/src/vf_signal.dart`, Modify `packages/vf_state/lib/src/vf_watch.dart`, Create `packages/vf_state/lib/src/owned_reaction.dart`, Create `packages/vf_state/lib/src/async_state.dart`, Create `packages/vf_state/test/reactive_ownership_test.dart`, Modify `packages/vf_state/lib/vf_state.dart`, Create `packages/vf_state/lib/src/selected_watch.dart`, Modify `packages/vf_state/lib/src/vf_controller.dart`, Modify `packages/vf_state/README.md`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-STATE`. GetX `GX-STATE-01`, `GX-STATE-02`, `GX-STATE-03`, `GX-STATE-05`, `GX-STATE-06`.

**Requirements** Use Signals directly for primitives. Implement tested first-mount key selection and alias-safe changes, computed/batch/effects, resubscription, debounce/throttle, and scoped async writes.

**Acceptance** Measure rebuild count first mount, cancel/close during callback, replace source safely, suppress stale async state, resources return to baseline.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-4.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_state`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/reactive_ownership_test.dart
flutter test --no-pub
```

### VF1-4.02 · Scoped presentation and native themes

**Milestone 4 · Owner** routing. **Prerequisites** [VF1-2.05](#vf1-205--flutter-teardown-and-private-visibility), [VF1-3.02](#vf1-302--gorouter-route-and-guard-ownership), [VF1-1.04](#vf1-104--official-and-external-declarations-and-dependency-exclusion)

**Allowed files** Create `packages/vf_flutter/lib/src/presentation_host.dart`, Create `packages/vf_flutter/lib/src/scoped_presentation.dart`, Create `packages/vf_flutter/lib/src/theme_preferences.dart`, Create `packages/vf_flutter/test/owned_presentation_test.dart`, Modify `packages/vf_flutter/lib/vf_flutter.dart`, Modify `packages/vf_flutter/lib/src/vf_facade.dart`, Modify `packages/vf_core/lib/src/vf_scope.dart`, Modify `packages/vf_core/test/runtime_lifecycle_test.dart`, Create `packages/vf_flutter/lib/src/owned_dialog_route.dart`, Create `packages/vf_flutter/lib/src/owned_bottom_sheet_route.dart`, Create `packages/vf_flutter/test/support/presentation_session_backend.dart`, Modify `packages/vf_core/lib/src/session_generation.dart`, Modify `packages/vf_core/lib/src/session_authority.dart`, Modify `packages/vf_core/test/session_authority_test.dart`, Modify `packages/vf_flutter/README.md`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-FLUTTER`. GetX `GX-UI-01`, `GX-UI-02`, `GX-THEME-01`.

**Requirements** Convenient explicit app or scoped overlay handles for dialogs/sheets/snackbars, exact dismissal independent of page stack. Use native Flutter theme inheritance and persisted preference. Subscribe the installed default facade to root close settlement so a direct close releases its cached reference automatically after cleanup. Preserve core close reentrancy and avoid retaining the old runtime from the isolate default.

**Acceptance** Nested host and covered modal, once-only cleanup, cancellation and scoped snackbar queue; typed ThemeExtension on every claimed SDK lane. Verify direct default-runtime close releases the slot after cleanup, including cleanup failure, and allows a new default immediately after settlement. Session-owned app-navigator presentations contribute an exact host detach acknowledgement before account purge.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-4.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/owned_presentation_test.dart
flutter test --no-pub
```

From `packages/vf_core`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/runtime_lifecycle_test.dart test/session_authority_test.dart
dart test
```

### VF1-4.03 · HTTP named clients and auth replay

**Milestone 4 · Owner** data. **Prerequisites** [VF1-2.02](#vf1-202--scope-fences-and-account-transition-coordinator), [VF1-2.04](#vf1-204--fence-credential-writes-and-physical-cleanup), [VF1-1.05](#vf1-105--canonical-official-provider-declarations)

**Allowed files** Modify `packages/vf_http/lib/src/dio_http_client.dart`, Modify `packages/vf_http/lib/src/http_failure_mapper.dart`, Create `packages/vf_http/lib/src/session_http_refresh.dart`, Modify `packages/vf_http/lib/src/http_module.dart`, Create `packages/vf_http/test/session_http_test.dart`, Modify `packages/vf_http/lib/vf_http.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-HTTP`. GetX `GX-HTTP-01`, `GX-HTTP-02`.

**Requirements** Add per-client auth policy and audience, revision-aware single-flight refresh, portable delivery certainty, named clients, interception, progress/cancel while preserving module-local logging. Lead contract card adds portable types first.

**Acceptance** Two named clients, controlled known/unknown upload/download, rejected redirects, canceled one waiter, late refresh & receive blocked across switch.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-4.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_http`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/session_http_test.dart
dart test
```

### VF1-4.04 · Persistent cache and typed storage

**Milestone 4 · Owner** data. **Prerequisites** [VF1-2.04](#vf1-204--fence-credential-writes-and-physical-cleanup), [VF1-2.03](#vf1-203--minimal-physical-store-and-web-restart-prototypes)

**Allowed files** Modify `packages/vf_cache/lib/src/memory_cache.dart`, Create `packages/vf_cache/lib/src/persistent_cache.dart`, Create `packages/vf_cache/test/cache_policy_test.dart`, Modify `packages/vf_storage/lib/src/storage_serializer.dart`, Modify `packages/vf_storage/lib/src/storage_diagnostics.dart`, Create `packages/vf_storage/test/codec_limits_test.dart`, Modify `packages/vf_cache/lib/vf_cache.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-STORAGE`, `QA-CACHE`. GetX `GX-STORE-01`.

**Requirements** Preserve memory fast path, async persistence with scoped invalidation and stale-while-revalidate, public codec, limits, controls, and await-safe diagnostics. No required HTTP dependency.

**Acceptance** TTL fake clock, optional async closure, malformed/cyclic/size check, invalidate in flight, private storage isolation and persisted reopen.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-4.04/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cache`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/cache_policy_test.dart
dart test
```

From `packages/vf_storage`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/codec_limits_test.dart
flutter test --no-pub
```

### VF1-4.05 · Typed configuration and environment IDs

**Milestone 4 · Owner** runtime. **Prerequisites** [VF1-1.03](#vf1-103--flutter-composition-host-and-facade)

**Allowed files** Modify `packages/vf_config/lib/src/config_validator.dart`, Modify `packages/vf_config/lib/src/validated_config.dart`, Modify `packages/vf_config/lib/src/platform_identity.dart`, Create `packages/vf_config/test/environment_roles_test.dart`, Modify `packages/vf_config/test/config_validation_test.dart`, Modify `packages/vf_flutter/lib/src/flutter_bootstrap.dart`, Modify `packages/vf_flutter/test/bootstrap_test.dart`, Modify `packages/vf_flutter/test/debug_inspection_registration_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONFIG`. No direct community case.

**Requirements** Normalize app target IDs and explicit environment roles, typed public values, precedence, bounded injectable public configuration and isolated runtime/native identity. Use the portable VfTarget vocabulary for platform identity. Preserve the existing public VfPlatformTarget spelling as an alias where it compiles. Do not maintain a second target enum. Runtime config may retain built-in role defaults for local settings, but missing explicit role evidence grants neither debug inspection nor MCP, even for built-in names. Pass the observed canonical Flutter target into the bootstrap validation call before activation. Leave generated explicit role assignments to VF1-1.04 and real observed native IDs to the platform/config generation lanes.

**Acceptance** Typed roles, invalid value rejects, wrong native ID, six target vocabulary, project override and safe view, tests with fake source.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-4.05/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_config`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/environment_roles_test.dart
dart test
```

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/bootstrap_test.dart
flutter test --no-pub
```

### VF1-4.06 · Modular translations and typed localization

**Milestone 4 · Owner** localization. **Prerequisites** [VF1-1.03](#vf1-103--flutter-composition-host-and-facade), [VF1-1.05](#vf1-105--canonical-official-provider-declarations)

**Allowed files** Modify `packages/vf_i18n/lib/src/keyed_localization.dart`, Modify `packages/vf_i18n/lib/src/translation_catalog.dart`, Modify `packages/vf_i18n/lib/src/localization_module.dart`, Create `packages/vf_i18n/test/modular_catalog_test.dart`, Modify `packages/vf_i18n/pubspec.yaml`, Modify `pubspec.lock`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-I18N`. GetX `GX-I18N-01`, `GX-I18N-02`.

**Requirements** Preserve keyed runtime API, merge module catalogs, plural/fallback/locale direction and persisted theme-independent locale. Choose a tested opt-in typed path in a narrow approved fixture. Use the already locked Intl 0.20.3 package for supported plural categories, with a caret dependency in vf_i18n. Document the resolved closure and license. Compare Slang and the CLI-emitted keyed facade in an isolated fixture without adding Slang or authoring tooling to the runtime graph.

**Acceptance** Independent compile, Arabic plurals/RTL, live locale and script retention, collisions and fallback without manual codegen on ordinary apps.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-4.06/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_i18n`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/modular_catalog_test.dart
flutter test --no-pub
```

### VF1-5.01 · VfSync journal and projection contract

**Milestone 5 · Owner** lead. **Prerequisites** [VF1-2.03](#vf1-203--minimal-physical-store-and-web-restart-prototypes), [VF1-2.04](#vf1-204--fence-credential-writes-and-physical-cleanup), [VF1-4.03](#vf1-403--http-named-clients-and-auth-replay), [VF1-7.01](#vf1-701--role-aware-provider-protocol-and-safe-logger)

**Allowed files** Modify `packages/vf_contracts/lib/vf_contracts.dart`, Create `packages/vf_contracts/lib/src/sync_journal.dart`, Create `packages/vf_contracts/lib/src/sync_outcomes.dart`, Create `packages/vf_contracts/test/sync_journal_contract_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONTRACTS`. GetX `GX-SYNC-01`, `GX-STORE-01`.

**Requirements** Define stable typed command/receipt/canonical codec, fenced base revision and coverage, bounded receipt horizon, attempts and terminal/uncertain outcomes.

**Acceptance** Model fault cases for accepted state, pruned receipt and replay with no confirmed server guarantees.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-5.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_contracts`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/sync_journal_contract_test.dart
dart test
```

### VF1-5.02 · Journal correctness and serial replay

**Milestone 5 · Owner** data. **Prerequisites** [VF1-5.01](#vf1-501--vfsync-journal-and-projection-contract), [VF1-4.04](#vf1-404--persistent-cache-and-typed-storage)

**Allowed files** Create `packages/vf_core/lib/src/sync_coordinator.dart`, Create `packages/vf_core/lib/src/sync_retry_policy.dart`, Create `packages/vf_core/test/offline_sync_test.dart`, Create `packages/vf_storage/lib/src/transactional_journal.dart`, Create `packages/vf_storage/test/durable_journal_test.dart`, Modify `packages/vf_core/lib/vf_core.dart`, Modify `packages/vf_storage/lib/vf_storage.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CORE`, `QA-STORAGE`. GetX `GX-SYNC-01`, `GX-SESSION-01`, `GX-STORE-01`.

**Requirements** Use same fenced authority for accepted record and durable projection/base. One dispatch, durable attempts/clock, controlled reconciliation and conflict. Reject out-of-horizon duplicates instead of silent re-enqueue. Own the app-facing durable VfFencedStore implementation needed by the journal as part of this card. Adapt the qualified raw SQLite and IndexedDB prototype patterns without copying fixture drivers. Keep provider certification per target, and keep secret credentials out of those ordinary transactional stores. Freeze exact driver paths and dependency changes with the lead before dispatch.

**Acceptance** Interruption before/after each durable boundary, duplicate, queue quota, expired idempotency, stale base, conflict, account discard, failed job and later eligible progress.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-5.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_core`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/offline_sync_test.dart
dart test
```

From `packages/vf_storage`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/durable_journal_test.dart
flutter test --no-pub
```

### VF1-6.01 · Setup workflow and early machine framing

**Milestone 6 · Owner** CLI. **Prerequisites** [VF1-3.04](#vf1-304--intent-plan-transaction-and-connected-page-generator), [VF1-4.05](#vf1-405--typed-configuration-and-environment-ids)

**Allowed files** Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/commands/create_command.dart`, Modify `packages/vf_cli/lib/src/commands/doctor_command.dart`, Modify `packages/vf_cli/lib/src/project/project_generator.dart`, Create `packages/vf_cli/lib/src/project/project_creation_options.dart`, Create `packages/vf_cli/test/project_creation_modes_test.dart`, Create `packages/vf_cli/lib/src/commands/config_command.dart`, Create `packages/vf_cli/lib/src/commands/env_command.dart`, Create `packages/vf_cli/lib/src/commands/capability_command.dart`, Create `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_cli/test/cli_runner_test.dart`, Modify `packages/vf_cli/bin/vf.dart`, Modify `packages/vf_cli/lib/src/command_context.dart`, Modify `packages/vf_cli/lib/src/flutter/toolchain_probe.dart`, Modify `packages/vf_cli/lib/src/process_runner.dart`, Modify `packages/vf_cli/lib/src/project/generation_plan.dart`, Modify `packages/vf_cli/lib/src/project/generated_file_transaction.dart`, Modify `packages/vf_cli/lib/src/project/host_file_publication.dart`, Modify `packages/vf_cli/test/project_generator_test.dart`, Modify `packages/vf_cli/lib/src/project/environment_manifest.dart`, Modify `packages/vf_cli/lib/src/project/environment_spec.dart`, Create `packages/vf_cli/lib/src/project/managed_environment_manifest.dart`, Create `packages/vf_cli/test/managed_environment_manifest_test.dart`, Modify `packages/vf_cli/test/module_selection_test.dart`, Modify `packages/vf_cli/lib/src/project/transaction_result.dart`, Modify `packages/vf_cli/lib/src/commands/plan_command.dart`, Modify `packages/vf_cli/test/reviewed_file_transaction_test.dart`, Modify `packages/vf_cli/lib/src/commands/build_command.dart`, Modify `packages/vf_cli/lib/src/flutter/flutter_launch_environment.dart`, Modify `packages/vf_cli/lib/src/flutter/flutter_launch_plan.dart`, Create `packages/vf_cli/test/managed_launch_environment_test.dart`, Create `packages/vf_cli/lib/src/project/managed_environment_edit.dart`, Create `packages/vf_cli/test/managed_environment_edit_test.dart`, Create `packages/vf_cli/test/managed_environment_artifacts_test.dart`, Create `packages/vf_cli/test/managed_environment_workflow_test.dart`, Modify `packages/vf_config/lib/src/platform_identity.dart`, Modify `packages/vf_config/test/config_validation_test.dart`, Modify `packages/vf_cli/README.md`, Create `packages/vf_cli/lib/src/project/android_environment_patch.dart`, Create `packages/vf_cli/test/android_environment_patch_test.dart`, Modify `packages/vf_cli/lib/src/project/native_project_patcher.dart`, Create `packages/vf_cli/test/ios_environment_patch_test.dart`, Create `packages/vf_cli/lib/src/project/managed_icon_resources.dart`, Create `packages/vf_cli/test/managed_icon_resources_test.dart`, Create `packages/vf_cli/lib/src/project/project_provider_resolution.dart`, Create `packages/vf_cli/test/project_provider_resolution_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CLI`, `CLI-01–14`. GetX `GX-CLI-02`, `GX-CLI-05`.

**Requirements** Use existing args registration for human and machine contracts. Use a single precedence model and staged publication. Keep config/environment/capability operations under intent planner. Check terminal and Flutter host details without implicit installation. Frame early flag errors at the executable boundary, carry explicit option presence into the starter wizard, and share resolved Flutter tool selection between doctor and create. Use the existing reviewed executor when publishing the private staged scaffold. Add direct executable and controlled portability tests while keeping missing Windows evidence blocked.

**Acceptance** Closed stdin, EOF, Ctrl-C, help/schema parity, early malformed JSON output, unicode/spaces, no subprocess on preview, Windows wrapper gate.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-6.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/project_creation_modes_test.dart
dart test
```

From `packages/vf_config`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/config_validation_test.dart
dart test
```

### VF1-6.02 · Composed feature and individual recipes

**Milestone 6 · Owner** CLI. **Prerequisites** [VF1-6.01](#vf1-601--setup-workflow-and-early-machine-framing), [VF1-3.05](#vf1-305--integrated-connected-page-and-local_auth-recipe), [VF1-4.01](#vf1-401--reactive-collections-and-ownership), [VF1-4.05](#vf1-405--typed-configuration-and-environment-ids), [VF1-4.06](#vf1-406--modular-translations-and-typed-localization)

**Allowed files** Modify `packages/vf_cli/lib/src/commands/generate_command.dart`, Modify `packages/vf_cli/lib/src/project/feature_scaffold.dart`, Create `packages/vf_cli/lib/src/project/recipe_catalog.dart`, Create `packages/vf_cli/lib/src/project/json_model_recipe.dart`, Create `packages/vf_cli/test/official_recipes_test.dart`, Modify `packages/vf_cli/lib/generator.dart`, Modify `packages/vf_cli/lib/src/project/generation_plan.dart`, Modify `packages/vf_cli/lib/src/project/page_recipe.dart`, Modify `packages/vf_cli/lib/src/project/project_generator.dart`, Modify `packages/vf_cli/lib/src/project/module_selection.dart`, Modify `packages/vf_cli/lib/src/commands/capability_command.dart`, Modify `packages/vf_cli/lib/src/commands/generate_feature_command.dart`, Modify `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_flutter/lib/src/route_definition.dart`, Modify `packages/vf_router/lib/src/router_module.dart`, Modify `packages/vf_router/lib/src/go_router_adapter.dart`, Modify `packages/vf_router/lib/vf_router.dart`, Modify `packages/v_cli_flutter/lib/v_cli_flutter.dart`, Create `packages/vf_router/test/recipe_route_presentation_test.dart`, Modify `packages/vf_cli/pubspec.yaml`, Modify `pubspec.lock`, Modify `packages/vf_cli/lib/src/project/project_provider_resolution.dart`, Modify `packages/vf_cli/README.md`, Modify `packages/vf_router/README.md`, Modify `packages/vf_cli/test/cli_runner_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CLI`, `CLI-15–27`. GetX `GX-CLI-03`, `GX-CLI-04`.

**Requirements** Add feature/controller, page, services/repositories/models/guards/route/module/test/localization on the same operation catalog. Schema discovery, conservative inference and optional engines are explicit. Use the existing reviewed planner and shared declarative catalog for built-in recipe discovery, deterministic preview and replay. Keep runtime capability disable distinct from dependency exclusion and prove excluded package families in an independently resolved custom consumer. Reuse the existing route renderer and checked generated starter registry for bound route, controller and guard operations, preserving old starter proofs. Use the existing nested GoRouter entry ownership through the official module for parent routes and a bounded public transition choice. Format new Dart recipes in memory with the pinned host-only formatter.

**Acceptance** Analyze each generated fixture and connected feature. Check unknown inputs, JSON nested/mixed numbers, scalar/list bounds and schema coherence.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-6.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/official_recipes_test.dart
dart test
```

### VF1-6.03 · Independent declarative authoring and distribution

**Milestone 6 · Owner** ecosystem. **Prerequisites** [VF1-6.02](#vf1-602--composed-feature-and-individual-recipes), [VF1-3.05](#vf1-305--integrated-connected-page-and-local_auth-recipe), [VF1-1.04](#vf1-104--official-and-external-declarations-and-dependency-exclusion)

**Allowed files** Modify `packages/vf_cli/lib/generator.dart`, Create `packages/vf_cli/lib/src/project/extension_bundle.dart`, Modify `packages/vf_cli/lib/src/commands/generator_command.dart`, Create `packages/vf_cli/lib/src/commands/template_command.dart`, Create `packages/vf_cli/test/independent_extension_test.dart`, Modify `templates/generator/README.md`, Modify `templates/adapter/README.md`, Modify `templates/plugin/README.md`, Modify `templates/inspector/README.md`, Create `packages/vf_cli/lib/src/commands/plugin_command.dart`, Create `packages/vf_cli/lib/src/commands/adapter_command.dart`, Create `packages/vf_cli/lib/src/project/extension_distribution.dart`, Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/project/generation_plan.dart`, Modify `packages/vf_cli/lib/src/project/recipe_catalog.dart`, Modify `packages/vf_cli/lib/src/project/project_generator.dart`, Modify `packages/vf_cli/lib/src/project/project_creation_options.dart`, Modify `packages/vf_cli/lib/src/project/page_recipe.dart`, Modify `packages/vf_cli/lib/src/project/feature_scaffold.dart`, Modify `packages/vf_cli/lib/src/project/project_provider_resolution.dart`, Modify `packages/vf_cli/lib/src/commands/create_command.dart`, Modify `packages/vf_cli/lib/src/commands/generate_command.dart`, Modify `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_cli/lib/src/commands/config_command.dart`, Modify `packages/vf_cli/lib/src/commands/capability_command.dart`, Modify `templates/README.md`, Create `packages/vf_cli/lib/src/project/template_layout.dart`, Create `packages/vf_cli/lib/src/project/author_kit_scaffold.dart`, Create `packages/vf_cli/lib/src/project/external_provider_registry.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-SDK`, `QA-CLI`, `CLI-28–41`. GetX `GX-CLI-03`.

**Requirements** Keep data-only schemas, local/digest-pinned distributed artifacts, required provider ports and composition, explicit effect trust. Use same contract for official and external recipes. Supply documented plugin/router/inspector extension seams.

**Acceptance** Independent layout and integration bundles work in staged project; invalid/duplicate descriptors and hooks rejected before mutation; pinned distribution verified locally.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-6.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/independent_extension_test.dart
dart test
```

### VF1-6.04 · Project impact and proof-gated maintenance

**Milestone 6 · Owner** CLI. **Prerequisites** [VF1-6.02](#vf1-602--composed-feature-and-individual-recipes), [VF1-6.03](#vf1-603--independent-declarative-authoring-and-distribution)

**Allowed files** Create `packages/vf_cli/lib/src/commands/project_command.dart`, Create `packages/vf_cli/lib/src/project/reference_impact.dart`, Create `packages/vf_cli/test/project_impact_test.dart`, Modify `packages/vf_cli/lib/src/commands/plan_command.dart`, Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/project/generation_plan.dart`, Create `packages/vf_cli/lib/src/project/dependency_resolution.dart`, Modify `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_cli/pubspec.yaml`, Modify `pubspec.lock`, Modify `packages/vf_cli/README.md`, Modify `packages/vf_cli/lib/src/project/generated_file_transaction.dart`, Modify `packages/vf_cli/lib/src/project/transaction_result.dart`, Modify `packages/vf_cli/lib/src/project/module_selection.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `CLI-42–45`. GetX `GX-CLI-01`, `GX-CLI-03`.

**Requirements** Read-only inventory of exact declarations/references and uncertainty. Implement narrow checked rename/remove only where ownership and complete safety proven. Unknown ordinary code uses editor path.

**Acceptance** Affected/safe paths correct, preserve edited neighbor, fail ambiguous overwrite, exercise restart and no assumed success.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-6.04/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/project_impact_test.dart
dart test
```

### VF1-6.05 · Run, build and test platform dispatch

**Milestone 6 · Owner** CLI. **Prerequisites** [VF1-6.01](#vf1-601--setup-workflow-and-early-machine-framing), [VF1-6.04](#vf1-604--project-impact-and-proof-gated-maintenance)

**Allowed files** Modify `packages/vf_cli/lib/src/commands/run_command.dart`, Modify `packages/vf_cli/lib/src/commands/build_command.dart`, Create `packages/vf_cli/lib/src/commands/test_command.dart`, Modify `packages/vf_cli/lib/src/flutter/flutter_launch_plan.dart`, Create `packages/vf_cli/test/workflow_dispatch_test.dart`, Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/flutter/flutter_process.dart`, Modify `packages/vf_cli/lib/src/flutter/toolchain_probe.dart`, Modify `packages/vf_cli/lib/src/flutter/flutter_machine_output.dart`, Modify `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_cli/test/cli_runner_test.dart`, Modify `packages/vf_cli/README.md`, Modify `packages/vf_cli/test/flutter_launch_plan_test.dart`, Modify `packages/vf_cli/test/managed_launch_environment_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CLI`, `CLI-46–48`. GetX `GX-SDK-01`, `GX-CLI-02`.

**Requirements** Use pinned selected Flutter executor and approved host target matrix. CLI computes exact environment, mode, device and artifact; child output separated. Windows argument behavior proven on runner before enabling claims.

**Acceptance** Fake argv tests, real selected run on allowed host, typed blocked tools/modes, Ctrl-C and machine framing, no signing auto install.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-6.05/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/workflow_dispatch_test.dart
dart test
```

### VF1-7.01 · Role-aware provider protocol and safe logger

**Milestone 7 · Owner** lead. **Prerequisites** [VF1-1.02](#vf1-102--composition-registry-and-syncasync-di), [VF1-2.01](#vf1-201--session-attachment-and-persistence-contracts), [VF1-3.01](#vf1-301--typed-navigation-and-controller-wiring-contract), [VF1-4.05](#vf1-405--typed-configuration-and-environment-ids)

**Allowed files** Modify `packages/vf_contracts/lib/src/diagnostic_reader.dart`, Create `packages/vf_contracts/lib/src/diagnostic_authorization.dart`, Create `packages/vf_contracts/lib/src/diagnostic_field_policy.dart`, Modify `packages/vf_diagnostics/lib/src/redaction_policy.dart`, Modify `packages/vf_diagnostics/lib/src/snapshot_registry.dart`, Modify `packages/vf_diagnostics/lib/src/event_buffer.dart`, Modify `packages/vf_logger/lib/src/vf_logger.dart`, Create `packages/vf_diagnostics/test/role_paging_policy_test.dart`, Create `packages/vf_logger/test/sink_isolation_test.dart`, Modify `packages/vf_contracts/lib/vf_contracts.dart`, Modify `packages/vf_contracts/lib/src/diagnostic_identity.dart`, Modify `packages/vf_flutter/test/bootstrap_test.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-DIAG`, `QA-LOGGER`. GetX `GX-PERF-01`.

**Requirements** Freeze role-aware protocol, canonical normalization and safe field grammar. Bounded admission, debounce slow repeats and mailboxes, exact cursor and gap semantics. Retain metric cardinality limits and avoid lazy resolution. Verify the existing Flutter log boundary with the approved fixed label for undeclared app text.

**Acceptance** Cross-export planted secret fixture and caps, stale cursor, filter/gap page, slow inspector startup, no second invocation outstanding, throwing sink isolates.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-7.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_diagnostics`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/role_paging_policy_test.dart
dart test
```

From `packages/vf_logger`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/sink_isolation_test.dart
dart test
```

From `packages/vf_contracts`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test
```

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/bootstrap_test.dart
flutter test --no-pub
```

### VF1-7.02 · Flutter role registration and owner projections

**Milestone 7 · Owner** observability. **Prerequisites** [VF1-7.01](#vf1-701--role-aware-provider-protocol-and-safe-logger), [VF1-4.01](#vf1-401--reactive-collections-and-ownership), [VF1-4.02](#vf1-402--scoped-presentation-and-native-themes), [VF1-5.02](#vf1-502--journal-correctness-and-serial-replay), [VF1-4.05](#vf1-405--typed-configuration-and-environment-ids)

**Allowed files** Modify `packages/vf_flutter/lib/src/flutter_bootstrap.dart`, Modify `packages/vf_flutter/lib/src/diagnostics/scope_inspection.dart`, Create `packages/vf_flutter/test/vf1_runtime_inspection_test.dart`, Modify `packages/vf_flutter/lib/src/diagnostics/debug_inspection_registration.dart`, Modify `packages/vf_flutter/lib/src/diagnostics/inspection_dispatcher.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-FLUTTER`, `QA-DIAG`. No direct community case.

**Requirements** Use one explicit role-aware dispatcher over verified runtime; collect bounded safe metadata through provider hooks for all approved scopes, lifecycle and operations. Role opt-in excludes MCP and capture.

**Acceptance** Development/staging attach, renamed production variants, closed runtime, no lazy constructor or raw private data, endpoint omission by mode.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-7.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/vf1_runtime_inspection_test.dart
flutter test --no-pub
```

### VF1-7.03 · Host JSONL, permissions and diagnostic CLI

**Milestone 7 · Owner** observability. **Prerequisites** [VF1-7.01](#vf1-701--role-aware-provider-protocol-and-safe-logger), [VF1-6.05](#vf1-605--run-build-and-test-platform-dispatch)

**Allowed files** Modify `packages/vf_cli/lib/src/inspection/session_protocol.dart`, Modify `packages/vf_cli/lib/src/inspection/session_store.dart`, Modify `packages/vf_cli/lib/src/inspection/jsonl_capture.dart`, Create `packages/vf_cli/lib/src/inspection/private_host_storage.dart`, Modify `packages/vf_cli/lib/src/commands/run_log_capture.dart`, Modify `packages/vf_cli/lib/src/commands/inspect_command.dart`, Create `packages/vf_cli/lib/src/commands/logs_command.dart`, Create `packages/vf_cli/lib/src/commands/diagnose_command.dart`, Create `packages/vf_cli/test/host_capture_policy_test.dart`, Create `packages/vf_cli/lib/src/commands/trace_command.dart`, Create `packages/vf_cli/lib/src/commands/report_command.dart`, Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/inspection/session_reader.dart`, Modify `packages/vf_cli/lib/src/inspection/vm_service_session.dart`, Modify `packages/vf_cli/lib/src/inspection/session_descriptor.dart`, Modify `packages/vf_cli/lib/src/inspection/session_manifest.dart`, Modify `packages/vf_cli/lib/src/inspection/session_publisher.dart`, Create `packages/vf_cli/lib/src/commands/devtools_command.dart`, Modify `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_cli/lib/src/inspection/inspection_exception.dart`, Modify `packages/vf_cli/test/inspect_command_test.dart`, Modify `packages/vf_cli/test/inspection_protocol_test.dart`, Modify `packages/vf_cli/test/session_selection_test.dart`, Modify `packages/vf_cli/test/jsonl_capture_test.dart`, Modify `packages/vf_cli/test/managed_launch_environment_test.dart`, Modify `packages/vf_cli/README.md`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-DIAG`, `QA-CLI`, `CLI-49–55`. No direct community case.

**Requirements** Share opened-handle checks, secure per host descriptor/captures and retained logs. Add bounded explain/snapshot/trace/report with stable errors and exact session selection. Native Windows acceptance is a separate task.

**Acceptance** Capture rotation, interrupted manifest, proof of valid reopened closed capture, no production capture, exact reader failures, JSON stdout.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-7.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/host_capture_policy_test.dart
dart test
```

### VF1-7.04 · MCP bound and targeted reading

**Milestone 7 · Owner** observability. **Prerequisites** [VF1-7.01](#vf1-701--role-aware-provider-protocol-and-safe-logger), [VF1-7.03](#vf1-703--host-jsonl-permissions-and-diagnostic-cli)

**Allowed files** Modify `packages/vf_mcp/lib/src/inspection_tools.dart`, Modify `packages/vf_mcp/lib/src/mcp_config.dart`, Modify `packages/vf_mcp/lib/src/mcp_server.dart`, Create `packages/vf_mcp/test/role_aware_mcp_test.dart`, Modify `packages/vf_cli/lib/src/commands/mcp_serve_command.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-MCP`, `CLI-55`. No direct community case.

**Requirements** Use the verified role-aware reader with no scopes or selectors that bypass authorization. Add targeted owner/event/trace discovery with paged bounded read-only results. STDIO protocol only.

**Acceptance** Reject production and invalid identity before data even empty, staged independent handshakes, known operations and no unsafe tools.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-7.04/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_mcp`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/role_aware_mcp_test.dart
dart test
```

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/inspect_command_test.dart test/session_selection_test.dart
dart test
```

### VF1-7.05 · DevTools live views and parity oracle

**Milestone 7 · Owner** observability. **Prerequisites** [VF1-7.01](#vf1-701--role-aware-provider-protocol-and-safe-logger), [VF1-7.02](#vf1-702--flutter-role-registration-and-owner-projections), [VF1-7.03](#vf1-703--host-jsonl-permissions-and-diagnostic-cli), [VF1-7.04](#vf1-704--mcp-bound-and-targeted-reading)

**Allowed files** Modify `tool/vf_devtools_app/lib/inspection_view.dart`, Modify `tool/vf_devtools_app/lib/src/vm_service_inspection_gateway.dart`, Create `tool/vf_devtools_app/test/vf1_inspection_view_test.dart`, Modify `packages/vf_devtools/README.md`, Create `integration_tests/vf1/verify_inspection.dart`, Create `integration_tests/vf1/inspection_evidence_test.dart`, Create generated output `packages/vf_devtools/extension/devtools/build/**`, Modify `tool/vf_devtools_app/lib/src/session_handshake.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-DEVTOOLS`. No direct community case.

**Requirements** Build Overview, Ownership and Operations over same protocol and explicit gaps. New parity oracle matches exact identity, safe fields and artifacts. Keep carrier dev-only and prior D30 verifier untouched. Package the existing DevTools extension into the private staging copy and validate the actual carrier, then hand that digest to target discovery checks.

**Acceptance** Open discovered extension in real consumer later; new verifier rejects mismatched fields/identity and sees gaps, clips and denied role. Record SHA-256 of the staged carrier build tree and the resolved carrier path in the consumer dev graph. Run existing stock discovery against the independent consumer with the staged dev-only carrier. Assert its loaded manifest and served entry bytes match the sealed carrier. No production dependency edge.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-7.05/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `tool/vf_devtools_app`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/inspection_view_test.dart test/vf1_inspection_view_test.dart
```

From `.`.

```sh
dart run integration_tests/vf1/inspection_evidence_test.dart
```

From `tool/vf_devtools_app`.

```sh
flutter build web --release --no-tree-shake-icons --output=../../packages/vf_devtools/extension/devtools/build
dart run devtools_extensions validate --package=../../packages/vf_devtools
```

From `packages/vf_devtools`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart run test/config_smoke_test.dart
```

From `.`.

```sh
dart run compatibility_tests/inspection/verify_devtools_discovery.dart --project "$VF_DEVTOOLS_CONSUMER" --extension vf_devtools --expected-marker VF-DEVTOOLS-EXTENSION-v1 --json
```

### VF1-7.06 · Composition-aware AI and framework docs

**Milestone 7 · Owner** docs. **Prerequisites** [VF1-6.03](#vf1-603--independent-declarative-authoring-and-distribution), [VF1-7.03](#vf1-703--host-jsonl-permissions-and-diagnostic-cli), [VF1-7.04](#vf1-704--mcp-bound-and-targeted-reading)

**Allowed files** Create `packages/vf_cli/lib/src/project/ai_guidance_generator.dart`, Create `packages/vf_cli/test/ai_guidance_test.dart`, Modify `docs/observability/README.md`, Modify `templates/modular/README.md`, Create `packages/vf_cli/lib/src/commands/ai_command.dart`, Modify `packages/vf_cli/lib/src/cli_runner.dart`, Modify `packages/vf_cli/lib/src/project/generation_plan.dart`, Modify `packages/vf_cli/lib/src/commands/plan_command.dart`, Modify `packages/vf_cli/lib/src/commands/commands_command.dart`, Modify `packages/vf_cli/lib/src/project/project_generator.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `CLI-56`, `QA-CLI`. No direct community case.

**Requirements** Render supported commands/capability guidance from public registry and template. Show safe VF read-only inspection, no raw eval or private shortcuts. Check generated doc writes against user files.

**Acceptance** Independent agent performs create/generate/modify/run/test/inspect with public commands and records session evidence.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-7.06/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_cli`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/ai_guidance_test.dart
dart test
```

### VF1-8.01 · Public isolated conformance and independent consumers

**Milestone 8 · Owner** quality. **Prerequisites** [VF1-3.05](#vf1-305--integrated-connected-page-and-local_auth-recipe), [VF1-4.05](#vf1-405--typed-configuration-and-environment-ids), [VF1-5.02](#vf1-502--journal-correctness-and-serial-replay), [VF1-6.03](#vf1-603--independent-declarative-authoring-and-distribution), [VF1-7.05](#vf1-705--devtools-live-views-and-parity-oracle), [VF1-4.06](#vf1-406--modular-translations-and-typed-localization), [VF1-1.04](#vf1-104--official-and-external-declarations-and-dependency-exclusion)

**Allowed files** Modify `packages/vf_testing/lib/vf_testing.dart`, Modify `packages/vf_testing/lib/src/navigation_conformance.dart`, Create `packages/vf_testing/lib/src/provider_conformance.dart`, Create `packages/vf_testing/test/vf1_conformance_test.dart`, Modify `compatibility_tests/composition/verify_consumer_graphs.dart`, Modify `compatibility_tests/reference_router/test/navigation_conformance_test.dart`, Create `packages/vf_flutter/lib/testing.dart`, Create `compatibility_tests/consumer_acceptance/run_conformance.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-TESTING`, `QA-CONSUMERS`, `QA-UMBRELLA`. GetX `GX-TEST-01`, `GX-SDK-01`.

**Requirements** Expand small public fixtures across actual provider contracts. Check resolver isolation, controlled clock, stale cancellation, typed error behavior and resource teardown in independent consumers with normal resolution.

**Acceptance** Two runtimes, actual selected providers, exact closure all three compositions and per-feature exclusion, no private imports or dependency overrides. The staging driver creates those exact independent app directories. Its manifest verifies each additional omission and replacement under the candidate graph policy.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-8.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `packages/vf_testing`.

```sh
dart pub get --offline
dart fix --apply
dart format .
dart analyze
dart test test/vf1_conformance_test.dart
dart test
```

From `.`.

```sh
dart run compatibility_tests/composition/run_graph_matrix.dart --out "$VF_EVIDENCE_ROOT/VF1-8.01/graphs"
dart run compatibility_tests/consumer_acceptance/run_conformance.dart --out "$VF_EVIDENCE_ROOT/VF1-8.01"
```

From `.`.

```sh
dart run compatibility_tests/composition/verify_consumer_graphs.dart "$VF_EVIDENCE_ROOT/VF1-8.01/graphs/full" "$VF_EVIDENCE_ROOT/VF1-8.01/graphs/minimal" "$VF_EVIDENCE_ROOT/VF1-8.01/graphs/custom-no-http-router"
```

From `packages/vf_flutter`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub
```

### VF1-8.02 · Commerce and thin framework fixtures

**Milestone 8 · Owner** quality. **Prerequisites** [VF1-5.02](#vf1-502--journal-correctness-and-serial-replay), [VF1-6.05](#vf1-605--run-build-and-test-platform-dispatch), [VF1-7.06](#vf1-706--composition-aware-ai-and-framework-docs), [VF1-8.01](#vf1-801--public-isolated-conformance-and-independent-consumers)

**Allowed files** Modify `examples/ecommerce/README.md`, Create `examples/ecommerce/pubspec.yaml`, Create `examples/ecommerce/lib/main.dart`, Create `examples/ecommerce/lib/app/vf_commerce_app.dart`, Create `examples/ecommerce/test/framework_journey_test.dart`, Create `examples/ecommerce/integration_test/commerce_journey_test.dart`, Create `integration_tests/vf1/commerce_backend.dart`, Create `integration_tests/vf1/run_consumers.dart`, Create `integration_tests/vf1/README.md`, Create `examples/ecommerce/lib/features/catalog/catalog_module.dart`, Create `examples/ecommerce/lib/features/session/session_module.dart`, Create `examples/ecommerce/lib/features/cart/cart_module.dart`, Create `examples/ecommerce/lib/features/orders/orders_module.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`. GetX `GX-SESSION-01`, `GX-SYNC-01`, `GX-NAV-04`.

**Requirements** Use generated public composition. Deterministic catalog/auth/cart/favorites and order history, language/theme, offline restart, protected nav and recovery with minimal product logic. Compose immutable mock scenario cases. Lead allowlists added planned feature file groups separately before assigning.

**Acceptance** Unit/widget and integrated result, safe storage and account reset, connected CLI defaults, deterministic replay and same-session observation.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-8.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `examples/ecommerce`.

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/framework_journey_test.dart
```

From `.`.

```sh
dart run integration_tests/vf1/run_consumers.dart --out "$VF_EVIDENCE_ROOT/VF1-8.02"
```

### VF1-9.01 · Primary app targets and exact mode artifacts

**Milestone 9 · Owner** compatibility. **Prerequisites** [VF1-8.02](#vf1-802--commerce-and-thin-framework-fixtures), [VF1-7.05](#vf1-705--devtools-live-views-and-parity-oracle)

**Allowed files** Create `integration_tests/vf1/cases.json`, Create `integration_tests/vf1/verify_evidence.dart`, Modify `integration_tests/vf1/README.md`, Create `docs/testing/vf-1.0-primary-platforms.md`, Create `integration_tests/vf1/run_primary.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`. GetX `GX-SDK-01`.

**Requirements** Execute chosen Android physical, booted iOS simulator and Playwright Web. Record release/profile artifacts and runtime separately, roles and CLI entries. Use iOS signed only if authorized. The Web driver starts loopback and emits an explicit URL, lifecycle and expected mode for the Playwright MCP agent. The agent records browser action/evidence separately and must observe the page. A missing or offline physical-signed iOS device gets a blocked record rather than an implicit simulator fallback.

**Acceptance** Complete primary Commerce and Android app rows. Artifact and runtime modes are independent. Missing resource recorded BLOCKED. A missing required runner produces a case record with status BLOCKED, runner, target, SDK/mode and missing prerequisite. The lane command exits nonzero (78 reserved for unavailable environment). Working sublanes still report separately.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-9.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run integration_tests/vf1/run_primary.dart --target android --device "$VF_ANDROID_DEVICE" --out "$VF_EVIDENCE_ROOT/VF1-9.01/android"
dart run integration_tests/vf1/run_primary.dart --target ios --lane simulator-unsigned --device "$VF_IOS_SIMULATOR" --out "$VF_EVIDENCE_ROOT/VF1-9.01/ios-simulator"
dart run integration_tests/vf1/run_primary.dart --target web --device web-server --browser playwright-mcp --out "$VF_EVIDENCE_ROOT/VF1-9.01/web"
```

From `.`.

```sh
dart run integration_tests/vf1/run_primary.dart --target ios --lane physical-signed --device "$VF_IOS_PHYSICAL" --out "$VF_EVIDENCE_ROOT/VF1-9.01/ios-signed"
```

### VF1-9.02 · Desktop and CLI host matrix

**Milestone 9 · Owner** compatibility. **Prerequisites** [VF1-8.01](#vf1-801--public-isolated-conformance-and-independent-consumers), [VF1-8.02](#vf1-802--commerce-and-thin-framework-fixtures), [VF1-7.05](#vf1-705--devtools-live-views-and-parity-oracle), [VF1-6.05](#vf1-605--run-build-and-test-platform-dispatch)

**Allowed files** Create `integration_tests/vf1/desktop_smoke_test.dart`, Create `integration_tests/vf1/host_command_matrix.dart`, Create `docs/testing/vf-1.0-desktop-hosts.md`, Create `integration_tests/vf1/run_desktop.dart`, Create `integration_tests/vf1/run_compatibility.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`, `QA-CLI`. GetX `GX-SDK-01`, `GX-CLI-02`, `GX-CLI-05`.

**Requirements** Verify real macOS/Windows/Linux app debug/release and separate Dart-only CLI on all three. Actual Windows ACL, opened handles and crash recovery, host argv and Unicode; qualify GUI and newer SDK on separate authorized runners. Host work uses one case record per host and target, and independent lanes continue when one is blocked.

**Acceptance** Host/target/mode exact evidence per lane; include authorized JSONL/CLI/DevTools/MCP across all targets. Preserve BLOCKED lanes. A missing required runner produces a case record with status BLOCKED, runner, target, SDK/mode and missing prerequisite. The lane command exits nonzero (78 reserved for unavailable environment). Working sublanes still report separately.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-9.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run integration_tests/vf1/host_command_matrix.dart --host "$VF_HOST" --out "$VF_EVIDENCE_ROOT/VF1-9.02/host-$VF_HOST"
dart run integration_tests/vf1/run_desktop.dart --target "$VF_HOST" --out "$VF_EVIDENCE_ROOT/VF1-9.02/app-$VF_HOST"
dart run integration_tests/vf1/run_compatibility.dart --sdk-lane "$VF_SDK_LANE" --host "$VF_HOST" --out "$VF_EVIDENCE_ROOT/VF1-9.02/sdk-$VF_SDK_LANE-$VF_HOST"
```

### VF1-9.03 · Generated IDE and Makefile verification

**Milestone 9 · Owner** compatibility. **Prerequisites** [VF1-6.05](#vf1-605--run-build-and-test-platform-dispatch), [VF1-8.02](#vf1-802--commerce-and-thin-framework-fixtures)

**Allowed files** Create `integration_tests/vf1/ide_workflows.dart`, Create `docs/testing/vf-1.0-ide.md`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`. GetX `GX-SDK-01`.

**Requirements** Reuse generated run entries and actual sessions across envs. Record editor version, device, launch method, env, runtime and shutdown. Keep VS Code missing evidence blocked without stalling IntelliJ.

**Acceptance** Match original deferred iOS/Web IDE and applicable Android IDs. Execute IntelliJ and VS Code on qualified lanes; make smoke uses same launch selection. A missing required runner produces a case record with status BLOCKED, runner, target, SDK/mode and missing prerequisite. The lane command exits nonzero (78 reserved for unavailable environment). Working sublanes still report separately.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-9.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run integration_tests/vf1/ide_workflows.dart --ide intellij --out "$VF_EVIDENCE_ROOT/VF1-9.03/intellij"
dart run integration_tests/vf1/ide_workflows.dart --ide vscode --out "$VF_EVIDENCE_ROOT/VF1-9.03/vscode"
dart run integration_tests/vf1/ide_workflows.dart --ide make --out "$VF_EVIDENCE_ROOT/VF1-9.03/make"
```

### VF1-10.01 · Regression closure and reproducible benchmarks

**Milestone 10 · Owner** quality. **Prerequisites** [VF1-8.01](#vf1-801--public-isolated-conformance-and-independent-consumers), [VF1-8.02](#vf1-802--commerce-and-thin-framework-fixtures), [VF1-1.00](#vf1-100--pin-runnable-mvp-baseline)

**Allowed files** Modify `benchmarks/README.md`, Create `benchmarks/run_vf_benchmarks.dart`, Create `benchmarks/benchmark_case.dart`, Modify `regression_tests/getx/README.md`, Modify `docs/research/getx-issue-coverage.json`, Create `docs/testing/vf-1.0-regressions.md`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `BENCH`. GetX `GX-PERF-01`.

**Requirements** Capture actual raw reproducible candidate vs MVP. Add equivalent GetX/Riverpod/Bloc/Provider cells only when matched. Trace every tracker case to behavior and evidence, P0 proof and P1 owner decision where needed.

**Acceptance** Reproducible raw p50/p95 and retained resources. Record actual regression cases available in package and initial target runs. Outstanding target cases remain open until the release gate.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-10.01/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run benchmarks/run_vf_benchmarks.dart --baseline "$VF_EVIDENCE_ROOT/VF1-1.00/mvp" --out "$VF_EVIDENCE_ROOT/VF1-10.01"
```

### VF1-10.02 · Release candidate review, documentation and artifacts

**Milestone 10 · Owner** lead. **Prerequisites** [VF1-10.03](#vf1-1003--integrated-release-evidence-gate)

**Allowed files** Modify `docs/release/README.md`, Create `docs/release/vf-1.0-candidate.md`, Modify `README.md`, Modify `STATUS.md`, Modify `ROADMAP.md`, Modify `docs/designs/vf_ecosystem/public-api.md`, Create `docs/release/verify_candidate.dart`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`. No direct community case.

**Requirements** Verify independently solved packages, supported symbols and semantic versioning, notices, changelog, release mode security, archive provenance, distribution plan and AI docs. Keep external publication independently authorized.

**Acceptance** Required target/host/security/release checks documented and executed or blocked; exact response lists risks and remaining approvals.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-10.02/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run docs/release/verify_candidate.dart --evidence "$VF_EVIDENCE_ROOT" --out "$VF_EVIDENCE_ROOT/VF1-10.02"
```

### VF1-10.03 · Integrated release evidence gate

**Milestone 10 · Owner** lead. **Prerequisites** [VF1-9.01](#vf1-901--primary-app-targets-and-exact-mode-artifacts), [VF1-9.02](#vf1-902--desktop-and-cli-host-matrix), [VF1-9.03](#vf1-903--generated-ide-and-makefile-verification), [VF1-10.01](#vf1-1001--regression-closure-and-reproducible-benchmarks), [VF1-6.04](#vf1-604--project-impact-and-proof-gated-maintenance)

**Allowed files** Modify `integration_tests/vf1/verify_evidence.dart`, Create `docs/testing/vf-1.0-release-gate.md`. **Excluded** All unlisted checkout paths. Shared exports, manifests, lockfile and STATUS.md require the lead.

**Public contracts and evidence IDs** `QA-CONSUMERS`. GetX `GX-SDK-01`, `GX-PERF-01`.

**Requirements** Reconcile all coverage and requirement dispositions, exact gates and blocker records. Verify processes and artifact identity. Request only material release decisions.

**Acceptance** 14 P0 passes, 17 P1 passing or explicitly accepted, P2 proof scope, all targets/hosts and mandatory security passes. Unknown or unavailable is blocked.

**Evidence and handoff** `$VF_EVIDENCE_ROOT/VF1-10.03/`. Lead and a different reviewer check the allowlist, contracts, commands and evidence. Missing required resources block that lane. Other ready cards proceed.

**Verification commands**

From `.`.

```sh
dart run integration_tests/vf1/verify_evidence.dart --cases integration_tests/vf1/cases.json --evidence "$VF_EVIDENCE_ROOT" --release-gate
```
