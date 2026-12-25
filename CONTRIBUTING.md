# Contributing

Thanks for considering a contribution to `oh-my-agent-plane`.

## Development

Requirements:

- macOS 14 or newer
- Swift 6 toolchain / Xcode Command Line Tools

Run checks and release build:

```sh
swift run AgentPlaneCoreCheck
swift build -c release --product OhMyAgentPlane
```

Install locally:

```sh
./install.sh
```

Uninstall:

```sh
./uninstall.sh
```

## Pull Requests

- Keep the app local-first and keyless. Never log tokens, cookies, emails, or account identifiers.
- Do not commit local logs, `.build/`, `.DS_Store`, or generated `.app` bundles.
- Keep quota parsers, work-schedule math, and probe adapters deterministic in `AgentPlaneCore`.
- Add or update `AgentPlaneCoreCheck` coverage for parser, forecast, and alert policy changes.

## Trademark Note

Kimi, Moonshot, OpenAI, ChatGPT, Codex, Google, Gemini, and Antigravity are trademarks of their respective owners. This project is independent and not affiliated with or endorsed by them.
