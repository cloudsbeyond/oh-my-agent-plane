import Foundation
import SQLite3

// MARK: - Monthly Subscription Billing Cycle

public struct BillingCycleConfig: Equatable, Sendable {
    /// 1...31 fixed renewal day of month; 0 means auto-infer from local non-secret usage history.
    public let kimiAnchorDay: Int
    public let chatGPTAnchorDay: Int
    public let geminiAnchorDay: Int

    public init(kimiAnchorDay: Int = 15, chatGPTAnchorDay: Int = 0, geminiAnchorDay: Int = 0) {
        self.kimiAnchorDay = (0...31).contains(kimiAnchorDay) ? kimiAnchorDay : 15
        self.chatGPTAnchorDay = (0...31).contains(chatGPTAnchorDay) ? chatGPTAnchorDay : 0
        self.geminiAnchorDay = (0...31).contains(geminiAnchorDay) ? geminiAnchorDay : 0
    }

    public static func fromConfigValues(_ values: [String: String]) -> BillingCycleConfig {
        BillingCycleConfig(
            kimiAnchorDay: PlaneConfigParser.intValue(values["KIMI_BILLING_ANCHOR_DAY"], default: 15, min: 0, max: 31),
            chatGPTAnchorDay: PlaneConfigParser.intValue(values["CHATGPT_BILLING_ANCHOR_DAY"], default: 0, min: 0, max: 31),
            geminiAnchorDay: PlaneConfigParser.intValue(values["GEMINI_BILLING_ANCHOR_DAY"], default: 0, min: 0, max: 31)
        )
    }

    public func configuredAnchor(for agent: AgentKind) -> Int {
        switch agent {
        case .kimi: return kimiAnchorDay
        case .chatgpt: return chatGPTAnchorDay
        case .gemini: return geminiAnchorDay
        }
    }
}

public struct BillingCycleWindow: Codable, Equatable, Sendable {
    public let anchorDay: Int
    public let isInferred: Bool
    public let start: Date
    public let end: Date

    public init(anchorDay: Int, isInferred: Bool, start: Date, end: Date) {
        self.anchorDay = anchorDay
        self.isInferred = isInferred
        self.start = start
        self.end = end
    }

    public var durationSeconds: TimeInterval {
        max(end.timeIntervalSince(start), 86_400)
    }

    public func periodLabel(timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.timeZone = timeZone
        f.dateFormat = "MM/dd"
        return "\(f.string(from: start))→\(f.string(from: end))"
    }
}

