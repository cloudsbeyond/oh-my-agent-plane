import Foundation

// MARK: - Monthly Subscription Billing Cycle

/// Optional factual calibration snapshot for a shared monthly quota pool whose upstream CLI API omits app usage.
/// Automatically expires when the billing cycle rolls past `recordedAt`'s cycle end.
public struct MonthlyQuotaCalibrationAnchor: Codable, Equatable, Sendable {
    public let usedPercent: Double
    public let recordedAt: Date
    public let baselineCLICU: Double?

    public init(usedPercent: Double, recordedAt: Date, baselineCLICU: Double? = nil) {
        self.usedPercent = min(max(usedPercent, 0.0), 100.0)
        self.recordedAt = recordedAt
        self.baselineCLICU = baselineCLICU.map { max(0.0, $0) }
    }

    public static func fromConfigValues(
        percentRaw: String?,
        recordedAtRaw: String?,
        baselineCLICURaw: String?
    ) -> MonthlyQuotaCalibrationAnchor? {
        guard let pctStr = percentRaw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let pct = Double(pctStr),
              (0.0...100.0).contains(pct),
              let atDate = QuotaDateParser.parseISO8601(recordedAtRaw)
        else {
            return nil
        }
        let baselineCU = baselineCLICURaw
            .flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .flatMap { $0 >= 0 ? $0 : nil }
        return MonthlyQuotaCalibrationAnchor(usedPercent: pct, recordedAt: atDate, baselineCLICU: baselineCU)
    }
}

public struct BillingCycleConfig: Equatable, Sendable {
    /// 1...31 fixed renewal day of month; 0 means auto-infer from local non-secret usage history.
    public let kimiAnchorDay: Int
    public let chatGPTAnchorDay: Int
    public let geminiAnchorDay: Int
    /// Optional minute-of-day (0...1439) for renewal timestamp, parsed from `*_BILLING_ANCHOR_TIME` (`HH:MM`).
    public let kimiAnchorMinute: Int
    public let chatGPTAnchorMinute: Int
    public let geminiAnchorMinute: Int
    /// Optional shared-pool calibration anchor for Kimi (Kimi APP + Kimi Code share the monthly pool).
    public let kimiMonthlyCalibration: MonthlyQuotaCalibrationAnchor?

    public init(
        kimiAnchorDay: Int = 0,
        chatGPTAnchorDay: Int = 0,
        geminiAnchorDay: Int = 0,
        kimiAnchorMinute: Int = 0,
        chatGPTAnchorMinute: Int = 0,
        geminiAnchorMinute: Int = 0,
        kimiMonthlyCalibration: MonthlyQuotaCalibrationAnchor? = nil
    ) {
        self.kimiAnchorDay = (0...31).contains(kimiAnchorDay) ? kimiAnchorDay : 0
        self.chatGPTAnchorDay = (0...31).contains(chatGPTAnchorDay) ? chatGPTAnchorDay : 0
        self.geminiAnchorDay = (0...31).contains(geminiAnchorDay) ? geminiAnchorDay : 0
        self.kimiAnchorMinute = (0...1439).contains(kimiAnchorMinute) ? kimiAnchorMinute : 0
        self.chatGPTAnchorMinute = (0...1439).contains(chatGPTAnchorMinute) ? chatGPTAnchorMinute : 0
        self.geminiAnchorMinute = (0...1439).contains(geminiAnchorMinute) ? geminiAnchorMinute : 0
        self.kimiMonthlyCalibration = kimiMonthlyCalibration
    }

    public static func fromConfigValues(_ values: [String: String]) -> BillingCycleConfig {
        BillingCycleConfig(
            kimiAnchorDay: PlaneConfigParser.intValue(values["KIMI_BILLING_ANCHOR_DAY"], default: 0, min: 0, max: 31),
            chatGPTAnchorDay: PlaneConfigParser.intValue(values["CHATGPT_BILLING_ANCHOR_DAY"], default: 0, min: 0, max: 31),
            geminiAnchorDay: PlaneConfigParser.intValue(values["GEMINI_BILLING_ANCHOR_DAY"], default: 0, min: 0, max: 31),
            kimiAnchorMinute: parseAnchorMinute(values["KIMI_BILLING_ANCHOR_TIME"]),
            chatGPTAnchorMinute: parseAnchorMinute(values["CHATGPT_BILLING_ANCHOR_TIME"]),
            geminiAnchorMinute: parseAnchorMinute(values["GEMINI_BILLING_ANCHOR_TIME"]),
            kimiMonthlyCalibration: MonthlyQuotaCalibrationAnchor.fromConfigValues(
                percentRaw: values["KIMI_MONTHLY_USED_BASELINE_PCT"],
                recordedAtRaw: values["KIMI_MONTHLY_USED_BASELINE_AT"],
                baselineCLICURaw: values["KIMI_MONTHLY_USED_BASELINE_CLI_CU"]
            )
        )
    }

