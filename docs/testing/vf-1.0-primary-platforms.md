# VF 1.0 primary platforms

Start from an independently generated and resolved app. Choose the concrete Android device or the already booted simulator. For Web runtime verification, use the named Playwright browser and the exact loopback origin published by `vf run --jsonl`. Observe the rendered interaction and read its same-session trace.

Use `run_primary.dart` for the selected artifact lane. A release or profile artifact uses its own mode and output witness. Record runtime mode and target separately. Physical signed iOS requires the supported device and separately authorized signing. The Android installer can refuse a new app even when the build succeeds.