public enum BillingCycleResolver {
    public static func resolve(
        agent: AgentKind,
        configuredAnchorDay: Int,
        inferredAnchorDay: Int?,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> BillingCycleWindow {
        let defaultFallback: Int = (agent == .kimi) ? 15 : 1
        let resolvedDay: Int
        let inferred: Bool
        if (1...31).contains(configuredAnchorDay) {
            resolvedDay = configuredAnchorDay
            inferred = false
        } else if let inf = inferredAnchorDay, (1...31).contains(inf) {
            resolvedDay = inf
            inferred = true
        } else {
            resolvedDay = defaultFallback
            inferred = true
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        let comps = cal.dateComponents([.year, .month], from: now)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1

        let thisMonthAnchor = anchorDate(year: year, month: month, anchorDay: resolvedDay, calendar: cal)
        if now >= thisMonthAnchor {
            let nextComps = cal.date(byAdding: .month, value: 1, to: anchorDate(year: year, month: month, anchorDay: 1, calendar: cal))!
            let ny = cal.component(.year, from: nextComps)
            let nm = cal.component(.month, from: nextComps)
            let nextAnchor = anchorDate(year: ny, month: nm, anchorDay: resolvedDay, calendar: cal)
            return BillingCycleWindow(anchorDay: resolvedDay, isInferred: inferred, start: thisMonthAnchor, end: nextAnchor)
        } else {
            let prevComps = cal.date(byAdding: .month, value: -1, to: anchorDate(year: year, month: month, anchorDay: 1, calendar: cal))!
            let py = cal.component(.year, from: prevComps)
            let pm = cal.component(.month, from: prevComps)
            let prevAnchor = anchorDate(year: py, month: pm, anchorDay: resolvedDay, calendar: cal)
            return BillingCycleWindow(anchorDay: resolvedDay, isInferred: inferred, start: prevAnchor, end: thisMonthAnchor)
        }
    }

    private static func anchorDate(year: Int, month: Int, anchorDay: Int, calendar: Calendar) -> Date {
        var firstComps = DateComponents()
        firstComps.year = year
        firstComps.month = month
        firstComps.day = 1
        let firstOfMonth = calendar.date(from: firstComps) ?? Date()
        let maxDay = calendar.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 28
        var targetComps = DateComponents()
        targetComps.year = year
        targetComps.month = month
        targetComps.day = min(max(anchorDay, 1), maxDay)
        targetComps.hour = 0
        targetComps.minute = 0
        targetComps.second = 0
        return calendar.date(from: targetComps) ?? firstOfMonth
    }
}

// MARK: - Zero-Secret Historical Monthly Consumption Telemetry

public struct ObservedMonthlyHistory: Codable, Equatable, Sendable {
    public let inferredAnchorDay: Int?
    /// Sum of completed weekly pool fractions (0..N, where 1.0 = one full weekly pool) consumed inside current billing cycle.
    public let settledWeeklyPoolsConsumed: Double
    /// Sum of completed weekly pool fractions that expired unused at natural weekly reset inside current billing cycle.
    public let settledWeeklyPoolsExpired: Double
    public let activeDaysInCycle: Int

    public init(
        inferredAnchorDay: Int? = nil,
        settledWeeklyPoolsConsumed: Double = 0,
        settledWeeklyPoolsExpired: Double = 0,
        activeDaysInCycle: Int = 0
    ) {
        self.inferredAnchorDay = inferredAnchorDay
        self.settledWeeklyPoolsConsumed = max(0, settledWeeklyPoolsConsumed)
        self.settledWeeklyPoolsExpired = max(0, settledWeeklyPoolsExpired)
        self.activeDaysInCycle = max(0, activeDaysInCycle)
    }
}

public enum LocalMonthlyHistoryExtractor {
    /// Extracts Gemini monthly anchor day (`firstUseDate`), active days (`dailyMapBySource`), and settled cycle consumption (`previousCycles`).
    public static func extractGeminiHistory(
        archiveData: Data?,
        cyclesData: Data?,
        configuredAnchorDay: Int,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> (cycle: BillingCycleWindow, history: ObservedMonthlyHistory) {
        var inferredDay: Int?
        var dailyDates: [String] = []

        if let archiveData,
           let root = try? JSONSerialization.jsonObject(with: archiveData) as? [String: Any]
        {
            if let firstUse = root["firstUseDate"] as? String {
                let parts = firstUse.split(separator: "-")
                if parts.count == 3, let day = Int(parts[2]), (1...31).contains(day) {
                    inferredDay = day
                }
            }
            if let dailyMap = root["dailyMapBySource"] as? [String: Any],
               let allDays = dailyMap["all"] as? [String: Any]
            {
                dailyDates = Array(allDays.keys)
            }
        }

        let billing = BillingCycleResolver.resolve(
            agent: .gemini,
            configuredAnchorDay: configuredAnchorDay,
            inferredAnchorDay: inferredDay,
            now: now,
            timeZone: timeZone
        )

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let dayFmt = DateFormatter()
        dayFmt.timeZone = timeZone
        dayFmt.dateFormat = "yyyy-MM-dd"
        let activeDays = dailyDates.filter { key in
            guard let d = dayFmt.date(from: key) else { return false }
            return d >= cal.startOfDay(for: billing.start) && d < billing.end
        }.count

        var consumedPools = 0.0
        var expiredPools = 0.0
        if let cyclesData,
           let root = try? JSONSerialization.jsonObject(with: cyclesData) as? [String: Any],
           let accounts = root["accounts"] as? [String: Any]
        {
            for (_, accVal) in accounts {
                guard let acc = accVal as? [String: Any],
                      let groups = acc["groups"] as? [String: Any],
                      let gem = groups["gemini-models"] as? [String: Any],
                      let prevs = gem["previousCycles"] as? [[String: Any]]
                else { continue }

                for item in prevs {
                    guard let endedMs = (item["endedAt"] as? NSNumber)?.doubleValue,
                          let startRem = (item["startRemainingFraction"] as? NSNumber)?.doubleValue,
                          let endRem = (item["endRemainingFraction"] as? NSNumber)?.doubleValue
                    else { continue }
                    let endedDate = Date(timeIntervalSince1970: endedMs / 1000.0)
                    guard endedDate > billing.start && endedDate <= min(now, billing.end) else { continue }
                    let drop = max(0.0, startRem - endRem)
                    consumedPools += drop
                    let endedBy = (item["endedBy"] as? String) ?? ""
                    // Only count expired waste when a weekly cycle genuinely rolled over, not mid-week 5h rebound
                    if endedBy == "natural_reset" && startRem > 0.05 {
                        expiredPools += max(0.0, endRem)
                    }
                }
                break
            }
        }

        return (
            billing,
            ObservedMonthlyHistory(
                inferredAnchorDay: inferredDay,
                settledWeeklyPoolsConsumed: consumedPools,
                settledWeeklyPoolsExpired: expiredPools,
                activeDaysInCycle: activeDays
            )
        )
    }

    /// Scans non-secret Codex session JSONL tails in the last 35 days to reconstruct completed weekly cycles in the current billing month.
    public static func extractChatGPTHistory(
        codexHome: URL,
        currentWeeklyResetAt: Date?,
        configuredAnchorDay: Int,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> (cycle: BillingCycleWindow, history: ObservedMonthlyHistory) {
        let sessionsRoot = codexHome.appendingPathComponent("sessions")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        var earliestDate: Date?
        var fileDates: [Date] = []
        // Bucket by 2-hour rounded resets_at so 1-second timestamp jitter merges cleanly
        var peakUsedByResetBucket: [Int: (resetDate: Date, maxUsedFraction: Double)] = [:]

        if let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            let cutoff = now.addingTimeInterval(-36 * 86_400)
            var recentFiles: [(URL, Date)] = []
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                   vals.isRegularFile == true,
                   let mtime = vals.contentModificationDate
                {
                    if earliestDate == nil || mtime < earliestDate! {
                        earliestDate = mtime
                    }
                    if mtime >= cutoff {
                        recentFiles.append((url, mtime))
                        fileDates.append(mtime)
                    }
                }
            }

            // Cap tail scan to 45 most recent files (64KB tail each -> < 3MB total, < 15ms)
            recentFiles.sort { $0.1 > $1.1 }
            for (fileURL, _) in recentFiles.prefix(45) {
                guard let handle = try? FileHandle(forReadingFrom: fileURL) else { continue }
                defer { try? handle.close() }
                if let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.uint64Value,
                   size > 65_536
                {
                    try? handle.seek(toOffset: size - 65_536)
                }
                guard let data = try? handle.readToEnd(),
                      let text = String(data: data, encoding: .utf8)
                else { continue }

                for line in text.split(whereSeparator: \.isNewline) where line.contains("rate_limits") {
                    guard let lData = String(line).data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: lData) as? [String: Any],
                          let payload = obj["payload"] as? [String: Any],
                          let rl = payload["rate_limits"] as? [String: Any],
                          let primary = rl["primary"] as? [String: Any]
                    else { continue }
                    let mins = (primary["window_minutes"] as? NSNumber)?.doubleValue ?? 10_080
                    guard mins >= 5 * 1440 else { continue } // weekly pool
                    guard let resetTS = (primary["resets_at"] as? NSNumber)?.doubleValue,
                          let usedPct = (primary["used_percent"] as? NSNumber)?.doubleValue,
                          resetTS > 0
                    else { continue }
                    let bucket = Int((resetTS / 7200.0).rounded())
                    let usedFrac = min(max(usedPct / 100.0, 0.0), 1.0)
                    let rDate = Date(timeIntervalSince1970: resetTS)
                    if let existing = peakUsedByResetBucket[bucket] {
                        if usedFrac > existing.maxUsedFraction {
                            peakUsedByResetBucket[bucket] = (rDate, usedFrac)
                        }
                    } else {
                        peakUsedByResetBucket[bucket] = (rDate, usedFrac)
                    }
                }
            }
        }

        let inferredDay: Int? = {
            let installFile = codexHome.appendingPathComponent("installation_id")
            if let attrs = try? FileManager.default.attributesOfItem(atPath: installFile.path),
               let created = (attrs[.creationDate] as? Date) ?? (attrs[.modificationDate] as? Date)
            {
                return cal.component(.day, from: created)
            }
            if let earliestDate {
                return cal.component(.day, from: earliestDate)
            }
            return nil
        }()

        let billing = BillingCycleResolver.resolve(
            agent: .chatgpt,
            configuredAnchorDay: configuredAnchorDay,
            inferredAnchorDay: inferredDay,
            now: now,
            timeZone: timeZone
        )

        let activeBucket = currentWeeklyResetAt.map { Int(($0.timeIntervalSince1970 / 7200.0).rounded()) }
        var settledConsumed = 0.0
        var settledExpired = 0.0
        for (bucket, entry) in peakUsedByResetBucket {
            if let activeBucket, abs(bucket - activeBucket) <= 1 {
                continue // active week is accounted via live snapshot
            }
            if entry.resetDate > billing.start && entry.resetDate <= now {
                settledConsumed += entry.maxUsedFraction
                settledExpired += max(0.0, 1.0 - entry.maxUsedFraction)
            }
        }

        let activeDaySet = Set(fileDates.filter { $0 >= billing.start && $0 < billing.end }.map { cal.startOfDay(for: $0) })
        return (
            billing,
            ObservedMonthlyHistory(
                inferredAnchorDay: inferredDay,
                settledWeeklyPoolsConsumed: settledConsumed,
                settledWeeklyPoolsExpired: settledExpired,
                activeDaysInCycle: activeDaySet.count
            )
        )
    }

    /// Reads non-secret Kimi session timestamps (`session-index-v5.sqlite`) + persisted weekly ledger for Kimi's billing cycle.
    public static func extractKimiHistory(
        kimiHome: URL,
        persistedSettledConsumed: Double = 0,
        persistedSettledExpired: Double = 0,
        configuredAnchorDay: Int,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> (cycle: BillingCycleWindow, history: ObservedMonthlyHistory) {
        let billing = BillingCycleResolver.resolve(
            agent: .kimi,
            configuredAnchorDay: configuredAnchorDay,
            inferredAnchorDay: 15,
            now: now,
            timeZone: timeZone
        )

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var activeDays = Set<Date>()

        let dbURL = kimiHome.appendingPathComponent("database/session-index-v5.sqlite")
        if FileManager.default.fileExists(atPath: dbURL.path) {
            var db: OpaquePointer?
            if sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db {
                defer { sqlite3_close(db) }
                let startMs = Int64(billing.start.timeIntervalSince1970 * 1000)
                let endMs = Int64(billing.end.timeIntervalSince1970 * 1000)
                let sql = "SELECT updated_at FROM session_summary WHERE updated_at >= ? AND updated_at < ?;"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    sqlite3_bind_int64(stmt, 1, startMs)
                    sqlite3_bind_int64(stmt, 2, endMs)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let ms = sqlite3_column_int64(stmt, 0)
                        if ms > 0 {
                            let d = Date(timeIntervalSince1970: Double(ms) / 1000.0)
                            activeDays.insert(cal.startOfDay(for: d))
                        }
                    }
                }
            }
        }

        return (
            billing,
            ObservedMonthlyHistory(
                inferredAnchorDay: 15,
                settledWeeklyPoolsConsumed: persistedSettledConsumed,
                settledWeeklyPoolsExpired: persistedSettledExpired,
                activeDaysInCycle: activeDays.count
            )
        )
    }
}

