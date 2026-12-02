# First Project

First Project starts on Splash and opens the demo profile form after about five
seconds. Use sample details such as Taylor Reed, `taylor@example.test`, and
Cairo. **Open workspace** and **Create profile** validate the form, show a
two-second simulated save, then open the workspace. The demo keeps one local
profile and needs no account, password, or backend.

- **Home** displays the active profile and a check-in counter. The counter
  stays in place while switching tabs and resets when the Home route closes.
- **Chats** opens two read-only sample conversations.
- **Settings** shows the saved name, email, and city. Edit opens the prefilled
  profile form. Dark appearance updates the current workspace.

Profile and appearance use VF's preferences capability in the selected
environment namespace. Browser data is scoped to the origin. Keep the host
and port fixed when checking persistence on Web.

## Run and test

With Flutter 3.50.0 and Dart 3.14.0, resolve the declared dependencies using
the VF workspace or the independently published packages when available. Run
these commands from this directory.

```sh
flutter --no-version-check run -d web-server --debug --no-pub \
  --no-web-resources-cdn --web-hostname 127.0.0.1 --web-port 8422 \
  --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:8422
flutter test --no-pub test/profile_workspace_test.dart
```

The profile test uses the real Flutter shell and VF router, with an in-memory
replacement for the preferences provider. It checks validation, a recoverable
write failure, tab navigation, check-in state, editing, and profile and theme
restoration after remount. Browser storage uses the official provider.

## Generated and app-owned code

`vf create` produced the starter. Reviewed `vf generate page` plans added
Splash, Login, Register, and App Home. The generated declarations and
`lib/framework/generated_routes.dart` retain VF's typed routing. The entrypoint,
feature controller and widget behavior, profile store, and focused tests are app
code.

Connected generation verifies the stock entrypoint. This example's app entry
differs from those bytes, so regenerate or extend the route declarations in a
fresh intact starter before porting new generated wiring into this example.

## Verification scope

The staged verification used the checked-out VF source with local, offline Pub
overrides. The source example declares the generated version constraints. The
temporary override and its lockfile stay in staging. The Flutter widget test
covers the real app navigation and an in-memory preferences provider. Browser
and device evidence comes from separate runtime checks.
