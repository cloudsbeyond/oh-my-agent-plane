import AgentPlaneCore
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// 1. Egress Probes: Public IP, ChatGPT Trace, Gemini Google ESF sw.js_data
let ipinfoJSON = """
{
  "ip": "203.0.113.10",
  "city": "Tokyo",
  "region": "Tokyo",
  "country": "JP",
  "loc": "35.6764,139.6500",
  "org": "AS64500 Example Network",
  "timezone": "Asia/Tokyo"
}
""".data(using: .utf8)!
let info = try IPInfo.decode(ipinfoJSON)
expect(info.ip == "203.0.113.10", "ipinfo ip parses")
expect(info.country == "JP", "ipinfo country parses")

let trace = ChatGPTTrace.parse("""
fl=965f65
h=chatgpt.com
ip=203.0.113.11
colo=SIN
loc=SG
http=http/2
tls=TLSv1.3
""")
expect(trace.country == "SG", "chatgpt trace country parses")
expect(trace.colo == "SIN", "chatgpt trace colo parses")

let googleSwBody = """
)]}'

[["yt.sw.adr",null,[[["ja","JP",null,"198.51.100.88",null,null,null,null,null,null,null,"Apple",""]]]]]
"""
let gemEdgeParsed = GeminiEdgeTrace.parseGoogleSwJsData(googleSwBody)
expect(gemEdgeParsed.country == "JP", "Gemini Google ESF country parses")
expect(gemEdgeParsed.ip == "198.51.100.88", "Gemini Google ESF IP parses")

// 2. Kimi CLI Local Server Usage Parser (`kimi web` -> `/api/v1/oauth/usage`: 5h + Monthly limit, no weekly)
let fixedNow = QuotaDateParser.parseISO8601("2026-12-25T03:00:00Z")! // Fri Dec 25 11:00 CST
let cst = TimeZone(secondsFromGMT: 8 * 3600)!
let kimiPayload = """
{
  "code": 0,
  "msg": "success",
  "data": {
    "kind": "ok",
    "summary": {
      "window": { "duration": 1, "unit": "week" },
      "used": 0,
      "limit": 100,
      "reset_at": "2026-12-30T10:07:03.460297Z"
    },
    "limits": [
      {
        "window": { "duration": 5, "unit": "hour" },
        "used": 3,
        "limit": 100,
        "reset_at": "2026-12-25T05:07:03.460297Z"
      }
    ],
    "extra_usage": null
  }
}
""".data(using: .utf8)!
// Verify non-PII tier extraction from Kimi userinfo endpoint (discards all PII fields)
let kimiUserInfoJSON = """
{
  "code": 0,
  "data": {
    "userInfo": {
      "email": "redacted@example.com",
      "userId": "hidden-id",
      "userLevel": 20,
      "userLevelName": "Moderato",
      "status": "USER_STATUS_NORMAL"
    }
  }
}
""".data(using: .utf8)!
expect(KimiQuotaParser.parseLocalServerUserLevelName(kimiUserInfoJSON) == "Moderato", "Extracts only non-PII userLevelName from Kimi userinfo")

let kimiSnap = try KimiQuotaParser.parseLocalServerUsageJSON(kimiPayload, detectedTierName: "Moderato", now: fixedNow)
expect(kimiSnap.planLabel == "Moderato", "Kimi planLabel uses detected Moderato tier")
expect(SupplyTopology.detect(from: kimiSnap.windows) == .burstValveAndMonthlyCap, "Kimi detected as 5h valve + monthly limit (no weekly)")
expect(!kimiSnap.windows.contains { $0.kind == .weekly }, "Kimi default policy omits fake weekly window")
expect(kimiSnap.windows.contains { $0.kind == .monthly }, "Kimi maps summary to monthly window")
expect(kimiSnap.windows.first(where: { $0.kind == .monthly })?.resetAt == nil, "Kimi ignores bogus 1-week stub reset_at on monthly window")

// Verify configurable PlanQuotaPolicyConfig for alternative subscription tiers (e.g. 5h+weekly, weekly, 5h+weekly+monthly)
let altKimiPolicy = QuotaWindowPolicy.parse("5h,weekly")
let altKimiSnap = try KimiQuotaParser.parseLocalServerUsageJSON(kimiPayload, windowPolicy: altKimiPolicy, prefersMonthlySummary: false, now: fixedNow)
expect(SupplyTopology.detect(from: altKimiSnap.windows) == .burstValveAndWeeklyReservoir, "Custom KIMI_QUOTA_WINDOWS=5h,weekly switches Kimi to 5h+weekly")
let threeGatePolicy = QuotaWindowPolicy.parse("5h,weekly,monthly")
expect(threeGatePolicy.allowedKinds == [.hourly, .weekly, .monthly], "QuotaWindowPolicy parses 3-gate configuration")

// 3. ChatGPT Codex CLI RPC (`account/rateLimits/read` — weekly-only Pro Lite topology, no monthly limit)
let chatRPCPayload = """
{
  "id": 2,
  "result": {
    "rateLimits": {
      "limitId": "codex",
      "planType": "prolite",
      "rateLimitReachedType": "rate_limit_reached",
      "primary": {
        "usedPercent": 100,
        "windowDurationMins": 10080,
        "resetsAt": 1798384061
      },
      "secondary": null
    }
  }
}
""".data(using: .utf8)!
let chatSnap = try ChatGPTQuotaParser.parseAppServerRateLimitsJSON(chatRPCPayload, now: fixedNow)
expect(SupplyTopology.detect(from: chatSnap.windows) == .weeklyReservoir, "ChatGPT Pro Lite detected as 7d-only reservoir (no monthly)")

