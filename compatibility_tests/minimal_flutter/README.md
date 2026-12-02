# minimal_flutter

Engine-free minimal Flutter consumer fixture for P2.6.

## What it proves

- Real `VfApp` + `VfFlutterBootstrap.start` bootstrap using pure `package:flutter/widgets.dart` only.
- Inherited explicit widget/feature scopes (`VfScopeBinding.of`, `VfScopeBinding.child`) with explicit overrides and owned resource disposal.
- Native Flutter `Navigator` and custom `VfRouteScopeBinding` navigation without `vf_router` or any optional engine package installed.
- Runtime dependency graph contains only Flutter and the VF foundation (`vf_flutter`, `vf_core`, `vf_contracts`, `vf_config`, `vf_diagnostics`, `vf_logger`), with no engine or host/tool packages.

## Outside-workspace verification

Stage local unpublished VF packages into a disposable parent outside the workspace using `compatibility_tests/standalone_cli/stage_local_sources.dart`. Copy this fixture into the staged directory without its local `pubspec_overrides.yaml`, lockfile, or `.dart_tool`. Rewrite `vf_flutter` and `vf_testing` to `../vf_flutter` and `../vf_testing` in the disposable copy only, then run:

```sh
flutter pub get --offline
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/minimal_app_test.dart
flutter pub deps --no-dev
```
