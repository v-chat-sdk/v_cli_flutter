# Changelog

## 0.1.0-dev.1

- Add `VfApp.prepared` for resolving a widget builder while VF owns startup, scope publication, and cleanup.

- Initialized the workspace member and public package marker.
- Added engine-free Flutter bootstrap, typed foundation registrations, and
  runtime ownership for started, borrowed, and transferred runtimes.
- Added explicit app, widget, and route scope bindings and safe lifecycle
  failure reporting through existing Flutter handlers and injected observers.
- Route opt-in development HTTP trace previews to the canonical VF event sinks.
