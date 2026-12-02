---

# EGM Stage 7 · Design Critic · REVIEW

**Verdict — Resolve the three blocking contracts before freezing the implementation task graph.** The draft explains the product motivation and evaluates concrete alternatives for composition, storage, routing, and generation. The remaining gaps concern what each authority can actually enforce, and who owns the proof at the boundary.

### 1. Blocker · B3 · Composition contract gap

**Affected scope** — §§1.2, 4.2 and 4.4, plus CLI-17.

**Finding and recommendation.** The runtime selects providers from Dart declarations and setup registrations, while the CLI promises to detect route and DI collisions against the actual selection before writing. Consider a custom template that contributes `/products/:id` through a provider factory conditional on the target. An inert preview cannot infer the factory’s effective routes or bindings from its package identity or Dart syntax. The generator can report success for a page that the app later rejects.

Have one versioned, host-readable declaration drive both generation preflight and the runtime wiring for CLI-managed provider, route, and binding facts. If a dynamic contribution can affect the proposed edit and its coverage is unknown, return a typed preflight result. The composition lead and `vf_cli` should jointly verify an outside-workspace custom consumer with a target-conditional collision. Assert zero writes for the collision, zero app callbacks during preview, and agreement with the runtime registry in the passing case. Gate connected generation on that proof. [Canonical composition](../../design_draft.md#L65) · [Connected registry preflight](../../design_draft.md#L549) · [Runtime declaration intake](../../../../../packages/vf_core/lib/src/vf_runtime.dart#L22)

### 2. Blocker · B4 · Filesystem feasibility gap

**Affected scope** — §§1.6 and 4.4, plus CLI-17 and CLI-45.

**Finding and recommendation.** The CLI checks a shared registry’s pre-image, then an editor saves to that path immediately before publication. A project lock coordinates VF processes only. Even an atomic rename can replace the editor’s newer file. Recovery has the same race between comparing the post-image and restoring it. The current executor checks and writes separately, so it supplies no proof for the stronger contract.

Define which create, replace, and recovery operations the host executor can safely support under the declared editor model. Use exclusive install for new paths and require a qualified replacement and recovery mechanism for existing paths. Where the mechanism is unavailable, fail before mutation and bring any impact on mandatory one-command generation to the owner. The `vf_cli` owner should inject an independent editor save after the final comparison in both apply and recovery on macOS, Windows, and Linux. Verify the editor’s bytes survive and the result names the affected path. Make this a prerequisite for shared registry writes. [Host write boundary](../../design_draft.md#L574) · [Current apply](../../../../../packages/vf_cli/lib/src/project/generated_file_transaction.dart#L127) · [Current rollback](../../../../../packages/vf_cli/lib/src/project/generated_file_transaction.dart#L249)

### 3. Blocker · B2 · Durable identity and retention contradiction

**Affected scope** — §§1.5, 2.4 and 2.6.

**Finding and recommendation.** The draft promises that a retry of an uncertain enqueue with the same ID and payload returns the existing receipt. It also permits bounded expiry of terminal receipts. An enqueue reply can be lost, the command can later sync, and the receipt can expire before the caller retries. The same ID can then look new. If server deduplication has also expired, a second effect is possible. The replay rule for interrupted dispatch cannot protect an entry recreated as a fresh submit.

Define an explicit local idempotency horizon and the outcome for an ID whose prior acceptance can no longer be established. Retain enough durable identity and payload information to honor retries within the supported horizon. After it, return a typed expiry or reconciliation result. The core sync and store owners should suppress the enqueue reply, settle the command, advance both retention clocks, restart, and resubmit the same ID with both matching and changed payloads. Assert the documented outcomes and no second dispatch. [Durable identity promise](../../design_draft.md#L160) · [Submit and retention rules](../../design_draft.md#L317)

### 4. Major · B1 · Web credential fence gap

**Affected scope** — §§1.5 and 2.1–2.3.

**Finding and recommendation.** The draft requires stale credential commits to be fenced and proposes browser-managed HttpOnly cookies as a candidate. If account A’s held refresh later delivers `Set-Cookie` for the same cookie slot used by B, dropping the Dart result cannot reject the browser’s cookie update. A request owned by B could then fail or authenticate under the wrong server identity.

Qualify Web auth providers at the browser and backend boundary. Require proof that a retired response cannot install an effective credential or clobber its replacement, using an appropriate server-side protocol or a verified drain. The session authority and Web auth owners should hold a real refresh response across A → B activation, release it, and verify the identity the server actually sees on B’s next authenticated request. Include this in the early Web provider gate. [Credential cleanup](../../design_draft.md#L154) · [Web auth candidate](../../design_draft.md#L274) · [Refresh commit contract](../../design_draft.md#L295)

### 5. Major · Proof ownership gap · Web offline boot

**Affected scope** — §§2.2, 2.5 and 6.3.

**Finding and recommendation.** The design requires a release app to boot with both origin and API unavailable, but leaves the shell install and deployment contract unassigned. A passing IndexedDB restart test inside a loaded page would leave the cold-boot requirement open. Assign the generated Web shell or Commerce deployment owner the versioned asset and offline navigation contract. Require a separate release artifact proof that terminates the browser process, reopens the installed origin with both servers unreachable, and observes the guest or locked entry before testing private restore. [Offline shell requirement](../../design_draft.md#L274) · [Web release lane](../../design_draft.md#L719)

All requested files were available. The findings come from read-only design and source inspection. Product verification remains pending.
