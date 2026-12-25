# AGENTS.md — oh-my-agent-plane

Project-specific instructions, domain rules, and UI/security invariants for AI agents working in this repository.

## 1. Project Overview & Architecture

`oh-my-agent-plane` is a local-first macOS 14+ (Swift 6) status bar control plane unifying four core layers:
1. **Multi-agent subscription supply & monthly billing cycles** (`Kimi`, `ChatGPT / Codex`, `Gemini / Antigravity`)
2. **Workday/work-hour weighted pacing & normalized equivalent compute (`CU`) orchestration**
3. **7-agent rolling & permanently retained historical token consumption ledger** (`Codex`, `Antigravity`, `DSH`, `Kimi Code`, `Trae`, plus honest encrypted-ledger diagnostics for `Trae CN` and `DoubaoWork`)
4. **Compacted multi-edge network egress & regional eligibility probing** (`Public`, `ChatGPT Edge`, `Gemini Edge`)

Repository layout:
- `Sources/AgentPlaneCore/` — Pure `Foundation` + `SQLite3` domain and collection library (keep free of `AppKit` / `SwiftUI` so all parsers, ledgers, and planners remain deterministically testable):
  - `PlaneConfig.swift`: shell-style `.conf` parser (`$HOME` / `~` expansion).
  - `EgressModels.swift`: public IP geolocation adapters (`ipinfo-json`, `ipapi-json`, `ipwhois-json`), Cloudflare `cdn-cgi/trace`, Google Frontend (`ESF`) `sw.js_data` XSSI parser, and egress alert policies.
  - `QuotaModels.swift`: unified quota snapshots and zero-secret CLI/RPC output parsers (`KimiQuotaParser`, `ChatGPTQuotaParser`, `GeminiQuotaParser`).
  - `SupplyCycleModels.swift`: per-subscription monthly billing cycle resolver, heterogeneous supply topology detector (`5h` burst flow valve vs `7d` weekly reservoir vs monthly ceiling), local non-secret historical cycle extractors, `ComputeCapacityProfile` (`CU`), and single-icon `MenuBarGlyphSpec`.
  - `ForecastEngine.swift`: `WorkScheduleCalendar` effective work-hour integrator, supply-demand regime classifier (`断供冷却` / `路由受限` / `突发阀控速` / `供不应求` / `供需均衡` / `临期富余`), instant parallel burst shares, and 7-day supply/demand/refill timeline planner.
  - `TokenUsageModels.swift`: zero-secret 7-agent rolling token aggregator (`今日` / `昨日` / `近7d` / `近30d` / `累计` + full multi-month daily series), fork-deduplicated `state_5.sqlite` rotated-thread backfill, `zstd` decompression for `DSH`, relative-key `(mtime, size)` incremental cache (`token-usage-cache-v2.json`), and rotation-proof permanent daily ledger (`token-daily-ledger-v1.json`).
  - `QuotaHistoryTracker.swift`: rolling 6h burn-rate point buffer and 40-day weekly-cycle peak ledger.
  - `LiveCollectors.swift`: concurrent async probes (`URLSession` with `/usr/bin/curl` POSIX-socket fallback for ad-hoc signed `.app` bundles), CLI/RPC quota collectors, and detached background token ledger collection.
- `Sources/OhMyAgentPlane/` — macOS status bar app executable:
  - `MenuBarGlyphRenderer.swift`: CoreGraphics `18x18pt` Retina single-icon vector renderer.
  - `PlanePopoverView.swift`: SwiftUI `NSPopover` 4-section control deck (Supply Gates & Billing Cycles + 7-Day `CU` Orchestration + 7-Agent Rolling Token Matrix & Scrollable History + Compact Egress Matrix + Two-Row Legend Footer).
  - `main.swift`: `AppDelegate`, sync lifecycle (startup, timer, `NSWorkspace.didWakeNotification`, stale-on-open), `AgentPlaneStore`, notifications, `LaunchAtLoginManager`, and headless Retina preview renderer (`--render-preview <path>`).
- `Checks/AgentPlaneCoreCheck/main.swift` — Deterministic unit check suite (plus optional `--live` dry-run).
- `scripts/calibrate_compute_units.py` & `config/compute-capacity.json` — Offline statistical calibration of Normalized Compute Units (`CU`) per subscription tier.
- `config/oh-my-agent-plane.conf` — Default runtime configuration template.
- `install.sh` / `uninstall.sh` — `.app` bundle packager, ad-hoc code signer, config migrator, old-process cleaner, and `LaunchAgent` installer.

## 2. Hard Invariants & Redlines

