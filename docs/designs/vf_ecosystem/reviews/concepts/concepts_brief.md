# VF 1.0 framework and ecosystem completion

**Author** Hatem Ragab, original concept. EGM synthesis prepared for owner and lead review.  
**Date** 2026-11-26  
**Status** Proposed concepts brief following independent review. [Owner's current brief](../../concepts_brief.md) · [Review synthesis](synthesis.md) · [Acceptance policy](../../vf-1.0-acceptance.md)

## Overview

V CLI Flutter is an open-source framework and CLI for new Flutter applications. A developer can install the full framework, create an app, generate a page they can open immediately, and see which resources belong to that page. Teams can use smaller compositions or replace engines through the same public contracts. Community authors can describe connected generation through the same plan that built-in generators use.

VF Commerce is the canonical reference. It starts from an installed CLI, exercises documented APIs and a deterministic backend, and demonstrates production-shaped behavior without real transactions. Android, iOS and Web run the comprehensive journey. macOS, Windows and Linux run a generated consumer through a meaningful public-API journey in debug and produce a release build. The standalone Dart CLI has a separate matrix on those three desktop hosts. [Acceptance policy](../../vf-1.0-acceptance.md) · [Existing ecommerce example](../../../../../examples/ecommerce/README.md)

## Analysis

### Give convenience one explicit runtime

A context-free `VF` facade uses one explicitly installed default runtime for app-wide capabilities. Reuse the existing bootstrap, registration and capability lookup. Resolve independent runtimes through explicit handles. Use root DI, navigation and presentation by default and pass explicit handles or injected ports to nested, route, widget and session code. Give missing, unsupported, duplicate-default, closing and disposed states actionable errors. Keep reactive primitives usable independently. Prototype the execution-context and startup behavior before naming the stable methods.

A protected direct link waits for session readiness and rechecks ownership at commit. Bind parent scopes before child scopes. Each committed route instance owns its own controller and work. A removed branch stops its owned work as removal commits, settles its results and releases resources with the applicable visual lifecycle. Retained pages and overlays follow their own ownership. Official and replacement adapters use the same contracts. Canonical module declarations should serve the full umbrella, generated custom and direct consumers, with an engine-neutral Flutter mount seam for router replacement. Prove composition parity and exact dependency exclusions from outside the workspace. [Ownership RFC](../../../../../rfcs/0001-runtime-contracts-and-ownership.md) · [Replaceable-engine RFC](../../../../../rfcs/0004-replaceable-engine-contracts.md) · [Synthesis B3](synthesis.md#b3-give-full-minimal-and-custom-consumers-a-canonical-composition-path)

### Make recovery durable and account changes final

A returning session can resume its cached data and accepted offline edits after termination. Switching accounts retires that session before cleanup and creates a fresh identity, including when switching back to the same account. Finish or fence already-submitted credential and data writes at the persistence boundary. Keep a durable record of incomplete cleanup so a restart cannot reopen retired data or dispatch retired mutations. Reuse the scope tree for cancellation and disposal. Reset account-owned navigation, overlays, credentials, private storage and the queue while app-owned settings and services continue. Reconcile already-accepted server work when fresh account data loads.

Use a small, optional journal for the approved Commerce workload. Define when an edit is durably accepted, how its local view is recovered, and how a stable operation ID protects replay from a lost acknowledgment. Give refresh one session owner and each request its own cancellable wait. Agree on replay eligibility, bounds and conflict handling. Commerce supplies its domain commands and a deterministic policy that keeps the authoritative server value and surfaces the conflict. Verify interruption and restart with the real target adapters. Keep durable local resume, credential storage and online authorization separate in the target capability design. Web needs an early offline release-app proof, including what a returning user can safely see. [Synthesis B1](synthesis.md#b1-retire-the-persisted-session-before-cleanup-and-activation) · [Synthesis B2](synthesis.md#b2-define-when-a-local-mutation-is-durable-and-how-replay-settles-uncertainty) · [Owner offline requirements](../../concepts_brief.md#offline-use-restart-and-recovery)

### Make a connected page the first proof of the shared plan

Quick Start asks for project identity with visible defaults and previews a full modular Android, iOS and Web starter. The default starter uses typed development, staging and production configuration, themed and localized presentation with Arabic RTL support, VS Code and IntelliJ entries, Makefile, tests, diagnostics and project-local AI guidance. Custom Setup exposes supported choices progressively. Wizard, flags and a config file produce the same validated plan. Flags take precedence over configuration, followed by defaults. Dry-run returns the plan without writing, invoking Flutter scaffolding or installing dependencies. Cancellation, EOF, missing tools and invalid inputs give a clear outcome. The completed command reports what it created, how to replay the settings and what to run next.

In the full project, the default page command adds a page, route-owned controller, reactive example, typed route and registration, diagnostic wiring, and controller and widget tests. Print how to open the route and where it is declared. Keep menu changes explicit. Put each route's identity and registration in one authoritative source. The default path emits typed Dart and keeps the regular edit/run loop. Linkable values come from the URL. Any supported process-local inputs need a defined unavailable state on cold links. Respect missing capabilities and composition exclusions before applying writes. Prove a page inside an existing feature and a documented editor workflow for rename and removal.

Official, local-team and independently distributed authors describe work in the same host-only declarative plan. VF resolves templates, platforms, dependencies, paths, and registration conflicts before authorized writes. Use a guarded transaction for command-owned project changes. Report recovery and any external effects separately. Limit community input to the supported data and rendering operations. Prove the official route and controller first, then a local author, followed by an independently distributed generator and template. `local_auth` is an early dependency and capability fixture. [Tool evaluation](../../generation-tools.md) · [Synthesis B4](synthesis.md#b4-keep-declarative-generator-authority-on-the-development-host) · [Comprehension report](comprehension.md)

### Make comprehensive inspection finite

The development view covers framework-owned scopes, DI declarations and observed ownership, bounded controller and reactive lifecycle, route instances, request and refresh outcomes, session resets, and cache and queue health. Services contribute allowlisted metadata through existing diagnostic ports. All views share the selected authorized session and sequence semantics. Distinguish missing data, timeout, stale session, truncation and retention gaps. Inspectors read existing metadata without lazy initialization or application side effects. Keep payloads, credentials, private data and identifiable account information out of the protocol and host logs. Preserve the existing debug authorization and release restrictions and keep runtime MCP local and read-only. Verify independently captured CLI, DevTools, MCP and applicable host log evidence on actual runners. [Inspection RFC](../../../../../rfcs/0002-diagnostics-and-host-inspection.md) · [Codebase details report](codebase-details.md) · [Inventive catalyst report](inventive-catalyst.md)

## Goals and non-goals

| In scope | Expected 1.0 result |
| --- | --- |
| New-app workflow and project generation | Installed CLI supports Quick Start, Custom Setup and reproducible automation. Official modular and independent custom templates use one planner. Connected generators cover pages, controllers, features and the documented structured operations for routes, DI, modules, repositories, services, models, tests, localization, config, assets and supported integration files. |
| Runtime and composition | Unified app facade with explicit ownership. Full, minimal and custom consumers use portable contracts, explicit native access, target capability errors, dependency exclusion and independently verified variants of engine replacement. Cover reactive state, DI, navigation, HTTP, localization, typed environments, themes, storage, caching and optional session and synchronization. |
| Commerce | Accounts and protected nested navigation, product discovery and details, cart and favorites, simulated checkout and order history. Cached catalog and account views, durable offline edits and restart recovery, observable reconnect, configurable conflicts, clean account reset, and real fixture HTTP behavior. Checkout, refresh and server-authoritative operations require a connection. |
| Tooling and release | Bounded logging and diagnostics, CLI/DevTools/read-only MCP, public docs and AI guidance, platform and SDK evidence, independent graph and extension conformance, comparative measurements with raw samples, and API, versioning, deprecation and packaging review. Every P0 regression passes. Each P1 passes or receives an explicit documented release decision. |

GetX migration, compatibility adapters and API cloning are deferred. The pre-release policy also defers experimental-version upgrades, source migrations, historical templates, three-way merge and advanced generated-baseline tracking. General distributed synchronization, time travel, arbitrary reflection, production interactive inspection, downloaded executable generator code and a hosted marketplace are outside the proposal. A stable release still needs a compatibility, deprecation and upgrade policy. [Roadmap](../../../../../ROADMAP.md) · [GetX scope decision](../../../../../rfcs/0003-getx-migration-deferral.md) · [GetX regression index](../../../../../regression_tests/getx/README.md)

## Alternatives weighed

| Area | Alternatives and evidence to carry forward |
| --- | --- |
| Facade resolution | A single explicit default preserves root convenience and independent runtimes. Inferred last-route and Zone defaults make ownership depend on call context. Explicit handles remain available for independent runtimes and scoped work. |
| Session reset and recovery | Best-effort disposal alone cannot stop a submitted write or protect restart. Compare commit-time fencing with drain-before-purge under durable session retirement. Compare an atomic journal/projection write with projection rebuild. A Commerce-only queue would narrow the approved VF capability. |
| Module and engine boundaries | Canonical owner-controlled declarations remove observed full/custom drift. Evaluate public portable exports and explicit native imports. Consider an optional package or a secure-store split only if the resulting consumer graph, developer API or platform proof warrants it. |
| Generation and file edits | Compare CLI-emitted typed routes and a managed registration file with targeted source-aware editing. Preserve one authoritative declaration and existing developer edits. Compare restricted Mason and direct Mustache using the same inputs and a standalone solve. Existing Flutter scaffolding continues to own platform shells. An engine-native generator can remain an optional integration if its ownership and tooling impact are documented. |
| Community distribution | Local-only authoring reduces version and supply-chain work but removes independent installation. The proposal keeps independent distribution and stages a local proof before it. |
| Page maintenance | A verified editor workflow gives developers a complete path with one registration seam. Read-only impact preview adds CLI guidance. Guarded apply can change still-matching generated files if a narrow proof supports it. Broad refactoring or merging brings a separate ownership and safety burden. |
| Inspection | A paged local view keeps diagnostic reads bounded and usable when a provider fails. A broker or large private-state snapshot increases trust and retention obligations without a demonstrated 1.0 need. |

[Source evidence and differences between lenses](synthesis.md#material-decisions-and-differences-between-lenses)

## Key decisions and staging for next steps

**Owner-level decisions.** Confirm the current-project rename/delete surface after the narrow proof. Preview or guarded apply changes what the CLI can do to an existing project. Revisit what an offline returning Web user can see or do only if the safe implementation cannot satisfy the approved behavior. Keep the official durable sync capability and independent declarative distribution as the current requirements. A Commerce-only or local-only change requires approval. Bring package changes, a different supported import surface or a weaker project recovery promise to the owner if evidence makes one necessary.

**Formal drafting.** Resolve the session identity and persistence boundary, public composition and mount contracts, generator plan/transaction boundary and inspection policy first. Place packages and API entry points against the existing graph. Specify URL and process-local inputs, error and command output, user-edit ownership, retry and recovery semantics, limits and conformance. Draft exact task prerequisites, one writer per shared file group, cost and milestone estimates, and the target, host and SDK evidence matrix. Treat the separate inspection clients as sharing a contract and give each supported lane its own live evidence.

1. Plan thin proofs for private offline restart and reset, owned nested routing, a connected typed page and the bounded diagnostic path. Quality can inventory available runners and existing evidence while contracts are drafted. Obtain section approvals and submit the complete design for final independent review.
2. After final independent review, final design approval and explicit implementation authorization, prove these seams in a CLI-generated consumer on the fixed Flutter 3.50.0 and Dart 3.14.0. Exercise independent composition, replacement and generator conformance before expanding Commerce.
3. Close full Commerce on Android, iOS and Web, the applicable IDE workflows, and both desktop app and standalone CLI-host matrices. Record unavailable required lanes as **BLOCKED**. Keep the internal MVP evidence separate.
4. Review security, performance, public API, SDK compatibility, packaging and notices against release candidate artifacts. Give the release candidate its own acceptance verdict and obtain separate approval for publication.

[Readiness checkpoints](implementation-readiness.md#runnable-checkpoints-to-carry-into-drafting) · [Acceptance policy](../../vf-1.0-acceptance.md) · [Dispatch and raw review paths](dispatch.md)

## Review coverage

Seven first-attempt reports completed. [Design critic](design-critic.md) · [Codebase details](codebase-details.md) · [Zoom out](zoom-out.md) · [Comprehension](comprehension.md) · [Implementation readiness](implementation-readiness.md) · [Structural](structural.md) · [Inventive catalyst](inventive-catalyst.md)

D30 retains 78 accepted internal MVP cases across iOS simulator, Playwright Web and shared host evidence. The wider 1.0 requirements above are release claims to prove. The concepts review inspected source and retained records. [Internal closeout](../../../../testing/mvp-verification.md#internal-closeout) · [Status](../../../../../STATUS.md)
