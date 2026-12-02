# RFC 0003 — GetX migration deferral

**Accepted by the project owner during EGM requirements clarification.** [Decision D21](../DECISIONS.md#product-scope-decisions-after-phase-0)

## Decision

Design V CLI Flutter for new apps built with VF. GetX's simplicity informs the developer experience. VF defines its own APIs, ownership and lifecycle, extension contracts and debugging behavior.

GetX migration reports, automated conversions, compatibility adapters, backward compatibility, and coexistence requirements are outside the current development scope. GetX is excluded from the runtime dependency graph. This decision supersedes the GetX migration command and report previously planned for Phase 5. `vf upgrade` applies to VF projects.

## Rationale and acceptance

Incremental adoption inside GetX apps could reduce migration effort for those users. It would also introduce a second set of assumptions about application startup, dependency lookup and navigation ownership. Starting with new applications lets the project validate VF's own behavior and API before taking on that compatibility burden.

- Full, minimal and custom installations, public extension contracts, community plugins and replaceable engines remain in scope.
- Quickstarts and reference apps teach VF from a clean start. Compare external frameworks in benchmarks where useful for evaluating equivalent workloads.
- Check the resolved runtime graphs for GetX absence as part of the planned composition verification. GetX migration or compatibility work is not a prerequisite for release.

Reconsider migration in a separate decision after VF reaches a stable release and there is demonstrated community demand.
