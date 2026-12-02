# Adapter template

The kit supports the portable cache and HTTP ports. The generated package includes a static provider declaration, working engine code and tests for the advertised port. Use `--engine memory` for cache and `--engine http` for HTTP.

```sh
vf generate adapter team_http --namespace team --for http --target web --dry-run --json
vf generate adapter team_cache --namespace team --for cache --target web --dry-run --json
vf adapter list --for cache --target web --json
vf adapter select cache team.team_cache --source ./team_cache/bundle.json --dry-run --json
```

Apply each saved plan explicitly with its approval ID. The selection plan stages the verified package source and a local dependency declaration. Resolve dependencies as a separate operation before starting the app.

Adapter discovery reports declared compatibility and the app's selected provider. If an adapter is selected, choose a compatible replacement before removing it. The active app must retain a provider for every required capability.

The [HTTP reference package](../../compatibility_tests/reference_http/) shows typed composition and the shared HTTP conformance suite.
