# AGENTS.md — oh-my-agent-plane

Project-specific instructions and architectural invariants for AI agents working in this repository.

## 1. Project Overview & Layout

`oh-my-agent-plane` is a local-first macOS 14+ (Swift 6) status bar control plane unifying:
1. **Multi-agent subscription supply & monthly billing cycles** (`Kimi`, `ChatGPT / Codex`, `Gemini / Antigravity`)
2. **Workday/work-hour weighted pacing & normalized equivalent compute (`CU`) orchestration**
3. **Compacted multi-edge network egress & regional eligibility probing** (`Public`, `ChatGPT Edge`, `Gemini Edge`)

Repository structure:
- `Sources/AgentPlaneCore/` — Pure `Foundation` + `SQLite3` domain and collection library (keep free of `AppKit` / `SwiftUI` so all parsers and planners remain deterministically testable):
  - `PlaneConfig.swift`: shell-style `.conf` parser (`$HOME` / `~` expansion).
  - `EgressModels.swift`: public IP geolocation adapters (`ipinfo-json`, `ipapi-json`, `ipwhois-json`), Cloudflare `cdn-cgi/trace`, Google Frontend (`ESF`) `sw.js_data` XSSI parser, and egress alert policies.
  - `QuotaModels.swift`: unified quota snapshots and zero-secret CLI/RPC output parsers (`KimiQuotaParser`, `ChatGPTQuotaParser`, `GeminiQuotaParser`).
  - `SupplyCycleModels.swift`: per-agent monthly billing cycle resolver, heterogeneous supply topology detection (`5h` burst valve vs `7d` weekly reservoir vs monthly cap), local non-secret historical cycle extractors, `ComputeCapacityProfile` (`CU`), and single-icon `MenuBarGlyphSpec`.
  - `ForecastEngine.swift`: `WorkScheduleCalendar` effective work-hour integrator, supply-demand regime classifier (`断供冷却` / `路由受限` / `突发阀控速` / `供不应求` / `供需均衡` / `临期富余`), and `CU`-weighted cross-subscription dispatch planner.
  - `TokenUsageModels.swift`: zero-secret 7-agent rolling token usage aggregator (`Antigravity`, `Codex`, `DSH`, `Kimi Code`, `Trae`, plus encrypted-DB diagnostic detection for `Trae CN` and `DoubaoWork`) across `今日` / `昨日` / `近7d` / `近30d` / `累计`, backed by an incremental file cache (`token-usage-cache-v2.json`) and a permanent daily historical ledger (`token-daily-ledger-v1.json`) surviving upstream log rotation.
  - `QuotaHistoryTracker.swift`: rolling 6h burn-rate point buffer and 40-day weekly-cycle peak ledger.
  - `LiveCollectors.swift`: concurrent async probes (`URLSession` with `/usr/bin/curl` POSIX-socket fallback for ad-hoc signed `.app` bundles) and CLI/RPC collectors.
- `Sources/OhMyAgentPlane/` — macOS status bar app executable:
  - `MenuBarGlyphRenderer.swift`: CoreGraphics `18x18pt` Retina single-icon vector renderer.
  - `PlanePopoverView.swift`: SwiftUI `NSPopover` view enforcing the `1/3 + 1/3 + <=1/3` module layout.
  - `main.swift`: `AppDelegate`, sync lifecycle (startup, timer, `NSWorkspace.didWakeNotification`, stale-on-open), `AgentPlaneStore`, notifications, and `LaunchAtLoginManager`.
- `Checks/AgentPlaneCoreCheck/main.swift` — Deterministic unit check suite (plus optional `--live` dry-run).
- `scripts/calibrate_compute_units.py` & `config/compute-capacity.json` — Offline statistical calibration of Normalized Compute Units (`CU`) per subscription tier.
- `config/oh-my-agent-plane.conf` — Default runtime configuration template.
- `install.sh` / `uninstall.sh` — `.app` bundle packager, ad-hoc code signer, config migrator, and `LaunchAgent` installer.

## 2. Hard Invariants & Redlines

