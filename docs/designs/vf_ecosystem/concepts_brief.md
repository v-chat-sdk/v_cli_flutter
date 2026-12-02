# VF framework and ecosystem completion

The community plugin SDK and command scope in this design baseline was superseded by [RFC 0007](../../../rfcs/0007-community-adapters.md). Current authoring uses ordinary adapter packages and typed module declarations.

- **Author** Hatem Ragab
- **Date** 2026-11-26
- **Status** The owner approved the independent EGM concepts review, all six formal sections and the DI refinement. [Section 6](design_draft.md#section-6-verification-performance-compatibility-and-release-readiness) and the completed design audits are inputs to the final independent review. Implementation requires final design approval and explicit authorization.

## Overview

The product is V CLI Flutter, a production-ready, extensible framework and CLI for new Flutter apps. VF aims to compete with GetX on ease of use while offering explicit ownership, predictable engine cooperation, configurable composition, and a complete workflow from installation to production deployment.

VF Commerce is the official end-to-end reference app. It exercises `vf create`, development and testing through documented public APIs, and release-ready Android, iOS, and Web builds. Keep application decisions small and use the [existing ecommerce example](../../../examples/ecommerce/README.md) as the starting point.

## Analysis

The [internal MVP closeout](../../testing/mvp-verification.md#internal-closeout) established 78 accepted iOS simulator, Playwright Web, and shared host cases. Android and the two IDEs require later verification. The MVP already has scoped state and top-level routing, request cancellation, and basic inspection. Session refresh and safe retry policies are [planned HTTP work](../../../packages/vf_dio/README.md). Commerce adds connected journeys across these capabilities and provides a way to reproduce framework gaps from a consumer application.

The acceptance app uses public APIs and documented project workflows available to an external developer. Reproduce and document framework limitations, then address them in the owning VF package or tool. Keep commerce-specific application behavior in the app. Use a deterministic test backend and simulated checkout so the suite can exercise real client behavior without external services or real payment transactions.

The [current project generator](../../../packages/vf_cli/lib/src/project/project_generator.dart) delegates base scaffolding to the installed Flutter CLI and uses VF's existing write transaction for its overlay. The [feature scaffold](../../../packages/vf_cli/lib/src/project/feature_scaffold.dart) creates a page and a widget test. VF already has an [engine-neutral route declaration](../../../packages/vf_flutter/lib/src/route_definition.dart) and route-instance ownership. The connected page generator builds on this seam. See the [generation tool evaluation](generation-tools.md) for rendering, routing, and source-edit options.

## Goals and boundaries

### Framework and CLI scope

| Area | Design coverage |
| --- | --- |
| Developer workflow | Installation, interactive prompts and scriptable project creation. Generate features, pages, controllers, modules, services, repositories, models, typed routes and dependency registrations. Wire generated components where appropriate and support running, building, testing and deployment handoff. |
| Runtime and modules | Package boundaries and public APIs for state, DI, routing, HTTP, localization, storage, and caching. Define engine cooperation, errors, performance, memory, scope ownership, and disposal. |
| Composition and environments | Full, minimal, and custom installations. Flavors, typed configuration, IDE integration, and Makefile automation. |
| Extensibility | Replaceable engines, public plugin and adapter contracts, community plugin and adapter scaffolds, custom templates and generators, and conformance. |
| Tooling | Logging, diagnostics, debugging, benchmarks, AI-friendly architecture, docs, skills, and agent workflows. |
| Compatibility and distribution | Flutter versions, platform support, testing and CI, package distribution, release readiness and release automation. Define public compatibility, deprecation and upgrade policy at the stable release readiness gate. |

Investigate existing open-source tools and packages before proposing custom implementations. Prefer proven components that fit the public contracts, SDK support, and dependency boundaries. Reuse the existing VF and Flutter machinery where it satisfies the requirements.

### Application facade and explicit scopes

Provide a context-free `VF` facade over one explicitly installed default application runtime per execution context. Use the same bootstrap, services, and capability registry as explicit runtime handles. Initialization and default installation are explicit. Report missing, closing, disposed, and duplicate-default states with actionable errors. Other independent runtimes coexist through explicit handles. Define the execution-context boundary and test it before settling the API.

| Area | Application-level surface |
| --- | --- |
| Startup and DI | Provisional `VF.initialize(register: ...)`, `runtime`, `find`, `findAsync`, and `isRegistered` for root setup, resolution and registration checks. Reuse typed keys, activation, ownership, duplicate checks, and explicit overrides. |
| Navigation and presentation | Root navigation for push, pop, go, replace, named and typed routes, results, deep links, and current route information. Dialogs, sheets, and snackbars use separately configured hosts. Nested operations select an explicit navigator or presentation handle. |
| Data and networking | Default HTTP, storage, secure storage where supported, cache, connectivity, and synchronization. Select the registered provider and preserve environment, namespace, account, and request ownership. |
| Application settings | Typed config and environment, locale and translation lookup, persisted language preferences, and light, dark, and system theme selection through normal Flutter integration. |
| Observability and hooks | Structured logging, permitted inspection, and public lifecycle hooks. Reuse correlation, scoped metadata, redaction, bounds, session identity, and development inspection policy across CLI, DevTools, and MCP. Inspection reads metadata without activating lazy dependencies. |

Root convenience resolves root capabilities. Feature, session, route, and widget dependencies use constructor injection or an explicit owner. The same rule governs scoped request cancellation, reactive resource disposal, and log metadata. Reactive primitives such as `.obs`, computed values, effects, and reactive widgets work without a default runtime. Controllers transfer ownership through their existing scope. App-wide navigation and presentation preserve normal Flutter widget behavior and native engine access. Each dismissal operation addresses its own presentation or navigation target.

Root registrations enter the [existing startup path](../../../packages/vf_core/lib/src/vf_runtime.dart) before module readiness. The [ownership RFC](../../../rfcs/0001-runtime-contracts-and-ownership.md#lifecycle-and-concurrency) and [DI RFC](../../../rfcs/0005-di-scope-overrides.md#registration-and-resolution) require declaration at scope setup and reject implicit replacement. The [DI refinement](design_draft.md#13-public-contracts-and-developer-ergonomics) proposes an explicit startup builder and separate sync and async lookup. Keep capability surfaces small and coherent.

Full, minimal, and custom compositions use the same contracts. Target-aware capability errors identify missing providers. Explicit replacements use the same registry as official modules. Keep engine implementations and the full umbrella outside the minimal dependency graph. Plugins expose typed services through DI, public contracts, or ordinary Dart extensions and follow explicit registry replacement and ownership rules. Authentication and account-scoped synchronization stay optional.

Verify default installation, duplicate attempts and disposal, parallel independent runtimes, root and child lookup, repeated route scopes, context-free root navigation, separate overlays, scoped HTTP cancellation, environment and account isolation, diagnostic authorization, replacement providers, and missing capabilities. Verify full, minimal, and custom graphs in outside-workspace consumers.

### Interactive and scriptable project creation

Quick Start is the default interactive mode. Ask for the required project name, display name derived from that name, organization defaulting to `com.example`, and destination defaulting to the current directory plus the project name. Offer local Git initialization as an opt-in. Custom Setup uses progressive questions about composition, architecture, platform, environments, localization, theme, development and AI tooling, tests, and community extensions.

| Area | Quick Start defaults |
| --- | --- |
| Runtime | Full `v_cli_flutter` composition with VF DI and lifecycle, Signals, GoRouter, Dio, storage, caching, localization, structured logging, and diagnostics. |
| Architecture and platforms | Official feature-first modular template. Android, iOS, and Web targets. |
| Environments | Development, staging, and production using typed public configuration and the existing isolation guarantees. |
| Presentation | Light, dark, and system theme modes. English as the initial language, with Arabic and RTL supported. |
| Development | VS Code and IntelliJ launch configurations, Makefile, working unit and widget tests, development DevTools, and read-only development MCP. |
| AI | Project-local `AGENTS.md`, architecture and usage docs, skills, CLI guidance, MCP examples, and diagnostics instructions tailored to the selected composition and template. |

The default starter compiles and runs without backend credentials or external services. Custom composition selects modules independently and keeps the foundation intact. Show each capability and dependency requirement and preserve exclusions. Engine replacement is available through the public extension contracts. Make the modular template and one independent custom template work first. Simple, Clean Architecture, MVVM, and team templates can use the same public generator contracts. Keep UI systems optional and evaluate mature theme packages as optional integrations.

Custom Setup can select Android, iOS, and Web. Add macOS, Windows, and Linux to the choices as their support is verified. Report selected targets and host tool availability separately. Custom environment setup can set names, app IDs, display names, public API URLs, native flavor and scheme mapping, Web origins and development ports, and public variables. Keep secret values outside generated configuration.

The wizard, flags, and a config file feed one validated creation model and one generation pipeline. Every interactive input has a scriptable equivalent. Explicit flags take precedence over config-file values and defaults. Noninteractive mode reports missing inputs with a remedy and completes without terminal reads. Command forms such as `vf create`, `vf create my_app --interactive`, `vf create my_app --non-interactive`, and `vf create --config=project.yaml` remain provisional.

Interactive creation previews identity, destination, targets, composition, architecture, environments, tooling, dependencies, and community extensions, then asks for confirmation. Show an equivalent command or configuration for replay. Dry run returns the plan without filesystem writes, dependency installation, or invoking scaffold creation. Reuse VF's transaction and conflict checks. After creation, print the location, modules, environments, validation results, missing tooling, and relevant run, generate, inspect, logging, DevTools, and MCP instructions. Leave device launches, external tool installation, global AI configuration, and publishing to explicit developer actions.

Build on the shared options and validation, then prove Quick Start, progressive Custom Setup, noninteractive and config-file workflows, the official template, custom composition, and an independent custom template. Verify invalid input, cancellation, conflicts, dry-run output, deterministic generation, missing tools, and actual generated-app compilation. See the [CLI tool evaluation](generation-tools.md#interactive-cli-and-configuration-tools).

### Connected page generation

In a default full VF project, `vf generate page products` creates a working page that the developer can navigate to immediately. Generate the page, a controller, a typed route, a small reactive example, and controller and widget tests. Register the route and its dependencies, connect the widget to its controller, and use the runtime's logging and diagnostics. A generated route can be opened directly without adding it to the visible menu. Menu and bottom-navigation changes require an explicit request.

Each opening creates a distinct route scope and owned controller instance. Initialize the controller through the lifecycle and dispose only the resources owned by the removed route instance. Two concurrent instances must keep independent state. Use one registration source for each destination. Support typed path and query parameters, arguments, and results when explicitly declared. Only URL-encoded values can be reconstructed from a deep link. The design must state what happens when process-local arguments are unavailable.

Use the existing GoRouter adapter for the official engine. Prefer static typed wiring and direct CLI emission for ordinary generation. A separate build step or runtime reflection is unnecessary for the default workflow. The proposed call `VF.router.push(ProductsRoute())`, file layout, aggregate registration mechanism, and flags are candidates for design and prototype validation.

Use the feature-first modular layout by default. A request such as `vf generate page products --feature=catalog` places the page, controller, and tests in the existing catalog feature. Reuse the module and registration seam. Consider options for a caller-selected path, guard, omitted controller or route, dry run, and JSON output. Include guards and custom dependencies only when requested or configured. A page generates only the components needed for that screen. Broader feature generation can compose pages, controllers, services, repositories, models, modules, routes, and tests. Individual generators reuse the same planner and write transaction. Public template and generator contracts allow alternative layouts and output.

The CLI checks the capabilities of the selected full, minimal, or custom composition before planning writes. An explicitly requested native alternative is valid when supported. Otherwise, explain which capability is unavailable and how the developer can proceed. Preserve module exclusions.

Verify against actual VF consumers. Cover immediate compilation and navigation, controller initialization and disposal, independent repeated routes, reactive updates, typed parameters, registration conflicts, integration into an existing feature, custom compositions, dry-run and JSON output, preservation of developer-owned files, and rollback of command-owned changes on failure. Use `local_auth` as the early external-dependency proof, with explicit target capability handling.

### Community generator contracts

Official, local team, and distributed community generators use the same public generation SDK, operations, validation, and preview-and-apply workflow. A generator declares its inputs, defaults, template and architecture compatibility, required VF capabilities and packages, targeted platforms, configuration, and outputs. It produces a declarative plan. Use the existing `vf_cli`, `vf_contracts`, and `vf_plugin_sdk` boundaries where appropriate. Host tooling stays outside application runtime dependencies. Package boundaries and the distribution mechanism need prototype evidence.

| Operations | Scope |
| --- | --- |
| Files and tests | Create directories and files, render templates, add assets and their Flutter declarations, and generate unit, widget, and integration tests, documentation, and AI skills. |
| Application structure | Compose page, controller, service, repository, model, and module generation. Register typed routes, dependencies, modules, guards, and middleware through supported operations. |
| Project configuration | Add pub.dev dependencies with a preview. Add `vf.yaml` settings, public environment values, and localization entries through structured operations. |
| Platform and IDE integration | Request targeted edits only to supported native and IDE configuration. Native changes require explicit review before application. |

Resolve composition and operation dependencies, validate the combined plan, detect file and registration conflicts, render the proposed changes, and show a preview or dry-run diff before applying authorized changes. All writes use VF's project transaction and remain within the target project. Preserve existing developer code, reject path traversal, symlink escapes and unsupported edits, validate the result, and roll back command-owned changes on failure. Report a missing capability with a remedy or a separately reviewable proposal. Excluded VF modules stay excluded unless explicitly selected by the developer.

Evaluate community generators as declarative data. Limit templates to supported rendering operations and keep rendering separate from writes. Downloaded Dart execution, shell commands, and template hooks are outside the initial contract. A future executable extension model would require its own trust design and authorization. Keep CLI development actions separate from the read-only runtime MCP server.

Expose discovery, validation, input descriptions, capability requirements, and plans as machine-readable CLI output. Support interactive inputs and deterministic noninteractive execution. Commands such as `vf create generator`, `vf generator add`, `vf generate auth`, `vf generator list`, and `vf generator validate` are examples. Support local and independently distributed data packages, and allow project templates to choose their naming, paths, and code structure.

Deliver the shared plan and transaction first, then prove the built-in page, controller, and feature workflows and their composition. Next prove a local declarative generator through the public SDK. Verify independently distributed discovery and installation after the local path and conformance suite work. Use an external-style `local_auth` generator for the early extension proof and exercise template and input validation, deterministic output, route and DI edits, composition, full/minimal/custom graphs, invalid dependencies and platforms, conflict handling, dry-run JSON, and transaction failure. Provide author documentation and skills. Keep experimental generator migrations and historical template compatibility outside the pre-release scope.

### Pre-release development policy

The internal MVP validated the foundation. While VF has no public release or production consumers, justified breaking changes are allowed across implementation, contracts and public APIs, CLI syntax, generated project layout, configuration, generators, and dependencies. Evaluate trade-offs, document significant changes, update the affected packages, tests, generators, and reference apps together, and remove superseded implementations. Preserve the approved unified architecture, package boundaries, full/minimal/custom compositions, community extensibility, platform roadmap, logging, diagnostics, DevTools, MCP, security, and resource lifecycle guarantees. Keep Flutter 3.50.0 and Dart 3.14.0 fixed. A significant improvement may justify reconsidering a package boundary.

The [pre-release roadmap](../../../ROADMAP.md#pre-release-development-policy) defers `vf upgrade`, compatibility layers, versioned app and automated source migrations, generated-baseline and advanced ownership tracking, three-way merging, migration rollback, historical templates, and community plugin migrations. Current CLI commands still need basic file safety, conflict detection, and dry-run support. Preserve developer-owned files and verify failure handling for the files a command writes.

Before public stable release, stabilize and document the public APIs, establish semantic versioning and deprecation policy, and define a practical upgrade and migration strategy. Compatibility and safe upgrades become requirements after stable release.

### Reference app acceptance

| Area | Required coverage |
| --- | --- |
| Accounts | Authentication, registration, session persistence, and token refresh |
| Catalog and shopping | Product listing, search, filtering, pagination, product details, cart, favorites, simulated checkout, and order history |
| State and navigation | Reactive state, scoped dependency injection, nested navigation, protected routes, deep linking, and Web navigation |
| Data and networking | HTTP interceptors, request cancellation, retries, centralized error handling, offline caching, persistent storage, and network recovery |
| Presentation | English and Arabic, RTL, and light and dark themes |
| Developer workflows | Dev, staging, and production flavors and environment configuration, VS Code and IntelliJ configurations, and Makefile commands |
| Evidence | Unit, widget, integration, and end-to-end tests, plus release-ready Android, iOS, and Web builds |

The acceptance suite also covers full and minimal/custom installations, engine replacement and dependency exclusion, extension authoring, diagnostics, and CLI generators. The design will define which journeys each composition must run and what evidence proves that a dependency has left the resolved app graph.

### Offline use, restart, and recovery

| Journey | Required behavior |
| --- | --- |
| Browse offline | Open previously cached products, categories, product details, and available images. Search, filter, and sort cached products locally. Guest browsing works without authentication. |
| Shop offline | Add, remove, and update cart items. Add and remove favorites. View cached order history and profile information. |
| Restart offline | Restore the local session, cart, favorites, preferences, language, theme, and pending mutations after full process termination. |
| Reconnect | Automatically synchronize pending operations. Handle configurable retries with exponential backoff, deduplication, idempotency, conflicts, expired authentication, partial failures, and interrupted operations. Expose pending, syncing, synced, failed, and conflict states. |
| Require a connection | Login, registration, token refresh, checkout, simulated payment, order submission, final price, discount and inventory validation, and any operation requiring an authoritative server decision. |

VF provides domain-agnostic mechanisms with sensible defaults and replaceable storage, cache, connectivity, and synchronization implementations. The design must cover TTL, invalidation, stale-while-revalidate, account-scoped data, secure credential handling, reactive connectivity and sync state, and diagnostics for cache activity, pending operations, failures, and conflicts. VF exposes a configurable conflict resolver. For the reference case, Commerce keeps the authoritative server version when a stale edit conflicts and surfaces the conflict state so the behavior can be verified.

The [current cache](../../../packages/vf_cache/README.md) is in memory and [native secure storage](../../../packages/vf_storage/README.md) is currently unavailable on Web. The design needs a persistent cache and journal, explicit credential and session handling per target, and proof of equivalent user-visible behavior where platform capabilities permit.

Use the deterministic backend to exercise offline read and write paths, termination and restart before and during synchronization, unstable connectivity, session expiry, duplicate requests, conflicting changes, account switching, and recovery. Keep checkout and order submission outside offline mutation replay.

### Account switch and session reset

Switching accounts performs a complete session reset. Stop accepting and dispatching work for the old session and invalidate its unique identity before cleanup. Serialize transitions. Cancel HTTP, token refresh, retries, and synchronization where supported. Disconnect account-owned sockets. Dispose timers, subscriptions, reactive effects, controllers, repositories, services, and every descendant scope. Discard the old account's pending mutations and clear its in-memory state, persistent cache, and private local data. Remove the previous session's active credentials through the application-supplied authentication integration.

Dismiss account-owned overlays and reset account navigation to the new session's entry route. Initialize the new account and its controllers from fresh data. A later switch back creates a new session and loads authoritative data; discarded mutations are gone. App-owned configuration, logging infrastructure, and other genuinely account-independent services remain active. Same-session offline restart and recovery keep their approved behavior. Expose pending-work information so applications can warn before a switch.

Evaluate a provider-independent orchestration API such as `VF.session.reset()` and `VF.session.switchAccount(...)`. Build on [scope cancellation and disposal](../../../rfcs/0001-runtime-contracts-and-ownership.md#lifecycle-and-concurrency) and [storage namespace isolation](../../../packages/vf_storage/lib/src/storage_namespace.dart). Fence each credential update, state delivery, navigation result, and replay acknowledgement with its session identity so late completion cannot change the new session. Include storage writes already submitted when reset starts, so old completions cannot repopulate cleared account data. A request may already have reached the server when cancellation occurs. Reconcile against fresh server data on the next session. Define cleanup failure and retry behavior in the formal design so an incomplete reset is observable and old work remains fenced.

Verify overlapping switches, rejected or partially initialized replacements, non-cancellable late completion, in-flight refresh and retry, socket and overlay teardown, account cache and credential cleanup, and switching back with an empty mutation queue. Test both account-owned cleanup and continued availability of account-independent services.

### GetX community evidence and regression coverage

Before finalizing the design, sample GetX and Get CLI issues, PRs, discussions, docs, releases, relevant community experiences, and official documentation for alternatives. Sample older and newer, open and closed, popular and recurring records. Record what users value alongside failures and workarounds. Keep GetX migration, compatibility, and API cloning outside VF's scope.

Use independent Paseo research lanes and review the evidence centrally. Classify upstream status, assess recurrences separately from popularity, and connect in-scope behavior to VF's package, public requirement, implementation card, regression case, and verification evidence. Treat current VF code, retained test results, and planned cases as distinct evidence. Stable release requires an evidence-backed disposition of meaningful in-scope findings. Track this work in the [community analysis](../../research/getx-community-analysis.md), [feature comparison](../../research/getx-feature-comparison.md), [CLI analysis](../../research/getx-cli-analysis.md), [coverage data](../../research/getx-issue-coverage.json), and [regression index](../../../regression_tests/getx/README.md).

Every P0 requirement must pass. Every P1 requirement must pass or have an explicit release decision. Prioritize lifecycle, navigation, session isolation, synchronization and CLI correctness. Keep broadening the audit by behavior and deduplicating reports. Existing selective rebuild tests for separate Signals are partial evidence for fine-grained observation within one shared map. Add a public shared-map scenario with rebuild counts for unrelated keys.

Reopen safe rename and deletion of generated pages for design review as current-project workflows. Compare a reference-aware preview and supported targeted edits with editor-assisted refactoring and documented manual removal. Decide what automated apply belongs in 1.0 using the research and a narrow safety prototype. Track this separately from cross-version `vf upgrade` and migrations.

### Platform and release boundaries

The [VF 1.0 acceptance policy](vf-1.0-acceptance.md) requires all six Flutter targets. Android, iOS and Web run the comprehensive VF Commerce journey and close deferred Android and IDE verification. macOS, Windows and Linux each require an installed-CLI-generated app, debug runtime behavior, release builds, diagnostics and tools, and a meaningful acceptance smoke. The standalone CLI has a separate macOS, Windows and Linux host matrix. An unavailable required runner is a release verification blocker.

Carry forward the [post-MVP roadmap](../../../ROADMAP.md#post-mvp) and [reviewed MVP task outline](../v_cli_flutter/v_cli_flutter.md#post-mvp-work-and-release-gates) as planning inputs. The current development milestone continues to use the existing iOS simulator and Playwright Web live lanes. Keep the local SDK fixed and use separate runners for wider hosts and SDKs.

Keep GetX migration and compatibility outside this scope under [RFC 0003](../../../rfcs/0003-getx-migration-deferral.md). The owner has brought the durable mutation and recovery mechanisms needed by Commerce into the completion design. A general distributed synchronization engine and state time travel remain future ideas. See the [prior roadmap](../../../ROADMAP.md#future). Public publishing and external setup have separate authorization gates.

### Independent concepts review outcomes

Seven fresh Paseo Goldfish reports examined the checkout, the retained MVP results, and the 32-case community tracker. The [consolidated report](reviews/concepts/synthesis.md) links each lens, classifies findings, and records differences between their recommendations. The [synthesized concept proposal](reviews/concepts/concepts_brief.md) provides the focused architecture and milestone outline for formal drafting.

| Boundary to specify before implementation | Direction to carry into drafting |
| --- | --- |
| Session retirement and durable recovery | Specify when a session becomes ineligible for work and offline restore, how writes already in flight are fenced or drained before purge, and how interrupted cleanup resumes. Use an optional, domain-agnostic journal owned by the active session. Define durable acceptance, replay eligibility, stable operation IDs and lost acknowledgement recovery. Prove secure Web offline restart early. |
| Canonical application composition | Full and generated custom apps currently duplicate module wiring and differ in inspectors. Plan one canonical declaration per official capability for direct and generated consumers, with an engine-neutral Flutter routing seam and app-owned starter UI. Verify actual dependency exclusion, native escape hatches and replacement behavior. |
| Shared generator plan and write authority | Keep the existing file transaction as the write boundary. Place public declarative operations on the host side. Define preview, conflict and rollback semantics before adding connected generation. Prove one built-in connected page, then local authorship and independent distribution through the same contract. |
| Bounded inspection at 1.0 | Expose authorized, redacted lifecycle and ownership metadata across scopes, DI, controllers, state observations, routes, requests, storage/cache, session and sync, and resource or failure outcomes. Use one protocol across CLI, DevTools, logging and local read-only MCP. Verify host JSONL capture and live inspection on all six app targets. Design bounds, pagination, retention gaps and unavailable capabilities explicitly. Keep private object reflection and production debug endpoints outside 1.0. |

Use a verified editor-assisted route rename and deletion workflow with one authoritative registration seam as the minimum proposal. Evaluate read-only impact preview and narrow guarded CLI edits during formal design. Defer general source refactoring. Keep cross-version upgrade deferral, domain-agnostic offline sync, independent declarative generator distribution, and the six-target acceptance policy. Revisit a product choice only if evidence requires a different user outcome, a new published package or a material change to install guarantees.

Draft public contracts and dependency boundaries first. The [approved delivery sequence](../../../ROADMAP.md#vf-10-delivery-milestones) begins with canonical composition, then proves durable retirement and connected generation before expanding the engines and ecosystem. Give each proof prerequisites, a clear writer and test owner, allowed and excluded paths, and exact acceptance commands. Review the final specification independently before requesting implementation authorization.

## Alternatives weighed

The owner selected VF Commerce as the official acceptance app. A focused `local_auth` flow remains the early proof of page, controller and route generation around an external dependency. The [reviewed alternatives](reviews/concepts/concepts_brief.md#alternatives-weighed) compare runtime defaults, persistence and replay, canonical composition, typed generation and rendering, page maintenance, author distribution, and inspection. Package selection and exact public signatures are formal drafting decisions.

## Key decisions and open questions

- **Confirmed** VF Commerce defines the official acceptance journey. Tests use a deterministic backend, and the app uses VF's public APIs.
- **Confirmed** Offline catalog and account views, durable cart and favorites edits, restart recovery, and observable synchronization are required. Checkout and server-authoritative validation require a connection.
- **Confirmed** VF provides a configurable conflict resolution interface with sensible defaults. The reference app uses a small deterministic conflict policy to exercise the interface.
- **Confirmed** Pre-release changes can break experimental interfaces. The current plan prioritizes new-app workflows and defers upgrades between experimental versions.
- **Confirmed** The default full project generates an immediately navigable page, route-scoped controller, typed registration, reactive example, tests, and runtime diagnostics.
- **Confirmed** Official and community generators share one public declarative plan and one VF-owned preview and transaction. Community generators can compose structured operations and target the selected project architecture.
- **Confirmed** Quick Start and Custom Setup use the same project model and generation pipeline as flags and configuration files. Quick Start asks for identity and defaults to a full modular starter.
- **Confirmed** The context-free facade exposes app-wide capabilities through one explicitly installed default runtime. Scoped resolution and ownership remain explicit.
- **Confirmed** Switching accounts resets the session, clears its private data, discards its queue, and fences late results before a fresh session can take over.
- **Confirmed** GetX community research and regression mapping are required inputs to the final EGM design and stable release gate.
- **Confirmed** All six platforms and the three desktop CLI hosts are required for stable release, with full Commerce on Android, iOS and Web and generated-app desktop runtime evidence.
- **Review focus** Evaluate the scope of current-project page rename and deletion separately from experimental-version upgrade and migration tooling.
- **Gate** Concepts review, formal design section approval, final design review, and explicit implementation authorization follow the EGM workflow.
