# CI workflows

`ci.yml` runs the pinned Flutter workspace, standalone bootstrap, and Melos
baseline on a macOS arm64 runner. It checks that bootstrap preserves the two
committed lockfiles. See the [VF 1.0 release evidence](../../docs/testing/vf-1.0-release-gate.md)
for the separate native, Web, SDK, editor, package, and benchmark receipts.
