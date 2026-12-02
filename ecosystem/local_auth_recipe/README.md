# Device authentication recipe

`ecosystem.local-auth` is a local declarative VF generator for a connected starter with navigation, the Flutter router mount, and state. It adds a typed authentication route, page, route-owned controller, injectable capability, and a proposal for the hosted `local_auth: ^3.0.0` dependency. The descriptor's inline templates are the generated source.

From the app root:

```sh
vf generator add <absolute-local-bundle>
vf generate use local-auth --dry-run --json > plan.json
vf plan apply plan.json --approve <plan-id>
```

Review the exact JSON plan and use the `planId` it returns. Application of the plan commits files and reports dependency resolution pending. Review and approve the hosted dependency and its build implications separately before running Pub. The descriptor uses `file.create` and `dependency.propose`. It installs no VF modules, declares no hooks, and leaves the managed route aggregate and native host files untouched.

## Mount the route

Add `DeviceAuthRoute.definition(createDeviceAuth: () => deviceAuthForPlatform(promptGate: promptGate))` to the route definitions supplied to the app's public router composition. Include existing managed routes alongside it. Navigate with `router.push<void>(const DeviceAuthRoute())`. The [example composition](examples/device_auth_probe_app.dart.template) uses `startVf`, `VfOfficialModuleSet` and the official Flutter `routerConfig`. The v1 `route.register` operation currently renders the standard VF page, so this custom route is added explicitly by the app.

The route creates a fresh controller and capability for each entry. Keep one `DeviceAuthPromptGate` in the app composition and share it across entries that use the same native plugin. This keeps concurrent entries from opening competing prompts or canceling prompts they do not own. The controller publishes a typed result, fences native prompt admission and completion on route retirement, and requests best-effort cancellation when the route closes. The native adapter uses `LocalAuthentication.isDeviceSupported`, `authenticate`, and `stopAuthentication`. It exposes outcomes for rejection, cancellation, unavailable devices, enrollment, lockout, and an actionable failure message without forwarding plugin exception details. The plugin's default authentication permits device credentials. App or server sign-in and data access policy belong to the consumer.

## Platform setup

- **Web** shows “Device authentication is unavailable on Web.” The verify button is disabled. The platform selector imports the unsupported adapter on Web. The Web build does not load or invoke `LocalAuthentication`.
- **Android** requires a `FlutterFragmentActivity`, the `android.permission.USE_BIOMETRIC` manifest permission, and an AppCompat-based launch theme for Android 8 compatibility. Apply and review those app-specific native changes before device verification.
- **iOS** requires `NSFaceIDUsageDescription` in the relevant `Info.plist` for Face ID, with an app-specific reason.
- **macOS and Windows** are declared by the dependency and selected by the adapter on those hosts. This fixture has no physical authentication evidence for either. Linux and Fuchsia return the unsupported adapter.

The [consumer verification](../../compatibility_tests/connected_generation/README.md) runs the native adapter against an injected plugin double and records physical-device evidence separately.
