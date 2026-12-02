# VF 1.0 package dependency graph

**Status** Section 1 boundaries approved and Section 6 static graph audit recorded. The baseline column records direct production dependencies in the checked-out manifests. Independent candidate solves and release closures remain verification gates.

An arrow in a diagram means the source depends on the target. The table lists VF package edges individually. Flutter and external engines are listed where they clarify the boundary. The umbrella is a convenience preset for app consumers. The workspace, test fixtures and example apps are evidence consumers of the public packages.

```mermaid
flowchart LR
    App["App composition root"] --> Optional["Selected VF providers or external adapters"]
    App --> Foundation["vf_flutter bootstrap"]
    Foundation --> Core["vf_core ownership and optional coordination"]
    Foundation --> FoundationServices["vf_config, vf_logger, vf_diagnostics"]
    Optional --> Contract["vf_contracts portable API"]
    Optional --> Core
    Core --> Contract
    FoundationServices --> Contract
    CLI["vf_cli and public generation plan"] --> Contract
    CLI --> HostMCP["vf_mcp host library"]
    HostMCP --> Contract
    App -. "development-only packaging" .-> DevTools["vf_devtools assets"]
    Testing["vf_testing conformance"] --> Core
```

| Package | Direct VF edges in checkout | Proposed responsibility and edges |
| --- | --- | --- |
| `vf_contracts` | None | Portable service ports, typed capability identity, cancellation, diagnostic metadata, and session, durable store and sync contracts. Zero Flutter or VF implementation edges. |
| `vf_core` | `vf_contracts` | Graph, scopes, DI, provider selection and owner lifecycle. Optional session and sync coordination libraries use injected portable ports and start only when explicitly declared. Zero engine, Flutter and tooling edges. |
| `vf_config` | `vf_contracts` | Typed config validation and app/environment inputs. |
| `vf_diagnostics` | `vf_contracts` | Bounded registered providers, snapshots, sequence and redaction policy. |
| `vf_logger` | `vf_contracts` | Structured logger and sinks. |
| `vf_flutter` | `vf_config`, `vf_contracts`, `vf_core`, `vf_diagnostics`, `vf_logger` | Flutter bootstrap and ownership bindings, app facade and Flutter adapter mounts. Uses Flutter SDK. Optional engines, CLI, devtools and tests remain outside this closure. |
| `vf_state` | `vf_contracts`, `vf_core` | Signals and Flutter integration, route/widget-owned controllers, declaration factory and observation contributor. Keep the observation boundary injectable. |
| `vf_router` | `vf_contracts`, `vf_core`, `vf_flutter` | GoRouter Flutter adapter, route ownership, and canonical navigator/mount providers. |
| `vf_dio` | `vf_contracts`, `vf_core` | Dio provider, HTTP policy and scoped refresh/replay cooperation. Keep it pure Dart. |
| `vf_i18n` | `vf_contracts`, `vf_flutter` | Flutter localization and canonical language capability. Typed translation and templates use separate opt-in tooling decisions. |
| `vf_storage` | `vf_contracts`, `vf_flutter` | Storage settings, credentials and durable backing adapters. The current drivers are `shared_preferences` and `flutter_secure_storage`. Independently selectable runtime declarations may reside in the same package. |
| `vf_cache` | `vf_contracts` | Cache policy and official provider. **Proposed VF edge** allow a direct `vf_core` dependency if the module declaration uses `VfModule`. Keep transport and persistent storage behind injected ports. |
| `v_cli_flutter` | `vf_contracts`, `vf_flutter`, `vf_state`, `vf_router`, `vf_dio`, `vf_storage`, `vf_cache`, `vf_i18n` | Compose provider declarations in the full preset. Offer the curated app API. |
| `vf_testing` | `vf_contracts`, `vf_core` | Dev-only consumer tools, scheduling fixtures and reusable conformance. Check the standalone pure Dart closure. |
| `vf_cli` | `vf_contracts`, `vf_mcp` | Host-only CLI, public declarative generator API and transaction. No Flutter SDK package edge. The Flutter executable is an external process when requested. |
| `vf_mcp` | `vf_contracts` | Host authorization and read-only tool transport. |
| `vf_devtools` | None | Development asset carrier. Share the inspection protocol without putting Flutter tooling into app production dependencies. |

The proposal adds no published packages or selected external dependencies in this section. Candidate storage engines and other optional authoring tools require evidence and review before any package changes. The proposed `vf_cache` internal route to core is a design allowance, subject to validating the standalone cache and composition graphs.

## Closure and ownership checks

The package manifest audit is acyclic and the CLI and testing closures have no Flutter SDK edge. The [current workspace checker](../../../tool/workspace_check.dart) does not yet enforce all approved boundaries. Include `vf_testing` in its pure Dart rules, narrow its VF allowlist, and remove the unused `vf_state` to `vf_flutter` allowance as part of composition verification. The public [Flutter entry point](../../../packages/vf_flutter/lib/vf_flutter.dart) already exports `VfModule` for `vf_i18n` and `vf_storage`. The module declarations can reuse that edge.

- Resolve isolated pure Dart core, Dart CLI, minimal Flutter, direct and generated full, and custom external consumers. Distinguish direct declarations, transitive runtime dependencies and development dependencies.
- For each official excluded feature, verify the package and its exclusive dependencies are absent under an otherwise comparable composition. Replace HTTP, routing and each independently selectable service through the same provider contract. A selected capability can still require a shared package. Record the retained edge and confirm the declared installation promise.
- Provider factories use validated constructor inputs and portable diagnostic ports. Keep authoring, tests and inspection clients outside production app graphs. The explicit Flutter testing bridge has no `flutter_test` dependency. Confirm dev tooling is development-only in a generated app. The selected app UI library is an app choice; the minimal facade has no mandatory UI kit or optional engine import.
- The application composition root binds the cross-package roles through typed capabilities or constructor ports. Multiple independently replaceable services use separate runtime declarations even when their implementations ship together. Canonical feature entry points own implementation and metadata. Runtime modules have no dependency on the umbrella or other optional engines.
- Require a directed acyclic runtime package graph and an installed standalone CLI with Dart alone. Compare actual resolved closures before accepting the mount, opt-in sync placement or storage provider change.

[Section 1](design_draft.md#section-1-core-architecture-package-boundaries-canonical-composition-and-public-contracts) · [API inventory](public-api.md) · [Acceptance policy](vf-1.0-acceptance.md)