// MARK: - Supply Topology & Monthly Supply-Consumption Synthesis

public enum SupplyTopology: String, Codable, Equatable, Sendable {
    /// Only sub-day burst limiter (e.g. 5h only)
    case burstOnly
    /// Single weekly reservoir inside a monthly subscription (e.g. ChatGPT Pro Lite)
    case weeklyReservoir
    /// Short-window flow valve (e.g. 5h) gating a weekly reservoir inside a monthly subscription (e.g. Gemini Ultra 5x, Kimi Code)
    case burstValveAndWeeklyReservoir
    /// Multi-tier gates including an explicit monthly ceiling
    case multiTierWithMonthlyCap

    public var shortLabel: String {
        switch self {
        case .burstOnly: return "短窗限流"
        case .weeklyReservoir: return "7d单池·月订"
        case .burstValveAndWeeklyReservoir: return "5h阀+7d池·月订"
        case .multiTierWithMonthlyCap: return "5h阀+7d池+月顶"
        }
    }

    public static func detect(from windows: [QuotaWindow]) -> SupplyTopology {
        let hasHourly = windows.contains { $0.kind == .hourly || $0.kind == .daily }
        let hasWeekly = windows.contains { $0.kind == .weekly }
        let hasMonthly = windows.contains { $0.kind == .monthly }
        if hasMonthly {
            return .multiTierWithMonthlyCap
        }
        if hasHourly && hasWeekly {
            return .burstValveAndWeeklyReservoir
        }
        if hasWeekly {
            return .weeklyReservoir
        }
        return .burstOnly
    }
}