// Verify early-cycle fresh week (16% used, 84% remaining, 6d+ remaining) does NOT false-trigger deficit
let chatFreshPayload = """
{
  "id": 2,
  "result": {
    "rateLimits": {
      "limitId": "codex",
      "planType": "prolite",
      "primary": {
        "usedPercent": 16,
        "windowDurationMins": 10080,
        "resetsAt": 1798750000
      },
      "secondary": null
    }
  }
}
""".data(using: .utf8)!
let chatFreshSnap = try ChatGPTQuotaParser.parseAppServerRateLimitsJSON(chatFreshPayload, now: fixedNow)

// 4. Gemini CLI TSV (`agy usage` — 5h + 7d weekly limit, no monthly limit)
let agyTSV = """
Gemini Models\tWeekly Limit Remaining\t92%\t2026-12-31T08:45:44Z
Gemini Models\tFive Hour Limit Remaining\t18%\t2026-12-25T05:00:00Z
"""
let agyParsed = GeminiQuotaParser.parseAgyUsageOutput(agyTSV)
let localCyclesJSON = """
{
  "accounts": {
    "user@example.com": {
      "groups": {
        "gemini-models": {
          "lastRemainingFraction": 0.92,
          "lastResetTime": "2026-12-31T08:45:44Z",
          "previousCycles": [],
          "dropSamples": [
            { "d": 0.04, "ts": 1798160000000 },
            { "d": 0.05, "ts": 1798163600000 }
          ]
        }
      }
    }
  }
}
""".data(using: .utf8)!
let archiveJSON = """
{
  "firstUseDate": "2026-11-26",
  "planStatus": { "tierName": "Google AI Ultra 5x" },
  "dailyMapBySource": { "all": { "2026-12-24": {}, "2026-12-25": {} } }
}
""".data(using: .utf8)!
let gemSnap = GeminiQuotaParser.combine(
    cliResult: agyParsed,
    localCyclesData: localCyclesJSON,
    archiveData: archiveJSON,
    now: fixedNow
)
expect(SupplyTopology.detect(from: gemSnap.windows) == .burstValveAndWeeklyReservoir, "Gemini Ultra 5x detected as 5h valve + 7d weekly limit")

