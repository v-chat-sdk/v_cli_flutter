# Changelog

## 0.1.0-dev.1

- Initialized the workspace member and public package marker.
- Implemented P2.3a bounded diagnostics: `VfDiagnosticRegistry`, `VfDiagnosticsConfig`, `VfEventBuffer`, `VfSnapshotRegistry`, `VfRedactionPolicy`, and `VfNoOpDiagnostics`, with explicit allowlist projection, origin-only/service-redacted URL sanitization, and full encoded record byte bounds.
- Admit reserved HTTP trace events only for approved development debug sessions.
