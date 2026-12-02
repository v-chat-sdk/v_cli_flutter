# AI guidance and diagnostics

Run these commands from a generated project. Use the same installed `vf` for schema discovery, preview and apply.

```sh
vf commands --json
vf ai init --llms --dry-run --json > ai-plan.json
vf plan apply ai-plan.json --approve <plan-id> --json
vf ai check --json
```

Use the exact `planId` from the preview. The guide follows the project's composition, feature root, declared environments and registered CLI options. It writes `AGENTS.md`, `docs/vf/usage.md`, `docs/vf/architecture.md` and `.agents/skills/vf-project/SKILL.md`. `--llms` opts into `llms.txt`. If check reports an edited guide, keep the edits and reconcile them before refreshing. Reviewed apply verifies the expected existing files.

## Local MCP setup

Start the app in an environment that admits MCP, then run `vf inspect --list --json` from that project. Configure a compatible MCP client with the absolute installed executable path and the exact session ID. Example configuration for a client that uses `mcpServers`:

```json
{
  "mcpServers": {
    "vf": {
      "command": "/absolute/path/to/vf",
      "args": ["mcp", "serve", "--project", "/absolute/path/to/project", "--session", "exact-session-id"]
    }
  }
}
```

Use `--discover` in place of `--session` when the client needs to choose among authorized sessions. VF MCP uses read-only STDIO and requires a live debug session with the appropriate role. Dart and Flutter MCP remain separate SDK tools. If the session ends, select a new session. Use `vf logs --session <id> --json` for available host-retained records.

Keep endpoint tokens and credentials out of configuration and excerpts. Check the declared environment, debug mode and session identity when a client reports an authorization or selection error. [Observability guide](../observability/README.md) · [MCP package API](../../packages/vf_mcp/README.md) · [CLI workflow](../cli/README.md)