public enum SupplyDemandRegime: String, Codable, Equatable, Sendable {
    case blackout
    case routeRestricted
    case valveThrottled
    case deficit
    case perishableSurplus
    case balanced

    public var badgeText: String {
        switch self {
        case .blackout: return "断供冷却"
        case .routeRestricted: return "路由受限"
        case .valveThrottled: return "突发阀控速"
        case .deficit: return "供不应求"
        case .perishableSurplus: return "临期富余"
        case .balanced: return "供需均衡"
        }
    }
}

// MARK: - Normalized Equivalent Compute Units (CU) Profile

/// Normalized compute capacity for one subscription tier.
/// 1 CU = 10M Weighted Tokens (`1.0*uncached_input + 0.1*cache_read + 4.0*output`).
public struct AgentComputeSpec: Codable, Equatable, Sendable {
    public let tier: String
    public let burst5hCU: Double?
    public let weeklyPoolCU: Double
    public let monthlyCapCU: Double?

    public init(tier: String, burst5hCU: Double?, weeklyPoolCU: Double, monthlyCapCU: Double? = nil) {
        self.tier = tier
        self.burst5hCU = burst5hCU.map { max(0.1, $0) }
        self.weeklyPoolCU = max(0.2, weeklyPoolCU)
        self.monthlyCapCU = monthlyCapCU.map { max(0.5, $0) }
    }
}