    public func configuredAnchor(for agent: AgentKind) -> Int {
        switch agent {
        case .kimi: return kimiAnchorDay
        case .chatgpt: return chatGPTAnchorDay
        case .gemini: return geminiAnchorDay
        }
    }

    public func configuredAnchorMinute(for agent: AgentKind) -> Int {
        switch agent {
        case .kimi: return kimiAnchorMinute
        case .chatgpt: return chatGPTAnchorMinute
        case .gemini: return geminiAnchorMinute
        }
    }

    public static func parseAnchorMinute(_ raw: String?) -> Int {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        let parts = raw.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), (0...23).contains(h),
              let m = Int(parts[1]), (0...59).contains(m)
        else {
            return 0
        }
        return h * 60 + m
    }

    public static func formatAnchorTime(_ minuteOfDay: Int) -> String {
        let clamped = min(max(minuteOfDay, 0), 1439)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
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
        configuredAnchorMinute: Int = 0,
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

        let clampedMinute = (0...1439).contains(configuredAnchorMinute) ? configuredAnchorMinute : 0
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        let comps = cal.dateComponents([.year, .month], from: now)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1

        let thisMonthAnchor = anchorDate(
            year: year,
            month: month,
            anchorDay: resolvedDay,
            minuteOfDay: clampedMinute,
            calendar: cal
        )
        if now >= thisMonthAnchor {
            let nextComps = cal.date(byAdding: .month, value: 1, to: anchorDate(year: year, month: month, anchorDay: 1, minuteOfDay: 0, calendar: cal))!
            let ny = cal.component(.year, from: nextComps)
            let nm = cal.component(.month, from: nextComps)
            let nextAnchor = anchorDate(year: ny, month: nm, anchorDay: resolvedDay, minuteOfDay: clampedMinute, calendar: cal)
            return BillingCycleWindow(anchorDay: resolvedDay, isInferred: inferred, start: thisMonthAnchor, end: nextAnchor)
        } else {
            let prevComps = cal.date(byAdding: .month, value: -1, to: anchorDate(year: year, month: month, anchorDay: 1, minuteOfDay: 0, calendar: cal))!
            let py = cal.component(.year, from: prevComps)
            let pm = cal.component(.month, from: prevComps)
            let prevAnchor = anchorDate(year: py, month: pm, anchorDay: resolvedDay, minuteOfDay: clampedMinute, calendar: cal)
            return BillingCycleWindow(anchorDay: resolvedDay, isInferred: inferred, start: prevAnchor, end: thisMonthAnchor)
        }
    }

    private static func anchorDate(year: Int, month: Int, anchorDay: Int, minuteOfDay: Int, calendar: Calendar) -> Date {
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
        targetComps.hour = minuteOfDay / 60
        targetComps.minute = minuteOfDay % 60
        targetComps.second = 0
        if let exact = calendar.date(from: targetComps) {
            return exact
        }
        // Spring-forward DST fallback: advance 1 hour rather than jumping back to day 1 of month
        targetComps.hour = min(23, (minuteOfDay / 60) + 1)
        return calendar.date(from: targetComps) ?? firstOfMonth
    }
}

// MARK: - Lightweight Zero-Secret Monthly Anchor Day Inference

public struct ObservedMonthlyHistory: Codable, Equatable, Sendable {
    public let inferredAnchorDay: Int?

    public init(inferredAnchorDay: Int? = nil) {
        self.inferredAnchorDay = inferredAnchorDay
    }
}

public enum LocalAnchorDayInferrer {
    /// Infers Gemini monthly renewal day from `token_usage_archive_v2.json` `firstUseDate` when `GEMINI_BILLING_ANCHOR_DAY == 0`.
    public static func inferGeminiAnchorDay(archiveData: Data?) -> Int? {
        guard let archiveData,
              let root = try? JSONSerialization.jsonObject(with: archiveData) as? [String: Any],
              let firstUse = root["firstUseDate"] as? String
        else { return nil }
        let parts = firstUse.split(separator: "-")
        guard parts.count == 3, let day = Int(parts[2]), (1...31).contains(day) else { return nil }
        return day
    }

    /// Infers ChatGPT monthly renewal day from `~/.codex/installation_id` creation date when `CHATGPT_BILLING_ANCHOR_DAY == 0`.
    public static func inferChatGPTAnchorDay(codexHome: URL, timeZone: TimeZone = .current) -> Int? {
        let installFile = codexHome.appendingPathComponent("installation_id")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: installFile.path),
              let created = (attrs[.creationDate] as? Date) ?? (attrs[.modificationDate] as? Date)
        else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let day = cal.component(.day, from: created)
        return (1...31).contains(day) ? day : nil
    }
}

// MARK: - Heterogeneous Supply Topology & Native-Horizon Supply Summary

