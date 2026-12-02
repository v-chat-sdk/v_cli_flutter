# Changelog

## 0.1.0-dev.1

- Added opt-in, scope-owned controller metadata for P6.1a inspection.
- Implemented P3.1 Signals-backed state slice with native `signals_flutter`
  interop, `.obs`, equality modes, explicit collection updates (`update` and
  `mutate`), `VfController` lifecycle and scope/subscription ownership,
  `VfAsyncWriteGuard`, and selective `VfWatch` rebuilds.
- Added deterministic behavior and widget lifecycle tests in
  `test/signal_behavior_test.dart` and `test/watch_lifecycle_test.dart`.
- Initialized the workspace member and public package marker.
