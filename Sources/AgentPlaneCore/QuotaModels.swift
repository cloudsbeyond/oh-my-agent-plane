import Foundation

public enum AgentKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case kimi
    case chatgpt
    case gemini

    public var displayName: String {
        switch self {
        case .kimi: return "Kimi"
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }

    public var shortTag: String {
        switch self {
        case .kimi: return "K"
        case .chatgpt: return "C"
        case .gemini: return "G"
        }
    }

    public var localLedgerTag: String {
        switch self {
        case .kimi: return "Code"
        case .chatgpt: return "Codex"
        case .gemini: return "AGY"
        }
    }
}

public enum QuotaWindowKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case hourly
    case daily
    case weekly
    case monthly

    public var sortOrder: Int {
        switch self {
        case .hourly: return 0
        case .daily: return 1
        case .weekly: return 2
        case .monthly: return 3
        }
    }
}

public struct QuotaWindowPolicy: Codable, Equatable, Sendable {
    /// `nil` means auto-detect from upstream without filtering.
    public let allowedKinds: Set<QuotaWindowKind>?

    public static let auto = QuotaWindowPolicy(allowedKinds: nil)

    public init(allowedKinds: Set<QuotaWindowKind>?) {
        self.allowedKinds = allowedKinds
    }

    public static func parse(_ raw: String?, defaultPolicy: QuotaWindowPolicy = .auto) -> QuotaWindowPolicy {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return defaultPolicy
        }
        let lower = raw.lowercased()
        if lower == "auto" {
            return .auto
        }
        var kinds = Set<QuotaWindowKind>()
        for token in PlaneConfigParser.splitWords(lower) {
            switch token {
            case "5h", "hour", "hourly", "burst":
                kinds.insert(.hourly)
            case "day", "daily", "1d", "24h":
                kinds.insert(.daily)
            case "week", "weekly", "7d", "周":
                kinds.insert(.weekly)
            case "month", "monthly", "30d", "月":
                kinds.insert(.monthly)
            default:
                continue
            }
        }
        return kinds.isEmpty ? defaultPolicy : QuotaWindowPolicy(allowedKinds: kinds)
    }

    public func apply(to windows: [QuotaWindow]) -> [QuotaWindow] {
        guard let allowedKinds else { return windows }
        return windows.filter { allowedKinds.contains($0.kind) }
    }
}

public struct PlanQuotaPolicyConfig: Equatable, Sendable {
    public let kimi: QuotaWindowPolicy
    public let chatgpt: QuotaWindowPolicy
    public let gemini: QuotaWindowPolicy

    public init(
        kimi: QuotaWindowPolicy = QuotaWindowPolicy(allowedKinds: [.hourly, .monthly]),
        chatgpt: QuotaWindowPolicy = .auto,
        gemini: QuotaWindowPolicy = .auto
    ) {
        self.kimi = kimi
        self.chatgpt = chatgpt
        self.gemini = gemini
    }

    public static func fromConfigValues(_ values: [String: String]) -> PlanQuotaPolicyConfig {
        PlanQuotaPolicyConfig(
            kimi: QuotaWindowPolicy.parse(
                values["KIMI_QUOTA_WINDOWS"],
                defaultPolicy: QuotaWindowPolicy(allowedKinds: [.hourly, .monthly])
            ),
            chatgpt: QuotaWindowPolicy.parse(values["CHATGPT_QUOTA_WINDOWS"], defaultPolicy: .auto),
            gemini: QuotaWindowPolicy.parse(values["GEMINI_QUOTA_WINDOWS"], defaultPolicy: .auto)
        )
    }

    public func policy(for agent: AgentKind) -> QuotaWindowPolicy {
        switch agent {
        case .kimi: return kimi
        case .chatgpt: return chatgpt
        case .gemini: return gemini
        }
    }
}

