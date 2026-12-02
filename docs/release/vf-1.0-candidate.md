# VF 1.0 candidate review

The candidate remains local. Use the [release evidence gate](../testing/vf-1.0-release-gate.md) to assemble the exact source, SDK, consumer, artifact, and runtime receipts before making a distribution decision.

The portable credential channel has passed controlled tests. Enable a real credential provider only after its target-specific restart, stale-write, retirement, and purge acceptance. Ordinary data can use the fenced SQLite and IndexedDB stores independently. Document the platform SQLite linkage choice, browser strict-durability and Web Locks requirements, and package notices in any release archive.

The reference Commerce app uses synthetic data and a deterministic in-process handler. It makes no payment calls and installs no credential backend. Its optional ordinary storage and sync replay do not imply a real server idempotency guarantee.

Use the [qualification handoff](../testing/vf-1.0-local-followup.md) for each remaining host, device and signing prerequisite. The candidate packet keeps the source inventory, exact local CLI executable, artifact digests, package checks and gate output. Retain each observation with its own scope when adding a case receipt to the unified gate.
