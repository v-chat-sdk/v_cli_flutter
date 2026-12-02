# vf_core

`vf_core` is the pure Dart runtime for V CLI Flutter. It provides independent scope trees, typed dependency resolution, module readiness, resource ownership, and bounded runtime inspection. The only runtime dependency is `vf_contracts`.

## Start a runtime

```dart
import 'package:vf_core/vf_core.dart';

const endpoint = VfKey<String>(qualifier: 'endpoint');
const summary = VfKey<String>(qualifier: 'summary');
const formatter = VfKey<String Function(String)>();

Future<void> main() async {
  final runtime = await VfRuntime.start(
    register: (bind) {
      bind.value('default', key: endpoint);
      bind.lazy<String Function(String)>((_) => (value) => 'Endpoint: $value');
      bind.lazyAsync(key: summary, (context) async {
        return 'Endpoint: ${await context.resolve(endpoint)}';
      });
    },
  );

  try {
    final feature = runtime.root.openChild(
      registrations: [
        VfRegistration.value(endpoint, 'feature', overrideInherited: true),
      ],
    );

    print(feature.find(formatter)(feature.find(endpoint))); // Endpoint: feature
    print(await feature.findAsync(summary)); // Endpoint: default
  } finally {
    await runtime.close();
  }
}
```

## Scopes and declarations

A `VfKey<T>` pairs a non-nullable registered type with an optional exact string qualifier. `find` and `findAsync` select the nearest visible binding. `find` returns values and synchronous lazies directly. It throws `async_resolution_required` before activating an async binding, even if another caller has already resolved that binding. `findAsync` supports either kind and accepts an optional caller cancellation signal. `resolve` remains an async entry point. `isRegistered` checks a visible binding without activating it.

The root `register` callback records declarations through `value`, `lazy` and `lazyAsync`. Registration closes when the callback returns. A child validates all its declarations before admission. Each scope accepts a key once and requires `overrideInherited: true` to replace a visible ancestor binding. A creator can depend on resources from its own scope or ancestors. For example, a root singleton cannot retain a child-scoped service by capturing a child handle.

A module's public bindings are visible through the same scope tree. Set `modulePrivate: true` to limit a binding to creators and readiness callbacks in its declaring module. Creator lookups preserve that module identity while using the appropriate scope.

- `VfRegistration.singleton` accepts synchronous or asynchronous creation. The declaring scope shares one in-flight instance across eligible requests and supplies the context for its dependencies. A failed attempt can be retried after rollback.
- `VfRegistration.factory` runs for each request. Its dependencies and scope-managed results use the effective requester. Set `ownership: VfOwnership.caller` to transfer cleanup on successful delivery or `VfOwnership.external` to keep cleanup with an external owner from the outset.
- `VfRegistration.value` borrows an existing value by default. Set `ownership: VfOwnership.scope` and supply a disposer to transfer an existing resource when the declarations are installed.
- `scope.own(value, dispose: ...)` transfers an acquired resource to the scope. `context.own` inside a creator or readiness callback also includes that acquisition in its failure rollback. The application retains responsibility for partial allocations it has yet to hand to VF.

A disposer can be synchronous or asynchronous. Only values with a disposer require VF cleanup tracking. A runtime rejects competing claims to a live disposable object and uses weak identity history where Dart objects support it. After a successful caller handoff, the caller can make a new explicit transfer. VF rejects observed borrowing of a scope-managed disposable by a caller-owned creator because the caller can outlive the scope.

## Module startup and shutdown

`VfRuntime.start` validates the module graph, provider selections and bindings before any user readiness callback. Each `VfModule` can declare dependencies, registrations, provided and required capabilities, and a readiness callback. Among ready modules, IDs determine order lexically. Required capabilities contribute dependency edges and must be available for the supplied runtime target. A replacement names the original module and covers every capability in its activation unit. `observeCapability` reads provider availability without activation. `require` resolves the selected provider's exact root binding. Startup awaits readiness and rolls back acquired VF resources if it fails.

Each request can supply a `VfCancellationSignal`. Cancelling a caller affects that waiter. Closing a requester also cancels its waiters. A shared singleton continues under its owning scope, and factory code can observe cooperative cancellation through `VfResolution.cancellation`. The runtime controls its scope and creator signals. A creator should use the supplied context for VF-managed work and check its signal before app-controlled side effects after an await.

`close` fences the subtree synchronously and shares its completion among concurrent callers. It closes children before their parent and awaits acquired disposers. Known dependents clean up before their dependencies, with reverse acquisition order for independent resources. A disposer awaiting its own scope or an ancestor receives `close_reentrant`. Close can finish while logically cancelled creation is physically pending. A returned late managed result or undelivered caller-owned result is cleaned up once, and late external results are discarded. The delivery boundary is the final synchronous eligibility check and completion of the request future. When the consumer uses the result after another await or crosses its own lifecycle boundary, it should check that its owner is still active.

## Failures and inspection

The runtime reports `VfFailure` with stable codes, safe context and, when applicable, ordered cleanup causes. Registration errors identify the scope and any existing binding. Creation failures can include `rollbackFailures`, startup failures can include `shutdownFailures`, and an unsuccessful close returns `cleanup_failed` with `failures`.

Inject a `VfDiagnosticWriter` into `start` for runtime events, including late outcomes that arrive after close. Keep the supplied observer available independently of the scope. The core reports fixed outcomes, opaque scope, binding and resource IDs, and redacted metadata. Scope `snapshot()` reads counters, registrations and recent resolution metadata without creating dependencies. Registration, resource ID and recent resolution lists are capped by `snapshotLimit` (0–256, default 64 with a writer and 0 otherwise). Counts remain available at a limit of 0. Ordinary factory results contribute to counters and each successful resolution records metadata when inspection is enabled.

The lifecycle and inspection contracts follow [RFC 0001](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/rfcs/0001-runtime-contracts-and-ownership.md) and [RFC 0005](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/rfcs/0005-di-scope-overrides.md). Wire transport and host inspection belong to their later integration tasks.

## Verification

Run from this package root with the workspace resolved.

```sh
dart fix --apply
dart format .
dart analyze
dart test test/provider_resolution_test.dart
dart test
```

These are controlled Dart VM tests, including the retained ownership suite and the VF1-1.02 conformance cases. Flutter, platform runs and host inspection have separate acceptance gates.