public struct ComputeCapacityProfile: Codable, Equatable, Sendable {
    public let unitName: String
    public let agents: [String: AgentComputeSpec]
    public let tierFallbacks: [String: AgentComputeSpec]

    public init(
        unitName: String = "CU",
        agents: [String: AgentComputeSpec] = [:],
        tierFallbacks: [String: AgentComputeSpec] = [:]
    ) {
        self.unitName = unitName
        self.agents = agents
        self.tierFallbacks = tierFallbacks
    }

    public static let defaultCalibrated = ComputeCapacityProfile(
        unitName: "CU",
        agents: [
            "kimi": AgentComputeSpec(tier: "Kimi Code", burst5hCU: 0.7, weeklyPoolCU: 2.2, monthlyCapCU: 8.5),
            "chatgpt": AgentComputeSpec(tier: "Pro Lite", burst5hCU: nil, weeklyPoolCU: 4.1, monthlyCapCU: nil),
            "gemini": AgentComputeSpec(tier: "Ultra 5x", burst5hCU: 1.5, weeklyPoolCU: 6.7, monthlyCapCU: nil),
        ],
        tierFallbacks: [
            "chatgpt:plus": AgentComputeSpec(tier: "Plus", burst5hCU: 1.2, weeklyPoolCU: 1.6, monthlyCapCU: nil),
            "chatgpt:pro lite": AgentComputeSpec(tier: "Pro Lite", burst5hCU: nil, weeklyPoolCU: 4.1, monthlyCapCU: nil),
            "chatgpt:pro": AgentComputeSpec(tier: "Pro", burst5hCU: 6.0, weeklyPoolCU: 9.0, monthlyCapCU: nil),
            "gemini:ai pro": AgentComputeSpec(tier: "AI Pro", burst5hCU: 0.8, weeklyPoolCU: 2.0, monthlyCapCU: nil),
            "gemini:ultra 5x": AgentComputeSpec(tier: "Ultra 5x", burst5hCU: 1.5, weeklyPoolCU: 6.7, monthlyCapCU: nil),
            "kimi:kimi code": AgentComputeSpec(tier: "Kimi Code", burst5hCU: 0.7, weeklyPoolCU: 2.2, monthlyCapCU: 8.5),
        ]
    )

    public static func load(candidateURLs: [URL]) -> ComputeCapacityProfile {
        for url in candidateURLs {
            guard let data = try? Data(contentsOf: url),
                  let parsed = parseJSON(data)
            else { continue }
            return parsed
        }
        return .defaultCalibrated
    }

