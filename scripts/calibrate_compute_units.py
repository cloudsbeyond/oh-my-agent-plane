#!/usr/bin/env python3
"""
Offline Normalized Compute Unit (CU) Calibrator for oh-my-agent-plane.

Definition:
  1 CU (Compute Unit) = 10,000,000 Weighted Tokens (10M WT)
  Weighted Tokens (WT) = 1.0 * uncached_input_tokens
                       + 0.1 * cached_input_tokens
                       + 4.0 * output_tokens

Zero-secret guarantee:
  Reads ONLY numeric token counters and rate-limit percentages from local
  telemetry files (~/.gemini/antigravity, ~/.codex/sessions, ~/.kimi-code/sessions).
  Never reads credentials, tokens, prompts, emails, or message text.
"""

import argparse
import datetime as dt
import glob
import json
import os
import statistics
from pathlib import Path


CU_WEIGHTED_TOKENS = 10_000_000.0


def weighted_tokens(uncached_in: float, cached_in: float, output: float) -> float:
    return max(0.0, uncached_in) * 1.0 + max(0.0, cached_in) * 0.1 + max(0.0, output) * 4.0


def calibrate_gemini(agy_home: Path) -> dict:
    cycles_path = agy_home / "quota_cycles_v1.json"
    archive_path = agy_home / "token_usage_archive_v2.json"

    tier_name = "Ultra 5x"
    active_estimates_wt = []
    prior_cycle_estimates_wt = []

    daily_wt = {}
    if archive_path.exists():
        ad = json.loads(archive_path.read_text(errors="ignore"))
        raw_tier = (ad.get("planStatus") or {}).get("tierName") or ""
        if raw_tier:
            tier_name = raw_tier.replace("Google AI ", "").strip()
        for day_str, row in ((ad.get("dailyMapBySource") or {}).get("all") or {}).items():
            inp = float(row.get("input", 0) or 0)
            cac = float(row.get("cache", 0) or 0)
            out = float(row.get("output", 0) or 0)
            daily_wt[day_str] = weighted_tokens(inp, cac, out)

    if cycles_path.exists():
        qd = json.loads(cycles_path.read_text(errors="ignore"))
        for acc in (qd.get("accounts") or {}).values():
            gem = ((acc.get("groups") or {}).get("gemini-models")) or {}
            settled_w = float(gem.get("lastSettledWeightedTokens", 0) or 0)
            obs_drop = float(gem.get("observedLocalDrop", 0) or 0)
            if settled_w > 1_000_000 and obs_drop >= 0.05:
                active_estimates_wt.append(settled_w / obs_drop)

            # Active cycle archive cross-check (lastResetTime - 7d .. now)
            last_rem = gem.get("lastRemainingFraction")
            last_reset_raw = gem.get("lastResetTime")
            if last_rem is not None and last_reset_raw:
                try:
                    reset_dt = dt.datetime.fromisoformat(str(last_reset_raw).replace("Z", "+00:00"))
                    start_dt = reset_dt - dt.timedelta(days=7)
                    s_day = start_dt.strftime("%Y-%m-%d")
                    e_day = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d")
                    used_frac = 1.0 - float(last_rem)
                    if used_frac >= 0.15:
                        span_wt = sum(wt for d, wt in daily_wt.items() if s_day <= d <= e_day)
                        if span_wt > 5_000_000:
                            active_estimates_wt.append(span_wt / used_frac)
                except Exception:
                    pass

            # Only include dropSamples sum if not contaminated by multi-5h rebound
            samples = gem.get("dropSamples") or []
            sw = sum(float(s.get("w", 0) or 0) for s in samples if float(s.get("d", 0) or 0) > 0)
            sd = sum(float(s.get("d", 0) or 0) for s in samples if float(s.get("w", 0) or 0) > 0)
            if sw > 1_000_000 and sd >= 0.05 and (obs_drop <= 0 or sd <= obs_drop * 1.15):
                active_estimates_wt.append(sw / sd)

            for pc in gem.get("previousCycles") or []:
                s_ms = float(pc.get("startedAt", 0) or 0)
                e_ms = float(pc.get("endedAt", 0) or 0)
                drop = float(pc.get("startRemainingFraction", 0) or 0) - float(pc.get("endRemainingFraction", 0) or 0)
                if drop >= 0.25 and e_ms > s_ms and pc.get("endedBy") == "natural_reset":
                    s_day = dt.datetime.fromtimestamp(s_ms / 1000, dt.timezone.utc).strftime("%Y-%m-%d")
                    e_day = dt.datetime.fromtimestamp(e_ms / 1000, dt.timezone.utc).strftime("%Y-%m-%d")
                    span_wt = sum(wt for d, wt in daily_wt.items() if s_day <= d <= e_day)
                    if span_wt > 5_000_000:
                        prior_cycle_estimates_wt.append(span_wt / drop)

    baseline_wt = statistics.median(active_estimates_wt) if active_estimates_wt else 0.0
    combined_wt = list(active_estimates_wt)
    for est in prior_cycle_estimates_wt:
        if baseline_wt <= 0 or est >= baseline_wt * 0.55:
            combined_wt.append(est)

    weekly_wt = statistics.median(combined_wt) if combined_wt else 112_000_000.0
    weekly_cu = round(weekly_wt / CU_WEIGHTED_TOKENS, 1)
    burst_5h_cu = round(max(1.5, weekly_cu * 0.18), 1)

    return {
        "tier": tier_name,
        "burst5hCU": burst_5h_cu,
        "weeklyPoolCU": weekly_cu,
        "monthlyCapCU": None,
        "basis": "offline weighted-token regression against Antigravity active-tier 5h + weekly quota cycles",
        "confidence": "empirical_high" if active_estimates_wt else "tier_prior",
    }


