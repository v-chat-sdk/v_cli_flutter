# Community adapters and HTTP conformance

The owner authorized this change on 2026-11-29. This supersedes the static
runtime plugin distribution in D10, the community plugin portion of D21, and
the SDK package entry in VF1-A02. Historical MVP and design evidence remains
available for the original scope.

## Package and CLI workflow

Author a regular Dart or Flutter package with a public factory that returns a
`VfModule`. Declare typed capabilities, stable bindings, targets and
replacements using `vf_core` and `vf_contracts`. Metadata lets the CLI review a
local bundle. Runtime startup validates the compiled declaration independently.
Consumers can also assemble the package directly through their app's module
composition. Package distribution stays with Pub and ordinary Dart tooling.

Retire `vf_plugin_sdk`, `vf generate plugin`, and `vf plugin`. Keep adapters,
read-only inspectors, declarative generators and templates. Treat legacy
installed plugin metadata as a configuration requiring explicit migration.
Avoid silently discarding selections or executing retired declarations.

## HTTP

The official default remains Dio. Both Dio and the `package:http` reference
adapter implement `VfHttpClient` and run the same portable loopback conformance
suite. Public failure codes cover request validation, readable HTTP status,
body decoding, cancellation, and provider timeouts. The baseline accepts text
and explicit JSON and fences retired owners, with the same app-facing data and
failure shape. Provider-specific timeout phases are documented by each engine.

Capabilities expose features whose availability differs by provider or
platform. Dio can explicitly expose typed download progress and declares
session HTTP when its authority and auth policy are configured. A consumer can
make either capability a startup requirement. The module that owns the
underlying client also owns those capabilities. Replacement preserves all
explicit claims in that activation unit. Keep direct Dio options, interceptors,
multipart/replay and native access on the concrete adapter. The baseline
`package:http` example makes no promises about those features.
