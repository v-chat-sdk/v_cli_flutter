# Inspector template

The inspector kit creates a static Dart module that owns a bounded read-only diagnostic contribution. Its public namespace and field allowlist are part of the generated contract.

```sh
vf generate inspector counters --namespace team --dry-run --json
vf inspector add ./counters/bundle.json --dry-run --json
vf inspector info team.counters --json
```

Review and apply each saved plan with its approval ID. Resolve the staged dependency separately before running the consumer. The app starts the inspector through the public diagnostic and module APIs and disposes its registration with its owner. Project-side discovery reads the installed metadata.
