# VF 1.0 runner and environment inventory

Inventory taken on 2026-11-26 during design review. Available tools and devices are candidates for later evidence. No application, emulator, simulator, browser page, build or benchmark was launched for this inventory.

| Resource | Direct observation | Planning consequence |
| --- | --- | --- |
| Local host and SDK | Mac mini, arm64, macOS 27.2. The PATH selects `~/flutter/bin/flutter` and `~/flutter/bin/dart`. Installed Flutter version metadata records Flutter 3.50.0 and Dart 3.14.0. | Local macOS host verification can be scheduled after implementation authorization. Capture source and lockfile digest separately from SDK metadata. Keep the local SDK fixed. |
| Android physical | Existing ADB server reported one ready USB device, Xiaomi model `23043RP34G`. Android SDK has platforms 35, 36 and 37.0 and build tools 36.0.0 and 37.0.0. | Use the selected physical device for the deferred Android lane. Recheck availability at execution. Device presence does not verify Android behavior or Gradle resolution. |
| Android emulator | SDK emulator binaries are installed. No AVD was found at the default location. No emulator process was observed. | Physical device is the approved route. The current platform plan does not need a new AVD. |
| iOS simulator | Selected Xcode 27.2. `simctl` reported a booted iPhone 18 Pro on iOS 27.2. Additional iOS 18.2, 26.0 and 27.2 runtimes are installed. | Use the already running simulator for authorized local acceptance. Recheck the exact destination when running. |
| iOS physical and signing | The listed physical iPhone was offline. Signing was outside the inventory. | Keep any physical and signed-device acceptance blocked until the required device and approved signing setup are available. Simulator and unsigned-build evidence have their own scope. |
| Web | Installed Google Chrome 158.0.8127.37. Playwright MCP tools are exposed in this session. | Use Playwright MCP for actual web validation. Browser executable availability does not establish rendering, interaction or Web acceptance. |
| IntelliJ | IntelliJ IDEA 2026.2.4 and local Flutter/Dart plugins found. | Generated project and actual launch verification pending. |
| VS Code | Flutter/Dart extension files are installed. The `code` command and a VS Code application bundle were not found in PATH, standard application locations, Downloads or Spotlight. | VS Code launch verification is **BLOCKED** until a working installation is located or provided. Cached extensions do not establish that the IDE can launch. |
| Windows | No qualified Windows runner was identified in the local environment or registered Paseo hosts. | Windows app, standalone CLI, real NTFS permissions, reparse paths and JSONL recovery are **BLOCKED** pending a qualified Windows runner. |
| Linux | The Paseo VPS is registered and online. Its OS, desktop session, SDK, graphical/browser setup and authorization to run VF jobs were not established. | Linux desktop and CLI verification remain **BLOCKED** pending a qualified runner. A headless service alone does not qualify for GUI and DevTools checks. |
| Hosted CI and newer SDK | The checkout has no configured Git remote. Workflow directory contains documentation. The inventory confirmed only the pinned local SDK. | Hosted, release-candidate, and newer-stable verification need separately approved resources. Candidate work can continue on qualified local lanes. |

## Commands and evidence

- Host and SDK: `sw_vers`, `uname -m`, `xcode-select -p`, `xcodebuild -version`, PATH checks, and reads of the installed Flutter cache version metadata.
- Device enumeration: `xcrun simctl list devices booted`, `xcrun simctl list devices available`, `xcrun simctl list runtimes`, `xcrun xctrace list devices`, and `adb devices -l` against the existing server.
- Tool availability: app bundle metadata, existing extension directories, default AVD path, process inventory, `git remote`, workflow file listing, and the Paseo host registry. Installation and platform acceptance remain execution gates.
- Implementation profile: Paseo `list_profiles`, `list_models` and `inspect_provider` confirmed `CodexImplement` as Codex / `gpt-6.2-sol` / `full-access` / `ultra` with `service_tier: default`. Its saved notes require the existing workspace, Hatem’s rules, readable SOLID design and focused verification. Refresh the saved settings when implementation is authorized and supply them exactly. No implementation worker was launched.
