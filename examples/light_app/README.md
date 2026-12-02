# Light App · Day Pack

Check off three trail essentials and open **Review pack** to see what is
ready and what is left. **Back to checklist** returns to the same draft,
where items can be toggled again. A fresh launch starts with an empty pack.
An opened `/review` link shows the current runtime's draft.

Light App uses the custom VF selection `state,router,http`. The checklist
uses a VF-owned Signals draft, `VfWatch`, and the typed review route. The
review route owns its controller and reads the shared draft from its scope.
The Dio provider is part of the generated composition. The checklist works
entirely with local sample data. This example shows selected VF features.
The separate `minimal` example shows the foundation-only composition.

## Run on Web

After resolving the app against the VF checkout's packages, run the local
Web development server from this directory:

```sh
vf run dev --device web-server --web-port 8423 --no-pub --jsonl
```

Open the exact loopback origin from the ready event. For offline local
verification with bundled engine resources, use this Flutter invocation:

```sh
flutter --no-version-check run -d web-server --debug --no-pub \
  --no-web-resources-cdn --web-hostname 127.0.0.1 --web-port 8423 \
  --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:8423
```

## Verify and inspect the source

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub --machine test/day_pack_flow_test.dart
```

`vf create` generated the custom application scaffold. The `vf generate
page review --path /review` plan installed `ReviewRoute` and the route
registry entry. Day Pack supplies the feature behavior, customized review
page and controller, and the behavior test. The app was verified against a
separately staged copy of the checkout's VF packages using offline Pub
resolution. The source uses the generated caret constraints.
