# oh-my-agent-plane

`oh-my-agent-plane` is a local-first, zero-secret macOS status bar control plane that unifies:
1. **Multi-subscription compute supply & native rate-limit gates** (**Kimi**, **ChatGPT / Codex**, **Gemini / Antigravity**),
2. **Workday/work-hour weighted `CU` orchestration & 7-day refill forecasting**,
3. **7-agent rolling & permanently retained historical token consumption ledger** (**Codex**, **Antigravity**, **DSH**, **Kimi Code**, **Trae**, **Trae CN**, **DoubaoWork**), and
4. **Multi-edge egress & regional eligibility monitoring** (**Public**, **ChatGPT Edge**, **Gemini Edge**).

<p align="center">
  <img src="Resources/Preview.png" width="460" alt="oh-my-agent-plane live preview" />
</p>

## Live Showcase & Calibrated Compute (`CU`) Reference

Real multi-subscription snapshot calibrated offline (`1 CU = 10M Weighted Tokens = 1.0×uncached_input + 0.1×cache_read + 4.0×output`, sensitive IPs masked as `***.***.***.**`):

| Agent | Subscription Tier | Supply Topology | `5h` Burst Valve | `7d` Weekly Limit | Monthly Limit | Normalized Fleet Share |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: |
| **ChatGPT** | `Pro Lite` | `7d周限` | — (5h sprint ~`5.9 CU`) | `29.5 CU` | — | `~70%` |
| **Gemini** | `Ultra 5x` | `5h阀 + 7d周限` | `2.0 CU` | `11.1 CU` | — | `~26%` |
| **Kimi** | `Moderato` | `Code 5h阀 + 共享月限` | `0.5 CU` (Code only) | — | `6.0 CU` (APP+Code) | `~4%` |

Sample local status log (`~/Library/Logs/oh-my-agent-plane/latest.txt`, IPs masked):

```text
oh-my-agent-plane status
time: 2026-12-29 13:33:27 +0800
menu_glyph: core=circleHealthy kimi=throttled(38%) gemini=balanced(33%) chatgpt=abundant(95%)
portfolio_compute: instant_burst=7.00CU seven_day_deliverable=42.1CU sustainable_supply=8.20CU empirical_demand=11.72CU
dispatch_recommendation: 主力 ChatGPT（周余27.7CU），辅配 Gemini（即刻0.7CU）；Kimi(供不应求)
quota_kimi: regime=供不应求 topology=5h阀+月限额 plan=Moderato billing=12/14→01/14(time=48%,work=47%,used=121M/1.8CU) reservoir=[月限额余 2.3/6.0 CU] seven_day=0.9CU gates=[5h=100%(0.5CU),月=38%(2.3CU)]
quota_chatgpt: regime=供需均衡 topology=7d周限 plan=Pro Lite billing=12/23→01/23(time=21%,work=19%,used=920M/10.6CU) reservoir=[周限额余 27.7/29.2 CU] seven_day=26.1CU gates=[周=95%(27.7CU)]
quota_gemini: regime=供需均衡 topology=5h阀+7d周限 plan=Ultra 5x billing=12/24→01/24(time=18%,work=16%,used=584M/11.1CU) reservoir=[周限额余 9.2/11.1 CU] seven_day=15.1CU gates=[5h=33%(0.7CU),周=83%(9.2CU)]
tokens_today: range=12/29 total=214M cu=3.2 codex=118M antigravity=96.3M dsh=0 kimi=0 trae=0
tokens_yesterday: range=12/28 total=874M cu=11.2 codex=755M antigravity=84.0M dsh=0 kimi=35.0M trae=0
tokens_rolling7d: range=12/23→12/29 total=1.63B cu=23.6 codex=920M antigravity=585M dsh=0 kimi=121M trae=0
tokens_rolling30d: range=11/30→12/29 total=25.8B cu=475.7 codex=24.2B antigravity=1.53B dsh=28.1M kimi=121M trae=0
tokens_allTime: range=05/20→12/29 total=28.8B cu=531.6 codex=26.5B antigravity=1.61B dsh=496M kimi=121M trae=66.1M
public_ip: ***.***.***.**
public_country: JP
public_city: Tokyo
public_provider: ipinfo-json
chatgpt_trace_ip: ***.***.***.**
chatgpt_trace_country: JP
chatgpt_trace_colo: NRT
chatgpt_api_colo: NRT
gemini_edge_ip: ***.***.***.**
gemini_edge_country: JP
gemini_edge_server: ESF
gemini_eligibility: 可用
```

## Control Plane Deck Architecture