- **Zero Credential-File & Keychain Access**:
  - **NEVER** read, parse, refresh, decrypt, or write local OAuth tokens, API keys, cookies, SQLCipher keys, or macOS Keychain entries (`~/.codex/auth.json`, `~/.kimi-code/credentials/*.json`, `server.token`, etc.).
  - Delegate authenticated subscription quota queries strictly to the user's installed local CLIs:
    - **Kimi**: `kimi web --no-open --port 0` ephemeral `127.0.0.1` loopback -> `GET /api/v1/oauth/usage` (terminate subprocess immediately in `defer`).
    - **ChatGPT**: `codex app-server` stdio JSON-RPC -> `initialize` + `account/rateLimits/read` (fallback only to non-secret `~/.codex/sessions/**/*.jsonl` `rate_limits` lines).
    - **Gemini**: `agy usage` CLI + non-secret numeric telemetry (`~/.gemini/antigravity/quota_cycles_v1.json`, `token_usage_archive_v2.json`).
  - Collect 7-agent historical token usage strictly from non-secret numeric counters (never reading conversation prompts/messages or cracking encrypted DBs):
    - **Antigravity**: `token_usage_archive_v2.json` (`dailyMapBySource.all`).
    - **Codex & Trae**: `sessions` / `archived_sessions` per-step `last_token_usage` (deduplicated by `total_tokens`) + read-only `state_5.sqlite` backfill for rotated threads (subtracting parent-fork baselines via `thread_spawn_edges` / `attached_thread_parent_id`).
    - **DSH**: `.dsh/sessions/**/session*.jsonl.zstd` `assistant/message` `data.usage` (deduplicated by `message.id`, excluding synthetic `verify-e2e` / `tmp` paths).
    - **Kimi Code**: `sessions/**/wire.jsonl` `usage.record`.
    - **Trae CN & DoubaoWork**: local databases (`ai-agent/database.db`, `messages.db`) are SQLCipher-encrypted and trajectories omit server token fields; report `.encryptedOrUnavailable` transparently—**never** decrypt via Keychain and **never** fabricate estimated token counts from text length.
- **Privacy, Cache & Path Hygiene**:
  - Never log, cache, or commit tokens, emails, account IDs, conversation text, raw personal IPs, or machine-specific home paths (`token-usage-cache-v2.json` must key entries by relative path prefixes only; public preview renders must mask IPs as `***.***.***.**`).
- **UI & `NSPopover` Rendering Invariants**:
  - **Top Menu Bar**: keep **only ONE square geometric icon** (`NSStatusItem.squareLength`, `button.title = ""`, `imagePosition = .imageOnly`, zero text/flags). Express agent supply via **strictly 3 compute-proportional sectors** (`↖ Kimi`, `↗ Gemini`, `↓ ChatGPT`; sector span = `CU` capacity, bright fill = remaining ratio; never split a `0%` sector into sub-arcs) and egress health via the center core shape (`●` compliant, `◆` split/CLI-restricted, `▲` unexpected/alert).
  - **Constant-Geometry Zero-Flicker Popover**: **NEVER** dynamically insert/remove views, toggle `NSHostingController.sizingOptions = [.preferredContentSize]`, or alter font weights/row heights inside `.onHover` callbacks in `NSPopover` (AppKit window-frame resize animations rebuild `NSTrackingArea` and cause infinite `mouseEntered ↔ mouseExited` flicker loops). Keep charts and fixed-height (`33pt` 2-line) detail strips permanently mounted; attach `NSEvent` scroll-wheel monitors via non-publishing reference controllers rather than `NSViewRepresentable` (which renders yellow `🚫` placeholders in headless `ImageRenderer`).
  - **Equal-Width Bar Charts**: always decouple X-axis date tick labels into a separate row below the bar `HStack`—never place `.fixedSize()` date strings inside individual bar columns.
  - **Config-Only Parameters**: workdays, work-hour segments, billing anchor days, agent data directories, alert thresholds, and `CU` capacity profiles live in `oh-my-agent-plane.conf` and `compute-capacity.json`. Do not expose a settings UI unless explicitly requested.
- **Supply & Token Modeling**:
  - Render only real native rate-limit gates per provider (`Pro Lite` is `7d`-only; `Ultra 5x` & `Kimi Code` have `5h` burst valve + `7d` reservoir) and synthesize monthly deliverable supply over each provider's `*_BILLING_ANCHOR_DAY` cycle.
  - Token consumption matrix keeps **rolling & retained windows only** (`今日`, `昨日`, `近7d`, `近30d`, `累计`—no calendar week/month columns) and merges every scan into `token-daily-ledger-v1.json` so historical days permanently survive upstream session log rotation.

## 3. Offline Equivalent Compute (`CU`) Calibration

Different subscription tiers deliver very different real token budgets per `1%` of quota. Cross-agent supply and historical token burn share the normalized **Compute Unit (`CU`)**:
- `1 CU = 10,000,000 Weighted Tokens` (`1.0 * uncached_input + 0.1 * cache_read + 4.0 * output`).
- When a subscription tier changes or more local history accumulates, re-calibrate offline (zero-secret numeric telemetry scan):
  ```sh
  python3 scripts/calibrate_compute_units.py --also-install
  ```
- Review the updated `config/compute-capacity.json` (and `~/Library/Application Support/oh-my-agent-plane/compute-capacity.json`) so `ForecastEngine` weights immediate burst and monthly deliverable headroom by true `CU` rather than raw percentages.

## 4. Build, Pixel Self-Check & Installation

Run deterministic checks and a release build after code changes:

```sh
swift run AgentPlaneCoreCheck
swift build -c release --product OhMyAgentPlane
```

Verify live CLI RPCs, 7-agent token ledgers, and egress probes without touching the installed `LaunchAgent`:

```sh
.build/release/AgentPlaneCoreCheck --live
```

Before delivering any UI or layout change, render an off-screen Retina preview and visually inspect the PNG for text truncation (`...`), bar width uniformity, headless placeholder artifacts, and IP masking:

```sh
.build/release/OhMyAgentPlane --render-preview Resources/Preview.png
```

Installing or replacing `~/Applications/OhMyAgentPlane.app` and `~/Library/LaunchAgents/com.local.oh-my-agent-plane.plist` updates the user's live desktop session—confirm with the user (unless already authorized for the current task) before running:

```sh
./install.sh
```

Note: Keep `codesign --force --deep --sign - "$APP_BUNDLE"` in `install.sh` intact; macOS `CFNetwork`/`NECP` rejects `URLSession` traffic from unsigned modified `.app` bundles.
