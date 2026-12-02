# Changelog

## 0.1.0-dev.1

- Implemented P2.4 typed runtime configuration (`VfAppConfig`, `VfEnvironmentConfig`, `VfEnvironmentRole`, `VfPlatformIdentity`, `VfConfigValidator`, `VfValidatedConfig`, `VfConfigErrorCodes`).
- Added canonical `VfEnvironmentRole` policy enforcement for renamed environments, debug-only inspection/MCP gating, consistent `selectedEnvironment` normalization, and fail-closed validation for custom names and mismatched map keys.
- Restricted diagnostic snapshots to known safe metadata only (origin-only API URL, omitting arbitrary effective values and URL secrets).
- Added unit and regression tests in `test/config_validation_test.dart`.