1. **Multi-Agent Supply Gates & Native Horizons**
   - **Zero-secret CLI/RPC delegation**: queries local agent CLIs directly (`kimi web` ephemeral loopback `/api/v1/oauth/usage`, `codex app-server` stdio JSON-RPC `account/rateLimits/read`, and `agy usage` + non-secret `quota_cycles_v1.json` / `token_usage_archive_v2.json`) without ever touching local `auth.json`, `credentials/*.json`, or Keychain secrets.
   - **Heterogeneous native-gate modeling + factual monthly progress**: renders only each subscription's actual native rate-limit gates (`ChatGPT Pro Lite`: `7d` weekly limit; `Gemini Ultra 5x`: `5h` burst valve + `7d` weekly limit; `Kimi Moderato`: `Code 5h阀` 0.5 CU + `共享月限` 6.0 CU shared with `Kimi APP` — configurable per plan via `*_QUOTA_WINDOWS` and `compute-capacity.json` without fabricating missing limits), paired with a bottom **Monthly Subscription Progress Bar** tracking actual elapsed calendar/work-hour progress and in-cycle local Token/`CU` consumption.
2. **Supply-Demand Forecast & 7-Day `CU` Orchestration**
   - **Workday & work-hour weighted budget**: weights active work windows (default Mon–Fri `09:30-12:30, 14:00-19:00, 20:30-23:00`) higher than off-hours and weekends.
   - **Interactive visual planner**: combines an **Instant Parallel Burst Bar** with a **7-Day Stacked Supply vs. Workday Demand & `↻` Refill Timeline**; hovering or clicking any segment/day inspects exact per-agent `CU`, surplus/deficit, and reset times.
   - **Supply-demand regimes**: distinguishes `断供冷却` (reservoir exhausted), `突发阀控速` (5h valve tight while weekly/monthly pool healthy), `供不应求` (burn exceeds deliverable work-hour supply), `供需均衡`, and `临期富余` (perishable weekly/monthly capacity near reset/renewal).
3. **7-Agent Rolling Token Consumption Matrix & Scrollable Full-History Ledger**
   - **Rolling & retained windows**: summarizes **Today (`今日`)**, **Yesterday (`昨日`)**, **Rolling 7d (`近7d`)**, **Rolling 30d (`近30d`)**, and **All-Time Retained (`累计`)** token usage across **Codex** (`sessions` + `archived_sessions` + fork-deduplicated `state_5.sqlite` backfill), **Antigravity** (`token_usage_archive_v2.json`), **DSH** (`.jsonl.zstd` `assistant/message` usage), **Kimi Code** (`wire.jsonl`), and **Trae** (`cli/sessions` + `cli/state_5.sqlite`), while transparently labeling **Trae CN** and **DoubaoWork** where local conversation databases are SQLCipher-encrypted without plaintext token ledgers.
   - **Permanent daily retention & zero-flicker horizontal scroll-back**: merges daily numeric buckets into `token-daily-ledger-v1.json` (backed by incremental `(mtime, size)` caching in `token-usage-cache-v2.json`) so historical days survive upstream session rotation; features a constant-geometry equal-width 32-day sliding bar chart supporting trackpad two-finger horizontal swipe, drag panning, a full-history scrubber bar, `⏮ / ◀ / ▶ / ⏭` navigation, and single-day hover/click breakdown (`uncached input / cache read / output` + equivalent `CU`).
4. **Compacted Egress & Regional Eligibility Matrix**
   - **Public Network**: adapter-based public IP geolocation fallback chain (`ipinfo`, `ipapi`, `ipwhois`).
   - **ChatGPT Edge**: Cloudflare edge country, colo, and IP seen by `chatgpt.com/cdn-cgi/trace` + `api.openai.com`.
   - **Gemini Edge**: Google Frontend (`ESF`) perceived egress country & IP + `gemini.google.com` reachability + Antigravity regional eligibility verification.

## Single-Icon Geometric Top Menu Bar

The status bar item displays **a single Retina vector icon with zero text**, encoding system state through geometry and color:
- **Outer 3 Compute-Proportional Sectors**: Top-Left (`↖`) = **Kimi**, Top-Right (`↗`) = **Gemini**, Bottom (`↓`) = **ChatGPT**. Each sector's angular span encodes its normalized compute capacity (`CU`), while the bright colored fill sweep along its track shows remaining deliverable capacity (Emerald = abundant, Sky-Blue = balanced, Amber = valve throttled/caution, continuous Coral-Red empty track = exhausted/blocked).
- **Center Core Shape**: **Circle (`●`)** = all egress compliant & eligible; **Diamond (`◆`)** = split-tunnel mismatch or CLI route restricted; **Triangle (`▲`)** = unexpected egress country or probe error.

## Requirements

- macOS 14 or newer
- Swift 6 toolchain / Xcode Command Line Tools
- Optional: `zstd` (e.g. `brew install zstd`) if collecting compressed `.jsonl.zstd` session logs from **DSH**

## Install & Upgrade

From the repository root:

```sh
./install.sh
```