public struct QuotaWindow: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: QuotaWindowKind
    public let label: String
    public let durationSeconds: TimeInterval
    public let remainingFraction: Double
    public let resetAt: Date?
    public let detailNote: String?
    public let isHardLimit: Bool

    public init(
        id: String,
        kind: QuotaWindowKind,
        label: String,
        durationSeconds: TimeInterval,
        remainingFraction: Double,
        resetAt: Date?,
        detailNote: String? = nil,
        isHardLimit: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.durationSeconds = max(durationSeconds, 60)
        self.remainingFraction = min(max(remainingFraction, 0.0), 1.0)
        self.resetAt = resetAt
        self.detailNote = detailNote
        self.isHardLimit = isHardLimit
    }

    public var usedFraction: Double {
        min(max(1.0 - remainingFraction, 0.0), 1.0)
    }

    public var remainingPercentInt: Int {
        Int((remainingFraction * 100.0).rounded())
    }
}

public enum AgentQuotaStatus: Codable, Equatable, Sendable {
    case live
    case cached(String)
    case locationBlocked(String)
    case authExpired(String)
    case notLoggedIn
    case error(String)

    public var isHealthyOrUsable: Bool {
        switch self {
        case .live, .cached:
            return true
        case .locationBlocked, .authExpired, .notLoggedIn, .error:
            return false
        }
    }

    public var statusText: String {
        switch self {
        case .live:
            return "实时"
        case .cached(let note):
            return note.isEmpty ? "本地缓存" : note
        case .locationBlocked(let note):
            return note.isEmpty ? "地区受限" : note
        case .authExpired(let note):
            return note.isEmpty ? "登录过期" : note
        case .notLoggedIn:
            return "未登录"
        case .error(let note):
            return note.isEmpty ? "获取失败" : note
        }
    }
}

public struct BurnSample: Codable, Equatable, Sendable {
    public let startTimestamp: Date?
    public let timestamp: Date
    public let dropFraction: Double
    public let windowKind: QuotaWindowKind?

    public init(
        startTimestamp: Date? = nil,
        timestamp: Date,
        dropFraction: Double,
        windowKind: QuotaWindowKind? = nil
    ) {
        self.startTimestamp = startTimestamp
        self.timestamp = timestamp
        self.dropFraction = max(0, dropFraction)
        self.windowKind = windowKind
    }
}

public struct AgentQuotaSnapshot: Codable, Equatable, Sendable, Identifiable {
    public var id: String { agent.rawValue }
    public let agent: AgentKind
    public let planLabel: String?
    public let status: AgentQuotaStatus
    public let windows: [QuotaWindow]
    public let recentDropSamples: [BurnSample]
    public let billingCycle: BillingCycleWindow?
    public let monthlyHistory: ObservedMonthlyHistory
    public let statusDetail: String?
    public let updatedAt: Date

    public init(
        agent: AgentKind,
        planLabel: String?,
        status: AgentQuotaStatus,
        windows: [QuotaWindow],
        recentDropSamples: [BurnSample] = [],
        billingCycle: BillingCycleWindow? = nil,
        monthlyHistory: ObservedMonthlyHistory = ObservedMonthlyHistory(),
        statusDetail: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.agent = agent
        self.planLabel = planLabel
        self.status = status
        self.windows = windows.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
        self.recentDropSamples = recentDropSamples
        self.billingCycle = billingCycle
        self.monthlyHistory = monthlyHistory
        self.statusDetail = statusDetail
        self.updatedAt = updatedAt
    }

    public func withMonthlyContext(cycle: BillingCycleWindow, history: ObservedMonthlyHistory) -> AgentQuotaSnapshot {
        AgentQuotaSnapshot(
            agent: agent,
            planLabel: planLabel,
            status: status,
            windows: windows,
            recentDropSamples: recentDropSamples,
            billingCycle: cycle,
            monthlyHistory: history,
            statusDetail: statusDetail,
            updatedAt: updatedAt
        )
    }

    public func applying(windowPolicy: QuotaWindowPolicy) -> AgentQuotaSnapshot {
        let filtered = windowPolicy.apply(to: windows)
        return AgentQuotaSnapshot(
            agent: agent,
            planLabel: planLabel,
            status: status,
            windows: filtered,
            recentDropSamples: recentDropSamples,
            billingCycle: billingCycle,
            monthlyHistory: monthlyHistory,
            statusDetail: statusDetail,
            updatedAt: updatedAt
        )
    }