public enum SupplyTopology: String, Codable, Equatable, Sendable {
    /// Only sub-day burst limiter (e.g. 5h only)
    case burstOnly
    /// Single weekly reservoir (e.g. ChatGPT Pro Lite: 7d only)
    case weeklyReservoir
    /// Single monthly reservoir (no 5h or 7d gate)
    case monthlyReservoir
    /// Short-window flow valve (e.g. 5h) gating a weekly reservoir (e.g. Gemini Ultra 5x, ChatGPT Plus/Pro)
    case burstValveAndWeeklyReservoir
    /// Short-window flow valve (e.g. 5h) gating a monthly cap (e.g. Kimi Code)
    case burstValveAndMonthlyCap
    /// Weekly reservoir + monthly ceiling (no 5h valve)
    case weeklyAndMonthlyCap
    /// Multi-tier gates including 5h valve + 7d reservoir + monthly ceiling
    case multiTierWithMonthlyCap

    public var hasMonthlyLimit: Bool {
        switch self {
        case .monthlyReservoir, .burstValveAndMonthlyCap, .weeklyAndMonthlyCap, .multiTierWithMonthlyCap:
            return true
        case .burstOnly, .weeklyReservoir, .burstValveAndWeeklyReservoir:
            return false
        }
    }

    public var hasWeeklyLimit: Bool {
        switch self {
        case .weeklyReservoir, .burstValveAndWeeklyReservoir, .weeklyAndMonthlyCap, .multiTierWithMonthlyCap:
            return true
        case .burstOnly, .monthlyReservoir, .burstValveAndMonthlyCap:
            return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .burstOnly: return "短窗限流"
        case .weeklyReservoir: return "7d周限"
        case .monthlyReservoir: return "月限额"
        case .burstValveAndWeeklyReservoir: return "5h阀+7d周限"
        case .burstValveAndMonthlyCap: return "5h阀+月限额"
        case .weeklyAndMonthlyCap: return "7d周限+月限额"
        case .multiTierWithMonthlyCap: return "5h阀+7d周+月限"
        }
    }

