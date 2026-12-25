# oh-my-agent-plane

`oh-my-agent-plane` is a local-first, zero-secret macOS status bar control plane that unifies:
1. **Multi-subscription compute supply & monthly billing cycles** (**Kimi**, **ChatGPT / Codex**, **Gemini / Antigravity**),
2. **Workday/work-hour weighted `CU` orchestration & 7-day refill forecasting**,
3. **7-agent rolling & permanently retained historical token consumption ledger** (**Codex**, **Antigravity**, **DSH**, **Kimi Code**, **Trae**, **Trae CN**, **DoubaoWork**), and
4. **Multi-edge egress & regional eligibility monitoring** (**Public**, **ChatGPT Edge**, **Gemini Edge**).

<p align="center">
  <img src="Resources/Preview.png" width="460" alt="oh-my-agent-plane live preview" />
</p>

## Live Showcase & Calibrated Compute (`CU`) Reference

Real multi-subscription snapshot calibrated offline (`1 CU = 10M Weighted Tokens = 1.0×uncached_input + 0.1×cache_read + 4.0×output`, sensitive IPs masked as `***.***.***.**`):

| Agent | Subscription Tier | Supply Topology | `5h` Burst Valve | `7d` Weekly Reservoir | Monthly Deliverable Ceiling | Fleet Share |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: |
| **Gemini** | `Ultra 5x` | `5h阀 + 7d池 · 月订` | `1.5 CU` | `6.7 CU` | `~29.7 CU` | `~53%` |
| **ChatGPT** | `Pro Lite` | `7d单池 · 月订` | — | `4.1 CU` | `~18.2 CU` | `~32%` |
| **Kimi** | `Kimi Code` | `5h阀 + 7d池 · 月订` | `0.7 CU` | `2.2 CU` | `8.5 CU` | `~15%` |

Sample local status log (`~/Library/Logs/oh-my-agent-plane/latest.txt`, IPs masked):

```text
oh-my-agent-plane status
time: 2026-12-25 22:34:35 +0800
menu_glyph: core=circleHealthy kimi=abundant(100%) gemini=throttled(42%) chatgpt=exhausted(0%)
portfolio_compute: instant_burst=1.40CU monthly_deliverable=46.1/56.3CU daily_workday_budget=2.18CU
dispatch_recommendation: 主力 Kimi（即刻0.7CU / 月余5.5CU），辅配 Gemini（即刻0.7CU）；ChatGPT 周池断供(月余15.6CU待重置回血)，Gemini(供不应求)
quota_kimi: regime=供需均衡 topology=5h阀+7d池·月订 billing=12/15→01/15 monthly_deliverable=5.5/8.5CU(64%) monthly_consumed=0.0CU(0%) gates=[5h=100%(0.7CU),周=100%(2.2CU)]
quota_chatgpt: regime=断供冷却 topology=7d单池·月订 billing=12/23→01/23 monthly_deliverable=15.6/18.2CU(86%) monthly_consumed=2.5CU(14%) gates=[周=0%(0.0CU)]
quota_gemini: regime=供不应求 topology=5h阀+7d池·月订 billing=12/24→01/24 monthly_deliverable=25.0/29.7CU(84%) monthly_consumed=4.7CU(16%) gates=[5h=47%(0.7CU),周=42%(2.8CU)]
tokens_today: range=12/25 total=269M cu=4.8 codex=0 antigravity=269M dsh=0 kimi=95.8K trae=0
tokens_yesterday: range=12/24 total=108M cu=2.1 codex=0 antigravity=107M dsh=0 kimi=554K trae=0
tokens_rolling7d: range=12/19→12/25 total=3.12B cu=38.3 codex=2.58B antigravity=454M dsh=273K kimi=86.2M trae=0
tokens_rolling30d: range=11/26→12/25 total=16.5B cu=279.2 codex=15.0B antigravity=1.40B dsh=29.7M kimi=86.2M trae=0
tokens_allTime: range=05/20→12/25 total=19.0B cu=324.0 codex=16.9B antigravity=1.40B dsh=496M kimi=86.2M trae=66.1M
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

1. **Multi-Agent Supply Gates & Monthly Billing Cycles**
   - **Zero-secret CLI/RPC delegation**: queries local agent CLIs directly (`kimi web` ephemeral loopback `/api/v1/oauth/usage`, `codex app-server` stdio JSON-RPC `account/rateLimits/read`, and `agy usage` + non-secret `quota_cycles_v1.json` / `token_usage_archive_v2.json`) without ever touching local `auth.json`, `credentials/*.json`, or Keychain secrets.
   - **Heterogeneous supply topology + monthly billing cycle synthesis**: renders each provider's actual native rate-limit gates (`5h` burst flow valve, `7d` weekly reservoir, or hard monthly cap—never fabricating fake windows) paired with a unified **Monthly Billing Cycle Bar** (`月账期 MM/dd→MM/dd`, deliverable remaining `CU` & `%`, settled consumption `%`, and remaining effective work-hours).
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

## Configuration (Config-Only, No UI Settings)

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
- `KIMI_BILLING_ANCHOR_DAY="15"`, `CHATGPT_BILLING_ANCHOR_DAY="0"`, `GEMINI_BILLING_ANCHOR_DAY="0"` — per-subscription monthly billing anchor days (`1..31` fixed day of month, or `0` for automatic local inference)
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

Render an IP-masked Retina preview snapshot:

```sh
.build/release/OhMyAgentPlane --render-preview Resources/Preview.png
```

Uninstall:

```sh
./uninstall.sh
```

## Privacy & Security

`oh-my-agent-plane` runs strictly locally with zero external telemetry. It delegates subscription checks to official local CLIs (`kimi`, `codex`, `agy`), aggregates only numeric token counters from local session ledgers without reading prompt/message text or decrypting SQLCipher databases (`Trae CN`, `DoubaoWork`), stores relative cache keys free of personal home paths, and writes sanitized status snapshots (never tokens, emails, or account IDs) under `~/Library/Logs/oh-my-agent-plane`.

## License

MIT. See [LICENSE](LICENSE).