    public var tightestHardWindow: QuotaWindow? {
        windows
            .filter(\.isHardLimit)
            .min { lhs, rhs in
                if abs(lhs.remainingFraction - rhs.remainingFraction) > 0.005 {
                    return lhs.remainingFraction < rhs.remainingFraction
                }
                return lhs.durationSeconds < rhs.durationSeconds
            }
    }
}

// MARK: - Date Parsing Helper

public enum QuotaDateParser {
    public static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

// MARK: - Kimi CLI Local Server Parser (`kimi web` -> `GET /api/v1/oauth/usage`)

public enum KimiQuotaParser {
    /// Parses only the non-PII tier name (`data.userInfo.userLevelName`) from `kimi web` `GET /api/v1/oauth/userinfo`.
    public static func parseLocalServerUserLevelName(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let dataDict = (root["data"] as? [String: Any]) ?? root
        let userInfo = (dataDict["userInfo"] as? [String: Any]) ?? (dataDict["user_info"] as? [String: Any])
        guard let raw = (userInfo?["userLevelName"] as? String) ?? (userInfo?["user_level_name"] as? String) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Parses the JSON envelope returned by `kimi web` local server `GET /api/v1/oauth/usage` (zero credential file access).
    public static func parseLocalServerUsageJSON(
        _ data: Data,
        windowPolicy: QuotaWindowPolicy = QuotaWindowPolicy(allowedKinds: [.hourly, .monthly]),
        prefersMonthlySummary: Bool = true,
        detectedTierName: String? = nil,
        now: Date = Date()
    ) throws -> AgentQuotaSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "KimiQuotaParser", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON object"])
        }

        let basePlanLabel: String = {
            let trimmed = detectedTierName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "Kimi Code" : trimmed
        }()

        let payload = (root["data"] as? [String: Any]) ?? root
        if let kind = payload["kind"] as? String, kind == "error" {
            let message = (payload["message"] as? String) ?? "查询失败"
            let statusCode = parseDouble(payload["status"]).map(Int.init) ?? 0
            let lower = message.lowercased()
            let authStatus: AgentQuotaStatus
            if lower.contains("no token") || lower.contains("run /login") {
                authStatus = .notLoggedIn
            } else if statusCode == 401 || lower.contains("authorization failed") || lower.contains("re-login") {
                authStatus = .authExpired("需在 kimi 重新登录")
            } else {
                authStatus = .error("CLI接口错误")
            }
            return AgentQuotaSnapshot(
                agent: .kimi,
                planLabel: basePlanLabel,
                status: authStatus,
                windows: [],
                statusDetail: message,
                updatedAt: now
            )
        }

        var windowsByKey: [String: QuotaWindow] = [:]

        // 1. Sub-window limits (e.g. 5-hour window)
        if let rawLimits = payload["limits"] as? [[String: Any]] {
            for item in rawLimits {
                if let win = parseWireUsageRow(item, defaultKind: .hourly, defaultLabel: "5h", defaultDuration: 5 * 3600) {
                    windowsByKey[win.id] = mergeTighterWindow(existing: windowsByKey[win.id], incoming: win)
                }
            }
        }

