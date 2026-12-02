# vf_flutter

Mandatory Flutter entry point for VF bootstrap, the explicit `VF` facade,
application lifecycle, and widget and route ownership. It depends on the
Flutter SDK, `vf_core`, `vf_contracts`,
`vf_config`, `vf_logger`, and `vf_diagnostics`.

## Start an app

Supply your own app widget and the modules you want to install. A full
composition supplies its official modules through the same start method.

```dart
import 'package:flutter/widgets.dart';
import 'package:vf_flutter/vf_flutter.dart';

void main() {
  runApp(VfApp(
    start: () => VfFlutterBootstrap.start(
      config: VfAppConfig(
        appId: 'com.example.app',
        selectedEnvironment: 'dev',
        environments: {
          'dev': VfEnvironmentConfig(
            name: 'dev',
            apiBaseUrl: Uri.parse('https://dev.example.com'),
          ),
        },
      ),
    ),
    builder: (context) => const SizedBox.expand(),
  ));
}
```

- `VfFlutterBootstrap.start` validates the selected environment against the
  compiled Flutter build mode before starting modules. Root registrations
  expose `VfValidatedConfig`, `VfLogger`, and `VfDiagnostics` during module
  readiness. If readiness fails, core rolls back acquired resources.
- `VfApp(start: ...)` runs its start callback once per mount and owns the
  returned runtime. Unmount closes it even if it becomes ready afterwards.
  Provide a `loading` widget or an `errorBuilder` to render startup states.
  Applications that start directly can await `started.close()` on the
  returned bootstrap handle.
- `VfApp.prepared(start: ..., prepare: ...)` also owns the runtime. The
  asynchronous `prepare` callback receives the started bootstrap and returns a
  `WidgetBuilder` after resolving the services the shell needs. The shell and
  its scope become available together. Failed preparation or unmount closes the
  runtime. Use a new key to start and prepare again.
- `VfApp.runtime` borrows an already started, open runtime by default. Use
  `transferOwnership: true` when this mount should be its sole lifetime owner.
  The caller is responsible for assembling and validating a supplied runtime.
  Use a new key to replace a mounted runtime or change ownership.
- Each mount receives Flutter lifecycle transitions while its root is open.
  These callbacks observe app state. The owning scope closes on unmount or
  explicit close. OS termination may arrive without a cleanup callback.
- Enabled debug runtimes register read-only diagnostic extensions with
  Flutter's VM Service or DWDS. Reads identify the app, environment, running
  instance, and diagnostic session. Unmount or close removes the runtime from
  inspection. Profile and release builds omit the extensions.
- The bootstrap sends sanitized log messages and allowlisted fields to the
  configured console or custom sinks. Enabled diagnostics also receive a
  bounded log event. Host collection can persist events it receives.

## Use the default runtime

Call `await VF.initialize(config: config, register: ...)` to install the
default runtime for the current isolate. Mount the returned runtime with
`VfApp.runtime`. `VF.find<T>()` returns a registered value or synchronous lazy
directly. `VF.findAsync<T>()` also resolves asynchronous lazies. Use
`VF.isRegistered<T>()` to check for a binding without activating it and
`await VF.close()` to close the default and await cleanup. Independent apps
and tests can use `VfFlutterBootstrap.start` and explicit runtime handles.
Closing the installed runtime directly also releases the default slot when
root cleanup settles, including when cleanup reports a failure.

## Scope a feature or route

`VfScopeBinding.of(context)` returns the nearest scope and
`VfScopeBinding.maybeOf(context)` returns null when no scope is bound. Resolve
through that scope with `scope.find(key)` or `scope.findAsync(key)`. Transfer a controller or other
resource to the scope with `scope.own(value, dispose: ...)`.

`VfScopeBinding.child` opens a child of the nearest binding or its explicit
`parent`. The widget closes the child on unmount or when its parent changes.
Registrations apply when the child is created. Change the widget key to replace
declarations under the same parent. `VfScopeBinding(scope: ..., child: ...)`
exposes an existing scope while its caller retains ownership. These bindings
work under native Flutter navigation or a custom navigator.