    public static func parseJSON(_ data: Data) -> ComputeCapacityProfile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let unitName = (root["unitName"] as? String) ?? "CU"
        var agents: [String: AgentComputeSpec] = [:]
        if let rawAgents = root["agents"] as? [String: Any] {
            for (k, val) in rawAgents {
                if let dict = val as? [String: Any], let spec = parseSpec(dict, fallbackTier: k) {
                    agents[k.lowercased()] = spec
                }
            }
        }
        var fallbacks: [String: AgentComputeSpec] = [:]
        if let rawFallbacks = root["tierFallbacks"] as? [String: Any] {
            for (k, val) in rawFallbacks {
                if let dict = val as? [String: Any], let spec = parseSpec(dict, fallbackTier: k) {
                    fallbacks[k.lowercased()] = spec
                }
            }
        }
        guard !agents.isEmpty || !fallbacks.isEmpty else { return nil }
        return ComputeCapacityProfile(unitName: unitName, agents: agents, tierFallbacks: fallbacks)
    }

    public func spec(for agent: AgentKind, planLabel: String?) -> AgentComputeSpec {
        if let plan = planLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !plan.isEmpty {
            // Exact match against active agent's calibrated tier or tierFallbacks
            if let direct = agents[agent.rawValue], direct.tier.lowercased() == plan {
                return direct
            }
            if let tierSpec = tierFallbacks["\(agent.rawValue):\(plan)"] {
                return tierSpec
            }
        }
        if let direct = agents[agent.rawValue] {
            return direct
        }
        return Self.defaultCalibrated.agents[agent.rawValue]
            ?? AgentComputeSpec(tier: agent.displayName, burst5hCU: 1.0, weeklyPoolCU: 3.0, monthlyCapCU: nil)
    }

    private static func parseSpec(_ dict: [String: Any], fallbackTier: String) -> AgentComputeSpec? {
        guard let weekly = (dict["weeklyPoolCU"] as? NSNumber)?.doubleValue, weekly > 0 else {
            return nil
        }
        let burst = (dict["burst5hCU"] as? NSNumber)?.doubleValue
        let monthly = (dict["monthlyCapCU"] as? NSNumber)?.doubleValue
        let tier = (dict["tier"] as? String) ?? fallbackTier
        return AgentComputeSpec(tier: tier, burst5hCU: burst, weeklyPoolCU: weekly, monthlyCapCU: monthly)
    }
}

public struct MonthlySupplySummary: Codable, Equatable, Sendable {
    public let billingCycle: BillingCycleWindow
    public let topology: SupplyTopology
    public let computeSpec: AgentComputeSpec
    /// Fraction (0..1) of total monthly subscription capacity still deliverable before `billingCycle.end`.
    public let deliverableRemainingFraction: Double
    /// Expected remaining fraction of the monthly billing cycle based on effective work-hours remaining / total monthly work-hours.
    public let expectedRemainingWorkFraction: Double
    /// Fraction (0..1) of total monthly capacity confirmed consumed so far in this billing cycle.
    public let consumedFraction: Double
    /// Fraction (0..1) of total monthly capacity lost to unused weekly resets or past elapsed time in this billing cycle.
    public let elapsedOrExpiredFraction: Double
    public let instantBurstDeliverableCU: Double
    public let weeklyRemainingCU: Double
    public let monthlyDeliverableCU: Double
    public let monthlyTotalCU: Double
    public let monthlyConsumedCU: Double
    public let remainingWorkHoursInCycle: Double
    public let totalWorkHoursInCycle: Double
    public let activeDaysInCycle: Int

    public init(
        billingCycle: BillingCycleWindow,
        topology: SupplyTopology,
        computeSpec: AgentComputeSpec,
        deliverableRemainingFraction: Double,
        expectedRemainingWorkFraction: Double,
        consumedFraction: Double,
        elapsedOrExpiredFraction: Double,
        instantBurstDeliverableCU: Double,
        weeklyRemainingCU: Double,
        monthlyDeliverableCU: Double,
        monthlyTotalCU: Double,
        monthlyConsumedCU: Double,
        remainingWorkHoursInCycle: Double,
        totalWorkHoursInCycle: Double,
        activeDaysInCycle: Int
    ) {
        self.billingCycle = billingCycle
        self.topology = topology
        self.computeSpec = computeSpec
        self.deliverableRemainingFraction = min(max(deliverableRemainingFraction, 0.0), 1.0)
        self.expectedRemainingWorkFraction = min(max(expectedRemainingWorkFraction, 0.0), 1.0)
        self.consumedFraction = min(max(consumedFraction, 0.0), 1.0)
        self.elapsedOrExpiredFraction = min(max(elapsedOrExpiredFraction, 0.0), max(0.0, 1.0 - self.deliverableRemainingFraction))
        self.instantBurstDeliverableCU = max(0.0, instantBurstDeliverableCU)
        self.weeklyRemainingCU = max(0.0, weeklyRemainingCU)
        self.monthlyDeliverableCU = max(0.0, monthlyDeliverableCU)
        self.monthlyTotalCU = max(0.1, monthlyTotalCU)
        self.monthlyConsumedCU = max(0.0, monthlyConsumedCU)
        self.remainingWorkHoursInCycle = max(0, remainingWorkHoursInCycle)
        self.totalWorkHoursInCycle = max(0.1, totalWorkHoursInCycle)
        self.activeDaysInCycle = max(0, activeDaysInCycle)
    }

