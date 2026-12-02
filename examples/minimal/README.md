# Minimal

Take a short pause and mark it complete. Going back keeps the pause available, and reopening the app starts with a fresh pause.

This is the smallest journey in the example suite. VF's **minimal composition** is the separate dependency choice used to build it. The generated app selects `vf_flutter` with an empty list of official feature modules. Flutter provides the navigator and the mounted page's local state. VF starts and owns the runtime, supplies the validated environment and logger, and injects the fixed prompt into the app. Completing the pause records an information event with the fixed operation ID `pause.complete` and `outcome: ok`. Back and app teardown require no storage or service calls.

## Run on Web

Use Flutter 3.50.0 and Dart 3.14.0 with a resolution that provides the declared VF packages. From the example root run:

```sh
flutter pub get
flutter --no-version-check run -d web-server --debug --no-pub \
  --no-web-resources-cdn --web-hostname 127.0.0.1 --web-port 8424 \
  --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:8424
```

Open the loopback address `http://127.0.0.1:8424`. Web is the generated target. The checked-out, unpublished VF packages were resolved offline in an isolated verification copy, with staged local versions and a temporary override file. The example retains ordinary version constraints. It removes the scaffold’s `v_platform` utility because it handles no images or files. The resolved production graph excludes that utility, the full VF umbrella, and all optional VF feature engines.

## Scaffold and route ownership

The starting point was `vf create minimal --display-name Minimal --platforms web --composition minimal --no-appearance`. `vf generate page pause --standalone` produced the page scaffold through a reviewed plan. The app adapts that page to receive the injected prompt and return a result through Flutter's `Navigator`. A connected VF page requires navigation, a Flutter router mount, and state providers. The CLI preview reports those providers as unavailable in this composition.

`lib/framework/starter_config.dart` keeps the generated environment defaults. The app entry point and facade were adapted to use the pause journey, so the starter hashes in `vf.selection.json` describe the original CLI output. Generate connected features in a fresh starter with the appropriate providers.

## Verify the behavior

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/widget_test.dart
```

The test exercises native Back, successful completion, the development diagnostic event, root disposal and a fresh state on remount.
