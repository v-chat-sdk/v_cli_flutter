# Security policy (draft)

Before public launch, configure a private vulnerability reporting channel and publish supported version policy. Do not post exploitation details, access tokens, private application logs or personal data in public issues. Report affected versions and minimal sanitized reproduction privately. Actual contact/channel is not configured in this scaffold.

No remote debugging by default. MCP read-only and local, no eval/commands or secret values. Bound diagnostic queues and outputs; redact at collection and output. Release builds must not expose dev inspection endpoints. No automatic downloaded code execution, forced dependency overrides, arbitrary shell interpolation or destructive CLI changes without review. Treat third-party Dart code as trusted executable application code, not sandboxed. Review dependencies, provenance, licenses, credentials and release permissions. Establish incident triage, patch and disclosure process before publishing.