        // 2. Primary summary window: kimi-cli injects a fallback 1-week window when upstream omits `window`
        // even for monthly Kimi Code plans; resolve `.monthly` vs `.weekly` using explicit window units + QuotaWindowPolicy.
        if let summary = payload["summary"] as? [String: Any] {
            let summaryIsMonthly: Bool = {
                if let winDict = summary["window"] as? [String: Any] {
                    let classified = classifyWireWindow(winDict, fallback: (.weekly, "周", 7 * 86_400))
                    if classified.0 == .monthly {
                        return true
                    }
                }
                if let allowed = windowPolicy.allowedKinds {
                    if allowed.contains(.monthly) && !allowed.contains(.weekly) {
                        return true
                    }
                    if allowed.contains(.weekly) && !allowed.contains(.monthly) {
                        return false
                    }
                }
                return prefersMonthlySummary
            }()

            if summaryIsMonthly {
                if let win = parseMonthlySummaryRow(summary) {
                    windowsByKey[win.id] = mergeTighterWindow(existing: windowsByKey[win.id], incoming: win)
                }
            } else if let win = parseWireUsageRow(summary, defaultKind: .weekly, defaultLabel: "周", defaultDuration: 7 * 86_400) {
                windowsByKey[win.id] = mergeTighterWindow(existing: windowsByKey[win.id], incoming: win)
            }
        }

        // 3. Monthly / extra_usage booster wallet
        var planLabel = basePlanLabel
        if let extra = payload["extra_usage"] as? [String: Any] {
            if let balanceCents = parseDouble(extra["balance_cents"]), balanceCents > 0 {
                planLabel = String(format: "%@ (+$%.0f)", basePlanLabel, balanceCents / 100.0)
            }
            if (extra["monthly_charge_limit_enabled"] as? Bool) == true,
               let limitCents = parseDouble(extra["monthly_charge_limit_cents"]),
               limitCents > 0,
               let usedCents = parseDouble(extra["monthly_used_cents"])
            {
                let rem = min(max((limitCents - usedCents) / limitCents, 0.0), 1.0)
                let walletWin = QuotaWindow(
                    id: "kimi-monthly",
                    kind: .monthly,
                    label: "月",
                    durationSeconds: 30 * 86_400,
                    remainingFraction: rem,
                    resetAt: nil
                )
                windowsByKey[walletWin.id] = mergeTighterWindow(existing: windowsByKey[walletWin.id], incoming: walletWin)
            }
        }

        let filtered = windowPolicy.apply(to: Array(windowsByKey.values))
        return AgentQuotaSnapshot(
            agent: .kimi,
            planLabel: planLabel,
            status: .live,
            windows: filtered,
            updatedAt: now
        )
    }

    private static func parseMonthlySummaryRow(_ row: [String: Any]) -> QuotaWindow? {
        guard let limit = parseDouble(row["limit"]), limit > 0 else { return nil }
        let remainingFraction: Double
        if let remaining = parseDouble(row["remaining"]) {
            remainingFraction = min(max(remaining / limit, 0.0), 1.0)
        } else if let used = parseDouble(row["used"]) {
            remainingFraction = min(max((limit - used) / limit, 0.0), 1.0)
        } else {
            return nil
        }

        // Only trust upstream summary reset_at when its wire window genuinely classifies as `.monthly`.
        // On tiers like Moderato, kimi-cli injects an inactive 1-week stub (e.g. used: 0, reset_at: +2d).
        let isExplicitMonthlyWindow: Bool = {
            if let winDict = row["window"] as? [String: Any] {
                return classifyWireWindow(winDict, fallback: (.weekly, "周", 7 * 86_400)).0 == .monthly
            }
            return false
        }()
        let resetRaw = (row["reset_at"] as? String) ?? (row["resetAt"] as? String) ?? (row["resetTime"] as? String)
        let resetAt: Date? = isExplicitMonthlyWindow ? QuotaDateParser.parseISO8601(resetRaw) : nil
        let monthDuration: TimeInterval = {
            guard let resetAt else { return 30 * 86_400 }
            let cal = Calendar(identifier: .gregorian)
            if let prev = cal.date(byAdding: .month, value: -1, to: resetAt) {
                return max(resetAt.timeIntervalSince(prev), 28 * 86_400)
            }
            return 30 * 86_400
        }()

        return QuotaWindow(
            id: "kimi-monthly",
            kind: .monthly,
            label: "月",
            durationSeconds: monthDuration,
            remainingFraction: remainingFraction,
            resetAt: resetAt
        )
    }

