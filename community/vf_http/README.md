# community.vf_http

Independent package:http adapter for android, ios, web. It provides the
portable VF HTTP port. Generated VF apps supply the validated API base URL for
relative requests. Pass an absolute URI when composing a stand-alone runtime
without VF application configuration.

## Run the tests

From the repository root:

```sh
melos bs
melos run verify:community
```

The adapter resolves through the shared Pub Workspace during local
development. Its tests cover typed replacement, transport ownership, and
the shared HTTP contract against a loopback server. To test a separately
resolved copy, stage it with
`dart run compatibility_tests/standalone_cli/stage_local_sources.dart /tmp vf_http`
and run `dart pub get --offline` and `dart test` in the printed package folder.

## Use the adapter in an app

Copy `bundle.json` into a generated VF app and preview its selection:

```sh
vf adapter select http community.vf_http --source path/to/bundle.json --dry-run --json > adapter-plan.json
vf plan apply adapter-plan.json --approve <plan-id> --json
```

Use the exact plan ID from the saved JSON. The bundle carries the adapter's
standalone manifest with versioned dependencies so a separately generated
app can resolve it independently.

## Trace requests in a local debug session

For a managed `vf run dev` project, pass a `VfHttpTracePolicy` when composing
the HTTP module with `buildVfHttpModule`. Use synthetic values for the preview
allowlists. For example, when this module replaces the official HTTP provider:

```dart
buildVfHttpModule(
  {'http': 'http'},
  tracePolicy: VfHttpTracePolicy(
    pathSegments: {'orders'},
    parameterNames: {'limit'},
    fieldNames: {'quantity', 'state'},
    labels: {'accepted', 'rejected'},
  ),
)
```

Import `VfHttpTracePolicy` from `vf_contracts`. Use the development `debug`
log level. Direct Flutter debug launches can also supply these public Dart
defines through `--dart-define-from-file`:

```dotenv
VF_HTTP_TRACE=true
VF_LOG_LEVEL=debug
VF_HTTP_TRACE_PATHS=orders
VF_HTTP_TRACE_PARAMS=limit
VF_HTTP_TRACE_FIELDS=quantity,state
VF_HTTP_TRACE_LABELS=accepted,rejected
```

The `http_request_trace` and `http_response_trace` events share the request
ID and use the `vf.http_trace` namespace. They contain approved path segments,
query values, top-level JSON object fields, HTTP status, normalized content types, and byte
counts. Path segments outside the allowlist are replaced with `redacted`.
Only explicitly selected fields and public labels are eligible. Each JSON
preview buffers at most 1 KiB and selects at most eight fields. For HTTP errors,
the runtime returns the typed error immediately and gives the trace a bounded
100 ms window to observe the body.

[Send the canonical JSONL to local Vector](../../docs/observability/README.md#http-traces-in-vector).