    public static func detect(from windows: [QuotaWindow]) -> SupplyTopology {
        let hasBurst = windows.contains { $0.kind == .hourly || $0.kind == .daily }
        let hasWeekly = windows.contains { $0.kind == .weekly }
        let hasMonthly = windows.contains { $0.kind == .monthly }
        switch (hasBurst, hasWeekly, hasMonthly) {
        case (true, true, true):
            return .multiTierWithMonthlyCap
        case (false, true, true):
            return .weeklyAndMonthlyCap
        case (true, false, true):
            return .burstValveAndMonthlyCap
        case (false, false, true):
            return .monthlyReservoir
        case (true, true, false):
            return .burstValveAndWeeklyReservoir
        case (false, true, false):
            return .weeklyReservoir
        case (true, false, false), (false, false, false):
            return .burstOnly
        }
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
    public let weeklyPoolCU: Double?
    public let monthlyCapCU: Double?
    /// `true` only when the spec is an uncalibrated tier fallback/prior eligible for runtime capacity self-healing;
    /// `false` when empirically calibrated or explicitly saved by the user.
    public let isHeuristicPrior: Bool

    public init(
        tier: String,
        burst5hCU: Double?,
        weeklyPoolCU: Double? = nil,
        monthlyCapCU: Double? = nil,
        isHeuristicPrior: Bool = false
    ) {
        self.tier = tier
        self.burst5hCU = burst5hCU.map { max(0.1, $0) }
        self.weeklyPoolCU = weeklyPoolCU.map { max(0.2, $0) }
        self.monthlyCapCU = monthlyCapCU.map { max(0.5, $0) }
        self.isHeuristicPrior = isHeuristicPrior
    }

    /// Cross-horizon normalized weekly burn-rate capacity strictly for relative fleet comparison (e.g. menu bar sector spans).
    public var normalizedWeeklyRateCU: Double {
        let w = weeklyPoolCU
        let m = monthlyCapCU.map { $0 * (7.0 / 30.4375) }
        if let w, let m {
            return max(0.2, min(w, m))
        }
        return max(0.2, w ?? m ?? ((burst5hCU ?? 0.6) * 5.0))
    }

    public func capacityCU(for kind: QuotaWindowKind) -> Double {
        switch kind {
        case .hourly:
            return burst5hCU
                ?? weeklyPoolCU.map { max(0.4, $0 * 0.25) }
                ?? monthlyCapCU.map { max(0.4, $0 * 0.08) }
                ?? 1.0
        case .daily:
            return weeklyPoolCU.map { max(0.6, $0 * 0.35) }
                ?? monthlyCapCU.map { max(0.6, $0 * 0.12) }
                ?? 1.2
        case .weekly:
            return weeklyPoolCU
                ?? monthlyCapCU.map { max(0.5, $0 * (7.0 / 30.4375)) }
                ?? 3.0
        case .monthly:
            return monthlyCapCU
                ?? weeklyPoolCU.map { $0 * (30.4375 / 7.0) }
                ?? 8.5
        }
    }

    public func scaleBadgeText(for windows: [QuotaWindow], unitName: String = "CU") -> String {
        let activeKinds: Set<QuotaWindowKind> = {
            if !windows.isEmpty {
                return Set(windows.map(\.kind))
            }
            var inferred = Set<QuotaWindowKind>()
            if burst5hCU != nil { inferred.insert(.hourly) }
            if weeklyPoolCU != nil { inferred.insert(.weekly) }
            if monthlyCapCU != nil { inferred.insert(.monthly) }
            if inferred.isEmpty { inferred.insert(.weekly) }
            return inferred
        }()

        var parts: [String] = []
        if activeKinds.contains(.hourly) {
            parts.append(String(format: "%.1f%@/5h", capacityCU(for: .hourly), unitName))
        } else if activeKinds.contains(.daily) {
            parts.append(String(format: "%.1f%@/日", capacityCU(for: .daily), unitName))
        }
        if activeKinds.contains(.weekly) {
            parts.append(String(format: "%.1f%@/周", capacityCU(for: .weekly), unitName))
        }
        if activeKinds.contains(.monthly) {
            parts.append(String(format: "%.1f%@/月", capacityCU(for: .monthly), unitName))
        }
        return parts.joined(separator: " · ")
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
            "kimi": AgentComputeSpec(tier: "Moderato", burst5hCU: 0.5, weeklyPoolCU: nil, monthlyCapCU: 6.0),
            "chatgpt": AgentComputeSpec(tier: "Pro Lite", burst5hCU: nil, weeklyPoolCU: 29.5, monthlyCapCU: nil),
            "gemini": AgentComputeSpec(tier: "Ultra 5x", burst5hCU: 2.0, weeklyPoolCU: 11.1, monthlyCapCU: nil),
        ],
        tierFallbacks: [
            "chatgpt:plus": AgentComputeSpec(tier: "Plus", burst5hCU: 1.5, weeklyPoolCU: 5.5, monthlyCapCU: nil),
            "chatgpt:pro lite": AgentComputeSpec(tier: "Pro Lite", burst5hCU: nil, weeklyPoolCU: 29.5, monthlyCapCU: nil),
            "chatgpt:pro": AgentComputeSpec(tier: "Pro", burst5hCU: 6.0, weeklyPoolCU: 60.0, monthlyCapCU: nil),
            "gemini:ai pro": AgentComputeSpec(tier: "AI Pro", burst5hCU: 0.8, weeklyPoolCU: 3.7, monthlyCapCU: nil),
            "gemini:ultra 5x": AgentComputeSpec(tier: "Ultra 5x", burst5hCU: 2.0, weeklyPoolCU: 11.1, monthlyCapCU: nil),
            "kimi:kimi code": AgentComputeSpec(tier: "Moderato", burst5hCU: 0.5, weeklyPoolCU: nil, monthlyCapCU: 6.0),
            "kimi:moderato": AgentComputeSpec(tier: "Moderato", burst5hCU: 0.5, weeklyPoolCU: nil, monthlyCapCU: 6.0),
            "kimi:allegretto": AgentComputeSpec(tier: "Allegretto", burst5hCU: 1.5, weeklyPoolCU: nil, monthlyCapCU: 18.0),
            "kimi:vivace": AgentComputeSpec(tier: "Vivace", burst5hCU: 4.5, weeklyPoolCU: nil, monthlyCapCU: 60.0),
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
                if let dict = val as? [String: Any], let spec = parseSpec(dict, fallbackTier: k, defaultIsPrior: false) {
                    agents[k.lowercased()] = spec
                }
            }
        }
        var fallbacks: [String: AgentComputeSpec] = [:]
        if let rawFallbacks = root["tierFallbacks"] as? [String: Any] {
            for (k, val) in rawFallbacks {
                if let dict = val as? [String: Any], let spec = parseSpec(dict, fallbackTier: k, defaultIsPrior: true) {
                    fallbacks[k.lowercased()] = spec
                }
            }
        }
        guard !agents.isEmpty || !fallbacks.isEmpty else { return nil }
        return ComputeCapacityProfile(unitName: unitName, agents: agents, tierFallbacks: fallbacks)
    }

    public func spec(for agent: AgentKind, planLabel: String?) -> AgentComputeSpec {
        let trimmedPlan = planLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let isGenericPlaceholder = trimmedPlan.isEmpty
            || trimmedPlan == "kimi code"
            || trimmedPlan == "chatgpt"
            || trimmedPlan == "gemini"

        if let direct = agents[agent.rawValue] {
            if isGenericPlaceholder
                || direct.tier.lowercased() == trimmedPlan
                || trimmedPlan.hasPrefix(direct.tier.lowercased() + " ")
            {
                return direct
            }
        }
        if !trimmedPlan.isEmpty, let tierSpec = tierFallbacks["\(agent.rawValue):\(trimmedPlan)"] {
            return tierSpec
        }
        if let direct = agents[agent.rawValue] {
            return direct
        }
        return Self.defaultCalibrated.agents[agent.rawValue]
            ?? AgentComputeSpec(tier: agent.displayName, burst5hCU: 1.0, weeklyPoolCU: 3.0, monthlyCapCU: nil)
    }

    public func updatingActiveSpecs(
        kimi: AgentComputeSpec,
        chatgpt: AgentComputeSpec,
        gemini: AgentComputeSpec
    ) -> ComputeCapacityProfile {
        var nextAgents = agents
        nextAgents["kimi"] = kimi
        nextAgents["chatgpt"] = chatgpt
        nextAgents["gemini"] = gemini

        var nextFallbacks = tierFallbacks
        for (agentKey, spec) in [("kimi", kimi), ("chatgpt", chatgpt), ("gemini", gemini)] {
            let tierKey = "\(agentKey):\(spec.tier.lowercased())"
            nextFallbacks[tierKey] = spec
            if agentKey == "kimi" {
                nextFallbacks["kimi:kimi code"] = spec
            }
        }
        return ComputeCapacityProfile(unitName: unitName, agents: nextAgents, tierFallbacks: nextFallbacks)
    }

    /// Serializes `compute-capacity.json` while preserving `schemaVersion`, `unitDefinition`, `calibratedAt`, `basis`, `confidence`, and `tierFallbacks`.
    public func serializeJSON(preservingExisting existingData: Data? = nil, now: Date = Date()) -> Data? {
        var root = (existingData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
        root["schemaVersion"] = (root["schemaVersion"] as? Int) ?? 1
        root["unitName"] = unitName
        root["unitDefinition"] = (root["unitDefinition"] as? String)
            ?? "1 CU = 10M Weighted Tokens (1.0*uncached_input + 0.1*cache_read + 4.0*output)"
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        root["calibratedAt"] = iso.string(from: now)

        var rawAgents = (root["agents"] as? [String: Any]) ?? [:]
        for (k, spec) in agents {
            var entry = (rawAgents[k] as? [String: Any]) ?? [:]
            entry["tier"] = spec.tier
            entry["burst5hCU"] = spec.burst5hCU.map { round($0 * 10) / 10 } ?? NSNull()
            entry["weeklyPoolCU"] = spec.weeklyPoolCU.map { round($0 * 10) / 10 } ?? NSNull()
            entry["monthlyCapCU"] = spec.monthlyCapCU.map { round($0 * 10) / 10 } ?? NSNull()
            if entry["basis"] == nil {
                entry["basis"] = "user configured / calibrated Compute Unit profile"
            }
            entry["confidence"] = "configured"
            rawAgents[k] = entry
        }
        root["agents"] = rawAgents

        var rawFallbacks = (root["tierFallbacks"] as? [String: Any]) ?? [:]
        for (k, spec) in tierFallbacks {
            var fb = (rawFallbacks[k] as? [String: Any]) ?? [:]
            fb["tier"] = spec.tier
            fb["burst5hCU"] = spec.burst5hCU.map { round($0 * 10) / 10 } ?? NSNull()
            fb["weeklyPoolCU"] = spec.weeklyPoolCU.map { round($0 * 10) / 10 } ?? NSNull()
            fb["monthlyCapCU"] = spec.monthlyCapCU.map { round($0 * 10) / 10 } ?? NSNull()
            rawFallbacks[k] = fb
        }
        root["tierFallbacks"] = rawFallbacks

        guard var data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else {
            return nil
        }
        data.append(0x0A)
        return data
    }

    private static func parseSpec(_ dict: [String: Any], fallbackTier: String, defaultIsPrior: Bool = false) -> AgentComputeSpec? {
        func positive(_ key: String) -> Double? {
            guard let v = (dict[key] as? NSNumber)?.doubleValue, v > 0 else { return nil }
            return v
        }
        let burst = positive("burst5hCU")
        let weekly = positive("weeklyPoolCU")
        let monthly = positive("monthlyCapCU")
        guard burst != nil || weekly != nil || monthly != nil else {
            return nil
        }
        let tier = (dict["tier"] as? String) ?? fallbackTier
        let conf = (dict["confidence"] as? String)?.lowercased()
        let isPrior: Bool = {
            if let conf {
                return conf == "tier_prior" || conf == "heuristic"
            }
            return defaultIsPrior
        }()
        return AgentComputeSpec(
            tier: tier,
            burst5hCU: burst,
            weeklyPoolCU: weekly,
            monthlyCapCU: monthly,
            isHeuristicPrior: isPrior
        )
    }
}