    private static func parseWireUsageRow(
        _ row: [String: Any],
        defaultKind: QuotaWindowKind,
        defaultLabel: String,
        defaultDuration: TimeInterval
    ) -> QuotaWindow? {
        guard let limit = parseDouble(row["limit"]), limit > 0 else { return nil }
        let remainingFraction: Double
        if let remaining = parseDouble(row["remaining"]) {
            remainingFraction = min(max(remaining / limit, 0.0), 1.0)
        } else if let used = parseDouble(row["used"]) {
            remainingFraction = min(max((limit - used) / limit, 0.0), 1.0)
        } else {
            return nil
        }

        let (kind, label, duration) = classifyWireWindow(
            row["window"] as? [String: Any],
            fallback: (defaultKind, defaultLabel, defaultDuration)
        )
        let resetRaw = (row["reset_at"] as? String) ?? (row["resetAt"] as? String) ?? (row["resetTime"] as? String)
        let resetAt = QuotaDateParser.parseISO8601(resetRaw)

        return QuotaWindow(
            id: "kimi-\(kind.rawValue)",
            kind: kind,
            label: label,
            durationSeconds: duration,
            remainingFraction: remainingFraction,
            resetAt: resetAt
        )
    }

    private static func classifyWireWindow(
        _ windowDict: [String: Any]?,
        fallback: (QuotaWindowKind, String, TimeInterval)
    ) -> (QuotaWindowKind, String, TimeInterval) {
        guard let windowDict,
              let duration = parseDouble(windowDict["duration"]),
              duration > 0,
              let unit = (windowDict["unit"] as? String) ?? (windowDict["timeUnit"] as? String)
        else {
            return fallback
        }
        let seconds: TimeInterval
        switch unit.lowercased() {
        case "minute", "time_unit_minute":
            seconds = duration * 60
        case "hour", "time_unit_hour":
            seconds = duration * 3600
        case "day", "time_unit_day":
            seconds = duration * 86_400
        case "week", "time_unit_week":
            seconds = duration * 7 * 86_400
        case "month", "time_unit_month":
            seconds = duration * 30 * 86_400
        default:
            return fallback
        }
        if seconds <= 12 * 3600 {
            let hours = max(1, Int((seconds / 3600.0).rounded()))
            return (.hourly, "\(hours)h", seconds)
        } else if seconds <= 2 * 86_400 {
            return (.daily, "日", seconds)
        } else if seconds <= 10 * 86_400 {
            return (.weekly, "周", seconds)
        } else {
            return (.monthly, "月", seconds)
        }
    }

    private static func mergeTighterWindow(existing: QuotaWindow?, incoming: QuotaWindow) -> QuotaWindow {
        guard let existing else { return incoming }
        let tighter = min(existing.remainingFraction, incoming.remainingFraction)
        return QuotaWindow(
            id: incoming.id,
            kind: incoming.kind,
            label: incoming.label,
            durationSeconds: incoming.durationSeconds,
            remainingFraction: tighter,
            resetAt: incoming.resetAt ?? existing.resetAt,
            detailNote: incoming.detailNote ?? existing.detailNote,
            isHardLimit: incoming.isHardLimit
        )
    }

    private static func parseDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}

// MARK: - ChatGPT / Codex CLI RPC Parser (`codex app-server` `account/rateLimits/read` & session JSONL fallback)

