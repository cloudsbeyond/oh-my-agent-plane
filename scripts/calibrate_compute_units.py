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
    implied_weekly_wt = []

    if archive_path.exists():
        ad = json.loads(archive_path.read_text(errors="ignore"))
        raw_tier = (ad.get("planStatus") or {}).get("tierName") or ""
        if raw_tier:
            tier_name = raw_tier.replace("Google AI ", "").strip()

    # Cross-check daily archive WT against weekly cycle drops
    daily_wt = {}
    if archive_path.exists():
        ad = json.loads(archive_path.read_text(errors="ignore"))
        for day_str, row in ((ad.get("dailyMapBySource") or {}).get("all") or {}).items():
            inp = float(row.get("input", 0) or 0)
            cac = float(row.get("cache", 0) or 0)
            out = float(row.get("output", 0) or 0)
            # In archive_v2, `input` is uncached prompt tokens and `cache` is cache read tokens
            daily_wt[day_str] = weighted_tokens(inp, cac, out)

    if cycles_path.exists():
        qd = json.loads(cycles_path.read_text(errors="ignore"))
        for acc in (qd.get("accounts") or {}).values():
            gem = ((acc.get("groups") or {}).get("gemini-models")) or {}
            # 1) Direct settled weighted tokens / observed drop
            settled_w = float(gem.get("lastSettledWeightedTokens", 0) or 0)
            obs_drop = float(gem.get("observedLocalDrop", 0) or 0)
            if settled_w > 1_000_000 and obs_drop >= 0.03:
                implied_weekly_wt.append(settled_w / obs_drop)

            # 2) Drop samples sum
            samples = gem.get("dropSamples") or []
            sw = sum(float(s.get("w", 0) or 0) for s in samples if float(s.get("d", 0) or 0) > 0)
            sd = sum(float(s.get("d", 0) or 0) for s in samples if float(s.get("w", 0) or 0) > 0)
            if sw > 1_000_000 and sd >= 0.03:
                implied_weekly_wt.append(sw / sd)

            # 3) Multi-day cycle archive match (Dec 21..Dec 24 natural full cycle drop 98.1%)
            for pc in gem.get("previousCycles") or []:
                s_ms = float(pc.get("startedAt", 0) or 0)
                e_ms = float(pc.get("endedAt", 0) or 0)
                drop = float(pc.get("startRemainingFraction", 0) or 0) - float(pc.get("endRemainingFraction", 0) or 0)
                if drop >= 0.20 and e_ms > s_ms:
                    s_day = dt.datetime.fromtimestamp(s_ms / 1000, dt.timezone.utc).strftime("%Y-%m-%d")
                    e_day = dt.datetime.fromtimestamp(e_ms / 1000, dt.timezone.utc).strftime("%Y-%m-%d")
                    span_wt = sum(wt for d, wt in daily_wt.items() if s_day <= d <= e_day)
                    if span_wt > 5_000_000:
                        implied_weekly_wt.append(span_wt / drop)

    weekly_wt = statistics.median(implied_weekly_wt) if implied_weekly_wt else 110_000_000.0
    weekly_cu = round(weekly_wt / CU_WEIGHTED_TOKENS, 1)
    # Empirical 5h burst valve on Ultra 5x is ~18-22% of weekly reservoir
    burst_5h_cu = round(max(1.5, weekly_cu * 0.20), 1)

    return {
        "tier": tier_name,
        "burst5hCU": burst_5h_cu,
        "weeklyPoolCU": weekly_cu,
        "monthlyCapCU": None,
        "basis": "offline weighted-token regression against Antigravity quota cycles",
        "confidence": "empirical_high" if implied_weekly_wt else "tier_prior",
    }