public extension AgentKind {
    var tokenClientKind: TokenClientKind {
        switch self {
        case .kimi: return .kimiCode
        case .chatgpt: return .codex
        case .gemini: return .antigravity
        }
    }
}

public struct MonthlySubscriptionProgress: Codable, Equatable, Sendable {
    public let billingCycle: BillingCycleWindow
    public let calendarElapsedFraction: Double
    public let workHourElapsedFraction: Double
    public let elapsedDays: Int
    public let totalDays: Int
    public let remainingWorkHours: Double
    public let consumedTokens: TokenBucket
    public let activeDaysInCycle: Int

    public init(
        billingCycle: BillingCycleWindow,
        calendarElapsedFraction: Double,
        workHourElapsedFraction: Double,
        elapsedDays: Int,
        totalDays: Int,
        remainingWorkHours: Double,
        consumedTokens: TokenBucket,
        activeDaysInCycle: Int
    ) {
        self.billingCycle = billingCycle
        self.calendarElapsedFraction = min(max(calendarElapsedFraction, 0.0), 1.0)
        self.workHourElapsedFraction = min(max(workHourElapsedFraction, 0.0), 1.0)
        self.elapsedDays = max(0, elapsedDays)
        self.totalDays = max(1, totalDays)
        self.remainingWorkHours = max(0.0, remainingWorkHours)
        self.consumedTokens = consumedTokens
        self.activeDaysInCycle = max(0, activeDaysInCycle)
    }