public enum ChatGPTQuotaParser {
    /// Parses the JSON-RPC response from `codex app-server` method `account/rateLimits/read` (zero credential file access).
    public static func parseAppServerRateLimitsJSON(_ data: Data, now: Date = Date()) throws -> AgentQuotaSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ChatGPTQuotaParser", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON object"])
        }

        if let rpcError = root["error"] as? [String: Any] {
            let msg = (rpcError["message"] as? String) ?? "Codex RPC error"
            let lower = msg.lowercased()
            let status: AgentQuotaStatus = (lower.contains("login") || lower.contains("auth") || lower.contains("unauthorized"))
                ? .authExpired("需在 codex 重新登录")
                : .error("RPC查询失败")
            return AgentQuotaSnapshot(
                agent: .chatgpt,
                planLabel: "ChatGPT",
                status: status,
                windows: [],
                statusDetail: msg,
                updatedAt: now
            )
        }

        let result = (root["result"] as? [String: Any]) ?? root
        guard let rateLimits = (result["rateLimits"] as? [String: Any]) ?? (result["rate_limits"] as? [String: Any]) else {
            return AgentQuotaSnapshot(
                agent: .chatgpt,
                planLabel: "ChatGPT",
                status: .notLoggedIn,
                windows: [],
                updatedAt: now
            )
        }

        let planRaw = (rateLimits["planType"] as? String) ?? (rateLimits["plan_type"] as? String)
        let planLabel = formatPlanName(planRaw)
        let reachedType = (rateLimits["rateLimitReachedType"] as? String) ?? (rateLimits["rate_limit_reached_type"] as? String)
        let isLimitReached = (reachedType != nil && !reachedType!.isEmpty)

        var windows: [QuotaWindow] = []
        if let primary = rateLimits["primary"] as? [String: Any],
           let win = parseRPCWindow(
               primary,
               idPrefix: "chatgpt-primary",
               forceZeroIf: isLimitReached && (rateLimits["secondary"] == nil || (rateLimits["secondary"] is NSNull))
           )
        {
            windows.append(win)
        }
        if let secondary = rateLimits["secondary"] as? [String: Any],
           let win = parseRPCWindow(secondary, idPrefix: "chatgpt-secondary", forceZeroIf: false)
        {
            windows.append(win)
        }

        return AgentQuotaSnapshot(
            agent: .chatgpt,
            planLabel: planLabel,
            status: .live,
            windows: deduplicateWindows(windows),
            updatedAt: now
        )
    }

    public static func parseSessionJSONLLines(_ lines: [String], now: Date = Date()) -> AgentQuotaSnapshot? {
        for line in lines.reversed() {
            guard line.contains("rate_limits"),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  let rl = payload["rate_limits"] as? [String: Any]
            else { continue }

            var windows: [QuotaWindow] = []
            if let primary = rl["primary"] as? [String: Any],
               let win = parseRPCWindow(primary, idPrefix: "chatgpt-primary", forceZeroIf: false)
            {
                windows.append(win)
            }
            if let secondary = rl["secondary"] as? [String: Any],
               let win = parseRPCWindow(secondary, idPrefix: "chatgpt-secondary", forceZeroIf: false)
            {
                windows.append(win)
            }
            guard !windows.isEmpty else { continue }
            let planLabel = formatPlanName((rl["plan_type"] as? String) ?? (rl["planType"] as? String))
            return AgentQuotaSnapshot(
                agent: .chatgpt,
                planLabel: planLabel,
                status: .cached("会话日志"),
                windows: deduplicateWindows(windows),
                updatedAt: now
            )
        }
        return nil
    }

    private static func parseRPCWindow(_ dict: [String: Any], idPrefix: String, forceZeroIf: Bool) -> QuotaWindow? {
        guard let usedPercent = parseDouble(dict["usedPercent"]) ?? parseDouble(dict["used_percent"]) else {
            return nil
        }
        let mins = parseDouble(dict["windowDurationMins"])
            ?? parseDouble(dict["window_minutes"])
            ?? 10_080
        let seconds = mins * 60.0
        let resetTS = parseDouble(dict["resetsAt"]) ?? parseDouble(dict["resets_at"])
        let resetAt = resetTS.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        let remaining = forceZeroIf ? 0.0 : min(max(1.0 - (usedPercent / 100.0), 0.0), 1.0)
        let (kind, label) = classifyDuration(seconds)
        return QuotaWindow(
            id: "\(idPrefix)-\(kind.rawValue)",
            kind: kind,
            label: label,
            durationSeconds: seconds,
            remainingFraction: remaining,
            resetAt: resetAt
        )
    }

    private static func classifyDuration(_ seconds: TimeInterval) -> (QuotaWindowKind, String) {
        if seconds <= 12 * 3600 {
            let hours = max(1, Int((seconds / 3600.0).rounded()))
            return (.hourly, "\(hours)h")
        } else if seconds <= 2 * 86_400 {
            return (.daily, "日")
        } else if seconds <= 10 * 86_400 {
            return (.weekly, "周")
        } else {
            return (.monthly, "月")
        }
    }

    private static func deduplicateWindows(_ windows: [QuotaWindow]) -> [QuotaWindow] {
        var byKind: [QuotaWindowKind: QuotaWindow] = [:]
        for w in windows {
            if let existing = byKind[w.kind] {
                if w.remainingFraction < existing.remainingFraction {
                    byKind[w.kind] = w
                }
            } else {
                byKind[w.kind] = w
            }
        }
        return byKind.values.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
    }

    public static func formatPlanName(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "prolite", "pro_lite": return "Pro Lite"
        case "pro": return "Pro"
        case "plus": return "Plus"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        default: return raw.capitalized
        }
    }

    private static func parseDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }
}

