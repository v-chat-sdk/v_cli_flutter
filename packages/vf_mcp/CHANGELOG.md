# Changelog

## 0.1.0-dev.1

- Initialized the workspace member and public package marker.
- Implemented `VfMcpServer`, `VfMcpServerConfig`, `VfMcpToolError`, and `VfInspectionTools` for bounded, strictly read-only STDIO inspection (`vf_snapshot`, `vf_events`) over an injected `vf_contracts` `VfDiagnosticReader` using `dart_mcp ^0.5.2`.
- Added unit and independent STDIO subprocess handshake tests (`test/inspection_tools_test.dart`, `test/stdio_handshake_test.dart`).
