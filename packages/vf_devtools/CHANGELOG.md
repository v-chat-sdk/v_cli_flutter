# Changelog

## 0.1.0-dev.1

- Initialized the workspace member and public package marker.
- Added DevTools extension carrier metadata (`lib/src/extension_metadata.dart`), `extension/devtools/config.yaml`, and pure-Dart config smoke verification while keeping `vf_devtools` zero-dependency for consumer `dev_dependencies`.
- Added the unpublished `tool/vf_devtools_app/` Flutter DevTools extension builder implementing parent-authorized `DevToolsExtension`/`serviceManager` bootstrap, read-only protocol v1 session/snapshot/events inspection, bounded display, stale/unavailable/disconnected handling, and opt-in labeled demo fixture.