    public var calendarElapsedPercentInt: Int {
        Int((calendarElapsedFraction * 100.0).rounded())
    }

    public var workHourElapsedPercentInt: Int {
        Int((workHourElapsedFraction * 100.0).rounded())
    }

    public var consumedCU: Double {
        consumedTokens.equivalentCU
    }
}

public struct AgentSupplySummary: Codable, Equatable, Sendable {
    public let topology: SupplyTopology
    public let computeSpec: AgentComputeSpec
    public let billingCycle: BillingCycleWindow?
    public let subscriptionProgress: MonthlySubscriptionProgress
    public let hasHardBurstValve: Bool
    public let instantBurstDeliverableCU: Double
    public let weeklyRemainingCU: Double?
    public let weeklyCapacityCU: Double?
    public let monthlyRemainingCU: Double?
    public let monthlyCapacityCU: Double?
    public let primaryReservoirKind: QuotaWindowKind
    public let primaryReservoirRemainingCU: Double
    public let primaryReservoirCapacityCU: Double
    public let primaryReservoirRemainingFraction: Double
    public let primaryReservoirRemainingWorkHours: Double

    public init(
        topology: SupplyTopology,
        computeSpec: AgentComputeSpec,
        billingCycle: BillingCycleWindow?,
        subscriptionProgress: MonthlySubscriptionProgress,
        hasHardBurstValve: Bool,
        instantBurstDeliverableCU: Double,
        weeklyRemainingCU: Double?,
        weeklyCapacityCU: Double?,
        monthlyRemainingCU: Double?,
        monthlyCapacityCU: Double?,
        primaryReservoirKind: QuotaWindowKind,
        primaryReservoirRemainingCU: Double,
        primaryReservoirCapacityCU: Double,
        primaryReservoirRemainingFraction: Double,
        primaryReservoirRemainingWorkHours: Double
    ) {
        self.topology = topology
        self.computeSpec = computeSpec
        self.billingCycle = billingCycle
        self.subscriptionProgress = subscriptionProgress
        self.hasHardBurstValve = hasHardBurstValve
        self.instantBurstDeliverableCU = max(0.0, instantBurstDeliverableCU)
        self.weeklyRemainingCU = weeklyRemainingCU.map { max(0.0, $0) }
        self.weeklyCapacityCU = weeklyCapacityCU.map { max(0.2, $0) }
        self.monthlyRemainingCU = monthlyRemainingCU.map { max(0.0, $0) }
        self.monthlyCapacityCU = monthlyCapacityCU.map { max(0.2, $0) }
        self.primaryReservoirKind = primaryReservoirKind
        self.primaryReservoirRemainingCU = max(0.0, primaryReservoirRemainingCU)
        self.primaryReservoirCapacityCU = max(0.1, primaryReservoirCapacityCU)
        self.primaryReservoirRemainingFraction = min(max(primaryReservoirRemainingFraction, 0.0), 1.0)
        self.primaryReservoirRemainingWorkHours = max(0.0, primaryReservoirRemainingWorkHours)
    }

    public func reservoirBriefText(unitName: String = "CU") -> String {
        switch (weeklyRemainingCU, monthlyRemainingCU) {
        case let (w?, m?):
            return String(format: "周余%.1f%@ / 月余%.1f%@", w, unitName, m, unitName)
        case let (w?, nil):
            return String(format: "周余%.1f%@", w, unitName)
        case let (nil, m?):
            return String(format: "月余%.1f%@", m, unitName)
        case (nil, nil):
            let prefix = primaryReservoirKind == .daily ? "日余" : "5h余"
            return String(format: "%@%.1f%@", prefix, primaryReservoirRemainingCU, unitName)
        }
    }

