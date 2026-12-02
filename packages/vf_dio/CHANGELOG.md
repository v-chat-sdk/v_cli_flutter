# Changelog

## 0.1.0-dev.1

- Initialized the workspace member and public package marker.
- Implemented `VfDioHttpClient`, `VfHttpRequestBinding`, and `VfHttpFailureMapper` over Dio `^5.11.1` with explicit `VfScope` ownership, per-request cancellation, non-cooperative late-result suppression, and sanitized typed failures and diagnostics (P3.3).
- Reused the shared HTTP failure codes and added explicit capabilities for download progress and configured session HTTP. The default Dio provider remains replaceable through the baseline capability.
- Renamed the official Dio package to `vf_dio` and its import to `package:vf_dio/vf_dio.dart`. The HTTP module and capability IDs retain their existing identities.
