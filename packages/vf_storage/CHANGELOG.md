# Changelog

## 0.1.0-dev.1

- Implemented P4.5 namespace-isolated `VfPreferencesAdapter` (`shared_preferences` `SharedPreferencesAsync`) and `VfNativeSecureStorageAdapter` (`flutter_secure_storage`) with `VfStorageNamespace`, `VfStorageSerializer`, backend ports, developer escape hatches, Web capability guards, non-shared Keychain defaults, and privacy-safe diagnostics.
- Added unit and privacy tests in `test/storage_adapter_test.dart` and `test/storage_privacy_test.dart`.
- Initialized the workspace member and public package marker.
