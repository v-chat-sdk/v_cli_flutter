# Rename the official Dio package

The owner approved renaming the official Dio implementation from `vf_http`
to `vf_dio`. This makes `vf_http` available for an ordinary community
adapter under [RFC 0007](0007-community-adapters.md).

## Migration

Use `vf_dio` for the direct dependency and
`package:vf_dio/vf_dio.dart` for direct imports. The official default still
uses Dio. The `http` module and capability IDs, `VfHttpModule`,
`VfDioHttpClient`, and the shared HTTP contracts keep their existing
identities. The CLI continues to accept `http` for capability selection and
exclusion. Historical evidence may use the former package name.

An older custom starter that directly declares the old official package
needs the dependency and both facade directives updated. In the generated
`lib/framework/vf.dart`, order the `vf_dio` import and export before their
`vf_flutter` counterparts, as in the
[updated light app](../examples/light_app/lib/framework/vf.dart). Update the
facade digest in `vf.selection.json` using
`shasum -a 256 lib/framework/vf.dart`. Resolve dependencies against the
updated VF packages, then use `vf adapter list --for http` to validate the
managed selection. A full starter imports the umbrella package and picks
up the new dependency through the updated umbrella.

The community kit can use `vf generate adapter vf_http --for http`. Its
ordinary package dependency is `http`, and it declares the same portable
capability.