// 5. Native-Horizon Supply Synthesis, Normalized Compute (CU) & Heterogeneous Regime Classification
let schedule = WorkScheduleConfig(
    workdays: [1, 2, 3, 4, 5],
    workSegments: WorkTimeSegment.parseList("09:30-12:30,14:00-19:00,20:30-23:00"),
    offHoursWeight: 0.15,
    nonWorkdayWeight: 0.25,
    timeZone: cst
)
let policy = ForecastPolicyConfig()
let billingCfg = BillingCycleConfig(kimiAnchorDay: 15, chatGPTAnchorDay: 23, geminiAnchorDay: 24)
let computeProfile = ComputeCapacityProfile.defaultCalibrated
let plan = ForecastEngine.evaluate(
    snapshots: [kimiSnap, chatSnap, gemSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: billingCfg,
    computeProfile: computeProfile,
    now: fixedNow
)

let kimiForecast = plan.agentForecasts.first { $0.snapshot.agent == .kimi }!
let chatForecast = plan.agentForecasts.first { $0.snapshot.agent == .chatgpt }!
let gemForecast = plan.agentForecasts.first { $0.snapshot.agent == .gemini }!

expect(kimiForecast.supply.monthlyCapacityCU == 6.0 && kimiForecast.supply.weeklyCapacityCU == nil, "Kimi Moderato has 6.0 CU shared monthly cap and nil weekly pool")
expect(kimiForecast.supply.subscriptionProgress.billingCycle.periodLabel(timeZone: cst) == "12/15→01/15", "Kimi monthly subscription bar uses configured anchor instead of bogus 12/30 stub")
expect(gemForecast.supply.weeklyCapacityCU == 11.1 && gemForecast.supply.monthlyCapacityCU == nil, "Gemini Ultra 5x has 11.1 CU weekly pool and nil monthly limit")
expect(gemForecast.supply.subscriptionProgress.billingCycle.periodLabel(timeZone: cst) == "12/24→01/24", "Gemini monthly subscription bar resolves 12/24->01/24 from configured anchor")
expect(chatForecast.supply.weeklyCapacityCU == 29.5 && chatForecast.supply.monthlyCapacityCU == nil, "ChatGPT Pro Lite has 29.5 CU weekly pool and nil monthly limit")
expect(chatForecast.supply.subscriptionProgress.billingCycle.periodLabel(timeZone: cst) == "12/23→01/23", "ChatGPT monthly subscription bar resolves 12/23->01/23 from configured anchor")
expect(kimiForecast.regime == .balanced, "Unused Kimi with 21d remaining in 12/15->01/15 cycle is balanced (not bogus 12/30 surplus)")
expect(chatForecast.regime == .blackout, "ChatGPT at 0% weekly is in blackout regime")
expect(gemForecast.regime == .valveThrottled, "Gemini with 18% 5h burst and 92% weekly reservoir is classified as valveThrottled")
expect(plan.portfolioSevenDayDeliverableCU > 15.0, "Portfolio 7-day deliverable CU aggregates Kimi + ChatGPT + Gemini")
expect(plan.sevenDayTimeline.count == 7, "Generates 7-day compute supply/demand timeline")
expect(plan.sevenDayTimeline[0].chatGPTCU == 0.0, "Blacked-out ChatGPT contributes 0 CU on day 0 before reset")
let postResetDay = plan.sevenDayTimeline.last!
expect(postResetDay.chatGPTCU > 0.4, "ChatGPT supply comes back online after weekly reset in 7-day timeline")
expect(plan.sevenDayTimeline.contains { $0.events.contains { $0.agent == .chatgpt } }, "7-day timeline marks ChatGPT weekly refill event")
expect(plan.burstShares.count == 3, "Generates instant burst share breakdown across 3 agents")

// Kimi Moderato calibration anchor (12/14->01/14 18:07, shared monthly 61.04% used -> ~39% / 2.34 CU left, Code 5h valve full keeps Kimi APP available)
let kimiNow = QuotaDateParser.parseISO8601("2026-12-28T07:20:00Z")! // 2026-12-28 15:20 CST
let kimiExhausted5hPayload = """
{
  "code": 0,
  "data": {
    "kind": "ok",
    "summary": { "window": { "duration": 1, "unit": "week" }, "used": 0, "limit": 100, "reset_at": "2026-12-30T10:07:03Z" },
    "limits": [{ "window": { "duration": 5, "unit": "hour" }, "used": 100, "limit": 100, "reset_at": "2026-12-28T08:07:03Z" }]
  }
}
""".data(using: .utf8)!
let kimiExhausted5hSnap = try KimiQuotaParser.parseLocalServerUsageJSON(kimiExhausted5hPayload, detectedTierName: "Moderato", now: kimiNow)
let kimiCalibratedBilling = BillingCycleConfig(
    kimiAnchorDay: 14,
    chatGPTAnchorDay: 23,
    geminiAnchorDay: 24,
    kimiAnchorMinute: 18 * 60 + 7,
    kimiMonthlyCalibration: MonthlyQuotaCalibrationAnchor(
        usedPercent: 61.04,
        recordedAt: QuotaDateParser.parseISO8601("2026-12-28T15:15:00+08:00")!,
        baselineCLICU: 1.71
    )
)
let kimiCalibratedTokens = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .kimiCode: [
            "2026-12-26": TokenBucket(uncachedInputTokens: 17_100_000, cachedInputTokens: 0, outputTokens: 0), // 1.71 CU baseline
            "2026-12-28": TokenBucket(uncachedInputTokens: 3_000_000, cachedInputTokens: 0, outputTokens: 0),  // +0.30 CU delta
        ],
    ],
    workdays: [1, 2, 3, 4, 5],
    now: kimiNow,
    timeZone: cst
)
let kimiCalibratedPlan = ForecastEngine.evaluate(
    snapshots: [kimiExhausted5hSnap, chatFreshSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: kimiCalibratedBilling,
    computeProfile: computeProfile,
    tokenUsage: kimiCalibratedTokens,
    now: kimiNow
)
let kcForecast = kimiCalibratedPlan.agentForecasts.first { $0.snapshot.agent == .kimi }!
expect(kcForecast.supply.subscriptionProgress.billingCycle.periodLabel(timeZone: cst) == "12/14→01/14", "Kimi Moderato billing cycle resolves 12/14->01/14 18:07")
expect(kcForecast.windowForecasts.first(where: { $0.window.kind == .hourly })?.roleLabel == "Code 5h阀", "Kimi 5h window labeled Code 5h阀")
expect(kcForecast.windowForecasts.first(where: { $0.window.kind == .monthly })?.roleLabel == "共享月限", "Kimi monthly window labeled 共享月限")
expect(abs((kcForecast.supply.monthlyRemainingCU ?? 0) - 2.04) < 0.08, "Shared monthly calibration applies +0.30 CU delta burn (61.04% + 5% -> ~2.04 CU left)")
expect(kcForecast.windowForecasts.first(where: { $0.window.kind == .hourly })?.summaryNote.contains("Kimi APP无5h限额") == true, "Code 5h valve exhaustion note preserves Kimi APP availability")
expect(kimiCalibratedPlan.headlineRecommendation.contains("APP共享月余"), "Dispatch headline mentions Kimi APP shared monthly availability")

// Calibration anchor automatically expires after billing cycle rolls past 2027-01-14 18:07
let afterRolloverNow = QuotaDateParser.parseISO8601("2027-01-15T02:00:00Z")!
let afterRolloverPlan = ForecastEngine.evaluate(
    snapshots: [kimiExhausted5hSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: kimiCalibratedBilling,
    computeProfile: computeProfile,
    tokenUsage: .empty,
    now: afterRolloverNow
)
expect(abs((afterRolloverPlan.agentForecasts.first?.supply.monthlyRemainingCU ?? 0) - 6.0) < 0.05, "Kimi monthly calibration anchor auto-expires after 2027-01-14 18:07 rollover")

// Same-horizon 5h sprint normalization + empirical 14d demand line + in-cycle capacity self-healing
let synthTokenReport = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .codex: [
            "2026-12-23": TokenBucket(uncachedInputTokens: 30_000_000, cachedInputTokens: 100_000_000, outputTokens: 2_500_000), // 5.0 CU
            "2026-12-24": TokenBucket(uncachedInputTokens: 40_000_000, cachedInputTokens: 100_000_000, outputTokens: 2_500_000), // 6.0 CU
        ],
        .antigravity: [
            "2026-12-24": TokenBucket(uncachedInputTokens: 10_000_000, cachedInputTokens: 50_000_000, outputTokens: 1_000_000), // 1.9 CU
            "2026-12-25": TokenBucket(uncachedInputTokens: 10_000_000, cachedInputTokens: 50_000_000, outputTokens: 500_000),   // 1.7 CU
        ],
    ],
    workdays: [1, 2, 3, 4, 5],
    now: fixedNow,
    timeZone: cst
)
let freshChatPlan = ForecastEngine.evaluate(
    snapshots: [kimiSnap, chatFreshSnap, gemSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: billingCfg,
    computeProfile: computeProfile,
    tokenUsage: synthTokenReport,
    now: fixedNow
)
let freshChatForecast = freshChatPlan.agentForecasts.first { $0.snapshot.agent == .chatgpt }!
expect(freshChatForecast.regime == .balanced, "Fresh-cycle ChatGPT (84% remaining) remains balanced instead of false deficit")
expect(!freshChatForecast.supply.hasHardBurstValve, "ChatGPT Pro Lite marks hasHardBurstValve=false")
expect(abs(freshChatForecast.supply.instantBurstDeliverableCU - (29.5 * 0.20)) < 0.05, "Weekly-only ChatGPT caps 5h sprint burst to 20% of weekly capacity (~5.90 CU)")
expect(freshChatForecast.supply.subscriptionProgress.consumedCU > 10.5, "ChatGPT monthly subscription bar sums in-cycle Codex CU (12/23+12/24 = 11.0 CU)")
expect(freshChatPlan.empiricalWorkdayDemandCU != nil, "Computes Winsorized 14d empirical workday demand line from token ledger")

// Runtime in-cycle capacity self-healing: under-calibrated 4.0 CU prior with 20% used & 5.0 CU burned lifts capacity > 15 CU
let staleProfile = ComputeCapacityProfile(
    unitName: "CU",
    agents: [
        "chatgpt": AgentComputeSpec(tier: "Pro Lite", burst5hCU: nil, weeklyPoolCU: 4.0, monthlyCapCU: nil, isHeuristicPrior: true),
    ]
)
let selfHealChatPayload = """
{
  "id": 2,
  "result": {
    "rateLimits": {
      "limitId": "codex",
      "planType": "prolite",
      "primary": { "usedPercent": 20, "windowDurationMins": 10080, "resetsAt": 1798750000 },
      "secondary": null
    }
  }
}
""".data(using: .utf8)!
let selfHealSnap = try ChatGPTQuotaParser.parseAppServerRateLimitsJSON(selfHealChatPayload, now: fixedNow)
let selfHealTokens = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .codex: [
            "2026-12-25": TokenBucket(uncachedInputTokens: 30_000_000, cachedInputTokens: 100_000_000, outputTokens: 2_500_000), // 5.0 CU strictly in cycle
        ],
    ],
    workdays: [1, 2, 3, 4, 5],
    now: fixedNow,
    timeZone: cst
)
let selfHealPlan = ForecastEngine.evaluate(
    snapshots: [selfHealSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: billingCfg,
    computeProfile: staleProfile,
    tokenUsage: selfHealTokens,
    now: fixedNow
)
expect((selfHealPlan.agentForecasts.first?.supply.weeklyCapacityCU ?? 0) > 15.0, "Runtime self-healing lifts stale 4.0 CU prior when in-cycle burn is 5.0 CU at 20% used")

// When Gemini 5h valve is comfortable (65% of 2.0 CU = 1.30 CU) vs mid-cycle Kimi 97% (of 0.6 CU = 0.58 CU, 80% month over 21d),
// compute-normalized scoring ranks Gemini Ultra 5x higher than Kimi despite 65% < 97%!
let midCycleKimiPayload = """
{
  "code": 0,
  "msg": "success",
  "data": {
    "kind": "ok",
    "summary": {
      "used": 20,
      "limit": 100,
      "reset_at": "2027-01-15T10:07:03.460297Z"
    },
    "limits": [
      {
        "window": { "duration": 5, "unit": "hour" },
        "used": 3,
        "limit": 100,
        "reset_at": "2026-12-25T05:07:03.460297Z"
      }
    ],
    "extra_usage": null
  }
}
""".data(using: .utf8)!
let midCycleKimiSnap = try KimiQuotaParser.parseLocalServerUsageJSON(midCycleKimiPayload, now: fixedNow)
let gemHealthy5h = GeminiQuotaParser.combine(
    cliResult: GeminiQuotaParser.parseAgyUsageOutput("Gemini Models\tWeekly Limit Remaining\t90%\t2026-12-31T08:45:44Z\nGemini Models\tFive Hour Limit Remaining\t65%\t2026-12-25T07:00:00Z"),
    localCyclesData: localCyclesJSON,
    archiveData: archiveJSON,
    now: fixedNow
)
let healthyPlan = ForecastEngine.evaluate(
    snapshots: [midCycleKimiSnap, chatSnap, gemHealthy5h],
    schedule: schedule,
    policy: policy,
    billingConfig: billingCfg,
    computeProfile: computeProfile,
    now: fixedNow
)
expect(healthyPlan.recommendedPrimary == .gemini, "Compute-normalized dispatch prefers Gemini Ultra 5x (1.30 CU burst / 10.1 CU week) over mid-cycle Kimi (0.58 CU burst / 6.8 CU month)")

// 6. Single-Icon Menu Bar Geometric Glyph Spec
let healthyGlyph = MenuBarGlyphBuilder.build(
    publicCountry: "JP",
    chatGPTCountry: "JP",
    geminiEdge: GeminiEdgeTrace(ip: "198.51.100.88", country: "JP", edgeServer: "ESF", eligibility: .eligible),
    expectedCountries: ["JP", "SG"],
    plan: plan
)
expect(healthyGlyph.coreShape == .circleHealthy, "Compliant edges produce circle core")
expect(healthyGlyph.kimiArc.state == .abundant, "Kimi arc is abundant (97% remaining balanced)")
expect(healthyGlyph.geminiArc.state == .throttled, "Valve-throttled Gemini arc is amber throttled")
expect(healthyGlyph.chatGPTArc.state == .exhausted && healthyGlyph.chatGPTArc.fillFraction == 0.0, "Blacked-out ChatGPT arc is empty red track")
let spans = healthyGlyph.sectorSpansDegrees
expect(spans.chatGPT > spans.gemini && spans.gemini > spans.kimi, "Sector angular spans reflect calibrated CU capacity (ChatGPT 29.5 > Gemini 11.1 > Kimi ~1.4/wk)")
expect(abs((spans.gemini + spans.chatGPT + spans.kimi) - 294.0) < 0.01, "Three sectors sum to exact 294° usable ring budget")

let splitGlyph = MenuBarGlyphBuilder.build(
    publicCountry: "JP",
    chatGPTCountry: "SG",
    geminiEdge: GeminiEdgeTrace(ip: "198.51.100.88", country: "JP", edgeServer: "ESF", eligibility: .locationBlocked("CLI blocked")),
    expectedCountries: ["JP", "SG"],
    plan: plan
)
expect(splitGlyph.coreShape == .diamondDegraded, "Split-tunnel / CLI restriction produces diamond core")

let unexpectedGlyph = MenuBarGlyphBuilder.build(
    publicCountry: "HK",
    chatGPTCountry: "HK",
    geminiEdge: GeminiEdgeTrace(ip: "198.51.100.88", country: "HK", edgeServer: "ESF", eligibility: .eligible),
    expectedCountries: ["JP", "SG"],
    plan: plan
)
expect(unexpectedGlyph.coreShape == .triangleAlert, "Unexpected country produces triangle alert core")

// 7. 7-Agent Rolling-Only Token Aggregation, DSH Parser & Permanent Daily Historical Ledger
expect(TokenBucket.formatCompact(0) == "0", "Zero token formatting")
expect(TokenBucket.formatCompact(96_240) == "96.2K", "Sub-100K token formatting")
expect(TokenBucket.formatCompact(554_100) == "554K", "100K+ token formatting")
expect(TokenBucket.formatCompact(224_910_000) == "225M", "100M+ token formatting")
expect(TokenBucket.formatCompact(3_081_000_000) == "3.08B", "Billion token formatting")
expect(TokenBucket.formatCompact(16_910_000_000) == "16.9B", "10B+ token formatting")

expect(TokenPeriodKind.allCases == [.today, .yesterday, .rolling7d, .rolling30d, .allTime], "Calendar week/month removed; rolling + allTime retained")
expect(TokenClientKind.allCases.count == 7, "Covers all 7 local agent clients (antigravity, codex, dsh, kimi-code, trae, trae-cn, doubaowork)")

let sampleGemArchive = """
{
  "dailyMapBySource": {
    "all": {
      "2026-12-20": { "input": 2000000, "cache": 10000000, "output": 500000 },
      "2026-12-24": { "input": 6000000, "cache": 90000000, "output": 1000000 },
      "2026-12-25": { "input": 15000000, "cache": 200000000, "output": 1000000 }
    }
  }
}
""".data(using: .utf8)!
let parsedGemTokens = LocalTokenUsageCollector.parseGeminiArchiveJSON(sampleGemArchive)
expect(parsedGemTokens["2026-12-25"]?.totalTokens == 216_000_000, "Antigravity archive sums uncached + cached + output")

let sampleCodexLines = """
{"timestamp":"2026-12-22T03:10:00.000Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":100500},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":500,"total_tokens":100500}}}}
{"timestamp":"2026-12-22T03:10:01.000Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":100500},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":500,"total_tokens":100500}}}}
{"timestamp":"2026-11-28T04:00:00.000Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":501500},"last_token_usage":{"input_tokens":400000,"cached_input_tokens":300000,"output_tokens":1000,"total_tokens":401000}}}}
{"timestamp":"2026-08-15T04:00:00.000Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1501500},"last_token_usage":{"input_tokens":1000000,"cached_input_tokens":800000,"output_tokens":2000,"total_tokens":1002000}}}}
""".split(whereSeparator: \.isNewline)
let parsedCodexTokens = LocalTokenUsageCollector.parseCodexJSONLLines(sampleCodexLines, timeZone: cst)
expect(parsedCodexTokens["2026-12-22"]?.totalTokens == 100_500, "Codex duplicate heartbeat total_tokens is deduplicated")
expect(parsedCodexTokens["2026-08-15"]?.totalTokens == 1_002_000, "Historical August Codex tokens preserved without 36d cutoff")

let sampleDSHLines = """
{"type":"assistant/message","seq":16,"time":1797400000000,"data":{"turn":1,"step":1,"message":{"id":"msg-1"},"usage":{"inputTokens":3000,"cacheReadTokens":13000,"outputTokens":500,"totalTokens":16500}}}
{"type":"assistant/message","seq":17,"time":1797400001000,"data":{"turn":1,"step":1,"message":{"id":"msg-1"},"usage":{"inputTokens":3000,"cacheReadTokens":13000,"outputTokens":500,"totalTokens":16500}}}
""".split(whereSeparator: \.isNewline)
let parsedDSHTokens = LocalTokenUsageCollector.parseDSHJSONLLines(sampleDSHLines, fallbackDate: fixedNow, timeZone: cst)
expect(parsedDSHTokens.values.first?.totalTokens == 16_500, "DSH assistant/message parses uncached+cacheRead+output and deduplicates message.id")

let sampleKimiLines = """
{"type":"usage.record","usageScope":"turn","time":1798167600000,"usage":{"inputOther":20000,"inputCacheRead":30000,"inputCacheCreation":0,"output":500}}
""".split(whereSeparator: \.isNewline)
let parsedKimiTokens = LocalTokenUsageCollector.parseKimiWireLines(sampleKimiLines, fallbackDate: fixedNow, timeZone: cst)
expect(!parsedKimiTokens.isEmpty, "Kimi wire usage.record parses numeric token buckets")

// Verify Permanent Daily Ledger retains historical days after rotation AND prevents coarse SQLite backfill from inflating recorded exact days
var persistentLedger = PersistentDailyTokenLedger()
_ = persistentLedger.merge(fresh: [.trae: ["2026-07-14": TokenBucket(uncachedInputTokens: 500_000, cachedInputTokens: 4_000_000, outputTokens: 20_000)]])
let afterRotationMerge = persistentLedger.merge(
    fresh: [.trae: [:]],
    sqliteBackfill: [.trae: [
        "2026-07-14": TokenBucket(uncachedInputTokens: 9_000_000, cachedInputTokens: 90_000_000, outputTokens: 500_000), // should NOT overwrite recorded exact day
        "2026-07-10": TokenBucket(uncachedInputTokens: 100_000, cachedInputTokens: 900_000, outputTokens: 5_000),       // unrecorded day SHOULD backfill
    ]]
)
expect(afterRotationMerge[.trae]?["2026-07-14"]?.totalTokens == 4_520_000, "Persistent daily ledger protects exact recorded days from coarse SQLite multi-day inflation")
expect(afterRotationMerge[.trae]?["2026-07-10"]?.totalTokens == 1_005_000, "Persistent daily ledger backfills genuinely missing pre-install rotated days")

// 8. Architectural & Domain-Modeling Regression Suite
// 8a. Overlapping work-hour segments merge cleanly without >1.0x active clock time
let mergedSegs = WorkTimeSegment.parseList("09:30-12:30, 11:30-14:00, 14:00-18:00")
expect(mergedSegs.count == 1 && mergedSegs[0].startMinuteOfDay == 570 && mergedSegs[0].endMinuteOfDay == 1080, "Overlapping/adjacent WORK_HOURS segments merge into 09:30-18:00")

// 8b. Uncalibrated local CLI burn exceeding prior monthlyCapCU warns (.danger 1%) instead of fabricating 0% server blackout
let heavyLocalKimiTokens = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .kimiCode: [
            "2026-12-20": TokenBucket(uncachedInputTokens: 75_000_000, cachedInputTokens: 0, outputTokens: 0), // 7.5 CU > 6.0 CU uncalibrated prior
        ],
    ],
    workdays: [1, 2, 3, 4, 5],
    now: fixedNow,
    timeZone: cst
)
let uncalibratedHeavyPlan = ForecastEngine.evaluate(
    snapshots: [kimiSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: BillingCycleConfig(kimiAnchorDay: 15),
    computeProfile: computeProfile,
    tokenUsage: heavyLocalKimiTokens,
    now: fixedNow
)
let uncalKimi = uncalibratedHeavyPlan.agentForecasts.first!
expect(uncalKimi.regime != .blackout, "Uncalibrated local CLI burn > prior cap triggers caution/deficit without fabricating false 0% server blackout")

// 8c. Auto-baselined MonthlyQuotaCalibrationAnchor when baselineCLICU is omitted + half-open [startDay, endDay) boundary day check
let autoBaseBilling = BillingCycleConfig(
    kimiAnchorDay: 14,
    kimiAnchorMinute: 18 * 60 + 7,
    kimiMonthlyCalibration: MonthlyQuotaCalibrationAnchor(
        usedPercent: 50.0,
        recordedAt: QuotaDateParser.parseISO8601("2026-12-26T20:00:00+08:00")!,
        baselineCLICU: nil
    )
)
let autoBasePlan = ForecastEngine.evaluate(
    snapshots: [kimiSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: autoBaseBilling,
    computeProfile: computeProfile,
    tokenUsage: kimiCalibratedTokens, // 12/26 = 1.71 CU (<= anchor day), 12/28 = +0.30 CU delta -> 50% + 0.30/6.0 (5%) = 55% used -> 45% (2.7 CU) remaining
    now: kimiNow
)
expect(abs((autoBasePlan.agentForecasts.first?.supply.monthlyRemainingCU ?? 0) - 2.70) < 0.08, "Omitted baselineCLICU auto-baselines from ledger up to anchor recordedAt")

// 8d. Fresh-install 2-day empirical demand is NOT diluted 5.5x by 30-day zero padding
let twoDayFreshReport = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .codex: [
            "2026-12-23": TokenBucket(uncachedInputTokens: 60_000_000, cachedInputTokens: 0, outputTokens: 0), // 6.0 CU
            "2026-12-24": TokenBucket(uncachedInputTokens: 60_000_000, cachedInputTokens: 0, outputTokens: 0), // 6.0 CU
        ],
    ],
    workdays: [1, 2, 3, 4, 5],
    now: QuotaDateParser.parseISO8601("2026-12-25T01:40:00Z")!, // 09:40 CST (barely started Friday morning, 0 tokens today)
    timeZone: cst
)
let twoDayPlan = ForecastEngine.evaluate(
    snapshots: [chatFreshSnap],
    schedule: schedule,
    policy: policy,
    billingConfig: billingCfg,
    computeProfile: computeProfile,
    tokenUsage: twoDayFreshReport,
    now: QuotaDateParser.parseISO8601("2026-12-25T01:40:00Z")!
)
expect((twoDayPlan.empiricalWorkdayDemandCU ?? 0) > 5.2, "Fresh 2-day 6.0 CU/day history is not diluted by pre-install zero padding or 09:40 AM partial Today")