    public var deliverablePercentInt: Int {
        Int((deliverableRemainingFraction * 100.0).rounded())
    }

    public var consumedPercentInt: Int {
        Int((consumedFraction * 100.0).rounded())
    }
}

public enum MonthlySupplySynthesizer {
    public static func synthesize(
        windows: [QuotaWindow],
        billingCycle: BillingCycleWindow,
        history: ObservedMonthlyHistory,
        computeSpec: AgentComputeSpec,
        calendar: WorkScheduleCalendar,
        now: Date = Date()
    ) -> MonthlySupplySummary {
        let topology = SupplyTopology.detect(from: windows)
        let clampedNow = min(max(now, billingCycle.start), billingCycle.end)

        let elapsedMonthWork = calendar.effectiveWorkHours(from: billingCycle.start, to: clampedNow)
        let remainingMonthWork = calendar.effectiveWorkHours(from: clampedNow, to: billingCycle.end)
        let totalMonthWork = max(elapsedMonthWork + remainingMonthWork, 0.1)
        let expectedRemWorkFrac = remainingMonthWork / totalMonthWork

        let totalPoolsInMonth = max(billingCycle.durationSeconds / (7.0 * 86_400.0), 1.0)
        let rawWeeklyMonthlyTotalCU = computeSpec.weeklyPoolCU * totalPoolsInMonth
        let monthlyTotalCU = computeSpec.monthlyCapCU.map { min($0, rawWeeklyMonthlyTotalCU) } ?? rawWeeklyMonthlyTotalCU

        let burstWin = windows.first { $0.kind == .hourly || $0.kind == .daily }
        let weeklyWin = windows.first { $0.kind == .weekly }
        let nativeMonthlyWin = windows.first { $0.kind == .monthly }

        let synthesizedWeeklyDeliverable: Double = {
            guard let weeklyWin else {
                return expectedRemWorkFrac
            }
            let weeklyReset = weeklyWin.resetAt ?? clampedNow.addingTimeInterval(3.5 * 86_400)
            let activeSegmentEnd = min(max(weeklyReset, clampedNow), billingCycle.end)

            let weekCycleStart = weeklyReset.addingTimeInterval(-weeklyWin.durationSeconds)
            let fullWeekWork = max(calendar.effectiveWorkHours(from: weekCycleStart, to: weeklyReset), 1.0)
            let reachableWorkBeforeReset = calendar.effectiveWorkHours(from: clampedNow, to: activeSegmentEnd)

            let activeDeliverableWorkHours = min(
                weeklyWin.remainingFraction * fullWeekWork,
                reachableWorkBeforeReset * 1.15
            )

            let futureRefillWorkHours: Double = {
                guard activeSegmentEnd < billingCycle.end else { return 0.0 }
                return calendar.effectiveWorkHours(from: activeSegmentEnd, to: billingCycle.end)
            }()

            return min(max((activeDeliverableWorkHours + futureRefillWorkHours) / totalMonthWork, 0.0), 1.0)
        }()

        let deliverable: Double = {
            if let nativeMonthlyWin {
                return min(nativeMonthlyWin.remainingFraction, synthesizedWeeklyDeliverable)
            }
            return synthesizedWeeklyDeliverable
        }()

        let currentWeekUsedPool = weeklyWin?.usedFraction ?? 0.0
        let rawConsumedPools = history.settledWeeklyPoolsConsumed + currentWeekUsedPool
        let consumedFrac: Double = {
            if let nativeMonthlyWin {
                return nativeMonthlyWin.usedFraction
            }
            return min(rawConsumedPools / totalPoolsInMonth, 1.0 - deliverable)
        }()

        let expiredOrUnaccounted = max(0.0, 1.0 - deliverable - consumedFrac)

        let monthlyDeliverableCU = deliverable * monthlyTotalCU
        let monthlyConsumedCU = consumedFrac * monthlyTotalCU
        let weeklyRemCU = (weeklyWin?.remainingFraction ?? (windows.isEmpty ? 0.0 : 1.0)) * computeSpec.weeklyPoolCU

        let instantBurstCU: Double = {
            guard !windows.isEmpty else { return 0.0 }
            var cap = min(weeklyRemCU, monthlyDeliverableCU)
            if let burstWin {
                let burstBase = computeSpec.burst5hCU ?? (computeSpec.weeklyPoolCU * 0.25)
                cap = min(cap, burstWin.remainingFraction * burstBase)
            }
            return max(0.0, cap)
        }()

        return MonthlySupplySummary(
            billingCycle: billingCycle,
            topology: topology,
            computeSpec: computeSpec,
            deliverableRemainingFraction: deliverable,
            expectedRemainingWorkFraction: expectedRemWorkFrac,
            consumedFraction: consumedFrac,
            elapsedOrExpiredFraction: expiredOrUnaccounted,
            instantBurstDeliverableCU: instantBurstCU,
            weeklyRemainingCU: weeklyRemCU,
            monthlyDeliverableCU: monthlyDeliverableCU,
            monthlyTotalCU: monthlyTotalCU,
            monthlyConsumedCU: monthlyConsumedCU,
            remainingWorkHoursInCycle: remainingMonthWork,
            totalWorkHoursInCycle: totalMonthWork,
            activeDaysInCycle: history.activeDaysInCycle
        )
    }
}

