# Security Policy

`oh-my-agent-plane` is a local macOS status bar control plane. It does not require separate API keys and sends no telemetry.

## Reporting

Please report security issues privately through the repository owner's preferred contact channel before public disclosure.

## Data Handling

- Egress probes query only the configured public IP providers, ChatGPT trace/API edge endpoints, and Gemini/Google edge endpoints.
- Quota collectors **never read or write any local credential, OAuth token, cookie, or Keychain files** (`auth.json`, `credentials/*.json`, etc.). Instead, they invoke the official local CLI / RPC interfaces directly (`kimi web --no-open --port 0` loopback `/api/v1/oauth/usage`, `codex app-server` stdio JSON-RPC `account/rateLimits/read`, and `agy usage` + non-secret telemetry ledgers).
- Logs under `~/Library/Logs/oh-my-agent-plane` record only sanitized country codes, edge colos, quota percentages, and forecast summaries—never tokens, secrets, emails, or account IDs.