// 8e. Interval-accurate QuotaHistoryTracker isolates weekly vs monthly burn & avoids sleep-wake spike
let t0 = fixedNow.addingTimeInterval(-5 * 3600)
let t1 = fixedNow.addingTimeInterval(-5 * 60)
let priorPts = [
    RecordedWindowPoint(agent: .gemini, windowId: "gemini-weekly", windowKind: .weekly, timestamp: t0, remainingFraction: 0.90, resetAt: QuotaDateParser.parseISO8601("2026-12-31T08:45:44Z")),
    RecordedWindowPoint(agent: .gemini, windowId: "gemini-weekly", windowKind: .weekly, timestamp: t1, remainingFraction: 0.80, resetAt: QuotaDateParser.parseISO8601("2026-12-31T08:45:44Z")),
]
let tracked = QuotaHistoryTracker.enrichAndRecord(snapshots: [gemHealthy5h], priorPoints: priorPts, now: fixedNow)
expect(tracked.enriched.first?.recentDropSamples.first?.startTimestamp == t0, "BurnSample preserves true interval startTimestamp across 5h gap")
expect(tracked.enriched.first?.recentDropSamples.first?.windowKind == .weekly, "BurnSample tags reservoir windowKind")

// 8f. Lossless PlaneConfigDocument + PlaneConfigStore + ComputeCapacityProfile round-trip & IPv4/IPv6 PrivacyMasker
expect(PrivacyMasker.maskIP("203.0.113.9") == "***.***.***.**", "Masks IPv4 address")
expect(PrivacyMasker.maskIP("2001:db8::1") == "****:****:****:**", "Masks IPv6 address")
expect(PlaneConfigParser.collapseHomePath("/Users/demo/.codex", homeDirectory: "/Users/demo") == "$HOME/.codex", "Collapses home prefix to $HOME")
expect(EgressAlertPolicy.shouldNotifyUnexpectedTransition(previousCountry: "HK", currentCountry: "HK", expectedCountries: ["JP", "SG"]) == false, "Suppresses repeated 5-min unexpected egress spam")
expect(EgressAlertPolicy.shouldNotifyUnexpectedTransition(previousCountry: "JP", currentCountry: "HK", expectedCountries: ["JP", "SG"]) == true, "Fires unexpected egress alert on compliant->unexpected transition")

