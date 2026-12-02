# EGM Stage 7 Structural Review — VF 1.0 Formal Design

**Mode:** REVIEW (`egm-structural`)  
**Target:** [design_draft.md](../../design_draft.md) (L1–L742) and cross-section records  
**Standard:** feature-spec-standard.md (local evidence `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/feature-spec-standard.md`)  
**Unavailable files:** None (all 35 listed persona, standard, design, context, RFC, and package README files were read, plus relevant package manifests and source).

## Structural & Count Audit Summary

- **Heading hierarchy & Markdown syntax:** Clean H1 → H2 → H3 nesting across [design_draft.md](../../design_draft.md) with no skipped levels, malformed tables, or unclosed fences.
- **Count reconciliation:** 18/18 workspace packages match [pubspec.yaml](../../../../../pubspec.yaml) and [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md); 56/56 CLI rows map 1:1 to `CLI-01`–`CLI-56` in [cli-command-inventory.md](../../cli-command-inventory.md); 32/32 GetX findings (`14 P0`, `17 P1`, `1 P2`) reconcile across [getx-issue-coverage.json](../../../../research/getx-issue-coverage.json), [requirements-traceability.md](../../requirements-traceability.md), and [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md); 131 MVP cases in [required_cases.json](../../../../../integration_tests/mvp/required_cases.json) equal `78 D30 + 53 deferred`.
- **Handoff blockers:** Five structural omissions/contradictions below risk dropping mandatory VF 1.0 product requirements during task-graph generation.

---

## Findings

### 1. Canonical module extraction contradicts the declared dependency graph for `vf_state`, `vf_http`, and `vf_cache`