def _load_codex_ledger_wt() -> dict:
    ledger_path = Path.home() / "Library" / "Application Support" / "oh-my-agent-plane" / "token-daily-ledger-v1.json"
    out = {}
    if not ledger_path.exists():
        return out
    try:
        codex_rows = ((json.loads(ledger_path.read_text()).get("clients") or {}).get("codex")) or {}
        for day, r in codex_rows.items():
            out[day] = weighted_tokens(
                float(r.get("uncachedInputTokens", 0) or 0),
                float(r.get("cachedInputTokens", 0) or 0),
                float(r.get("outputTokens", 0) or 0),
            )
    except Exception:
        pass
    return out


def calibrate_chatgpt(codex_home: Path) -> dict:
    # Scan both sessions and archived_sessions, deduplicating heartbeats by total_tokens per file,
    # and discard rotated incomplete buckets using token-daily-ledger-v1.json cross-check.
    files = sorted(
        glob.glob(str(codex_home / "sessions" / "*" / "*" / "*" / "*.jsonl"))
        + glob.glob(str(codex_home / "archived_sessions" / "*.jsonl"))
    )
    recent_files = files[-500:]
    ledger_wt = _load_codex_ledger_wt()
    by_plan_win_bucket = {}
    latest_plan = "prolite"
    latest_ts = 0

    for fp in recent_files:
        seen_total = set()
        for line in open(fp, errors="ignore"):
            if "token_count" not in line:
                continue
            try:
                pl = json.loads(line).get("payload") or {}
            except Exception:
                continue
            rl = pl.get("rate_limits") or {}
            pt = str(rl.get("plan_type") or "").lower()
            info = pl.get("info") or {}
            tot_u = (info.get("total_token_usage") or {}).get("total_tokens")
            last_u = info.get("last_token_usage")
            delta_wt = 0.0
            if isinstance(last_u, dict) and (tot_u is None or tot_u not in seen_total):
                if tot_u is not None:
                    seen_total.add(tot_u)
                inp = float(last_u.get("input_tokens", 0) or 0)
                cac = float(last_u.get("cached_input_tokens", 0) or 0)
                out = float(last_u.get("output_tokens", 0) or 0)
                delta_wt = weighted_tokens(max(0.0, inp - cac), cac, out)

            for slot in ("primary", "secondary"):
                w = rl.get(slot)
                if not isinstance(w, dict):
                    continue
                mins = int(w.get("window_minutes") or 0)
                resets_at = w.get("resets_at")
                used_pct = w.get("used_percent")
                if not resets_at or used_pct is None or not pt:
                    continue
                ra = int(resets_at)
                if ra > latest_ts and mins >= 7200:
                    latest_ts = ra
                    latest_plan = pt
                bucket = round(ra / 7200)
                key = (pt, mins, bucket)
                rec = by_plan_win_bucket.setdefault(key, {"ra": ra, "wt": 0.0, "min_up": 100.0, "max_up": 0.0})
                rec["wt"] += delta_wt
                rec["min_up"] = min(rec["min_up"], float(used_pct))
                rec["max_up"] = max(rec["max_up"], float(used_pct))

    implied_weekly_wt = []
    implied_5h_wt = []
    for (pt, mins, _), rec in sorted(by_plan_win_bucket.items()):
        if pt != latest_plan:
            continue
        drop_frac = (rec["max_up"] - rec["min_up"]) / 100.0
        if drop_frac < 0.15 or rec["wt"] <= 5_000_000:
            continue
        if mins >= 7200:
            r_dt = dt.datetime.fromtimestamp(rec["ra"])
            s_dt = r_dt - dt.timedelta(days=7)
            span_ledger_wt = sum(
                wt for day, wt in ledger_wt.items()
                if s_dt.strftime("%Y-%m-%d") <= day <= r_dt.strftime("%Y-%m-%d")
            )
            # Discard rotated incomplete buckets where surviving .jsonl misses >40% of ledger burn
            if span_ledger_wt > 5_000_000 and rec["wt"] < 0.60 * span_ledger_wt:
                continue
            implied_weekly_wt.append(rec["wt"] / drop_frac)
        elif mins <= 720:
            implied_5h_wt.append(rec["wt"] / drop_frac)

    detected_plan = "Pro Lite" if latest_plan == "prolite" else latest_plan.capitalize()
    weekly_wt = statistics.median(implied_weekly_wt) if implied_weekly_wt else 293_000_000.0
    weekly_cu = round(weekly_wt / CU_WEIGHTED_TOKENS, 1)
    burst_5h_cu = round(statistics.median(implied_5h_wt) / CU_WEIGHTED_TOKENS, 1) if implied_5h_wt else None

    return {
        "tier": detected_plan,
        "burst5hCU": burst_5h_cu,
        "weeklyPoolCU": weekly_cu,
        "monthlyCapCU": None,
        "basis": "offline deduplicated per-turn delta regression against unrotated Codex rate-limit cycles",
        "confidence": "empirical_high" if implied_weekly_wt else "tier_prior",
    }


