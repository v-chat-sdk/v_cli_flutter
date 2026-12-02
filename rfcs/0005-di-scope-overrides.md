# RFC 0005 — Explicit DI scope overrides

**Status: Scope ownership and async factory disposal policy agreed during EGM requirements clarification.** API signatures, race handling, disposal mechanics and the inspection schema require prototype validation. [Decisions D23–D25](../DECISIONS.md#product-scope-decisions-after-phase-0)

## Registration and resolution

- A dependency key consists of its registered type and an optional qualifier. The type and qualifier together determine whether two registrations address the same dependency.
- Resolve a key in the current scope first, then walk toward the root and select the nearest visible match. Ancestor dependencies are inherited automatically. The existing module visibility rules govern access to module-private registrations.
- Use ordinary registration for a new key. If the key already exists in the same scope, reject the duplicate. If the key is inherited, require an explicit override. An override without a matching inherited key is an error.
- An override has its own registration and owner. Descendants inherit it through ordinary lookup. The parent's binding and sibling scopes keep their own resolution behavior.
- Declare registrations and overrides as part of scope setup. Reject replacement of an initialized registration under the default policy. An active ancestor can still have a newly configured child with an explicit override. The initial design has no global switch for implicit shadowing.
- Plugins and adapters follow the same DI rules. Validate conflicting plugin replacements before initialization callbacks run. When a plugin replaces an implementation for a capability, it must also follow the existing explicit capability replacement contract.
- Registration and resolution errors identify the dependency key and scope. Where applicable, include the existing registration, its owning scope and source, and the attempted registration or override. Give a correction appropriate to the failure, such as declaring an explicit override, using a different qualifier, or removing a duplicate declaration. Apply the diagnostic redaction policy to error output.

Implicit shadowing makes local setup shorter. It also means that adding a registration can silently change which instance an entire subtree receives. Explicit overrides preserve local flexibility and make that change visible in code and diagnostics.

## Lifetime and ownership

Every dependency instance has an explicit owner. Looking up an inherited registration leaves the registration in its declaring scope. A lookup can borrow an existing instance or create a new instance according to the policy below. Closing a child disposes its own resources and closes its descendants under the normal shutdown rules. Borrowed ancestor dependencies remain available to their owners and other open children.

A singleton resolves its dependencies from the scope that owns the instance, even when a child triggers lazy initialization. VF must reject wiring a shorter-lived instance as a dependency of a longer-lived registration through its managed APIs. Record invalid lifetime relationships that VF can observe. The graph shows declared relationships and resolutions VF observes. Arbitrary references held by app code are outside that graph.

| Registration | Creation | Instance owner |
|---|---|---|
| Singleton | Once | Registration scope |
| Lazy singleton | On first resolution | Registration scope |
| Async singleton | Once asynchronously | Registration scope |
| Scoped singleton | Once per designated scope | Designated scope |
| Scope-managed factory | Fresh instance on each resolution | Effective requesting scope |
| Caller-owned factory | Fresh instance on each resolution | Developer |
| External instance | Created externally | External owner |

Test helpers create independent runtimes and scopes that support explicit production-dependency overrides. Each test sets up its own base registrations so a child can override an inherited key. Parallel tests use their own containers and require no mutable global reset. The examples below illustrate setup and lookup with provisional method names and signatures.

```dart
scope.singleton<ApiClient>(DefaultApiClient.new);
checkoutScope.override<ApiClient>(CheckoutApiClient.new);
final client = checkoutScope.find<ApiClient>();
testScope.override<ApiClient>(MockApiClient.new);
```

## Factory ownership

The scope that registers a factory owns its definition. Each scope-managed instance belongs to the effective requesting scope. For a direct lookup this is the scope making the request. A factory resolves its dependencies from that scope and can use explicit overrides visible under the existing module access rules. When a singleton starts initializing, lookups on its behalf use its owning scope. If a checkout scope triggers a root singleton and that singleton obtains a factory-created dependency, the root scope owns that dependency and supplies its resolution context.

For example, checkout and profile can each create two `ApiClient` instances using one factory registered at the root. Closing checkout disposes its two managed instances. Profile keeps its instances and the root factory remains available. Illustrative API:

```dart
appScope.factory<ApiClient>((scope) => ApiClient());
final firstClient = checkoutScope.find<ApiClient>();
final secondClient = checkoutScope.find<ApiClient>();
await checkoutScope.dispose();
```

Scope-managed ownership is the default for disposable factory results. The caller-owned option explicitly assigns disposal to the developer after successful handoff. Externally owned registrations stay with the external owner. VF never transfers ownership implicitly. Prototype lifetime validation for dependencies borrowed by a caller-owned object.

### Acquisition and disposal

- Support synchronous and asynchronous creation and disposal. Give each tracked managed instance a unique identity and dispose it exactly once. Reject a factory's attempt to assign a second owner to an already managed instance.
- Failed initialization reports a typed failure and cleans up resources already acquired for that attempt that VF owns. Borrowed dependencies and objects acquired by other requests remain with their owners. A factory that allocates resources before throwing must release any resources it kept outside VF's ownership.
- Dispose owned dependents before their dependencies where VF knows the relationship. Use reverse acquisition order for independent resources. A disposal failure is recorded and aggregated while other eligible resources continue to be cleaned up. [Runtime ownership RFC](0001-runtime-contracts-and-ownership.md)
- Retain live scope-owned resources while VF has a cleanup obligation. Release references after cleanup and keep bounded diagnostic history. A long-lived scope holding many active disposables needs a tracking record for each one. Ordinary non-disposable factory objects use aggregate counters and bounded event metadata without strong-reference retention. Caller-owned and external resources can record ownership metadata without registering a VF disposer.

### Async factory cancellation and scope disposal

Entering closure stops new resolutions, logically cancels pending requests and signals cooperative cancellation where supported. Concurrent disposal calls share the same operation. When that operation finishes, the scope is closed and previously acquired scope-owned resources have completed disposal or had their cleanup errors reported. Dispose dependents before their dependencies. A cancelled factory cannot deliver a usable instance or reactivate the scope. Disposal completes independently of factory work that remains unfinished after cancellation.

Observe late successes and errors even after scope closure. Clean up a late scope-managed result or an undelivered caller-owned result exactly once. Successful handoff through the explicit caller-owned API makes the developer responsible for its disposal. Leave externally owned instances to their owners. Test both sides of the handoff race so a result has exactly one cleanup owner. A factory remains responsible for any partial allocation it has yet to return to VF.

Late cleanup may run after the requesting scope's dependencies are gone. Use cleanup that can run without resolving through the closed scope or using resources it already disposed. Guard VF-managed delivery so a cancelled result cannot update a disposed controller. Report late initialization and cleanup errors through the runtime's approved error and diagnostic path. Distinguish logical cancellation from physical completion, late cleanup success and late cleanup failure in bounded diagnostic records.

The MVP has one closure policy. Use controlled futures to validate cancellation, handoff and cleanup. Leave extra shutdown modes, configurable cleanup deadlines and resource-draining APIs contingent on prototype evidence. The prototype must identify any acquired-resource disposer that can stall closure, since closure still awaits acquired resources' cleanup.

## Dependency inspection

Expose the same read-only, bounded and redacted dependency data to CLI, DevTools and MCP under the existing inspection policy. Include registered keys and types, safe qualifiers, owning scopes, inherited bindings and explicit overrides. Show the selected registration and the scope path used to resolve it. Report declared and observed dependency edges distinctly. Include initialization and disposal status and observed cycles, invalid lifetime relationships and registration conflicts. Inspection reads metadata without triggering lazy initialization or exposing dependency instances, constructor arguments or secrets. Disabled diagnostics retain no inspection payloads. [Inspection RFC](0002-diagnostics-and-host-inspection.md)

For factories, expose the registration scope and effective requesting scope, the ownership mode and owner, and IDs for tracked managed instances. Report aggregate creation and disposal counts, active managed instances, pending async creations, initialization failures and disposal failures. Treat outstanding work and unexpected active counts as potential leak indicators. Use bounded metadata for observed activity. Inspection leaves factories uninvoked and does not extend instance lifetimes.

For example, checkout has its own `ApiClient` while catalog uses the app's binding.

```mermaid
flowchart LR
    app[App scope] -->|owns| appBinding[ApiClient bound to DefaultApiClient]
    app --> checkout[Checkout scope]
    app --> catalog[Catalog scope]
    checkout -->|owns| checkoutBinding[ApiClient bound to CheckoutApiClient]
    checkoutBinding -.->|overrides| appBinding
    catalog -->|inherits| appBinding
```

The following are proposed CLI forms. The CLI UX and host integration gates will validate the syntax and output.

```text
vf inspect dependencies
vf inspect dependencies --scope=checkout
vf inspect dependencies --graph
vf inspect dependencies --conflicts
vf inspect dependencies --json
```

## Acceptance tests

These are planned test cases for `vf_core`, `vf_testing` and diagnostic integration. Run the controlled ownership prototype at P2.1, carry the same races into the core tests at P2.2 and reuse them in the P2.6 harness. Verify host parity across actual CLI, DevTools and MCP consumers. See the [MVP execution specification](../docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

| Case | Setup and action | Expected behavior |
|---|---|---|
| New key and inheritance | Register one key at the root and a different key in a leaf. Resolve both from the leaf. | The leaf resolves its local key and the ancestor key without copying registrations. The ancestor registration retains its owner. |
| Nearest override and isolation | Declare an override in one child. Resolve the key from that child, its descendant, the root and a sibling. Then declare an independent override in the sibling. | The first subtree uses its nearest override, the root retains its binding, and each sibling can select its own implementation independently. |
| Implicit shadowing | Use normal registration for an inherited key. | VF rejects the registration and identifies the inherited owner and the explicit override operation. |
| Duplicate registration | Register the same key twice in one scope, including a second override for an already overridden key. | VF reports a conflict and preserves the first registration. |
| Missing override target | Override a key available only in another sibling or absent throughout the tree. | VF rejects the override and identifies the missing inherited key. |
| Qualified keys | Register unqualified and differently qualified implementations of one type. Override one exact key in a child. | The chosen qualifier resolves independently. The other bindings remain available. |
| Initialized binding | Attempt to replace an initialized binding in its owning scope. Then configure an override in a new child. | Direct replacement fails and preserves the active instance. The newly configured child can own a separate override. |
| Singleton owner | First resolve a lazy root singleton from a child that overrides one of its dependencies. Resolve it again from a sibling. | The singleton initializes once using the root dependency. Both callers receive the same root-owned instance. |
| Invalid lifetime | Make a parent-owned singleton request a child-only key when the child first resolves that singleton. Attempt an explicit VF-managed link from a longer-lived registration to a shorter-lived one. | Owner-scoped lookup leaves the child binding inaccessible to the singleton. VF rejects the invalid managed link and identifies the two owners. |
| Disposal | Close a child with an owned override and a borrowed dependency. Resolve the borrowed dependency from the root and a still-open sibling. | The child-owned instance is disposed exactly once. The borrowed instance remains usable until its owner closes. |
| Cycles | Resolve a dependency chain that returns to a key already being resolved. Exercise concurrent callers requesting the same valid lazy singleton separately. | The cycle error includes the key and scope path. The valid concurrent lookups share the in-flight initialization without a false cycle. |
| Plugin conflict | Configure two plugins to replace the same target in one composition. | Validation reports the target and both contenders before initialization callbacks run. |
| Parallel test overrides | Create two independent test runtimes with different explicit mocks for the same production key. Resolve and close them concurrently. | Each runtime uses and disposes its own mock. Test overrides leave the production container unaffected and require no global reset. |
| Graph and privacy | Inspect a fixture with an inheritance chain, override, lazy binding, disposed scope and validation errors, and include sensitive values in the fixture. | Safe metadata identifies the selected owner, path, graph edges, lifecycle status and errors. Inspection leaves the lazy binding uninitialized and excludes sensitive instance data. |
| Host views | Read the same authorized fixture from CLI, DevTools and MCP, including a scope-filtered and conflict view. | Each reader reports equivalent dependency metadata within protocol limits. JSON uses the shared versioned schema. |

## Factory acceptance tests

| Case | Setup and action | Expected behavior |
|---|---|---|
| Fresh instances and sibling isolation | Resolve twice from checkout and twice from profile using a root factory. | Each request creates a distinct instance. The two checkout instances belong to checkout and the two profile instances belong to profile. |
| Child closure and registration | Close checkout, continue using the profile instances, then resolve another instance through the root factory. | Checkout disposes its managed resources exactly once. Profile resources and the factory registration remain usable. |
| Effective requester and overrides | Have an ancestor factory resolve a visible key from a checkout request and a profile request. Checkout explicitly overrides the key. Include a module-private key in the fixture. | Checkout's instance uses the visible override. Profile uses its own inherited binding. Factory lookup retains module access boundaries. |
| Singleton changes the effective requester | First trigger a root singleton from checkout while an overridden dependency is visible in checkout. Have the singleton request a factory dependency, then close checkout. | The root owns the factory result. Nested lookup uses root bindings, and checkout closure leaves the result usable by the singleton. |
| Scoped singleton owner | Resolve a scoped singleton repeatedly from one designated scope and then from another. | Each designated scope owns a distinct instance with one successful initialization per scope. |
| Async factory completion | Start two independent async factory requests in an open scope and complete them in the opposite order. | Each resolves its own fresh instance. Both are tracked for disposal by the effective requester. |
| Closure with a pending factory | Keep a factory future pending. Hold disposal of an acquired resource on a second controlled future. Start two close calls, then complete only the acquired resource's disposal. | The two callers share one disposal operation. Closure waits for acquired cleanup and finishes while the factory is still pending. The closed scope rejects lookup and the original request is logically cancelled. |
| Late managed result | After closure completes, finish a controlled managed factory with a disposable instance. Exercise a guarded VF controller delivery callback. | The result is never delivered or published to the controller. VF disposes it exactly once without reopening the scope or using a dependency already disposed. |
| Cooperative cancellation | Use a controlled factory that can observe the cancellation signal, and a second factory that ignores it. Close the scope. | Both requests are logically cancelled and closure completes. Diagnostics distinguish remaining physical work from a factory that has settled. |
| Cancelled caller-owned handoff | Run both orderings of successful caller-owned delivery and scope closure using controlled completions. | VF cleans up the undelivered result exactly once when closure wins. The developer owns the instance when delivery wins. |
| Late external result | After scope closure, complete a pending resolution with an externally owned resource. | VF never delivers the result to the cancelled request. The external owner retains disposal responsibility. |
| Late failures | Complete one cancelled factory with an initialization failure and another with a result whose controlled disposer fails. | Both failures are reported as late outcomes. They do not change the original close outcome or become unhandled futures. |
| Initialization failure | Fail a creation after recording an attempt-owned acquisition and borrowing an ancestor dependency. | The attempt reports failure and releases its owned acquisition. It leaves the borrowed dependency and other requests unaffected. |
| Cleanup ordering and failure | Close a scope with known dependent resources, independent resources, and a controlled async disposer that fails. Initiate close concurrently. | Disposal honors dependencies and is reverse-acquisition ordered for independent resources. Eligible cleanup continues after the failure. The close callers share one completion and VF attempts each owned disposal once. |
| Conflicting ownership | Have a factory return the same managed disposable instance in two acquisitions. | VF rejects the conflicting acquisition and preserves the original owner's cleanup responsibility. |
| Caller-owned and external objects | Successfully receive a caller-owned factory result and resolve an externally owned instance. Close the scope. | Ownership is explicit in diagnostic metadata. VF leaves disposal to the developer and external owner, respectively. |
| Bounded tracking and inspection | Resolve many ordinary objects and managed disposable fixtures. Inspect without resolving any additional instances. Close the scope and repeat across several child scopes. | Active managed resources have distinct IDs and leave no instance references after cleanup. Inspection retains no ordinary object references, leaves invocation counts unchanged, and reports bounded history and aggregate counts. |

Use controlled completions in all race cases. Check the relative order of state changes, callbacks and disposal without arbitrary delays.
