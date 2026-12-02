# vf_state

Signals-backed reactive state, scoped controllers, and selective Flutter rebuild
boundaries for V CLI Flutter. See the
[P3.1 implementation card](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

```dart
import 'package:flutter/widgets.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_state/vf_state.dart';

final class CounterController extends VfController {
  CounterController({super.scope});

  late final FlutterSignal<int> count = ownSignal(0.obs);
  late final FlutterComputed<int> doubled = ownComputed(
    vfComputed(() => count.value * 2),
  );

  void increment() => updateIfActive(count, (value) => value + 1);
}

Widget buildCounter(CounterController controller) => VfWatch(
  builder: (_) => Text('${controller.count.value} (${controller.doubled.value})'),
);
```

## Public API

- **Native Signals primitives**: Curated re-exports from `signals_flutter`
  (`7.1.0`), including `signal`, `lazySignal`, `computed`, `effect`, `batch`,
  `untracked`, `readonly`, `listSignal`, `mapSignal`, `setSignal`, `Signal`,
  `FlutterSignal`, `ReadonlySignal`, `Computed`, `FlutterComputed`,
  `SignalOptions`, `ComputedOptions`, `EffectOptions`, `SignalBuilder`,
  `SignalWidget`, and `SignalStatefulWidget`.
- **MVP `.obs` and signal helpers (`vf_signal.dart`, `vf_equality_signal.dart`)**:
  - `T.obs` creates a native `FlutterSignal<T>` using standard `==` equality.
  - `vfSignal` constructs a native `FlutterSignal<T>` with optional `name`,
    `autoDispose`, and custom `equals` predicate (backed by `VfEqualitySignal`
    when `equals` is supplied, since `signals_flutter 7.1.0` does not re-export
    `SignalEquality` from `preact_signals`).
  - `vfComputed` constructs a native `FlutterComputed<T>`.
  - `Signal.update` performs a non-reactive transform write.
  - `Signal.mutate` performs an explicit in-place mutation (such as `List`,
    `Map`, or `Set`) and forces notification; throws
    `SignalsWriteAfterDisposeError` without mutating if already disposed.
- **Scoped controller (`vf_controller.dart`)**:
  - `VfController({VfScope? scope})` binds disposal to an explicit `VfScope`
    when supplied (never a global current route) or supports manual `dispose()`.
  - Consistent lifecycle (`created` -> `initializing` -> `ready` -> `disposing`
    -> `disposed`) with `initialize()`, `onInit()`, `onDispose()`, idempotent
    `dispose()`, LIFO cleanup of owned resources, and `VfFailure` lifecycle
    errors (`controller_disposed`, `controller_already_initialized`,
    `controller_dispose_failed`).
  - Ownership helpers: `ownSignal`, `ownComputed`, `ownSubscription`,
    `ownDisposer`, `watch`, and `watchValue` (respecting both controller
    disposal and `VfCancellationSignal`).
  - For an explicitly observed, scope-owned controller, pass
    `observe: started.inspection.observeController` from the same Flutter
    bootstrap. Inspection publishes lifecycle, counts of signal and computed
    registrations, and the number of successful guarded writes. Native writes
    bypass this counter. Collection leaves values, labels and lazy computations
    untouched. Disposal unregisters the controller.
  - Explicit stale-write suppression: `writeIfActive`, `updateIfActive`,
    `mutateIfActive`, and `runGuarded`.
- **Latest-wins async guard (`vf_async_write_guard.dart`)**:
  - `VfAsyncWriteGuard` cancels superseded in-flight operations and suppresses
    out-of-order or post-disposal writes deterministically.
- **Selective Flutter widget (`vf_watch.dart`)**:
  - `VfWatch` delegates directly to `signals_flutter`'s native `SignalBuilder`
    for narrow subtree rebuilds and automatic subscription teardown on unmount.

## Bind a controller to an owned page

Place `VfController.registration` in the route-owned bindings with a typed
`VfKey`. Build the page through `VfWatch.owned` with that key, the committed
scope, and the host’s visibility listenable. The watch shares acquisition and
initialization for that controller and passes it to the page builder. It calls
`onReady` once after an eligible visible frame.

Scope retirement and local controller disposal fence user callbacks and
computed refreshes before a later Flutter frame. The route scope owns final
disposal after detachment. Supply `diagnostics: writer.record` at registration
to record a late initializer failure using bounded lifecycle metadata.

### Load an async list from its controller

Register this controller as shown above and supply the loader from your
feature. Initialization starts one load for the owned instance. The widget
reads the list inside `VfWatch` and passes plain data to its children.

```dart
import 'package:flutter/widgets.dart';
import 'package:vf_contracts/vf_contracts.dart' show VfCancellationSignal;
import 'package:vf_state/vf_state.dart';

final class ReviewListController extends VfController {
  ReviewListController(this.loadReviews) {
    reviews = ownSignal(vfSignal<List<String>>(const []));
  }

  final Future<List<String>> Function(VfCancellationSignal) loadReviews;
  late final FlutterSignal<List<String>> reviews;

  @override
  Future<void> onInit() async {
    final loaded = await loadReviews(cancellation);
    writeIfActive(reviews, List<String>.unmodifiable(loaded));
  }
}

Widget reviewList(ReviewListController controller) => VfWatch(
  builder: (_) {
    final reviews = controller.reviews.value;
    return ListView(
      children: [for (final review in reviews) Text(review)],
    );
  },
);
```

Use the enclosing `VfWatch.owned` loading and error builders for the initial
load. Use an explicit refresh action or `ownedAsyncState` for later reloads.

## Selective reads and owned reactions

Use `VfWatch.select` when a widget displays one projection of a native signal.
A map selector can return `(map.containsKey(key), map[key])` when a missing
entry differs from a present null. The selected widget keeps its first build
when unrelated entries change. `replaceAll` on native list, set, and map signals
snapshots finite input before publishing a single batched update.

A controller can create an `ownedSubscription` and use `replace` to switch
streams, or bridge a signal with `ownedSignalStream`. The signal bridge shares
one observation and releases it when the last listener leaves. Use
`watchDebounced` or `watchThrottled` for timed delivery, and `ownedAsyncState`
for refresh, retry, and the latest admitted result. Scope retirement fences
queued delivery, and failures from owned cleanup are reported by controller
disposal. A throwing native Signals lifecycle hook can interrupt Signals'
own internal detach sequence.

## Owned save actions

Create one action per mutation on its controller. The `busy` getter exposes a
`ReadonlySignal<bool>`. Read `save.busy.value` inside `VfWatch` to disable submit
controls while the mutation runs.

```dart
import 'package:vf_contracts/vf_contracts.dart' show VfCancellationSignal;
import 'package:vf_state/vf_state.dart';

final class DraftController extends VfController {
  DraftController(this.persistDraft, {super.scope});

  final Future<void> Function(String, VfCancellationSignal) persistDraft;
  late final VfOwnedAction<String> save = ownedAction<String>(persistDraft);
}
```

`await controller.save.run(draft)` returns `true` when an admitted save succeeds
while the owner is active. Duplicate submissions and runs retired with their
controller or scope return `false`. Active failures propagate to the caller
and clear `busy` so the caller can submit again explicitly.

The task receives a fresh `VfCancellationSignal` as its second argument. Pass
it to work that supports cooperative cancellation. Retirement settles `run`
even if the task ignores cancellation, discards later task outcomes, and
fences further `busy` notifications. Pass the same signal to the controller's
guarded write helpers for state changes within the task. A mutation may already
have taken effect where it was submitted.

## Native Signals interop and limits

- `vf_state` intentionally avoids wrapping `Signal<T>` in a proxy class so
  callers can interoperate directly with native `signals_flutter` APIs.
- Because native interop exposes the raw `Signal<T>`, direct assignments like
  `signal.value = next` bypass `VfController` guards and will throw
  `SignalsWriteAfterDisposeError` after disposal. Always route asynchronous
  writes through `writeIfActive`, `updateIfActive`, `mutateIfActive`,
  `runGuarded`, or `VfAsyncWriteGuard`.
- Raw in-place mutations on collection signals (`items.value.add(...)`) do not
  notify observers because the collection reference is unchanged. Use
  `items.mutate(...)`, `items.update(...)`, or native `listSignal`/`mapSignal`/
  `setSignal` (which use deep collection equality by default).
- In `signals_flutter 7.1.0`, `SignalBuilder` tracks every signal read via a
  flat `onSignalRead` hook during `build`. If a lazy `Computed` is evaluated for
  the first time inside `VfWatch`, `SignalElement` also observes its inner
  dependencies on that first build (causing at most one extra rebuild before
  subsequent builds track only the cached `Computed`). Priming a `Computed`
  before first mount avoids that initial extra rebuild.

## Dependencies and verification

Completion acceptance covers selective rebuilds for distinct keys in a shared reactive map, rebinding a scoped stream, detaching and reattaching observers, late controller readiness after removal, and supported collection replacement with lazy aliased inputs. Verify each documented VF or native observation path directly. [GetX-inspired coverage](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/regression_tests/getx/README.md)

Runtime dependencies are `flutter`, `signals_flutter`, `vf_contracts`, and
`vf_core` (no routing or HTTP dependencies). Verify with:

```sh
dart fix --apply
dart format .
flutter analyze
flutter test --no-pub test/signal_behavior_test.dart test/watch_lifecycle_test.dart
```
