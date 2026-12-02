# Community HTTP reference adapter

This ordinary Dart package implements `VfHttpClient` with Dart's
`package:http`. It exposes `referenceHttpModule()`, binds the portable HTTP
capability and owns its transport for the lifetime of the runtime scope.

Use the module on its own in a minimal/custom composition, or explicitly
replace an active baseline HTTP module.

```dart
final module = referenceHttpModule();
final replacement = referenceHttpModule(replaces: {'http': 'http'});
```

Call the selected client through `runtime.require(vfHttpCapability)`. For
exact Dio exclusion, use a custom composition that omits the official
`vf_dio` package and add the reference module as the HTTP provider. The
reference package advertises the portable HTTP capability. Dio's native
options, interceptors, progress and session-dependent replay remain available
through the official adapter. The reference can use a configured whole-request
deadline, while Dio exposes its own timeout settings.

For development before the VF packages are published, create an isolated
consumer beside staged package sources. Run these commands from the workspace
root on macOS or Linux.

```sh
vf_example_parent=$(mktemp -d)
dart run compatibility_tests/standalone_cli/stage_local_sources.dart "$vf_example_parent" \
  vf_contracts vf_core vf_testing
vf_example_sources=$(find "$vf_example_parent" -maxdepth 1 -type d -name 'vf-sources-*')
cp -R compatibility_tests/reference_http "$vf_example_sources/reference_http"
cd "$vf_example_sources/reference_http"
cat > pubspec_overrides.yaml <<'YAML'
dependency_overrides:
  vf_contracts:
    path: ../vf_contracts
  vf_core:
    path: ../vf_core
  vf_testing:
    path: ../vf_testing
YAML
dart pub get --offline
dart test
dart run example/main.dart
```

The test runs the shared host-side conformance suite. The example starts and
closes its own local server.

Generate a package of your own with `vf generate adapter <name> --for http`.
See the [community author guide](../../docs/community/README.md).
