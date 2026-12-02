# Benchmarks

The [controlled MVP baseline](baseline-mvp.md) defines the pinned startup, value-resolution and widget navigation workloads and their replay commands. The wider VF 1.0 suite below defines the planned candidate measurements. Compare against the MVP where the public behavior matches, and establish a candidate baseline for new behavior. [Verification design](../docs/designs/vf_ecosystem/design_draft.md#section-6-verification-performance-compatibility-and-release-readiness)

## Workloads

| Suite | Fixed workload and measurements |
| --- | --- |
| Startup and DI | Cold and warm app/runtime startup, module setup and registration. Exercise sync value and factory lookups at fixed scope depths, async cold, coalesced and warm resolution, and disposal. Measure startup/lookup latency, work and allocations. Separate controlled factory wait from framework processing. |
| State and lifecycle | Repeated controller create/init/close, owned timers and subscriptions, primitive reads/writes, batches, computed and shared-map selectors, collection replacement and frame/rebuild counts. Hold and release observations through repeat teardown. |
| Routing and presentation | Same-path entry, push/pop, replace and nested tab switching with owned controllers. Measure command and committed navigation latency, frame cost and scope counts. Run equivalent visual and nonvisual cases separately where supported. |
| HTTP and storage | Compare a fixed in-process transport with the same real loopback request workload. Record framework, transport and payload cost. Measure cache hit, miss, write, stale revalidate and persistence, separately from engine opening. |
| Journal and account reset | Measure durable enqueue/ack, empty/warm/near-limit recovery and known interrupted dispatch using fixed records. Measure reset under held owned operations and report elapsed time, pending/discarded operations and retained owners. |
| Diagnostics and retention | Measure the same workload with inspection disabled and enabled. Include bounded reads with slow providers, logging/sink pressure, record sizing, paging and owner cleanup. Report actual VF live counts and separately sampled retained memory. |
| CLI and release size | Time installed CLI base create, connected page and feature generation. Record scaffold and package/tool cache states and component timings. Compare equivalent release app artifacts by build mode and architecture and report executable/bundle size with asset and dependency provenance. |

## Run records and comparisons

- Record source or archive digest, lockfile, runner/device/OS, Dart and Flutter versions, build mode, renderer, build and measurement commands, input sizes and seed, process/cache states, warmup and repetition counts and measurement boundaries.
- Retain individual raw samples with units, trial order and valid exclusion reasons. Report p50 and p95 with the quantile method and sample count. For discrete rebuilds and disposal, include counts per operation and final retained scope/resource counts. Report medians and variability alongside any ratios.
- Separate cold from warm, live device timing from synthetic tests, and debug inspection overhead from release size or timing. Measure comparable app work on the same hardware and SDK. Match storage policy and transport behavior, or report their differences explicitly.
- Use pinned GetX, Riverpod, Bloc or Provider versions only where the compared workloads provide equivalent behavior. Report the fixture and scope for each comparison. Keep unsupported comparison cells explicit. Establish release thresholds with representative measured baselines.

Run the candidate checkpoint with an exact retained baseline run directory. The driver replays the unchanged 10-warmup and 30-trial startup, lookup, and widget navigation workloads. Raw samples and the host comparison are retained. Device frame timing and cross-engine claims require matched environments.

```sh
dart benchmarks/run_vf_benchmarks.dart --baseline <retained-run> --out <new-output>
```

`dart benchmarks/run_runtime_profile.dart` measures empty and 193-module startup and close, child scope turnover, inherited synchronous lookup, asynchronous cold and warm resolution, typed capabilities, and synchronous lookup with real diagnostics. It rotates workload order across 10 warmups and 30 measured trials. Quantiles are per operation. Each run checks dependency values and confirms that the measured scopes close with zero live resources.

Use a separate VM profiler run to locate CPU and allocation costs. Keep profile runs separate from timing runs.

```sh
dart --profiler --enable-vm-service=0 benchmarks/run_runtime_profile.dart --profile lookup-async-warm
```
