# VF generation tool evaluation

**Status** Source review for EGM brainstorming. Package selection and integration evidence are pending.

VF needs to render new files, add typed route and dependency wiring to a project, and apply all changes through one file-safe operation. Those responsibilities have different requirements. The existing [Flutter scaffold adapter](../../../packages/vf_cli/lib/src/project/project_generator.dart), [write transaction](../../../packages/vf_cli/lib/src/project/generated_file_transaction.dart), and [portable route seam](../../../packages/vf_flutter/lib/src/route_definition.dart) already cover parts of the workflow.

| Option | What it provides | Fit for VF |
| --- | --- | --- |
| Flutter CLI | The installed open-source Flutter tool creates platform shells and handles SDK-specific scaffold details. | Keep the existing delegation for base applications. VF owns the framework overlay and connected feature generation. |
| [Mason 0.1.3](https://pub.dev/packages/mason/versions/0.1.3) | Mustache bricks, template variables, local and remote brick sources, and a pluggable `GeneratorTarget` for receiving rendered files. The package has a Dart-only SDK constraint. | Evaluate rendering into an in-memory VF plan so VF can validate targets, detect conflicts, show dry runs, and own writes. The source also supports hooks and fetching file substitutions. Restrict these features before accepting external templates. Mason's per-file conflict policy does not cover route or DI registration. |
| [mustache_template 2.0.6](https://pub.dev/packages/mustache_template/versions/2.0.6) | Small renderer used by Mason. The packaged README documents HTML escaping and explicit unescaped interpolation. | Prefer the direct renderer if VF needs only substitution and its own declarative format. That choice means VF must supply any needed variable schema, file naming, and packaging. Validate code identifiers and literals independently of template escaping. |
| [go_router_builder 4.5.3](https://pub.dev/packages/go_router_builder/versions/4.5.3) | Typed GoRouter route data, path/query handling, navigation helpers, and typed push returns. The normal workflow uses `build_runner`. | Evaluate it for GoRouter-native advanced use. Its output calls GoRouter from a Flutter context. Show that VF still owns route instances, DI, and cleanup before adopting it for VF routes. The builder's `$extra` is outside the URL, so a deep link cannot reconstruct it. |
| [analyzer 14.7.0](https://pub.dev/packages/analyzer/versions/14.7.0) and [dart_style 3.1.14](https://pub.dev/packages/dart_style/versions/3.1.14) | The analyzer exposes parsed Dart syntax, including source offsets. The formatter and installed `dart format` format and parse generated source. The workspace currently resolves the analyzer transitively. | Use parsing for a narrow, well-defined registry edit if that design needs it. Preserve unrelated source and comments. Check route and registration collisions separately from syntax. Use the installed formatter for the initial proof before deciding whether the CLI needs another library dependency. |

## Recommended design to test

Keep template rendering separate from VF's plan, routing, and write transaction. Compare Mason's public target with direct Mustache rendering against the same page and feature fixtures. Select Mason if its brick features materially reduce VF's extension work and the restricted rendering path can be verified. Otherwise use the smaller renderer and reuse the existing VF transaction.

For ordinary page creation, evaluate having the CLI emit typed Dart and its registration in one operation. Compare the result with GoRouter's typed builder for parameter handling and ergonomics. Keep VF's route model and ownership contracts usable through the existing adapter seam. Pick one authoritative declaration and derive aliases or helpers from it, so route paths and bindings cannot diverge.

Before selecting a dependency, verify the pinned Flutter and Dart SDKs, the standalone Dart CLI solve, and the full and custom app dependency graphs. Prototype two live instances of one generated route, URL and process-local argument behavior, preserved user edits, a registry collision, and a failed write. These are proposed checks for authorized implementation. The review inspected package sources and manifests without running constructors, hooks, generators, or dependency resolution.

The source inputs were the package archives for Mason and GoRouter Builder, the installed Flutter SDK and cached Dart sources, and the existing [phase-zero dependency evidence](../../decisions/phase-0-readiness.md#p02--package-names-publishers-and-licenses).

## Interactive CLI and configuration tools

| Candidate | Source findings | Fit for VF |
| --- | --- | --- |
| [mason_logger 0.3.6](https://pub.dev/packages/mason_logger/versions/0.3.6) | Published source provides text prompts, confirmation, single and multiple selection, and terminal checks. Its Dart range is `>=3.10.0 <4.0.0`. Its manifest adds dependencies on `ffi`, `io`, and `win32`. | First prompt-library candidate. Check cancellation, terminal restoration, and standalone dependency resolution. Keep the prompt layer out of the shared model and machine-readable output. |
| [interact 2.2.0](https://pub.dev/packages/interact/versions/2.2.0) | The published package provides selection, multiselect, and confirmation. Its manifest declares Dart `>=2.18.0 <3.0.0`. | The inspected release is incompatible with the fixed Dart 3.14.0 SDK. |
| [args 2.7.0](https://pub.dev/packages/args/versions/2.7.0) | Already drives the CLI through `CommandRunner`. | Keep command parsing and normalize options into the same model used by prompts and config files. |
| [yaml_edit 2.2.4](https://pub.dev/packages/yaml_edit/versions/2.2.4) | The cached source supports YAML path updates and preservation of comments. | Evaluate for targeted edits to existing configuration documents. Use the existing YAML reader and VF validation for configuration input. |
| [path 1.9.1](https://pub.dev/packages/path/versions/1.9.1) | The cached library provides path operations for the host or an explicitly chosen path style. | Consider for cross-platform path handling. Retain separate filesystem checks for symlinks and project containment. |

One prompt library should cover the wizard. Compare the Mason Logger candidate with simple terminal input through an injected prompt interface. Check cancellation before confirmation, non-TTY behavior, redirected streams, JSON without prompts or decoration, and terminal behavior on supported hosts. The source review checks declared SDK ranges and available APIs. Dependency resolution and interactive terminal tests remain implementation evidence.
