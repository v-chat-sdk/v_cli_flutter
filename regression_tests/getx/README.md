# GetX-inspired VF regression coverage

Use upstream reports to derive independent VF behavior tests. Cases exercise VF public APIs, ownership and generated workflows. The source of truth for original links, upstream status, existing evidence, owner packages, and planned case IDs is the [coverage tracker](../../docs/research/getx-issue-coverage.json).

| Planned cases | Primary test owner | Evidence needed |
| --- | --- | --- |
| GX-NAV-01, GX-NAV-02, GX-NAV-03, GX-NAV-05, GX-NAV-06, GX-NAV-07 | `vf_router`, `vf_flutter`, `vf_testing` | Independent destination scope and controller after same-route stack replacement or rapid reopen, ancestor activation on direct nested links, parent retention during child disposal, result settlement, and browser Back/Forward owner reconciliation. Run contract/widget tests and applicable Playwright or native runtime lanes. |
| GX-NAV-04 | `vf_router` and session integration | Cold protected deep links wait for readiness. Guard denial or account change leaves the page and its controller unmounted. Use a controlled readiness future and actual generated-app navigation. |
| GX-STATE-01 through GX-STATE-06 | `vf_state` with `vf_core` and `vf_flutter` where needed | Count rebuilds for separate keys of a shared map, replace a stream source, detach and reattach, close during asynchronous readiness, replace a collection from a lazy alias, and cancel a deferred reaction before it reaches presentation. |
| GX-DI-01, GX-UI-01, GX-UI-02 | `vf_core`, `vf_flutter`, `vf_testing` | Independent sibling widget bindings, root-only convenience resolution, injected presentation, and separate overlay and page dismissal and cleanup. |
| GX-SYNC-01, GX-SESSION-01, GX-HTTP-01, GX-HTTP-02 | Session, sync and HTTP workstreams | A failed queued job reports its outcome, and cancellation affects only the owning request or scope. Verify late completion, already submitted writes, incomplete transitions, and shared refresh/replay against account reset rules. |
| GX-I18N-01, GX-I18N-02 | `vf_i18n` | Nested catalogs, module collisions, fallback, live English/Arabic RTL transitions, and selectable and restorable script-qualified locales. |
| GX-THEME-01, GX-PERF-01 | `vf_flutter`, benchmarks | Inherited custom themes across routed screens and persisted mode changes. Equivalent workload, raw samples, and reproducible benchmark commands before comparative claims. |
| GX-CLI-01 through GX-CLI-05 | `vf_cli` | Feature maintenance impact and any approved edits, real project creation with a pinned Flutter SDK and an external app, recoverable connected generation, validated model inputs, and nonblocking terminal input behavior. Verify Windows and SDK edges in the appropriate host lanes. |
| GX-STORE-01, GX-TEST-01 | `vf_storage`, `vf_cache`, `vf_testing` and sync | Interrupt a persisted write and verify recovery, then exercise parallel runtimes with independent overridden adapters and namespaces. |
| GX-SDK-01 | Compatibility and CI | Build and run the supported matrix with actual toolchains and resolved consumer graphs. Evidence names host, SDK, target, mode, and behavior covered. |

The [VF 1.0 verification matrix](../../docs/designs/vf_ecosystem/vf-1.0-verification-matrix.md#getx-regression-evidence) gives all 32 current case IDs a reproducible scenario, proof lane and expected result. The implementation task graph will add task IDs and exact commands.

Use existing package tests for focused behavior and external fixtures for cross-module, SDK, and platform behavior. The index assigns coverage and planned tests. Existing test sources and retained execution records are individually cited in the tracker. Research stage verification is source-only. New tests or recorded executions require implementation authorization. Adopt new meaningful findings by updating the tracker and reviewed implementation cards together.