A custom adapter can import `package:vf_flutter/navigation_adapter.dart` for
`VfRouter`, its portable navigation types, `VfFlutterRouterMount`, and
`VfRouteScopeBinding`. Select `VfFlutterCapabilities.router` and
`VfFlutterCapabilities.routerMount` from the same module. The host checks
that pairing before readiness. `requireRouterMount: true` also makes the
mount mandatory when starting the app. Create
one route scope per mounted instance, give it the instance's opaque ID, and
mount its child with `binding.bind(child)`. Adapter code decides when a
committed removal can call and await `binding.close()`. Covering, hiding, or
rebuilding a route leaves its scope open. Engine-specific removal and visual
detachment policy belongs to the routing adapter.

## Mount a private session

Create one `VfSessionVisibilityHost` for the generation during session
preparation. Mount `host.bind(builder, fallback: publicPage)` under its own
`VfApp` after publication. Keep the private navigator and its native Flutter modals,
barriers, and transition layers inside the bound subtree. Public navigation
and app preferences can live beside it.

`host.present` tracks the result of a private presentation. Withdrawal closes
registered results and removes the private subtree from the ensuing Flutter
frame. The authority waits for the exact generation to detach before disposing
its owner tree. A paused frame leaves acknowledgement pending and cleanup can
retry when rendering resumes. [Session teardown verification](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/implementation-plan.md#vf1-205--flutter-teardown-and-private-visibility)

## Present from an explicit host

Mount a `VfPresentationHost` around the selected Navigator and use
`VfPresentationHost.target(hostKey)` as its injectable target. Register that
target on the default app root to use `VF.dialog`, `VF.sheet`, or `VF.snackbar`.
For a route or session, inject a `VfScopedPresentation` with its owning scope
and the chosen target. Exact handles dismiss their own presentation while
leaving siblings in place.

A session-owned VF presentation can use the app Navigator. Session retirement
withdraws its private content and interaction by the ensuing frame and waits
for the same attachment to leave Flutter before purging private data. Keep
native Flutter overlays inside the session's bound navigator so the session
host can acknowledge their removal with the subtree.

### Dismiss a loading dialog when work ends

Open the dialog with the route's scoped presentation and retain that exact
handle. If both the task and dismissal fail, surface the task's error and
send the dismissal failure to a nonthrowing diagnostic callback.

```dart
import 'package:flutter/widgets.dart';
import 'package:vf_flutter/vf_flutter.dart';

Future<T> withLoadingDialog<T>({
  required VfScopedPresentation presentation,
  required Future<T> Function() run,
  required void Function(Object, StackTrace) reportCleanupFailure,
}) async {
  final loading = presentation.dialog.open<void>(
    (_) => const Center(child: Text('Loading…')),
    barrierDismissible: false,
  );
  var taskFailed = false;
  try {
    return await run();
  } catch (_) {
    taskFailed = true;
    rethrow;
  } finally {
    try {
      await loading.dismiss();
    } catch (error, stack) {
      if (!taskFailed) rethrow;
      reportCleanupFailure(error, stack);
    }
  }
}
```

## Restore an app theme

Use `VfThemePreferences.restore(defaults: appDefaults)` to restore the native
Flutter `ThemeMode` from app-owned `VfStorage`. Listen to the preference when
building `MaterialApp`, assign its value to `themeMode`, and dispose the
preference with the app. Flutter propagates the selected `Theme` and typed
`ThemeExtension` values to pages, dialogs, and sheets.

## Diagnostics and errors

Bootstrap follows the validated inspection policy for its bounded local
registry. The `vf.flutter` snapshot exposes allowlisted configuration and
root-scope metadata. Diagnostic event and logger payload fields follow the
`VfDiagnosticsConfig` event allowlist and redaction policy. Registry events and
snapshots are disposed with the runtime root.

An explicitly supplied, caller-owned diagnostic writer may receive safe
failure events after root close. This includes late cancelled initialization
or cleanup failures. Keep the observer alive for as long as its reports are
needed. VF leaves Flutter's error handlers installed. Synchronous app-builder
errors propagate through Flutter, and asynchronous lifecycle/cleanup failures
report fixed codes through the current Flutter handler.

P2.5 verification uses host widget tests and an independently resolved Flutter
package. Target-specific runtime behavior and live inspection attachment
require their platform gates. P6.1a owns debug inspection registration.

See the [P2.5 execution card](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).
