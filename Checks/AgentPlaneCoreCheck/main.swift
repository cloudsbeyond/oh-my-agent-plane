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

// 2. Kimi CLI Local Server Usage Parser (`kimi web` -> `/api/v1/oauth/usage`)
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
var kimiSnap = try KimiQuotaParser.parseLocalServerUsageJSON(kimiPayload, now: fixedNow)
let kimiBilling = BillingCycleResolver.resolve(agent: .kimi, configuredAnchorDay: 15, inferredAnchorDay: 15, now: fixedNow, timeZone: cst)
expect(kimiBilling.periodLabel(timeZone: cst) == "12/15→01/15", "Kimi billing cycle anchors on 15th")
kimiSnap = kimiSnap.withMonthlyContext(cycle: kimiBilling, history: ObservedMonthlyHistory(inferredAnchorDay: 15, settledWeeklyPoolsConsumed: 0.4, activeDaysInCycle: 5))
expect(SupplyTopology.detect(from: kimiSnap.windows) == .burstValveAndWeeklyReservoir, "Kimi detected as 5h valve + 7d reservoir")

// 3. ChatGPT Codex CLI RPC (`account/rateLimits/read` — weekly-only Pro Lite topology)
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
var chatSnap = try ChatGPTQuotaParser.parseAppServerRateLimitsJSON(chatRPCPayload, now: fixedNow)
let chatBilling = BillingCycleResolver.resolve(agent: .chatgpt, configuredAnchorDay: 23, inferredAnchorDay: nil, now: fixedNow, timeZone: cst)
expect(chatBilling.periodLabel(timeZone: cst) == "12/23→01/23", "ChatGPT billing cycle anchors on 23rd")
chatSnap = chatSnap.withMonthlyContext(
    cycle: chatBilling,
    history: ObservedMonthlyHistory(inferredAnchorDay: 23, settledWeeklyPoolsConsumed: 0.0, activeDaysInCycle: 3)
)
expect(SupplyTopology.detect(from: chatSnap.windows) == .weeklyReservoir, "ChatGPT Pro Lite detected as 7d-only reservoir")

// 4. Gemini CLI TSV + Billing Anchor Day 24th (`12/24→01/24`)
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
let gemMonthly = LocalMonthlyHistoryExtractor.extractGeminiHistory(
    archiveData: archiveJSON,
    cyclesData: localCyclesJSON,
    configuredAnchorDay: 24,
    now: fixedNow,
    timeZone: cst
)
expect(gemMonthly.cycle.anchorDay == 24, "Configured Gemini anchor day 24 overrides firstUseDate")
expect(gemMonthly.cycle.periodLabel(timeZone: cst) == "12/24→01/24", "Gemini resolves active 12/24->01/24 cycle on 12/25")

let gemSnap = GeminiQuotaParser.combine(
    cliResult: agyParsed,
    localCyclesData: localCyclesJSON,
    archiveData: archiveJSON,
    now: fixedNow
).withMonthlyContext(cycle: gemMonthly.cycle, history: gemMonthly.history)

// 5. Supply-Consumption Synthesis, Normalized Compute (CU) & Heterogeneous Regime Classification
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

expect(kimiForecast.monthlySupply.monthlyTotalCU == 8.5, "Kimi monthly total CU respects 8.5 CU monthly cap")
expect(gemForecast.monthlySupply.monthlyTotalCU > 28.0, "Gemini Ultra 5x monthly total CU (~29.7 CU) reflects 6.7 CU/week scale")
expect(chatForecast.monthlySupply.monthlyTotalCU > 17.5, "ChatGPT Pro Lite monthly total CU (~18.2 CU) reflects 4.1 CU/week scale")
expect(chatForecast.regime == .blackout, "ChatGPT at 0% weekly is in blackout regime")
expect(chatForecast.monthlySupply.monthlyDeliverableCU > 14.0, "ChatGPT on 12/25 in 12/23->01/23 cycle still holds >14 CU deliverable after 12/27 reset")
expect(gemForecast.regime == .valveThrottled, "Gemini with 18% 5h burst and 92% weekly reservoir is classified as valveThrottled")
expect(plan.portfolioMonthlyTotalCU > 54.0, "Portfolio monthly total CU sums Kimi + ChatGPT + Gemini (~56.4 CU)")
expect(plan.sevenDayTimeline.count == 7, "Generates 7-day compute supply/demand timeline")
expect(plan.sevenDayTimeline[0].chatGPTCU == 0.0, "Blacked-out ChatGPT contributes 0 CU on day 0 before reset")
let postResetDay = plan.sevenDayTimeline.last!
expect(postResetDay.chatGPTCU > 0.4, "ChatGPT supply comes back online after weekly reset in 7-day timeline")
expect(plan.sevenDayTimeline.contains { $0.events.contains { $0.agent == .chatgpt } }, "7-day timeline marks ChatGPT weekly refill event")
expect(plan.burstShares.count == 3, "Generates instant burst share breakdown across 3 agents")

