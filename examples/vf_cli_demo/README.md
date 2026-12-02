# VF CLI Demo

Explore a connected page produced by the checkout CLI. From the home screen,
choose **Open Products**. Search for `bet` to keep only Beta, search for
`missing` to see the empty state, and use Back to return home. The sample uses
three local strings. The recipe supplies its own English labels, while the
starter home also supports Arabic and the generated appearance menu.

## Reproduce the generated page

From a terminal that has a compatible `vf` and Flutter SDK:

```sh
vf create vf_cli_demo --composition full --platforms android,ios,web --non-interactive
cd vf_cli_demo
vf generate page products --path /products --pattern async-list --dry-run --json > products-plan.json
vf plan apply products-plan.json --approve <planId-from-preview> --json
```

Run generation on the intact scaffold before applying the app's custom
homepage. The connected planner checks starter source integrity; this
example's home wiring intentionally differs from the original scaffold.
The Products controller, view, typed route, route registry, and behavior
tests are the CLI's recipe output.

## Run or test

Resolve packages first. This source uses ordinary version constraints. During
pre-release verification the maintainer can stage unpublished VF packages and
use a disposable app copy with separate Pub overrides. Keep those overrides and
their lockfile out of the source tree.

```sh
flutter --no-version-check run -d web-server --debug --no-pub \
  --no-web-resources-cdn --web-hostname 127.0.0.1 --web-port 8421 \
  --dart-define=VF_WEB_ORIGIN=http://127.0.0.1:8421
flutter test --no-pub test/widget_test.dart test/features/products
```

Android and iOS scaffolds are included. The test command uses Flutter's host
harness. The app's example data requires no server or credentials.
