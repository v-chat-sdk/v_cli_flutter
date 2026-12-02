# vf_contracts

**Status:** The internal MVP supplies portable ports and version 1 diagnostic envelopes. VF1-1.01 adds typed provider metadata. VF1-2.01 adds the portable session and durable-store contracts.

Classification: Foundation / pure Dart. Planned work: P2.1.

P2.1 proves the ownership and cancellation cases before finalizing the first pure Dart contracts. Shared Flutter widget types, where needed, belong at the engine-free Flutter boundary. See the [Detailed Implementation](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Responsibility

Portable public ports, DTOs, capability IDs, cancellation/error semantics and versioned inspection protocol.

`VfCancellationSignal.isCancelled` fences work synchronously, while `cancelled` lets an adapter observe cooperative cancellation. `VfOwnership` distinguishes scope cleanup, caller handoff, and externally managed instances. Cancelling an individual waiter does not give that waiter authority over the owner’s shared acquisition.

`VfDiagnosticIdentity` carries app, environment, running instance, and diagnostic session IDs. Event and snapshot JSON uses `version: 1` and a nonnegative sequence. Readers accept additive fields at the supported version and reject malformed core fields or unsupported versions. Diagnostic capture, bounds and redaction belong to `vf_diagnostics`.

## Provider descriptors

`VfProviderDescriptor` uses schema version 1 to describe a provider's stable ID, capabilities, bindings, requirements and targets. The CLI can validate and read the descriptor before generation without instantiating the provider. The runtime validates compiled registrations independently before activation. `VfCapabilityKey<T>` combines a stable capability ID with its public service type. `VfCapabilityObservation<T>` describes the selected capability without resolving its binding.

`VfTransferProgress` reports transferred bytes and an optional total. `VfHttpAttemptMetadata` records delivery certainty separately from a request's outcome. The HTTP, storage and cache adapter ports retain their existing method signatures.

## Session and durable-store contracts

`VfSessionAdmission` closes local work synchronously. `VfFencedStore` acquires
a writer epoch for one app and environment. Writes must match both that epoch
and an eligible generation at commit. A conditional control commit distinguishes
confirmation, definitive rejection and unknown delivery. Recovery accepts an old
revision only after verified abort or acquisition of a fresh writer epoch.

`VfOwnerAttachment` withdraws the old generation's UI immediately and reports
detachment separately. Store and credential participants must verify their own
proof that submitted writes have drained or are fenced before purging the retired
generation. The controlled conformance tests verify the public outcomes and
proof binding. Physical persistence is qualified separately for each provider.

## Dependency boundary

No VF implementation packages, Flutter or engine dependencies. Keep dependency footprint minimal.

Follow ../../ARCHITECTURE.md. Do not add dependencies or change public contracts without coordinating with the lead agent. Candidate engines must be verified during Phase 0.

## Implementation sequence

1. Define minimal engine-independent contracts for HTTP, storage, cache, localization, navigation intent/results, module lifecycle, logging/diagnostic ports and resources. Keep Flutter widget/route builder types in Flutter-specific packages.
2. Define typed errors, cancellation semantics, capability IDs, event envelopes, schema versioning and JSON-safe bounded snapshots. Document nullability, ownership and platform capability semantics.
3. Review contract ownership with every downstream owner before implementation; do not wrap engine-specific APIs in fake universal abstractions.

## Acceptance tests

- [ ] Contract DTO serialization round-trip, version tolerance and malformed input handling.
- [ ] No forbidden imports or cycles; compile pure Dart standalone.
- [ ] Contract semantics reviewed with core, official adapters and external plugin prototype.

## Definition of done

Read ../../AGENTS.md and ../../PLAN.md before work. Follow the task authorization and prerequisites in the final implementation plan. Document public API, limitations, ownership/error behavior, supported platform evidence and engine escape hatches where relevant. Add unit/negative tests and applicable integration tests. Register safe diagnostic events/snapshots when participating in the runtime. Run format, analyze and relevant tests, and report real results. Update changelog and README once initialized.

## Future directory contents

`lib/` public API and `lib/src/` implementation; `test/` reproducible tests; `example/` usage; `skills/` agent instructions. Host packages may have `bin/`. The first implementation phase creates the actual pubspec and source files; nothing here is executable yet.

## Portable HTTP providers

Implement `VfHttpClient` and provide `vfHttpCapability`. Return the shared
response data for ordinary successful requests and use `VfHttpErrorCode` in
portable `VfFailure` values. Preserve readable HTTP error status before body
decoding can hide it. Use `vfHttpDiagnosticOrigin` in portable diagnostics and
detach cancellation listeners after settlement. The reference implementations
share the host-side `vf_testing/http_loopback.dart` conformance suite.

Apps can require `vfHttpDownloadProgressCapability` if they need download
events, or `vfHttpSessionCapability` if they require configured session
refresh. Advertise those capabilities only when their behavior can be
provided. The baseline interface and its consumers remain independent of
either HTTP engine.