let sampleConfText = """
# Custom header comment
EXPECTED_LOCS="JP SG" # inline comment preserved
CUSTOM_USER_KEY="keep_me"
KIMI_BIN="/Users/demo/.kimi-code/bin/kimi"
"""
var doc = PlaneConfigDocument.parse(sampleConfText)
doc.set("EXPECTED_LOCS", value: "JP SG US")
doc.set("KIMI_BIN", value: PlaneConfigParser.collapseHomePath("/Users/demo/.kimi-code/bin/kimi", homeDirectory: "/Users/demo"))
let renderedConf = doc.render()
expect(renderedConf.contains("# Custom header comment") && renderedConf.contains("# inline comment preserved"), "PlaneConfigDocument preserves header & inline comments")
expect(renderedConf.contains("CUSTOM_USER_KEY=\"keep_me\""), "PlaneConfigDocument preserves unknown user keys")
expect(renderedConf.contains("KIMI_BIN=\"$HOME/.kimi-code/bin/kimi\""), "PlaneConfigDocument writes portable $HOME paths")

let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("omap-test-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: tmpDir) }
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
let tmpConfURL = tmpDir.appendingPathComponent("oh-my-agent-plane.conf")
let tmpCapURL = tmpDir.appendingPathComponent("compute-capacity.json")
try renderedConf.write(to: tmpConfURL, atomically: true, encoding: .utf8)

let baseTmpCfg = AgentPlaneRuntimeConfig.fromParsedValues(
    PlaneConfigParser.parseShellConfig(renderedConf, homeDirectory: "/Users/demo")
        .merging(["COMPUTE_CAPACITY_FILE": tmpCapURL.path]) { _, n in n },
    homeDirectory: URL(fileURLWithPath: "/Users/demo"),
    primaryConfigURL: tmpConfURL,
    appSupportDirectory: tmpDir,
    defaultLogDirectory: tmpDir
)
var editable = PlaneConfigStore.editableSettings(from: baseTmpCfg, homeDirectory: URL(fileURLWithPath: "/Users/demo"))
editable.kimiAnchorDay = 14
editable.kimiAnchorTime = "18:07"
editable.kimiCompute.monthlyCapCU = "7.5"
editable.workdays = [1, 2, 3, 4]
expect(PlaneConfigValidator.validate(editable, homeDirectory: "/Users/demo").filter { $0.severity == .error }.isEmpty, "Valid editable draft passes PlaneConfigValidator")

var invalidDraft = editable
invalidDraft.kimiAnchorTime = "25:99"
expect(!PlaneConfigValidator.validate(invalidDraft, homeDirectory: "/Users/demo").filter { $0.severity == .error }.isEmpty, "Invalid HH:MM caught by PlaneConfigValidator")

let reloadedCfg = try PlaneConfigStore.save(
    draft: editable,
    currentConfig: baseTmpCfg,
    homeDirectory: URL(fileURLWithPath: "/Users/demo"),
    now: fixedNow
)
expect(reloadedCfg.billingConfig.kimiAnchorDay == 14 && reloadedCfg.billingConfig.kimiAnchorMinute == 18 * 60 + 7, "PlaneConfigStore round-trips anchor day & HH:MM")
expect(reloadedCfg.computeProfile.spec(for: .kimi, planLabel: "Kimi Code").monthlyCapCU == 7.5, "PlaneConfigStore round-trips updated compute-capacity.json and generic placeholder lookup")
expect(reloadedCfg.workSchedule.workdays == [1, 2, 3, 4], "PlaneConfigStore round-trips workdays")
expect(!reloadedCfg.requiresCollectorReload(comparedTo: baseTmpCfg), "Pure schedule/anchor/CU change takes <2ms recompute path without spawning CLI collectors")

let tokenReport = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .antigravity: parsedGemTokens,
        .codex: parsedCodexTokens,
        .dsh: parsedDSHTokens,
        .kimiCode: parsedKimiTokens,
        .trae: (afterRotationMerge[.trae] ?? [:]).filter { $0.key == "2026-07-14" },
    ],
    availability: [
        .traeCN: .encryptedOrUnavailable("SQLCipher encrypted"),
        .doubaoWork: .encryptedOrUnavailable("SQLCipher encrypted"),
    ],
    workdays: [1, 2, 3, 4, 5],
    now: fixedNow,
    timeZone: cst
)
expect(tokenReport.dailyTrend.count > 160, "Full historical daily trend spans back to July 2026 (>160 days) for scroll-back")
expect(tokenReport.summary(for: .today)?.bucket(for: .antigravity).totalTokens == 216_000_000, "Today window matches 12/25")
expect(tokenReport.summary(for: .yesterday)?.bucket(for: .antigravity).totalTokens == 97_000_000, "Yesterday window matches 12/24")
expect(tokenReport.summary(for: .rolling7d)?.bucket(for: .antigravity).totalTokens == 325_500_000, "Rolling 7d includes Sunday 12/20")
expect(tokenReport.summary(for: .rolling30d)?.bucket(for: .codex).totalTokens == 501_500, "Rolling 30d includes 11/28 and excludes August")
expect(tokenReport.summary(for: .allTime)?.bucket(for: .codex).totalTokens == 1_503_500, "All-time retained total includes August history")
expect(tokenReport.summary(for: .allTime)?.bucket(for: .trae).totalTokens == 4_520_000, "All-time retained total includes rotated July Trae history")
expect(!tokenReport.availability(for: .traeCN).isReadable, "Trae CN encrypted DB honestly marked unreadable")
expect(!tokenReport.availability(for: .doubaoWork).isReadable, "DoubaoWork encrypted DB honestly marked unreadable")

