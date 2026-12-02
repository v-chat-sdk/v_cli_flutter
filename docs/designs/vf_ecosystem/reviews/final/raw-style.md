---

# EGM Stage 7 · Style review

## 1. Major · CALIBRATE · Define what scaffold approval covers

**Affected scope.** [Design §4.3, trust decisions](../../design_draft.md#L570), [§4.4, preview and staging](../../design_draft.md#L574), and [CLI inventory, saved-plan approval](../../cli-command-inventory.md#L118).

**Style rationale and consequence.** File apply promises exact reviewed bytes, while a `vf create` dry run deliberately avoids running Flutter. Some scaffold content and native anchors become known only after staging. The text leaves the implementer to decide what a saved approval permits the CLI to publish when those results differ from the preview.

**Smallest fix.** In §4.4, say which staged outputs an approval may cover by validated constraints, and which changes require a revised preview before publication. Apply that rule to interactive confirmation and saved plans. Keep dependency resolution tied to the separately approved step already described in the inventory.

**Verification.** In `CLI-06` and `CLI-44`, replay a saved create plan against both an expected scaffold and one with a changed native anchor. Assert the approved publication outcome in the first case and an untouched destination with a revised preview or explicit failure in the second.

## 2. Major · CALIBRATE · Bound the local submission retry guarantee

**Affected scope.** [Design §2.4, operation identity](../../design_draft.md#L319) and [receipt retention](../../design_draft.md#L324). The [B2 decision](../concepts/synthesis.md#L39) requires stable identity through recovery.

**Style rationale and consequence.** The same ID and payload are promised the existing receipt, yet terminal receipts have bounded retention. The draft defines expiry behavior for **server** deduplication but leaves a delayed **local** retry after receipt expiry unspecified. A caller recovering a lost enqueue response could submit an already-applied edit as new work.

**Smallest fix.** State the local retry guarantee in terms of the period during which VF retains evidence of acceptance. Define the caller-visible outcome and remedy when that evidence expires. Leave the numeric limit to the existing measurement gate.

**Verification.** Lose the local enqueue response, settle the operation, and retry its ID after restart on both sides of the retention boundary. Assert the existing receipt while evidence is retained and the documented expired or uncertain outcome without a second dispatch afterward.

## 3. Major · CALIBRATE · Name the capabilities the full starter activates

**Affected scope.** [Design §1.2, provider selection](../../design_draft.md#L65), [§4.1, Quick Start](../../design_draft.md#L533), [API inventory, opt-in rule](../../public-api.md#L30), and the [approved concepts](../../concepts_brief.md#L52).

**Style rationale and consequence.** “All official modules” and “outside the full default preset” can be read as enabling session and durable sync automatically. The approved concepts keep authentication and account-scoped sync optional, and §§1–2 describe their explicit activation. A generator author could require an auth or journal configuration for a default starter that is supposed to run without backend credentials.

**Smallest fix.** Name the six official feature packages in the full preset and state that session authority and durable sync activate only when explicitly configured, including in full installations. Point Quick Start and the API inventory to that rule. Show Commerce as the consumer that supplies those declarations.

**Verification.** Compare direct full and generated Quick Start provider plans. Start both without auth configuration and assert zero session, journal, or sync-worker startup. In the Commerce fixture, assert that explicit declarations activate the selected providers.

## 4. Major · CALIBRATE · Separate inspection from resolving a lazy binding

**Affected scope.** [Design §5.6, ownership and diagnosis acceptance](../../design_draft.md#L685), [§1.3, lookup behavior](../../design_draft.md#L100), and [RFC 0005, dependency inspection](../../../../../rfcs/0005-di-scope-overrides.md#L74).

**Style rationale and consequence.** “Prove lazy lookup does not activate” reverses the approved `find` behavior for synchronous lazy bindings. A test written literally could reject a conforming resolver or require a lookup that returns before a service exists.

**Smallest fix.** Replace the phrase with “Verify that diagnostic reads leave lazy bindings uninitialized.” Keep registration and capability discovery checks in §1.3.

**Verification.** Count factory calls. Inspect the binding through the authorized readers and assert zero calls. Resolve the same binding through `find` and assert one call and a subsequent observation of the active instance.

## 5. Nit · CALIBRATE · Give the CLI audit one status

**Affected scope.** [Design §4 opening](../../design_draft.md#L520), [command audit](../../cli-command-inventory.md#L110), and [decision VF1-A14](../../../../../DECISIONS.md#L69).

**Style rationale and consequence.** Section 4 says the command and option audit remains open. The inventory records a completed design audit with 56 acceptance cases, while parser and consumer verification remain pending. The wording can send the implementation planner back through an audit already supplied for review.

**Smallest fix.** Use one sentence in §4. “The command inventory records 56 design-audited cases. Candidate syntax remains subject to final review and parser and consumer verification.”

**Verification.** Confirm that §4, the inventory, and VF1-A14 identify the same completed design work and the same pending evidence.

**Review scope.** Read the full 742-line draft and checked the requested local references and relevant source with `wc`, `cat`, `nl`, `sed`, and `rg`. All requested files were available. This was a read-only document and source review.