- **Zero Credential-File Access**:
  - **NEVER** read, parse, refresh, or write local OAuth tokens, API keys, cookies, or Keychain entries (`~/.codex/auth.json`, `~/.kimi-code/credentials/*.json`, `server.token`, etc.).
  - Always delegate authenticated quota queries to the user's installed local CLIs:
    - **Kimi**: `kimi web --no-open --port 0` ephemeral `127.0.0.1` loopback -> `GET /api/v1/oauth/usage` (terminate subprocess immediately in `defer`).
    - **ChatGPT**: `codex app-server` stdio JSON-RPC -> `initialize` + `account/rateLimits/read` (fallback only to non-secret `~/.codex/sessions/**/*.jsonl` `rate_limits` lines).
    - **Gemini**: `agy usage` CLI + non-secret telemetry (`~/.gemini/antigravity/quota_cycles_v1.json`, `token_usage_archive_v2.json`).
- **Privacy & Path Hygiene**:
  - Never log or commit tokens, emails, account IDs, conversation prompts, raw personal IPs, or machine-specific user paths.
- **UI Constraints**:
  - **Top Menu Bar**: keep **only ONE square geometric icon** (`NSStatusItem.squareLength`, `button.title = ""`, `imagePosition = .imageOnly`). Express agent supply via **strictly 3 compute-proportional sectors** (`↖ Kimi`, `↗ Gemini`, `↓ ChatGPT`, where sector angular span encodes normalized `CU` capacity and bright fill sweep encodes remaining deliverable ratio; never split an exhausted sector into multiple sub-arcs) and egress health via the center core shape (`●` compliant, `◆` split/CLI-restricted, `▲` unexpected/alert). Do not put text or flags back in the menu bar.
  - **Popover Layout**: maintain the `1/3` (Multi-Agent Supply & Monthly Cycles) + `1/3` (Supply-Demand & `CU` Planning) + `<= 1/3` (Compact Egress Matrix) proportion.
  - **Config-Only Parameters**: workdays, work-hour segments, billing anchor days, alert thresholds, and `CU` capacity profiles are configured via `oh-my-agent-plane.conf` and `compute-capacity.json`. Do not expose a settings UI unless explicitly requested.
- **Supply-Consumption Modeling**:
  - Do not fabricate fake `5h` / `weekly` / `monthly` gates when a provider does not enforce them (e.g., `Pro Lite` is `7d`-only). Render native gates accurately and synthesize monthly deliverable capacity (`CU` and `%`) over each provider's actual `*_BILLING_ANCHOR_DAY` cycle.

## 3. Offline Equivalent Compute (`CU`) Calibration

Different subscription tiers deliver very different real token budgets per `1%` of quota. We normalize cross-agent supply using **Compute Units (`CU`)**:
- `1 CU = 10,000,000 Weighted Tokens` (`1.0 * uncached_input + 0.1 * cache_read + 4.0 * output`).
- When a subscription tier changes or more local history accumulates, re-calibrate offline (zero-secret numeric telemetry scan):
  ```sh
  python3 scripts/calibrate_compute_units.py --also-install
  ```
- Review the updated `config/compute-capacity.json` (and `~/Library/Application Support/oh-my-agent-plane/compute-capacity.json`) so `ForecastEngine` weights immediate burst and monthly deliverable headroom by true `CU` rather than raw percentages.

## 4. Build, Verification & Installation

Always run deterministic checks and a release build after code changes:

```sh
swift run AgentPlaneCoreCheck
swift build -c release --product OhMyAgentPlane
```

To verify live CLI RPCs and egress probes without touching the installed `LaunchAgent`:

```sh
swift run AgentPlaneCoreCheck --live
```

Installing or replacing the running `~/Applications/OhMyAgentPlane.app` and `~/Library/LaunchAgents/com.local.oh-my-agent-plane.plist` modifies the user's live desktop session—confirm with the user before running `./install.sh`:

```sh
./install.sh
```

Note: Keep `codesign --force --deep --sign - "$APP_BUNDLE"` in `install.sh` intact; macOS `CFNetwork`/`NECP` rejects `URLSession` traffic from unsigned modified `.app` bundles.