    public func reservoirDetailText(unitName: String = "CU") -> String {
        switch (weeklyRemainingCU, weeklyCapacityCU, monthlyRemainingCU, monthlyCapacityCU) {
        case let (wRem?, wCap?, mRem?, mCap?):
            return String(format: "周限额余 %.1f/%.1f %@ · 月限额余 %.1f/%.1f %@", wRem, wCap, unitName, mRem, mCap, unitName)
        case let (wRem?, wCap?, nil, _):
            return String(format: "周限额余 %.1f/%.1f %@", wRem, wCap, unitName)
        case let (nil, _, mRem?, mCap?):
            return String(format: "月限额余 %.1f/%.1f %@", mRem, mCap, unitName)
        default:
            let label = primaryReservoirKind == .daily ? "日限额" : "5h限额"
            return String(format: "%@余 %.1f/%.1f %@", label, primaryReservoirRemainingCU, primaryReservoirCapacityCU, unitName)
        }
    }
}

public enum SupplySynthesizer {
    public static func synthesize(
        agent: AgentKind = .chatgpt,
        windows: [QuotaWindow],
        explicitBillingCycle: BillingCycleWindow?,
        configuredAnchorDay: Int = 0,
        configuredAnchorMinute: Int = 0,
        inferredAnchorDay: Int? = nil,
        computeSpec: AgentComputeSpec,
        calendar: WorkScheduleCalendar,
        tokenUsage: TokenUsageReport = .empty,
        now: Date = Date()
    ) -> AgentSupplySummary {
        let topology = SupplyTopology.detect(from: windows)
        let hardWindows = windows.filter(\.isHardLimit)

        let weeklyWin = hardWindows.first { $0.kind == .weekly }
        let monthlyWin = hardWindows.first { $0.kind == .monthly }
        let burstWin = hardWindows.first { $0.kind == .hourly || $0.kind == .daily }

        let weeklyCapCU = weeklyWin.map { _ in computeSpec.capacityCU(for: .weekly) }
        let weeklyRemCU = weeklyWin.flatMap { w in weeklyCapCU.map { w.remainingFraction * $0 } }

        let monthlyCapCU = monthlyWin.map { _ in computeSpec.capacityCU(for: .monthly) }
        let monthlyRemCU = monthlyWin.flatMap { m in monthlyCapCU.map { m.remainingFraction * $0 } }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.config.timeZone

        // Priority 1: explicit configured anchor day/time in config (authoritative user renewal date)
        // Priority 2: live server monthly resetAt (only when verified as a true monthly window)
        // Priority 3: attached explicit billing cycle
        // Priority 4: inferred anchor day from local history / earliest token ledger entry
        let resolvedBillingWindow: BillingCycleWindow = {
            if (1...31).contains(configuredAnchorDay) {
                return BillingCycleResolver.resolve(
                    agent: agent,
                    configuredAnchorDay: configuredAnchorDay,
                    configuredAnchorMinute: configuredAnchorMinute,
                    inferredAnchorDay: inferredAnchorDay,
                    now: now,
                    timeZone: calendar.config.timeZone
                )
            }
            if let mReset = monthlyWin?.resetAt {
                let prev = cal.date(byAdding: .month, value: -1, to: mReset) ?? mReset.addingTimeInterval(-30 * 86_400)
                let anchorDay = cal.component(.day, from: mReset)
                return BillingCycleWindow(anchorDay: anchorDay, isInferred: true, start: prev, end: mReset)
            }
            if let explicit = explicitBillingCycle {
                return explicit
            }
            let ledgerAnchorDay: Int? = tokenUsage.dailyTrend.first(where: { !$0.bucket(for: agent.tokenClientKind).isEmpty }).map {
                cal.component(.day, from: $0.date)
            }
            return BillingCycleResolver.resolve(
                agent: agent,
                configuredAnchorDay: 0,
                configuredAnchorMinute: configuredAnchorMinute,
                inferredAnchorDay: inferredAnchorDay ?? ledgerAnchorDay,
                now: now,
                timeZone: calendar.config.timeZone
            )
        }()

        let subscriptionProgress: MonthlySubscriptionProgress = {
            let clampedNow = min(max(now, resolvedBillingWindow.start), resolvedBillingWindow.end)
            let calFrac = min(max(clampedNow.timeIntervalSince(resolvedBillingWindow.start) / resolvedBillingWindow.durationSeconds, 0.0), 1.0)
            let elapsedWork = calendar.effectiveWorkHours(from: resolvedBillingWindow.start, to: clampedNow)
            let remWork = calendar.effectiveWorkHours(from: clampedNow, to: resolvedBillingWindow.end)
            let totalWork = max(elapsedWork + remWork, 0.1)
            let workFrac = min(max(elapsedWork / totalWork, 0.0), 1.0)

            let startDay = cal.startOfDay(for: resolvedBillingWindow.start)
            let endDay = cal.startOfDay(for: resolvedBillingWindow.end)
            let nowDay = cal.startOfDay(for: clampedNow)
            let totalDays = max(1, cal.dateComponents([.day], from: startDay, to: endDay).day ?? 30)
            let elapsedDays = min(totalDays, max(0, cal.dateComponents([.day], from: startDay, to: nowDay).day ?? 0))

            var consumed = TokenBucket.zero
            var activeDays = 0
            let client = agent.tokenClientKind
            for pt in tokenUsage.dailyTrend {
                let d = cal.startOfDay(for: pt.date)
                // Half-open [startDay, endDay) prevents boundary day (e.g. 01/14 18:07) from being double-counted across cycles
                guard d >= startDay && (d < endDay || startDay == endDay) && d <= nowDay else { continue }
                let b = pt.bucket(for: client)
                if !b.isEmpty {
                    consumed = consumed + b
                    activeDays += 1
                }
            }

            return MonthlySubscriptionProgress(
                billingCycle: resolvedBillingWindow,
                calendarElapsedFraction: calFrac,
                workHourElapsedFraction: workFrac,
                elapsedDays: elapsedDays,
                totalDays: totalDays,
                remainingWorkHours: remWork,
                consumedTokens: consumed,
                activeDaysInCycle: activeDays
            )
        }()

        let primaryWindow: QuotaWindow? = {
            if let weeklyWin, let monthlyWin, let wRem = weeklyRemCU, let mRem = monthlyRemCU {
                return wRem <= mRem ? weeklyWin : monthlyWin
            }
            return weeklyWin ?? monthlyWin ?? burstWin
        }()

        let primaryKind: QuotaWindowKind = primaryWindow?.kind ?? {
            if computeSpec.weeklyPoolCU != nil { return .weekly }
            if computeSpec.monthlyCapCU != nil { return .monthly }
            return .hourly
        }()
        let primaryCap = computeSpec.capacityCU(for: primaryKind)
        let primaryFrac = primaryWindow?.remainingFraction ?? 0.0
        let primaryRem = primaryFrac * primaryCap
        let primaryReset = primaryWindow?.resetAt ?? resolvedBillingWindow.end
        let primaryRemWorkHours = calendar.effectiveWorkHours(from: now, to: max(now, primaryReset))

        let hasHardBurstValve = (burstWin != nil)
        let instantBurstCU: Double = {
            guard !hardWindows.isEmpty else { return 0.0 }
            if hasHardBurstValve {
                let mins = hardWindows.map { $0.remainingFraction * computeSpec.capacityCU(for: $0.kind) }
                return max(0.0, mins.min() ?? 0.0)
            }
            // Same-horizon 5h sprint normalization for plans without a hard 5h valve (e.g. weekly-only ChatGPT Pro Lite)
            let sprintCap = weeklyCapCU.map { $0 * 0.20 }
                ?? monthlyCapCU.map { $0 * 0.05 }
                ?? primaryCap
            let reservoirMin = [weeklyRemCU, monthlyRemCU].compactMap { $0 }.min() ?? 0.0
            return max(0.0, min(reservoirMin, sprintCap))
        }()

        return AgentSupplySummary(
            topology: topology,
            computeSpec: computeSpec,
            billingCycle: resolvedBillingWindow,
            subscriptionProgress: subscriptionProgress,
            hasHardBurstValve: hasHardBurstValve,
            instantBurstDeliverableCU: instantBurstCU,
            weeklyRemainingCU: weeklyRemCU,
            weeklyCapacityCU: weeklyCapCU,
            monthlyRemainingCU: monthlyRemCU,
            monthlyCapacityCU: monthlyCapCU,
            primaryReservoirKind: primaryKind,
            primaryReservoirRemainingCU: primaryRem,
            primaryReservoirCapacityCU: primaryCap,
            primaryReservoirRemainingFraction: primaryFrac,
            primaryReservoirRemainingWorkHours: primaryRemWorkHours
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
        kimiArc: MenuBarArcSpec = MenuBarArcSpec(capacityCU: ComputeCapacityProfile.defaultCalibrated.spec(for: .kimi, planLabel: nil).normalizedWeeklyRateCU),
        geminiArc: MenuBarArcSpec = MenuBarArcSpec(capacityCU: ComputeCapacityProfile.defaultCalibrated.spec(for: .gemini, planLabel: nil).normalizedWeeklyRateCU),
        chatGPTArc: MenuBarArcSpec = MenuBarArcSpec(capacityCU: ComputeCapacityProfile.defaultCalibrated.spec(for: .chatgpt, planLabel: nil).normalizedWeeklyRateCU),
        coreShape: MenuBarCoreShape = .dotLoading
    ) {
        self.kimiArc = kimiArc
        self.geminiArc = geminiArc
        self.chatGPTArc = chatGPTArc
        self.coreShape = coreShape
    }
}