// MARK: - Single-Icon Menu Bar Geometric Glyph Spec

public enum MenuBarArcState: String, Equatable, Sendable {
    case abundant       // Emerald solid arc
    case balanced       // Sky-blue solid arc
    case throttled      // Amber solid arc
    case exhausted      // Coral-red split arc
    case inactive       // Muted gray arc
}

public enum MenuBarCoreShape: String, Equatable, Sendable {
    case circleHealthy      // Filled circle: all egress compliant & eligible
    case diamondDegraded    // Rotated diamond: split-tunnel mismatch or CLI route restricted
    case triangleAlert      // Upward triangle: unexpected egress country or probe error
    case dotLoading         // Neutral center pulse while loading
}

public struct MenuBarArcSpec: Equatable, Sendable {
    public let state: MenuBarArcState
    /// Normalized weekly compute capacity (CU) determining this sector's angular span on the ring.
    public let capacityCU: Double
    /// Active deliverable fraction (0..1) determining the bright filled sweep along this sector's base track.
    public let fillFraction: Double

    public init(state: MenuBarArcState = .inactive, capacityCU: Double = 3.0, fillFraction: Double = 0.0) {
        self.state = state
        self.capacityCU = max(0.2, capacityCU)
        self.fillFraction = min(max(fillFraction, 0.0), 1.0)
    }
}

public struct MenuBarGlyphSpec: Equatable, Sendable {
    public let kimiArc: MenuBarArcSpec
    public let geminiArc: MenuBarArcSpec
    public let chatGPTArc: MenuBarArcSpec
    public let coreShape: MenuBarCoreShape
    /// Computed sector angular spans in degrees (summing to 294°, separated by three 22° gaps = 360°).
    public var sectorSpansDegrees: (kimi: Double, chatGPT: Double, gemini: Double) {
        let totalUsableDeg = 294.0
        // Damped 0.72 power keeps 3x CU difference clearly proportional (~2.1x span) without starving the smallest arc
        let wK = pow(kimiArc.capacityCU, 0.72)
        let wC = pow(chatGPTArc.capacityCU, 0.72)
        let wG = pow(geminiArc.capacityCU, 0.72)
        let sum = max(wK + wC + wG, 0.01)
        return (
            kimi: totalUsableDeg * (wK / sum),
            chatGPT: totalUsableDeg * (wC / sum),
            gemini: totalUsableDeg * (wG / sum)
        )
    }

    public init(
        kimiArc: MenuBarArcSpec = MenuBarArcSpec(capacityCU: 2.2),
        geminiArc: MenuBarArcSpec = MenuBarArcSpec(capacityCU: 6.7),
        chatGPTArc: MenuBarArcSpec = MenuBarArcSpec(capacityCU: 4.1),
        coreShape: MenuBarCoreShape = .dotLoading
    ) {
        self.kimiArc = kimiArc
        self.geminiArc = geminiArc
        self.chatGPTArc = chatGPTArc
        self.coreShape = coreShape
    }
}