- **Severity & Classification:** **Blocker** · Blocking architectural issue (Dependency direction & canonical composition)
- **Affected Scope (Exact Locator):**
  - [design_draft.md](../../design_draft.md#L43-L69) (§1.2), [L108](../../design_draft.md#L108), [L619](../../design_draft.md#L619)
  - [package-dependency-graph.md](../../package-dependency-graph.md#L7-L22), [L26](../../package-dependency-graph.md#L26), [L32](../../package-dependency-graph.md#L32), [L34](../../package-dependency-graph.md#L34), [L37](../../package-dependency-graph.md#L37), [L49](../../package-dependency-graph.md#L49)
  - Source: [official_module_set.dart](../../../../../packages/v_cli_flutter/lib/src/official_module_set.dart#L102-L108), [L150-L151](../../../../../packages/v_cli_flutter/lib/src/official_module_set.dart#L150-L151), [L220](../../../../../packages/v_cli_flutter/lib/src/official_module_set.dart#L220), [L261-L275](../../../../../packages/v_cli_flutter/lib/src/official_module_set.dart#L261-L275); [vf_contracts.dart](../../../../../packages/vf_contracts/lib/vf_contracts.dart#L1-L22); [scope_inspection.dart](../../../../../packages/vf_flutter/lib/src/diagnostics/scope_inspection.dart#L22-L84)
- **Discrepancy Description & Rationale:** B3 (`VF1-A01`) requires each official feature package to own its canonical module declaration (including validated config reads and diagnostic/controller observation wiring). Today [official_module_set.dart](../../../../../packages/v_cli_flutter/lib/src/official_module_set.dart) resolves `VfScopeInspection` (`vf_flutter`) for `state`, `VfValidatedConfig` (`vf_config`) for `http`/`cache`, and `VfDiagnostics.registerInspector` (`vf_diagnostics`) for `cache`/`router`/`storage`. Yet [package-dependency-graph.md](../../package-dependency-graph.md) restricts `vf_state`, `vf_http`, and `vf_cache` to `{vf_contracts, vf_core}` (explicitly ordering removal of `vf_state -> vf_flutter` at L49), while [vf_contracts.dart](../../../../../packages/vf_contracts/lib/vf_contracts.dart) exports **none** of those three ports. Both Mermaid diagrams also omit the existing `vf_router`/`vf_i18n`/`vf_storage -> vf_flutter` edge.
- **Consequence:** Milestone 1 implementers cannot move canonical declarations into `vf_state`, `vf_http`, or `vf_cache` without violating [workspace_check.dart](../../../../../tool/workspace_check.dart) or silently dropping config/inspector wiring in custom consumers (reproducing B3 drift).
- **Smallest Fix:** Explicitly define three small portable ports in `vf_contracts` inside [design_draft.md](../../design_draft.md#L65) §1.2, [public-api.md](../../public-api.md), and [package-dependency-graph.md](../../package-dependency-graph.md#L26): read-only runtime config view, snapshot inspector registrar, and controller-observation hook. Update both Mermaid diagrams to separate Flutter-bound modules (`-> vf_flutter`) from pure-Dart/foundation-free modules (`-> vf_core, vf_contracts`).
- **Verification:** Confirm `vf_contracts` lists all three ports, [workspace_check.dart](../../../../../tool/workspace_check.dart) enforces the exact allowlist, and outside-workspace custom-consumer tests verify identical config and diagnostic snapshots for `VfStateModule`, `VfHttpModule`, and `VfCacheModule` (`VF1-COMP`, `QA-UMBRELLA`).

---

### 2. Mandatory runtime requirements (`VF1-I18N`, `vf_config` six-target identity, non-refresh `vf_http`) lack an owning design section and traceability

- **Severity & Classification:** **Blocker** · Required VF 1.0 functionality (Missing required specification & Alternatives Rule gap)
- **Affected Scope (Exact Locator):**
  - [design_draft.md](../../design_draft.md) (Sections 1–6: zero references to `vf_i18n`, `VF.i18n`, `GX-I18N-01`, `GX-I18N-02`, `Slang`, `plural`, `vf_config`, `VF.config`, `named clients`, `progress`, or `HTTP cache bridge`; [L596](../../design_draft.md#L596) cites localization only under `GX-CLI-04`)
  - [requirements-traceability.md](../../requirements-traceability.md#L5-L21) (`VF1-I18N` at [L15](../../requirements-traceability.md#L15) has no Section owner; no `VF1-CONFIG` row exists)
  - [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L11), [L17](../../vf-1.0-verification-matrix.md#L17), [L20](../../vf-1.0-verification-matrix.md#L20), [L30-L31](../../vf-1.0-verification-matrix.md#L30-L31), [L34](../../vf-1.0-verification-matrix.md#L34); [public-api.md](../../public-api.md#L13-L16)
  - Source: [packages/vf_i18n/README.md](../../../../../packages/vf_i18n/README.md#L58); [platform_identity.dart](../../../../../packages/vf_config/lib/src/platform_identity.dart#L2) (`enum VfPlatformTarget { android, ios, web }`); [flutter_bootstrap.dart](../../../../../packages/vf_flutter/lib/src/flutter_bootstrap.dart#L112) (`defaultTargetPlatform.name`)
- **Discrepancy Description & Rationale:** Three mandatory VF 1.0 contracts documented in [concepts_brief.md](../../concepts_brief.md#L44-L45), [public-api.md](../../public-api.md#L13-L16), and [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L30-L31) have no formal design specification in [design_draft.md](../../design_draft.md):
  1. **Localization (`VF1-I18N`, `GX-I18N-01`/`02`):** nested modular catalog merge/collision rules, Arabic pluralization, script-qualified locale persistence, and the mandatory Alternatives evaluation of Slang vs CLI-emitted typed keys (none implemented in MVP `vf_i18n`).
  2. **Configuration & desktop target identity (`QA-CONFIG`):** `VfPlatformTarget` currently enumerates only `{android, ios, web}`—omitting `macos`, `windows`, and `linux`—and `flutter_bootstrap.dart` passes `defaultTargetPlatform.name` (`iOS`) against lowercase capability targets (`ios`). `vf_config` also lacks any `VF1-*` row in [requirements-traceability.md](../../requirements-traceability.md).
  3. **Non-refresh HTTP (`QA-HTTP`):** named clients, portable upload/download progress (`transferred`/`total?`), and the composition-root HTTP–cache bridge.
- **Consequence:** Implementation task cards derived from [design_draft.md](../../design_draft.md) and [requirements-traceability.md](../../requirements-traceability.md) can omit Milestone 4 engine features or fail desktop environment validation.
- **Smallest Fix:** Add one compact subsection in [design_draft.md](../../design_draft.md) (e.g., §2.7 or §3.7) specifying the `vf_i18n` contract + Slang vs CLI typed-key alternatives, `vf_config` six-target `VfPlatformTarget` + normalized platform ID + injectable public config source, and `vf_http` named clients/progress/cache bridge. Add `VF1-CONFIG` to [requirements-traceability.md](../../requirements-traceability.md) and bind both `VF1-I18N` and `VF1-CONFIG` to that section.
- **Verification:** Confirm every `QA-*` row (18/18), `GX-*` ID (32/32), and `VF1-*` row links to an owning section in [design_draft.md](../../design_draft.md), and `VfPlatformTarget` covers all six Flutter targets.

---

### 3. Flutter integration test fixtures have no assigned package boundary under pure-Dart `vf_testing`

- **Severity & Classification:** **Major** · Blocking architectural issue (Package boundary omission)
- **Affected Scope (Exact Locator):**
  - [design_draft.md](../../design_draft.md#L43) (§1.2: 18 packages), [L711](../../design_draft.md#L711) (§6.2: `"expose Flutter integration fixtures at the appropriate boundary"`)
  - [package-dependency-graph.md](../../package-dependency-graph.md#L40), [L45](../../package-dependency-graph.md#L45), [L49](../../package-dependency-graph.md#L49)
  - [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md#L23), [L62](../../vf-1.0-verification-matrix.md#L62) (`GX-UI-01` owned by `vf_flutter, vf_testing`)
  - Source: [workspace_check.dart](../../../../../tool/workspace_check.dart#L10-L21), [L58-L65](../../../../../tool/workspace_check.dart#L58-L65)
- **Discrepancy Description & Rationale:** [package-dependency-graph.md](../../package-dependency-graph.md#L49) locks `vf_testing` to pure Dart (no Flutter SDK) while freezing the graph at 18 packages ([L45](../../package-dependency-graph.md#L45)). Simultaneously, [design_draft.md](../../design_draft.md#L711) and `GX-UI-01` require public Flutter integration fixtures (fake presentation hosts, mounted router/widget test harnesses) without naming which package owns them.
- **Consequence:** Implementers of `QA-TESTING`, `QA-FLUTTER`, and `GX-UI-01` face an unresolved package-ownership split—risking either an unapproved 19th package or leaking `flutter_test` into runtime closures.
- **Smallest Fix:** Name the exact boundary in [design_draft.md](../../design_draft.md#L711), [public-api.md](../../public-api.md#L21), and [package-dependency-graph.md](../../package-dependency-graph.md#L31) (e.g., `package:vf_flutter/testing.dart` with zero `flutter_test` dependency, keeping `vf_testing` pure Dart—or an explicit owner-approved 19th dev package).
- **Verification:** Confirm `vf_testing` passes pure-Dart closure checks in [workspace_check.dart](../../../../../tool/workspace_check.dart) and the designated Flutter test library compiles outside the workspace without `flutter_test` in runtime dependencies.

---

### 4. VF Commerce acceptance structure and deterministic backend contract are unspecified in `design_draft.md`

- **Severity & Classification:** **Major** · Required VF 1.0 functionality (Missing acceptance specification)
- **Affected Scope (Exact Locator):**
  - [design_draft.md](../../design_draft.md#L694), [L709](../../design_draft.md#L709), [L717-L724](../../design_draft.md#L717-L724) (§6.2–§6.3)
  - [concepts_brief.md](../../concepts_brief.md#L120-L148), [L199-L201](../../concepts_brief.md#L199-L201); [vf-1.0-acceptance.md](../../vf-1.0-acceptance.md#L7-L8); [examples/ecommerce/README.md](../../../../../examples/ecommerce/README.md#L1-L5)
- **Discrepancy Description & Rationale:** [concepts_brief.md](../../concepts_brief.md#L120-L148) defines 7 mandatory VF Commerce acceptance areas and 5 offline/online journeys backed by a deterministic test backend, while [examples/ecommerce/README.md](../../../../../examples/ecommerce/README.md) is placeholder-only. [design_draft.md](../../design_draft.md) §6 references Commerce only in summary prose without specifying: (a) how Commerce is reproduced via installed `vf create`/`vf generate` vs checked-in source, (b) the deterministic backend contract (auth/refresh, declared deduplication window required by §2.4, conflict injection, online-only checkout), or (c) which Commerce journeys map to the desktop smoke subset.
- **Consequence:** Milestone 8 handoff can omit required Commerce journeys (registration, guest browsing, pagination, simulated online-only checkout, conflict injection) or hardcode workspace wiring instead of proving the installed CLI workflow.
- **Smallest Fix:** Add a compact VF Commerce acceptance & deterministic-backend table to [design_draft.md](../../design_draft.md#L709) §6.2–§6.3 mapping all 7 acceptance areas and 5 offline/online journeys to CLI generation inputs, backend endpoints/fault hooks, and primary-target vs desktop-smoke coverage; link it from [requirements-traceability.md](../../requirements-traceability.md).
- **Verification:** Confirm 1:1 coverage of all 7 rows in [concepts_brief.md](../../concepts_brief.md#L122-L130) and all 5 rows in [L136-L142](../../concepts_brief.md#L136-L142) inside §6.

---

### 5. Cross-document status contradictions, undisposed 53 deferred MVP cases, and missing consolidated Risks & Mitigations section

- **Severity & Classification:** **Major** · Structural template & traceability gap (`feature-spec-standard.md` Risks & Limits)
- **Affected Scope (Exact Locator):**
  - [design_draft.md](../../design_draft.md#L520) (§4: `"Its exact command and option audit remains open"`) vs [L5](../../design_draft.md#L5), [L694](../../design_draft.md#L694), [cli-command-inventory.md](../../cli-command-inventory.md#L3), and [DECISIONS.md](../../../../../DECISIONS.md#L69) (`VF1-A14`)
  - [public-api.md](../../public-api.md#L3) (`"Sections 1–5 ... are approved"` vs all six sections in [design_draft.md](../../design_draft.md#L5))
  - [design_draft.md](../../design_draft.md#L698) & [L717](../../design_draft.md#L717) (53 D30-deferred Android/IDE cases not itemized or disposed in [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md))
  - [design_draft.md](../../design_draft.md) (no top-level `## Risks & Mitigations` section required by feature-spec-standard.md (local evidence `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/feature-spec-standard.md#L23-L39`))
- **Discrepancy Description & Rationale:** Stale Section 4/API status text contradicts Section 6 and `VF1-A14` on whether the 56-command design audit is complete. Second, while [design_draft.md](../../design_draft.md#L698) cites the 53 D30-deferred cases from [required_cases.json](../../../../../integration_tests/mvp/required_cases.json) (41 Android, 6 iOS IDE, 6 Web IDE), no VF 1.0 audit table maps which of the 53 must close as-is vs fold into Commerce/Milestone 9. Third, cross-cutting security, scalability, prototype-fallback, and runner-availability (`BLOCKED`) risks are scattered inline instead of consolidated under a required `Risks & Mitigations` heading.
- **Consequence:** Handoff authors can misread CLI audit completion, miss countable closure of the 53 deferred Android/IDE cases in Milestone 9, or overlook owner-escalation triggers (Web offline private unlock, Windows ACL binding, package-split threshold).
- **Smallest Fix:** Update [design_draft.md](../../design_draft.md#L520) and [public-api.md](../../public-api.md#L3) to align status with Section 6; add a 3-row disposition summary for the 53 D30-deferred cases (41 Android, 6 iOS IDE, 6 Web IDE) in [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md); and add a concise `## Risks and mitigations` section to [design_draft.md](../../design_draft.md).
- **Verification:** Re-check status consistency across all five governance/audit docs, verify `78 + 53 = 131` explicit case accounting in [vf-1.0-verification-matrix.md](../../vf-1.0-verification-matrix.md), and confirm all five feature-spec-standard.md (local evidence `$HOME/.codex/plugins/cache/egm/egm/0.1.1/resources/document_standards/feature-spec-standard.md#L33-L39`) headings are present.