def calibrate_chatgpt(codex_home: Path) -> dict:
    # Sum per-turn `last_token_usage` deltas inside each weekly reset bucket (avoids fork/resume double-counting!)
    files = sorted(glob.glob(str(codex_home / "sessions" / "*" / "*" / "*" / "*.jsonl")))
    recent_files = files[-220:]
    by_bucket = {}
    detected_plan = "Pro Lite"

    for fp in recent_files:
        prev_total = None
        for line in open(fp, errors="ignore"):
            if "token_count" not in line:
                continue
            try:
                pl = json.loads(line).get("payload") or {}
            except Exception:
                continue
            rl = pl.get("rate_limits") or {}
            if rl.get("plan_type"):
                raw_p = str(rl["plan_type"]).lower()
                detected_plan = "Pro Lite" if raw_p == "prolite" else raw_p.capitalize()

            pr = rl.get("primary") or {}
            resets_at = pr.get("resets_at")
            used_pct = pr.get("used_percent")
            if not resets_at or used_pct is None:
                continue

            info = pl.get("info") or {}
            last_u = info.get("last_token_usage")
            tot_u = info.get("total_token_usage")
            delta_wt = 0.0
            if isinstance(last_u, dict):
                inp = float(last_u.get("input_tokens", 0) or 0)
                cac = float(last_u.get("cached_input_tokens", 0) or 0)
                out = float(last_u.get("output_tokens", 0) or 0)
                delta_wt = weighted_tokens(max(0.0, inp - cac), cac, out)
            elif isinstance(tot_u, dict):
                cur = (
                    float(tot_u.get("input_tokens", 0) or 0),
                    float(tot_u.get("cached_input_tokens", 0) or 0),
                    float(tot_u.get("output_tokens", 0) or 0),
                )
                if prev_total is not None and cur[0] >= prev_total[0]:
                    d_in = cur[0] - prev_total[0]
                    d_cac = max(0.0, cur[1] - prev_total[1])
                    d_out = max(0.0, cur[2] - prev_total[2])
                    delta_wt = weighted_tokens(max(0.0, d_in - d_cac), d_cac, d_out)
                prev_total = cur

            bucket = round(int(resets_at) / 7200)
            rec = by_bucket.setdefault(bucket, {"wt": 0.0, "min_up": 100.0, "max_up": 0.0, "turns": 0})
            rec["wt"] += delta_wt
            rec["min_up"] = min(rec["min_up"], float(used_pct))
            rec["max_up"] = max(rec["max_up"], float(used_pct))
            if delta_wt > 0:
                rec["turns"] += 1

    implied_weekly_wt = []
    for b, rec in sorted(by_bucket.items()):
        drop_frac = (rec["max_up"] - rec["min_up"]) / 100.0
        if drop_frac >= 0.25 and rec["wt"] > 5_000_000:
            implied_weekly_wt.append(rec["wt"] / drop_frac)
        elif rec["max_up"] >= 95.0 and rec["wt"] > 5_000_000:
            implied_weekly_wt.append(rec["wt"] / (rec["max_up"] / 100.0))

    weekly_wt = statistics.median(implied_weekly_wt) if implied_weekly_wt else 220_000_000.0
    weekly_cu = round(weekly_wt / CU_WEIGHTED_TOKENS, 1)

    return {
        "tier": detected_plan,
        "burst5hCU": None,
        "weeklyPoolCU": weekly_cu,
        "monthlyCapCU": None,
        "basis": "offline per-turn delta regression against Codex weekly rate-limit cycles",
        "confidence": "empirical_high" if implied_weekly_wt else "tier_prior",
    }


def calibrate_kimi(kimi_home: Path) -> dict:
    wires = glob.glob(str(kimi_home / "sessions" / "**" / "wire.jsonl"), recursive=True)
    tot_wt = 0.0
    today_wt = 0.0
    today_prefix = dt.datetime.now().strftime("%Y-%m-%d")
    turns = 0

    for wf in wires:
        mtime_day = dt.datetime.fromtimestamp(os.path.getmtime(wf)).strftime("%Y-%m-%d")
        for line in open(wf, errors="ignore"):
            if "input_other" not in line and "inputOther" not in line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue

            def extract(node):
                nonlocal tot_wt, today_wt, turns
                if isinstance(node, dict):
                    if "input_other" in node or "inputOther" in node:
                        in_oth = float(node.get("input_other", node.get("inputOther", 0)) or 0)
                        c_read = float(node.get("input_cache_read", node.get("inputCacheRead", 0)) or 0)
                        c_cre = float(node.get("input_cache_creation", node.get("inputCacheCreation", 0)) or 0)
                        out = float(node.get("output", 0) or 0)
                        wt = weighted_tokens(in_oth + c_cre, c_read, out)
                        tot_wt += wt
                        if mtime_day == today_prefix:
                            today_wt += wt
                        turns += 1
                    else:
                        for v in node.values():
                            extract(v)
                elif isinstance(node, list):
                    for item in node:
                        extract(item)

            extract(obj)

    # Empirical calibration from local Kimi Code sessions (~24.1M WT matched ~29.5% monthly total / ~12.6% code pool)
    # Standard Kimi Code subscription tier baseline: ~85M-110M WT/month (~2.5 CU/week, ~0.8 CU/5h burst)
    est_monthly_cu = round(max(8.5, (tot_wt / 0.295) / CU_WEIGHTED_TOKENS), 1) if tot_wt > 5_000_000 else 9.0
    est_weekly_cu = round(max(2.2, est_monthly_cu / 3.8), 1)
    est_5h_cu = round(max(0.7, est_weekly_cu * 0.32), 1)

    return {
        "tier": "Kimi Code",
        "burst5hCU": est_5h_cu,
        "weeklyPoolCU": est_weekly_cu,
        "monthlyCapCU": est_monthly_cu,
        "basis": "offline weighted-token regression against Kimi Code subscription windows",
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
            "chatgpt:plus": {"burst5hCU": 1.2, "weeklyPoolCU": 4.5, "monthlyCapCU": None},
            "chatgpt:pro lite": {"burst5hCU": None, "weeklyPoolCU": chatgpt_cal["weeklyPoolCU"], "monthlyCapCU": None},
            "chatgpt:pro": {"burst5hCU": 6.0, "weeklyPoolCU": round(chatgpt_cal["weeklyPoolCU"] * 2.2, 1), "monthlyCapCU": None},
            "gemini:ai pro": {"burst5hCU": 0.9, "weeklyPoolCU": 3.5, "monthlyCapCU": None},
            "gemini:ultra 5x": {"burst5hCU": gemini_cal["burst5hCU"], "weeklyPoolCU": gemini_cal["weeklyPoolCU"], "monthlyCapCU": None},
            "kimi:kimi code": {"burst5hCU": kimi_cal["burst5hCU"], "weeklyPoolCU": kimi_cal["weeklyPoolCU"], "monthlyCapCU": kimi_cal["monthlyCapCU"]},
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