Or specify a custom refresh interval in seconds (minimum `30`, default `300`):

```sh
./install.sh 180
```

`install.sh` builds and ad-hoc signs `OhMyAgentPlane.app` into `~/Applications/OhMyAgentPlane.app`, migrates compatible settings from legacy `openai-egress-monitor.conf` if present, removes legacy `EgressMonitor.app` LaunchAgents/processes, and starts `com.local.oh-my-agent-plane`.

## Configuration (Native Preferences UI + Lossless `.conf` / `.json` Files)

Click **`设置`** in the popover footer (or right-click the menu bar icon -> **`偏好设置...` `⌘,`**) to open the standalone 4-tab macOS Preferences window (**`订阅与账期` / `算力标定 (CU)` / `作息与预警` / `出口与系统`**):
- Changes apply immediately via **live hot-reload** (`<2ms` in-memory forecast/glyph recompute for schedule, anchor, calibration, threshold, and `CU` edits; background collector reload when CLI/probe endpoints change).
- Saving from the UI writes losslessly back to `oh-my-agent-plane.conf` (preserving comments and collapsing personal paths to `$HOME/...`) and `compute-capacity.json`.

Runtime configuration and persistent non-secret state live under:

```text
~/Library/Application Support/oh-my-agent-plane/
├── oh-my-agent-plane.conf       # Runtime configuration
├── compute-capacity.json        # Offline-calibrated CU profile per subscription tier
├── token-daily-ledger-v1.json   # Permanent daily token ledger surviving log rotation
└── token-usage-cache-v2.json    # Incremental relative-key (mtime, size) parser cache
```

Key settings in `oh-my-agent-plane.conf` (see `config/oh-my-agent-plane.conf` for defaults):

- `EXPECTED_LOCS="JP SG"` — acceptable egress countries for ChatGPT and Gemini edges
- `KIMI_QUOTA_WINDOWS="5h,monthly"`, `CHATGPT_QUOTA_WINDOWS="auto"`, `GEMINI_QUOTA_WINDOWS="auto"` — per-provider active quota window policy (`auto`, or comma/space-separated subset of `5h`, `day`, `weekly`, `monthly`)
- `KIMI_BILLING_ANCHOR_DAY="0"`, `CHATGPT_BILLING_ANCHOR_DAY="0"`, `GEMINI_BILLING_ANCHOR_DAY="0"` — fallback renewal day of month (`1..31`, or `0` to auto-infer) used only when a plan's active windows include `monthly` and upstream omits `reset_at`
- `KIMI_HOME`, `CODEX_HOME`, `GEMINI_AGY_HOME`, `DSH_HOME`, `TRAE_HOME`, `TRAE_CN_HOME`, `DOUBAOWORK_HOME` — local data directories for 7-agent non-secret usage discovery
- `COMPUTE_CAPACITY_FILE` — offline-calibrated Normalized Compute Unit (`1 CU = 10M Weighted Tokens`) profile; re-calibrate anytime via `python3 scripts/calibrate_compute_units.py --also-install`
- `WORKDAYS="1 2 3 4 5"` & `WORK_HOURS="09:30-12:30,14:00-19:00,20:30-23:00"` — active work schedule
- `OFF_HOURS_WEIGHT="0.15"` & `NON_WORKDAY_WEIGHT="0.25"` — relative weight outside active work windows
- `HOUR_WINDOW_WARN_REMAINING`, `WEEK_WINDOW_WARN_REMAINING`, `MONTH_WINDOW_WARN_REMAINING`, `PACE_OVERBURN_RATIO`, `SURPLUS_NEAR_RESET_FRACTION`, `SURPLUS_MIN_REMAINING` — alert and surplus thresholds

## Development & Verification

Run deterministic core checks:

```sh
swift run AgentPlaneCoreCheck
```

Build release binaries and run live keyless dry-run verification against local agents:

```sh
swift build -c release
.build/release/AgentPlaneCoreCheck --live
```

Render IP-masked Retina preview snapshots (main popover & standalone settings window):

```sh
.build/release/OhMyAgentPlane --render-preview Resources/Preview.png
.build/release/OhMyAgentPlane --render-settings-preview Resources/SettingsPreview.png --tab 0
```

Uninstall:

```sh
./uninstall.sh
```

## Privacy & Security

`oh-my-agent-plane` runs strictly locally with zero external telemetry. It delegates subscription checks to official local CLIs (`kimi`, `codex`, `agy`), aggregates only numeric token counters from local session ledgers without reading prompt/message text or decrypting SQLCipher databases (`Trae CN`, `DoubaoWork`), stores relative cache keys free of personal home paths, and writes sanitized status snapshots (never tokens, emails, or account IDs) under `~/Library/Logs/oh-my-agent-plane`.

## License

MIT. See [LICENSE](LICENSE).
