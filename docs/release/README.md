# Release process

## Prepare the source snapshot

Confirm the GitHub destination, pub.dev publisher, and copyright holder. Add the
approved root and package licenses, project URLs, and distribution notices.
Review the exact Git file list for local files and internal evidence before the
first commit. Keep the root and DevTools builder lockfiles with the snapshot.
Run `melos bs` and `melos run verify:all` from a clean copy.

## Prepare the packages

Choose one coordinated prerelease version for the 17 official manifests and
their sibling constraints. Keep the CLI version, generated app and author-kit
constraints, MCP version, and DevTools extension metadata in sync. Verify the
package names, SDK ranges, changelogs, and license and notice files.

Build and validate the [DevTools extension](../../packages/vf_devtools/README.md#packaging-into-extensiondevtoolsbuild).
Keep the compiled assets out of Git and verify their presence in the exact
Pub archive. Run `dart pub publish --dry-run` in each official package. Review
every archive inventory and provenance record. First uploads follow the resolved
package dependency order, including test dependencies. Publish `vf_cli` after
the runtime packages it writes into new app manifests. Verify hosted CLI
activation and separately resolved full, minimal, and custom applications.
The community HTTP adapter remains a source example unless its release is approved.

## Qualify the release

Keep the candidate at prerelease status until the
[stable release evidence](../testing/vf-1.0-release-gate.md) closes for one
source revision. Include the actual supported hosts and targets, security
and performance decisions, known gaps, and upgrade notes. Obtain explicit
authorization before the public push or any package upload. Use
organization-controlled publisher access for ongoing maintenance.
