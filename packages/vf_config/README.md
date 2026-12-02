# vf_config

**Status:** VF1-4.05 verifies typed configuration, target validation and explicit environment-role authorization in Dart and Flutter host tests.

Classification: Foundation / pure Dart.

`vf_config` provides immutable, typed application, environment, and platform identity models along with pre-startup validation and safe diagnostic snapshots. Host configuration files (`vf.yaml`, `.env.*`) are parsed by the CLI; this package remains independent of `dart:io`, Flutter, and CLI tooling.

## Public API

- `VfAppConfig` (`vfConfigSchemaVersion`): Immutable top-level configuration holding `appId`, `selectedEnvironment` (normalized via `normalizedSelectedEnvironment`), `buildMode`, declared `environments`, optional `actualPlatformIdentity`, `defaults`, and `overrides`.
- `VfEnvironmentConfig`, `VfEnvironmentRole` (`development`, `staging`, `production`), and `VfBuildMode` (`debug`, `profile`, `release`) describe immutable environment settings. Built-in names retain local defaults. Debug inspection and MCP require an explicitly declared role, including for built-in environments. Custom names require a role during validation.
- `VfPlatformIdentity` uses the six canonical `VfTarget` values. `VfPlatformTarget` remains an alias. The identity can include the native application ID, display name and flavor or the Web origin.
- `VfConfigValidator`, `VfValidatedConfig`, `VfConfigErrorCodes`: Pre-startup validator that enforces:
  - Schema version compatibility (`vfConfigSchemaVersion`).
  - Required fields (`appId`, normalized `selectedEnvironment`, valid `apiBaseUrl` without embedded credentials).
  - Map key / `env.name` consistency and explicit `VfEnvironmentRole` for custom environment names.
  - Deterministic precedence `defaults < environment values < optional source values < project overrides`. Use `validateWithSource` for explicit, bounded source loading and `value<T>(key)` for typed reads.
  - Cross-environment storage namespace uniqueness and platform identity uniqueness (Android/iOS `applicationId` and Web `webOrigin`).
  - Expected versus actual native flavor, `applicationId`, `target`, and Web origin matching.
  - Inspection & MCP policy: debug mode only (`profile` and `release` disable both); production-role environments default debug inspection to `false` (preserving explicit debug opt-in) and always reject `mcpEnabled == true`.
  - Typed `VfFailure` errors with stable codes and safe context.
- Safe diagnostic metadata (`toRedactedSnapshot()`, `toSafeMap()`): Exposes known safe metadata only (`schemaVersion`, `appId`, `selectedEnvironment`, `environmentRole`, `buildMode`, `effectiveNamespace`, `apiOrigin` without userinfo/path/query/fragment, platform identity, and effective inspection/MCP flags) in unmodifiable maps, omitting arbitrary `effectiveValues`.

## Dependency boundary

Depends only on `vf_contracts`. No Flutter, filesystem, or host CLI dependencies.

## Verification

```sh
dart fix --apply
dart format .
dart analyze
dart test test/environment_roles_test.dart
dart test
```