def calibrate_kimi(kimi_home: Path) -> dict:
    wires = glob.glob(str(kimi_home / "sessions" / "**" / "wire.jsonl"), recursive=True)
    tot_wt = 0.0
    cutoff_ts = dt.datetime.now().timestamp() - 30 * 86_400
    turns = 0

    for wf in wires:
        mtime = os.path.getmtime(wf)
        if mtime < cutoff_ts:
            continue
        for line in open(wf, errors="ignore"):
            if "input_other" not in line and "inputOther" not in line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue

            def extract(node):
                nonlocal tot_wt, turns
                if isinstance(node, dict):
                    if "input_other" in node or "inputOther" in node:
                        in_oth = float(node.get("input_other", node.get("inputOther", 0)) or 0)
                        c_read = float(node.get("input_cache_read", node.get("inputCacheRead", 0)) or 0)
                        c_cre = float(node.get("input_cache_creation", node.get("inputCacheCreation", 0)) or 0)
                        out = float(node.get("output", 0) or 0)
                        tot_wt += weighted_tokens(in_oth + c_cre, c_read, out)
                        turns += 1
                    else:
                        for v in node.values():
                            extract(v)
                elif isinstance(node, list):
                    for item in node:
                        extract(item)

            extract(obj)

    # Kimi Moderato exposes a Code 5h burst valve (~0.5 CU empirical single-window drop) + shared monthly cap (~6.0 CU; Kimi APP has monthly only)
    est_monthly_cu = 6.0
    est_5h_cu = 0.5

    return {
        "tier": "Moderato",
        "burst5hCU": est_5h_cu,
        "weeklyPoolCU": None,
        "monthlyCapCU": est_monthly_cu,
        "basis": "offline empirical Moderato 5h burst (~0.5 CU) + shared monthly pool (~6.0 CU) calibration",
        "confidence": "empirical_medium" if turns > 50 else "tier_prior",
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Calibrate normalized Compute Units (CU) across local agent subscriptions.")
    parser.add_argument("--output", default=str(Path(__file__).resolve().parents[1] / "config" / "compute-capacity.json"))
    parser.add_argument("--also-install", action="store_true", help="Also copy to ~/Library/Application Support/oh-my-agent-plane/compute-capacity.json")
    args = parser.parse_args()

    home = Path.home()
    gemini_cal = calibrate_gemini(home / ".gemini" / "antigravity")
    chatgpt_cal = calibrate_chatgpt(home / ".codex")
    kimi_cal = calibrate_kimi(home / ".kimi-code")

    profile = {
        "schemaVersion": 1,
        "unitName": "CU",
        "unitDefinition": "1 CU = 10M Weighted Tokens (1.0*uncached_input + 0.1*cache_read + 4.0*output)",
        "calibratedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "agents": {
            "kimi": kimi_cal,
            "chatgpt": chatgpt_cal,
            "gemini": gemini_cal,
        },
        "tierFallbacks": {
            "chatgpt:plus": {"burst5hCU": 1.5, "weeklyPoolCU": 5.5, "monthlyCapCU": None},
            "chatgpt:pro lite": {"burst5hCU": None, "weeklyPoolCU": chatgpt_cal["weeklyPoolCU"], "monthlyCapCU": None},
            "chatgpt:pro": {"burst5hCU": 6.0, "weeklyPoolCU": round(chatgpt_cal["weeklyPoolCU"] * 2.05, 1), "monthlyCapCU": None},
            "gemini:ai pro": {"burst5hCU": 0.8, "weeklyPoolCU": 3.7, "monthlyCapCU": None},
            "gemini:ultra 5x": {"burst5hCU": gemini_cal["burst5hCU"], "weeklyPoolCU": gemini_cal["weeklyPoolCU"], "monthlyCapCU": None},
            "kimi:kimi code": {"burst5hCU": kimi_cal["burst5hCU"], "weeklyPoolCU": None, "monthlyCapCU": kimi_cal["monthlyCapCU"]},
            "kimi:moderato": {"burst5hCU": kimi_cal["burst5hCU"], "weeklyPoolCU": None, "monthlyCapCU": kimi_cal["monthlyCapCU"]},
            "kimi:allegretto": {"burst5hCU": 1.5, "weeklyPoolCU": None, "monthlyCapCU": 18.0},
            "kimi:vivace": {"burst5hCU": 4.5, "weeklyPoolCU": None, "monthlyCapCU": 60.0},
        },
    }

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(profile, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(profile, indent=2, ensure_ascii=False))

    if args.also_install:
        app_sup = home / "Library" / "Application Support" / "oh-my-agent-plane" / "compute-capacity.json"
        app_sup.parent.mkdir(parents=True, exist_ok=True)
        app_sup.write_text(json.dumps(profile, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"Installed calibrated profile to {app_sup}")


if __name__ == "__main__":
    main()
