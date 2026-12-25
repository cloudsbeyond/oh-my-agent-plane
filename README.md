# oh-my-agent-plane

`oh-my-agent-plane` is a local-first, keyless macOS status bar control plane for coordinating multi-agent subscriptions (**Kimi**, **ChatGPT / Codex**, and **Gemini / Antigravity**) alongside multi-edge egress and regional eligibility monitoring.

## Panel Layout (1/3 + 1/3 + ≤1/3)

1. **Multi-Agent Supply Gates & Monthly Billing Cycles (1/3)**
   - **Zero-secret CLI/RPC delegation**: queries local agent CLIs directly (`kimi web` ephemeral loopback `/api/v1/oauth/usage`, `codex app-server` stdio JSON-RPC `account/rateLimits/read`, and `agy usage` + non-secret `quota_cycles_v1.json` / `token_usage_archive_v2.json`) without ever touching local `auth.json` or `credentials/*.json` secret files.
   - **Heterogeneous supply topology + monthly billing cycle synthesis**: renders each provider's actual native rate-limit gates (`5h` flow valve, `7d` weekly reservoir, or hard monthly cap—never forcing fake windows) paired with a unified **Monthly Billing Cycle Supply-Consumption Bar** (`月账期 MM/dd→MM/dd`, deliverable remaining supply %, settled consumption %, and remaining effective work-hours).
2. **Supply-Demand Forecast & Cross-Subscription Orchestration (1/3)**
   - **Workday & work-hour weighted budget**: weights active work windows (default Mon–Fri `09:30-12:30, 14:00-19:00, 20:30-23:00`) higher than off-hours and weekends.
   - **Supply-demand regimes**: distinguishes `断供冷却` (reservoir exhausted), `突发阀控速` (5h flow valve tight while weekly/monthly pool healthy), `供不应求` (burn exceeds deliverable work-hour supply), `供需均衡`, and `临期富余` (perishable weekly/monthly capacity near reset/renewal).
3. **Compacted Egress & Regional Eligibility Matrix (≤1/3)**
   - **Public Network**: adapter-based public IP geolocation fallback chain (`ipinfo`, `ipapi`, `ipwhois`).
   - **ChatGPT Edge**: Cloudflare edge country, colo, and IP seen by `chatgpt.com/cdn-cgi/trace` + `api.openai.com`.
   - **Gemini Edge**: Google Frontend (`ESF`) perceived egress country & IP + `gemini.google.com` reachability + Antigravity regional eligibility verification.

## Single-Icon Geometric Top Menu Bar

The status bar item displays **a single Retina vector icon with zero text**, encoding system state through geometry and color:
- **Outer 3 Compute-Proportional Sectors**: Top-Left = **Kimi**, Top-Right = **Gemini**, Bottom = **ChatGPT**. Each sector's total angular span encodes its normalized compute strength (`CU`), while the bright colored fill sweep along its track shows remaining deliverable capacity (Emerald = abundant, Sky-Blue = balanced, Amber = valve throttled/caution, Coral-Red empty track = exhausted/blocked).
- **Center Core Shape**: **Circle (`●`)** = all egress compliant & eligible; **Diamond (`◆`)** = split-tunnel mismatch or CLI route restricted; **Triangle (`▲`)** = unexpected egress country or probe error.

## Requirements

- macOS 14 or newer
- Swift 6 toolchain / Xcode Command Line Tools

## Install & Upgrade

From the repository root:

```sh
./install.sh
```

Or specify a custom refresh interval in seconds (minimum `30`, default `300`):

```sh
./install.sh 180
```

`install.sh` builds `OhMyAgentPlane.app` into `~/Applications/OhMyAgentPlane.app`, migrates compatible settings from legacy `openai-egress-monitor.conf` if present, removes legacy `EgressMonitor.app` LaunchAgents, and starts `com.local.oh-my-agent-plane`.

## Configuration (Config-Only, No UI Settings)

Runtime configuration lives at:

```text
~/Library/Application Support/oh-my-agent-plane/oh-my-agent-plane.conf
```

Key pacing and probe settings (see `config/oh-my-agent-plane.conf` and `config/compute-capacity.json` for defaults):

- `EXPECTED_LOCS="JP SG"` — acceptable egress countries for ChatGPT and Gemini edges
- `KIMI_BILLING_ANCHOR_DAY="15"`, `CHATGPT_BILLING_ANCHOR_DAY="0"`, `GEMINI_BILLING_ANCHOR_DAY="0"` — per-subscription monthly billing anchor days (`1..31` fixed day of month, or `0` for automatic local inference)
- `COMPUTE_CAPACITY_FILE` — offline-calibrated Normalized Compute Unit (`1 CU = 10M Weighted Tokens`) profile per subscription tier; re-calibrate anytime via `python3 scripts/calibrate_compute_units.py --also-install`
- `WORKDAYS="1 2 3 4 5"` & `WORK_HOURS="09:30-12:30,14:00-19:00,20:30-23:00"` — active work schedule
- `OFF_HOURS_WEIGHT="0.15"` & `NON_WORKDAY_WEIGHT="0.25"` — relative weight outside active work windows
- `HOUR_WINDOW_WARN_REMAINING`, `WEEK_WINDOW_WARN_REMAINING`, `MONTH_WINDOW_WARN_REMAINING`, `PACE_OVERBURN_RATIO`, `SURPLUS_NEAR_RESET_FRACTION`, `SURPLUS_MIN_REMAINING` — alert and surplus thresholds

## Development & Verification

Run deterministic core checks:

```sh
swift run AgentPlaneCoreCheck
```

Run live keyless dry-run verification against local logged-in agents:

```sh
swift run AgentPlaneCoreCheck --live
```

Build release binary:

```sh
swift build -c release --product OhMyAgentPlane
```

Uninstall:

```sh
./uninstall.sh
```

## Privacy & Security

`oh-my-agent-plane` runs strictly locally with zero telemetry. It reuses local session states managed by `kimi`, `codex`, and `agy`, and writes sanitized status snapshots (never tokens, emails, or account IDs) under `~/Library/Logs/oh-my-agent-plane`.

## License

MIT. See [LICENSE](LICENSE).
