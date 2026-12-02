# Counter

Counter is a Web example of the full VF composition. A tally opens at zero,
supports increment, decrement and reset, and has the lifetime of its route.
Use **Back** and open the tally again to start a fresh one.

## Run locally

Use Flutter 3.50.0 and Dart 3.14.0 with the VF packages available to your
resolver. From the example directory:

```sh
flutter pub get
vf run dev --device web-server --web-hostname 127.0.0.1 --web-port 8432
```

Open the loopback URL reported by VF. Use **Open tally** to navigate to
`/tally`. The example stores its tally in memory and makes no service
requests in this journey.

## Follow the ownership

- `lib/main.dart` starts the full runtime through the generated composition
  facade, mounts the router, and installs the example home route.
- `lib/counter_home.dart` opens `TallyRoute` with the portable typed router.
- The CLI-generated `lib/features/tally/tally_route.dart` registers one
  `TallyController` for each committed route scope and acquires it through
  `VfWatch.owned`. The generated registry attaches the route to home.
- `TallyController` owns its `.obs` signal and uses guarded writes. A
  `VfWatch` around the tally readout keeps the controls outside this reactive
  rebuild. The route closes its controller and signal after it leaves.
- Each admitted action sends an informational `counter` record to the VF
  logger with a stable operation identifier and its owning scope. The tally
  value stays out of the record.

## Verify

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/widget_test.dart test/features/tally/tally_controller_test.dart test/features/tally/tally_page_test.dart
```

The route test opens the real app, exercises the controls, checks their
rebuild boundary, observes structured log events, and verifies disposal and
a fresh count after reentry. The generated controller test also checks that
separate controllers have independent state.

The local verification used an independent offline solve: the staged VF
checkout packages supplied the framework, and hosted dependencies resolved
from the existing Pub cache. The source bundle retains the generated hosted
constraints so it can integrate with the repository's release resolution.
The generated platform target is Web.
