# Community adapters

A community adapter is an ordinary Dart or Flutter package. It implements a
public contract from `vf_contracts` and exposes a typed `VfModule` from
`vf_core`. Official providers use the same declaration and validation path.

## Author an HTTP adapter

The official Dio implementation ships in `vf_dio`. Community packages may
use `vf_http` as a package name. Both provide the `http` capability.
The [community vf_http kit](../../community/vf_http/README.md) is ready to
test from this checkout.

```sh
vf generate adapter vf_http --namespace community --for http --engine http --dry-run --json
```

Review and apply the generation plan with the returned approval ID. The kit
includes a `package:http` implementation, a public module factory, a bundle
descriptor and a conformance test. Run the test using the same
`vf_testing/http_loopback.dart` contract checks as the official Dio provider.
Use `vf adapter select` to preview selecting the reviewed bundle in a custom
app, then apply that plan. A published package can also be added through Pub and
passed to the app's static module composition directly.

Document supported targets and each optional capability the adapter provides.
Consumers can require a capability before runtime startup. Keep engine-specific
APIs behind the concrete adapter and apply VF ownership and diagnostics to the
portable surface. See the [HTTP reference package](../../compatibility_tests/reference_http/)
and the [adapter decision](../../rfcs/0007-community-adapters.md).

Use `vf generate inspector` for bounded diagnostic contributions, and the
existing template and generator workflows for declarative project tooling.