// Optional live dry-run when invoked with `--live`
if CommandLine.arguments.contains("--live") {
    let cfg = AgentPlaneRuntimeConfig.load()
    let liveState = await AgentPlaneCollector.collectAll(config: cfg)
    let g = liveState.glyphSpec
    let s = g.sectorSpansDegrees
    print(String(
        format: "LIVE glyph: core=%@ sectors=[K:%@ %.0f° fill %.0f%%, G:%@ %.0f° fill %.0f%%, C:%@ %.0f° fill %.0f%%]",
        g.coreShape.rawValue,
        g.kimiArc.state.rawValue, s.kimi, g.kimiArc.fillFraction * 100,
        g.geminiArc.state.rawValue, s.gemini, g.geminiArc.fillFraction * 100,
        g.chatGPTArc.state.rawValue, s.chatGPT, g.chatGPTArc.fillFraction * 100
    ))
    print(String(
        format: "LIVE portfolio: instant_burst=%.2fCU seven_day_deliverable=%.1fCU daily_budget=%.2fCU/workday",
        liveState.dispatchPlan.portfolioInstantBurstCU,
        liveState.dispatchPlan.portfolioSevenDayDeliverableCU,
        liveState.dispatchPlan.dailyWorkdayBudgetCU
    ))
    print("LIVE headline: \(liveState.dispatchPlan.headlineRecommendation)")
    for af in liveState.dispatchPlan.agentForecasts {
        let q = af.snapshot
        let wins = af.windowForecasts.map { String(format: "%@:%d%%(%.1fCU)", $0.roleLabel, $0.window.remainingPercentInt, $0.remainingCU) }.joined(separator: ", ")
        let s = af.supply
        let agent7d = liveState.dispatchPlan.sevenDayTimeline.reduce(0.0) { $0 + $1.cu(for: q.agent) }
        print(String(
            format: "LIVE [%@] plan=%@ topology=%@ regime=%@ gates=[%@] reservoir=[%@] seven_day=%.1fCU",
            q.agent.displayName,
            q.planLabel ?? "-",
            s.topology.shortLabel,
            af.regime.badgeText,
            wins,
            s.reservoirDetailText(),
            agent7d
        ))
    }
    print("LIVE egress public=\(liveState.publicInfo?.country ?? "-") chatgpt=\(liveState.chatGPTTrace?.country ?? "-") gemini=\(liveState.geminiEdge?.country ?? "-")/\(liveState.geminiEdge?.eligibility.badgeText ?? "-")")
    print("LIVE token history span: \(liveState.tokenUsage.historySpanLabel) (\(liveState.tokenUsage.dailyTrend.count) days)")
    for s in liveState.tokenUsage.periods {
        print(String(
            format: "LIVE tokens [%@ %@] total=%@(%.1fCU) Codex=%@ AGY=%@ DSH=%@ Kimi=%@ Trae=%@",
            s.period.shortLabel,
            s.rangeLabel,
            TokenBucket.formatCompact(s.total.totalTokens),
            s.total.equivalentCU,
            TokenBucket.formatCompact(s.bucket(for: .codex).totalTokens),
            TokenBucket.formatCompact(s.bucket(for: .antigravity).totalTokens),
            TokenBucket.formatCompact(s.bucket(for: .dsh).totalTokens),
            TokenBucket.formatCompact(s.bucket(for: .kimiCode).totalTokens),
            TokenBucket.formatCompact(s.bucket(for: .trae).totalTokens)
        ))
    }
}

print("AgentPlaneCoreCheck passed")
