# RFC 0006 — Environment isolation for generated apps

**Status: Owner-approved direction during EGM requirements clarification.** Target-specific behavior awaits run and build evidence. [Decision D28](../DECISIONS.md#product-scope-decisions-after-phase-0)

## Generated configuration

Every generated app starts with development, staging and production. Generate editable defaults for environment names, application and bundle identifiers, display names, API URLs, Web origins, VF-managed storage namespaces and public settings. The names and values below illustrate the defaults for one app. Projects can choose their own values while preserving isolation.

| Setting | Development | Staging | Production |
|---|---|---|---|
| Default CLI selector | `dev` | `staging` | `prod` |
| Android application ID and iOS bundle ID | `com.company.app.dev` | `com.company.app.staging` | `com.company.app` |
| Display name | My App DEV | My App STG | My App |
| API URL | `https://dev-api.example.com` | `https://staging-api.example.com` | `https://api.example.com` |
| Web deployment origin | `https://dev.example.com` | `https://staging.example.com` | `https://app.example.com` |
| Default log level | Debug | Configurable | Warning and error |
| Runtime inspection in debug | Available to an authorized local session | Available to an authorized local session | Disabled by default |
| Read-only MCP access | Authorized development debug builds | Authorized staging debug builds | Disabled |

Generate `vf.yaml`, `config/.env.dev`, `config/.env.staging`, `config/.env.prod` and `config/.env.example`. The proposed simple split is for `vf.yaml` to declare the available environments and map them to platform settings and files. The selected `.env` supplies that environment's public values. Validate the requested environment, its required values and its native flavor or scheme mapping before dependent services initialize. Report invalid or missing values, duplicate native IDs or Web origins, namespace collisions and native configuration mismatches with the relevant field and corrective action. Keep the runtime API typed and independent of the host filesystem and CLI. CLI input, `.env` files, compile-time defines and bundled assets are public configuration. Keep private backend credentials out of the app.

Generate VS Code `.vscode/launch.json` and `.vscode/tasks.json`, IntelliJ `.run/` configurations and Makefile targets for the three environments. Reuse the same CLI environment selection in every entry point. Include the Flutter target directories, example app code and tests, and generated project guidance in `AGENTS.md`. Example commands are provisional.

```text
vf run dev
vf run staging
vf run prod
vf build apk --env=prod
vf build ios --env=staging
vf build web --env=prod
```

## Platform and data isolation

- Android uses product flavors with distinct application IDs and display names. iOS uses schemes and build configurations with distinct bundle IDs and display names. Each environment's app can remain installed while the others are installed or upgraded. Default iOS configuration omits shared Keychain access groups across environments.
- VF-managed preferences, secure storage, databases, caches and sessions use the applicable app sandbox and app-and-environment namespaces. Apply the namespace to the persistence backends VF manages. Reuse the approved storage adapters for basic native secure storage. Keep custom DB engines and advanced persistence features outside the initial delivery scope.
- Web deployment configuration uses distinct origins. Namespace VF-managed browser storage, databases and caches by application and environment. Scope service worker and cache behavior to the corresponding deployment where applicable. A namespace is an application data separation mechanism. Security isolation relies on origins and correctly scoped cookies. App-managed Web cookies and persistence must follow the same environment boundary.
- Each environment uses its configured API URL and session. A missing value fails validation. VF does not borrow URLs, credentials or authentication state from another environment. Environment selection is independent of debug or release build mode.

## Logs and inspection

Use app, environment, running instance and diagnostic session identities in safe logs and diagnostics. The host CLI owns default persistent development JSONL. The MVP scope was Android, iOS and Web. The VF 1.0 target policy extends verification to all six app targets. The host persists received authorized events and surfaces disconnection, interruption and detectable gaps. Debug attachment follows the existing local authorization policy. All release builds omit development inspection endpoints, including releases of development or staging. Production debug inspection is off by default and MCP remains disabled for the production environment. [Inspection RFC](0002-diagnostics-and-host-inspection.md) · [VF 1.0 acceptance policy](../docs/designs/vf_ecosystem/vf-1.0-acceptance.md)

## MVP acceptance tests

| Case | Required evidence |
|---|---|
| Android and iOS identities | Generate and install development, staging and production builds together on each native target. Verify distinct application or bundle IDs and visible names. Prove that installing another environment leaves existing installs and data intact. |
| Native data isolation | Write distinct markers using VF-managed preferences, secure storage, cache and session paths. Launch each environment and verify only its own data is visible. Check generated iOS Keychain configuration for unintended shared groups. Exercise VF-managed databases when present. |
| Web origins and storage | Run the generated builds under separate test origins and use Playwright to verify independent preferences, stored state, cache and sessions where used. Exercise service worker behavior where applicable. Verify app-and-environment namespace generation separately from the origin boundary. |
| Configured API and validation | Send a real request from each environment to its configured fixture URL. Remove or corrupt required values and introduce a flavor or scheme mismatch. Verify a field-specific error before dependent services start and verify absence of fallback traffic. |
| CLI, IDE and Makefile | Exercise the generated CLI, VS Code, IntelliJ and Makefile entries for the three environments. Verify that the resulting app reports the intended environment and that debug and release selection is independent of environment selection. |
| Logging and session isolation | Record two running debug instances and at least two environments. Match app, environment, instance and diagnostic session in host logs and in reads from separately launched CLI/MCP processes and the discovered DevTools extension. Verify the intended environment on each authorized debug path. |
| Release and production inspection | Verify debug endpoint absence in each target's release artifact, including production. Verify production debug inspection is off by default and production MCP is unavailable. Confirm development and staging debug sessions still support authorized inspection. |

Run these checks on Android, iOS and Web with clean generated-app replay, explicit test-only package sources and a disclosed acceptance overlay. Generated configuration and unit tests provide only the corresponding static evidence. Keep environment-specific icons, remote configuration and custom environment generation commands Post-MVP. Runtime environment switching and automated deployment are Future. See the [MVP execution specification](../docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan). [MVP delivery plan](../docs/decisions/mvp-roadmap.md)