// When Gemini 5h valve is comfortable (e.g. 65% of 1.5 CU = 0.98 CU) vs Kimi 97% (of 0.7 CU = 0.68 CU),
// compute-normalized scoring ranks Gemini Ultra 5x higher than Kimi despite 65% < 97%!
let gemHealthy5h = GeminiQuotaParser.combine(
    cliResult: GeminiQuotaParser.parseAgyUsageOutput("Gemini Models\tWeekly Limit Remaining\t90%\t2026-12-31T08:45:44Z\nGemini Models\tFive Hour Limit Remaining\t65%\t2026-12-25T07:00:00Z"),
    localCyclesData: localCyclesJSON,
    archiveData: archiveJSON,
    now: fixedNow
).withMonthlyContext(cycle: gemMonthly.cycle, history: gemMonthly.history)
let healthyPlan = ForecastEngine.evaluate(
    snapshots: [kimiSnap, chatSnap, gemHealthy5h],
    schedule: schedule,
    policy: policy,
    billingConfig: billingCfg,
    computeProfile: computeProfile,
    now: fixedNow
)
expect(healthyPlan.recommendedPrimary == .gemini, "Compute-normalized dispatch prefers Gemini Ultra 5x (0.98 CU burst / 29 CU month) over Kimi (0.68 CU burst / 5.7 CU month)")

// 6. Single-Icon Menu Bar Geometric Glyph Spec
let healthyGlyph = MenuBarGlyphBuilder.build(
    publicCountry: "JP",
    chatGPTCountry: "JP",
    geminiEdge: GeminiEdgeTrace(ip: "198.51.100.88", country: "JP", edgeServer: "ESF", eligibility: .eligible),
    expectedCountries: ["JP", "SG"],
    plan: plan
)
expect(healthyGlyph.coreShape == .circleHealthy, "Compliant edges produce circle core")
expect(healthyGlyph.kimiArc.state == .abundant, "Kimi arc is abundant")
expect(healthyGlyph.geminiArc.state == .throttled, "Valve-throttled Gemini arc is amber throttled")
expect(healthyGlyph.chatGPTArc.state == .exhausted && healthyGlyph.chatGPTArc.fillFraction == 0.0, "Blacked-out ChatGPT arc is empty red track")
let spans = healthyGlyph.sectorSpansDegrees
expect(spans.gemini > spans.chatGPT && spans.chatGPT > spans.kimi, "Sector angular spans reflect normalized CU capacity (Gemini > ChatGPT > Kimi)")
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

// Verify Permanent Daily Ledger retains historical days even when later fresh scan rotates old logs away
var persistentLedger = PersistentDailyTokenLedger()
_ = persistentLedger.merge(fresh: [.trae: ["2026-07-14": TokenBucket(uncachedInputTokens: 500_000, cachedInputTokens: 4_000_000, outputTokens: 20_000)]])
let afterRotationMerge = persistentLedger.merge(fresh: [.trae: [:]])
expect(afterRotationMerge[.trae]?["2026-07-14"]?.totalTokens == 4_520_000, "Persistent daily ledger retains historical days after raw session rotation")

let tokenReport = LocalTokenUsageCollector.buildReport(
    dailyByClient: [
        .antigravity: parsedGemTokens,
        .codex: parsedCodexTokens,
        .dsh: parsedDSHTokens,
        .kimiCode: parsedKimiTokens,
        .trae: afterRotationMerge[.trae] ?? [:],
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
        format: "LIVE portfolio: instant_burst=%.2fCU monthly_deliverable=%.1f/%.1fCU daily_budget=%.2fCU/workday",
        liveState.dispatchPlan.portfolioInstantBurstCU,
        liveState.dispatchPlan.portfolioMonthlyDeliverableCU,
        liveState.dispatchPlan.portfolioMonthlyTotalCU,
        liveState.dispatchPlan.dailyWorkdayBudgetCU
    ))
    print("LIVE headline: \(liveState.dispatchPlan.headlineRecommendation)")
    for af in liveState.dispatchPlan.agentForecasts {
        let q = af.snapshot
        let wins = af.windowForecasts.map { String(format: "%@:%d%%(%.1fCU)", $0.roleLabel, $0.window.remainingPercentInt, $0.remainingCU) }.joined(separator: ", ")
        let m = af.monthlySupply
        print(String(
            format: "LIVE [%@] plan=%@ topology=%@ regime=%@ gates=[%@] month=[%@ 余:%.1f/%.1fCU(%d%%) 已用:%.1fCU(%d%%) 活跃天:%d]",
            q.agent.displayName,
            q.planLabel ?? "-",
            m.topology.shortLabel,
            af.regime.badgeText,
            wins,
            m.billingCycle.periodLabel(),
            m.monthlyDeliverableCU,
            m.monthlyTotalCU,
            m.deliverablePercentInt,
            m.monthlyConsumedCU,
            m.consumedPercentInt,
            m.activeDaysInCycle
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