// MARK: - Gemini / Antigravity Parser (`agy usage` CLI + non-secret local telemetry ledgers)

public struct GeminiUsageCLIParseResult: Equatable, Sendable {
    public let windows: [QuotaWindow]
    public let isLocationBlocked: Bool
    public let errorMessage: String?

    public init(windows: [QuotaWindow], isLocationBlocked: Bool, errorMessage: String?) {
        self.windows = windows
        self.isLocationBlocked = isLocationBlocked
        self.errorMessage = errorMessage
    }
}

public enum GeminiQuotaParser {
    public static func parseAgyUsageOutput(_ output: String) -> GeminiUsageCLIParseResult {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("not currently available in your location")
            || lower.contains("eligibility check failed")
        {
            return GeminiUsageCLIParseResult(
                windows: [],
                isLocationBlocked: true,
                errorMessage: "当前出口地区不支持 Antigravity"
            )
        }

        var windows: [QuotaWindow] = []
        for rawLine in trimmed.split(whereSeparator: \.isNewline) {
            let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard cols.count >= 3 else { continue }
            let groupName = cols[0].lowercased()
            guard groupName.contains("gemini") else { continue }
            let limitLabel = cols[1].lowercased()
            let percentRaw = cols[2].replacingOccurrences(of: "%", with: "")
            guard let pct = Double(percentRaw) else { continue }
            let resetAt = cols.count >= 4 ? QuotaDateParser.parseISO8601(cols[3]) : nil

            if limitLabel.contains("five hour") || limitLabel.contains("5 hour") || limitLabel.contains("hour") {
                windows.append(QuotaWindow(
                    id: "gemini-5h",
                    kind: .hourly,
                    label: "5h",
                    durationSeconds: 5 * 3600,
                    remainingFraction: pct / 100.0,
                    resetAt: resetAt
                ))
            } else if limitLabel.contains("weekly") || limitLabel.contains("week") {
                windows.append(QuotaWindow(
                    id: "gemini-weekly",
                    kind: .weekly,
                    label: "周",
                    durationSeconds: 7 * 86_400,
                    remainingFraction: pct / 100.0,
                    resetAt: resetAt
                ))
            } else if limitLabel.contains("monthly") || limitLabel.contains("month") {
                windows.append(QuotaWindow(
                    id: "gemini-monthly",
                    kind: .monthly,
                    label: "月",
                    durationSeconds: 30 * 86_400,
                    remainingFraction: pct / 100.0,
                    resetAt: resetAt
                ))
            }
        }

        if windows.isEmpty && !trimmed.isEmpty {
            return GeminiUsageCLIParseResult(windows: [], isLocationBlocked: false, errorMessage: trimmed)
        }
        return GeminiUsageCLIParseResult(windows: windows, isLocationBlocked: false, errorMessage: nil)
    }

    public static func parseLocalQuotaCycles(_ data: Data) -> (weeklyWindow: QuotaWindow?, samples: [BurnSample]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = root["accounts"] as? [String: Any]
        else {
            return (nil, [])
        }

        for (_, accountVal) in accounts {
            guard let accountDict = accountVal as? [String: Any],
                  let groups = accountDict["groups"] as? [String: Any],
                  let gemini = groups["gemini-models"] as? [String: Any]
            else { continue }

            let remaining = parseDouble(gemini["lastRemainingFraction"])
            let resetAt: Date? = {
                if let iso = gemini["lastResetTime"] as? String, let d = QuotaDateParser.parseISO8601(iso) {
                    return d
                }
                if let ms = parseDouble(gemini["lastResetMs"]), ms > 0 {
                    return Date(timeIntervalSince1970: ms / 1000.0)
                }
                return nil
            }()

            var samples: [BurnSample] = []
            if let rawSamples = gemini["dropSamples"] as? [[String: Any]] {
                for s in rawSamples {
                    if let d = parseDouble(s["d"]), let ts = parseDouble(s["ts"]), d > 0, ts > 0 {
                        samples.append(BurnSample(
                            startTimestamp: nil,
                            timestamp: Date(timeIntervalSince1970: ts / 1000.0),
                            dropFraction: d,
                            windowKind: nil
                        ))
                    }
                }
            }

            let window = remaining.map {
                QuotaWindow(
                    id: "gemini-weekly",
                    kind: .weekly,
                    label: "周",
                    durationSeconds: 7 * 86_400,
                    remainingFraction: $0,
                    resetAt: resetAt
                )
            }
            return (window, samples)
        }
        return (nil, [])
    }

    public static func parsePlanTierName(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let planStatus = root["planStatus"] as? [String: Any]
        else {
            return nil
        }
        if let tierName = planStatus["tierName"] as? String, !tierName.isEmpty {
            return tierName
                .replacingOccurrences(of: "Google AI ", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return planStatus["planName"] as? String
    }

    public static func combine(
        cliResult: GeminiUsageCLIParseResult?,
        localCyclesData: Data?,
        archiveData: Data?,
        now: Date = Date()
    ) -> AgentQuotaSnapshot {
        let planLabel = archiveData.flatMap { parsePlanTierName($0) } ?? "Gemini"
        let local: (weeklyWindow: QuotaWindow?, samples: [BurnSample]) = localCyclesData.map { parseLocalQuotaCycles($0) } ?? (nil, [])

        if let cliResult {
            if cliResult.isLocationBlocked {
                var fallbackWindows: [QuotaWindow] = []
                if let w = local.weeklyWindow { fallbackWindows.append(w) }
                return AgentQuotaSnapshot(
                    agent: .gemini,
                    planLabel: planLabel,
                    status: .locationBlocked("CLI地区受限"),
                    windows: fallbackWindows,
                    recentDropSamples: local.samples,
                    statusDetail: "agy CLI 出口受限（googleapis 未走合规节点），已回退本地账本",
                    updatedAt: now
                )
            }
            if !cliResult.windows.isEmpty {
                return AgentQuotaSnapshot(
                    agent: .gemini,
                    planLabel: planLabel,
                    status: .live,
                    windows: cliResult.windows,
                    recentDropSamples: local.samples,
                    updatedAt: now
                )
            }
        }

        if let weekly = local.weeklyWindow {
            return AgentQuotaSnapshot(
                agent: .gemini,
                planLabel: planLabel,
                status: .cached("本地账本"),
                windows: [weekly],
                recentDropSamples: local.samples,
                statusDetail: cliResult.flatMap(\.errorMessage),
                updatedAt: now
            )
        }

        if let msg = cliResult?.errorMessage, !msg.isEmpty {
            return AgentQuotaSnapshot(
                agent: .gemini,
                planLabel: planLabel,
                status: .error("查询失败"),
                windows: [],
                statusDetail: msg,
                updatedAt: now
            )
        }

        return AgentQuotaSnapshot(
            agent: .gemini,
            planLabel: planLabel,
            status: .notLoggedIn,
            windows: [],
            updatedAt: now
        )
    }

    private static func parseDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }
}
