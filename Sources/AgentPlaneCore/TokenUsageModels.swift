import Foundation
import SQLite3

// MARK: - 7-Agent Local Client Enumeration & Telemetry Availability

public enum TokenClientKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case antigravity = "antigravity"
    case codex = "codex"
    case dsh = "dsh"
    case kimiCode = "kimi-code"
    case trae = "trae"
    case traeCN = "trae-cn"
    case doubaoWork = "doubaowork"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .dsh: return "DSH"
        case .kimiCode: return "Kimi Code"
        case .trae: return "Trae"
        case .traeCN: return "Trae CN"
        case .doubaoWork: return "DoubaoWork"
        }
    }

    public var shortTag: String {
        switch self {
        case .antigravity: return "AGY"
        case .codex: return "Codex"
        case .dsh: return "DSH"
        case .kimiCode: return "Kimi"
        case .trae: return "Trae"
        case .traeCN: return "TraeCN"
        case .doubaoWork: return "Doubao"
        }
    }
}

public enum ClientTelemetryAvailability: Codable, Equatable, Sendable {
    /// Non-secret plaintext numeric token ledger available locally.
    case available
    /// Client installed locally, but conversation DB is SQLCipher-encrypted or trajectory omits token counters.
    case encryptedOrUnavailable(String)
    /// Client directory not detected on this machine.
    case notInstalled

    public var isReadable: Bool {
        if case .available = self { return true }
        return false
    }

    public var compactBadge: String {
        switch self {
        case .available: return "可统计"
        case .encryptedOrUnavailable: return "本地库加密 / 无明文Token账本"
        case .notInstalled: return "未安装"
        }
    }

    public var detailReason: String {
        switch self {
        case .available:
            return "已接入本地非敏感数值 Token 账本"
        case .encryptedOrUnavailable(let note):
            return note
        case .notInstalled:
            return "未在本机检测到该客户端数据目录"
        }
    }
}

// MARK: - Token Bucket & Rolling-Only Period Definitions

public struct TokenBucket: Codable, Equatable, Sendable {
    public let uncachedInputTokens: Int64
    public let cachedInputTokens: Int64
    public let outputTokens: Int64

    public init(
        uncachedInputTokens: Int64 = 0,
        cachedInputTokens: Int64 = 0,
        outputTokens: Int64 = 0
    ) {
        self.uncachedInputTokens = max(0, uncachedInputTokens)
        self.cachedInputTokens = max(0, cachedInputTokens)
        self.outputTokens = max(0, outputTokens)
    }

    public static let zero = TokenBucket()

    public var totalTokens: Int64 {
        uncachedInputTokens + cachedInputTokens + outputTokens
    }

    /// Weighted tokens aligned with ComputeCapacityProfile (`1.0*uncached + 0.1*cached + 4.0*output`).
    public var weightedTokens: Double {
        Double(uncachedInputTokens) * 1.0
            + Double(cachedInputTokens) * 0.1
            + Double(outputTokens) * 4.0
    }

    /// Equivalent Normalized Compute Units (`1 CU = 10M Weighted Tokens`).
    public var equivalentCU: Double {
        weightedTokens / 10_000_000.0
    }

    public var isEmpty: Bool {
        totalTokens <= 0
    }

    public static func + (lhs: TokenBucket, rhs: TokenBucket) -> TokenBucket {
        TokenBucket(
            uncachedInputTokens: lhs.uncachedInputTokens + rhs.uncachedInputTokens,
            cachedInputTokens: lhs.cachedInputTokens + rhs.cachedInputTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens
        )
    }

    /// Compact max-5-char token formatter (`0`, `95.8K`, `86.2M`, `232M`, `16.9B`).
    public static func formatCompact(_ tokens: Int64) -> String {
        let v = max(0, tokens)
        if v == 0 { return "0" }
        if v < 1_000 { return "\(v)" }
        if v < 1_000_000 {
            let k = Double(v) / 1_000.0
            return k >= 99.95 ? String(format: "%.0fK", k) : String(format: "%.1fK", k)
        }
        if v < 1_000_000_000 {
            let m = Double(v) / 1_000_000.0
            return m >= 99.95 ? String(format: "%.0fM", m) : String(format: "%.1fM", m)
        }
        let b = Double(v) / 1_000_000_000.0
        if b >= 99.95 {
            return String(format: "%.0fB", b)
        } else if b >= 9.995 {
            return String(format: "%.1fB", b)
        }
        return String(format: "%.2fB", b)
    }
}

/// Rolling-only periods (calendar week/month intentionally omitted per user requirement) + all-time retained total.
public enum TokenPeriodKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case today
    case yesterday
    case rolling7d
    case rolling30d
    case allTime

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .today: return "今日"
        case .yesterday: return "昨日"
        case .rolling7d: return "近7d"
        case .rolling30d: return "近30d"
        case .allTime: return "累计"
        }
    }

    public var fullLabel: String {
        switch self {
        case .today: return "今日(当天)"
        case .yesterday: return "昨日(全天)"
        case .rolling7d: return "近7d(滚动)"
        case .rolling30d: return "近30d(滚动)"
        case .allTime: return "历史累计"
        }
    }
}

public struct DailyTokenPoint: Codable, Equatable, Sendable, Identifiable {
    public let id: String // yyyy-MM-dd
    public let date: Date
    public let dateLabel: String // MM/dd
    public let yearMonthLabel: String // yy/MM
    public let isFirstOfMonth: Bool
    public let weekdayLabel: String // 周一..周日
    public let isWorkday: Bool
    public let byClient: [String: TokenBucket]

    public init(
        id: String,
        date: Date,
        dateLabel: String,
        yearMonthLabel: String,
        isFirstOfMonth: Bool,
        weekdayLabel: String,
        isWorkday: Bool,
        byClient: [TokenClientKind: TokenBucket]
    ) {
        self.id = id
        self.date = date
        self.dateLabel = dateLabel
        self.yearMonthLabel = yearMonthLabel
        self.isFirstOfMonth = isFirstOfMonth
        self.weekdayLabel = weekdayLabel
        self.isWorkday = isWorkday
        var raw: [String: TokenBucket] = [:]
        for (k, v) in byClient where !v.isEmpty {
            raw[k.rawValue] = v
        }
        self.byClient = raw
    }

    public var total: TokenBucket {
        byClient.values.reduce(.zero, +)
    }

    public func bucket(for client: TokenClientKind?) -> TokenBucket {
        guard let client else { return total }
        return byClient[client.rawValue] ?? .zero
    }
}

public struct TokenPeriodSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: String { period.rawValue }
    public let period: TokenPeriodKind
    public let rangeLabel: String
    public let startDateKey: String
    public let endDateKey: String
    public let dayCount: Int
    public let byClient: [String: TokenBucket]

    public init(
        period: TokenPeriodKind,
        rangeLabel: String,
        startDateKey: String,
        endDateKey: String,
        dayCount: Int,
        byClient: [TokenClientKind: TokenBucket]
    ) {
        self.period = period
        self.rangeLabel = rangeLabel
        self.startDateKey = startDateKey
        self.endDateKey = endDateKey
        self.dayCount = max(1, dayCount)
        var raw: [String: TokenBucket] = [:]
        for (k, v) in byClient where !v.isEmpty {
            raw[k.rawValue] = v
        }
        self.byClient = raw
    }

    public var total: TokenBucket {
        byClient.values.reduce(.zero, +)
    }

    public func bucket(for client: TokenClientKind?) -> TokenBucket {
        guard let client else { return total }
        return byClient[client.rawValue] ?? .zero
    }
}

public struct TokenUsageReport: Codable, Equatable, Sendable {
    public let periods: [TokenPeriodSummary]
    /// Full continuous daily historical series from earliest observed date through today (oldest -> today).
    public let dailyTrend: [DailyTokenPoint]
    /// Per-client local telemetry availability across all 7 registered agents.
    public let clientAvailability: [String: ClientTelemetryAvailability]

    public init(
        periods: [TokenPeriodSummary] = [],
        dailyTrend: [DailyTokenPoint] = [],
        clientAvailability: [TokenClientKind: ClientTelemetryAvailability] = [:]
    ) {
        self.periods = periods
        self.dailyTrend = dailyTrend
        var raw: [String: ClientTelemetryAvailability] = [:]
        for (k, v) in clientAvailability {
            raw[k.rawValue] = v
        }
        self.clientAvailability = raw
    }

    public static let empty = TokenUsageReport()

    public func summary(for kind: TokenPeriodKind) -> TokenPeriodSummary? {
        periods.first { $0.period == kind }
    }

    public func availability(for client: TokenClientKind) -> ClientTelemetryAvailability {
        clientAvailability[client.rawValue] ?? .available
    }

    public var historySpanLabel: String {
        guard let first = dailyTrend.first, let last = dailyTrend.last else {
            return "--"
        }
        return "\(first.dateLabel)→\(last.dateLabel)"
    }

    /// Instantaneously updates `DailyTokenPoint.isWorkday` flags when `WORKDAYS` changes without re-scanning session files.
    public func recomputingWorkdays(_ workdays: Set<Int>, timeZone: TimeZone) -> TokenUsageReport {
        guard !dailyTrend.isEmpty else { return self }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let updatedTrend = dailyTrend.map { pt -> DailyTokenPoint in
            let wk = cal.component(.weekday, from: pt.date)
            let isoWk = (wk == 1) ? 7 : (wk - 1)
            var typed: [TokenClientKind: TokenBucket] = [:]
            for c in TokenClientKind.allCases {
                let b = pt.bucket(for: c)
                if !b.isEmpty { typed[c] = b }
            }
            return DailyTokenPoint(
                id: pt.id,
                date: pt.date,
                dateLabel: pt.dateLabel,
                yearMonthLabel: pt.yearMonthLabel,
                isFirstOfMonth: pt.isFirstOfMonth,
                weekdayLabel: pt.weekdayLabel,
                isWorkday: workdays.contains(isoWk),
                byClient: typed
            )
        }
        var typedAvail: [TokenClientKind: ClientTelemetryAvailability] = [:]
        for c in TokenClientKind.allCases {
            typedAvail[c] = availability(for: c)
        }
        return TokenUsageReport(periods: periods, dailyTrend: updatedTrend, clientAvailability: typedAvail)
    }
}

// MARK: - Incremental Per-File Cache & Permanent Daily Historical Ledger

public struct CachedSessionTokenEntry: Codable, Equatable, Sendable {
    public let mtimeMs: Int64
    public let fileSize: UInt64
    public let dailyBuckets: [String: TokenBucket]

    public init(mtimeMs: Int64, fileSize: UInt64, dailyBuckets: [String: TokenBucket]) {
        self.mtimeMs = mtimeMs
        self.fileSize = fileSize
        self.dailyBuckets = dailyBuckets
    }
}

public struct TokenUsageFileCache: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let timeZoneIdentifier: String
    /// Keyed by relative identifier (`codex:sessions/...`, `dsh:sessions/...`, etc.) — never stores personal home paths.
    public var entries: [String: CachedSessionTokenEntry]

    public init(
        schemaVersion: Int = 3,
        timeZoneIdentifier: String = TimeZone.current.identifier,
        entries: [String: CachedSessionTokenEntry] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.timeZoneIdentifier = timeZoneIdentifier
        self.entries = entries
    }

    public static func load(from url: URL, expectedTimeZoneIdentifier: String = TimeZone.current.identifier) -> TokenUsageFileCache {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(TokenUsageFileCache.self, from: data),
              decoded.schemaVersion == 3,
              decoded.timeZoneIdentifier == expectedTimeZoneIdentifier
        else {
            return TokenUsageFileCache(timeZoneIdentifier: expectedTimeZoneIdentifier)
        }
        return decoded
    }

    public func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Permanently retains aggregated daily numeric TokenBuckets per client so historical days survive upstream session log rotation.
public struct PersistentDailyTokenLedger: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    /// `client.rawValue` -> `"yyyy-MM-dd"` -> `TokenBucket`
    public var clients: [String: [String: TokenBucket]]

    public init(schemaVersion: Int = 1, clients: [String: [String: TokenBucket]] = [:]) {
        self.schemaVersion = schemaVersion
        self.clients = clients
    }

    public static func load(from url: URL) -> PersistentDailyTokenLedger {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PersistentDailyTokenLedger.self, from: data),
              decoded.schemaVersion == 1
        else {
            return PersistentDailyTokenLedger()
        }
        return decoded
    }

    public func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Merges freshly scanned exact daily buckets and coarse SQLite rotated-thread backfill into the persistent ledger.
    /// Exact `.jsonl` buckets update monotonically; coarse SQLite backfill only fills days not already captured from exact logs.
    public mutating func merge(
        fresh: [TokenClientKind: [String: TokenBucket]],
        sqliteBackfill: [TokenClientKind: [String: TokenBucket]] = [:]
    ) -> [TokenClientKind: [String: TokenBucket]] {
        var mergedResult: [TokenClientKind: [String: TokenBucket]] = [:]
        for client in TokenClientKind.allCases {
            var storedMap = clients[client.rawValue] ?? [:]
            let freshMap = fresh[client] ?? [:]
            for (dayKey, freshBucket) in freshMap where !freshBucket.isEmpty {
                if let existing = storedMap[dayKey] {
                    if freshBucket.totalTokens > existing.totalTokens
                        || (freshBucket.totalTokens == existing.totalTokens && freshBucket.outputTokens >= existing.outputTokens)
                    {
                        storedMap[dayKey] = freshBucket
                    }
                } else {
                    storedMap[dayKey] = freshBucket
                }
            }
            if let backfillMap = sqliteBackfill[client] {
                for (dayKey, backfillBucket) in backfillMap where !backfillBucket.isEmpty {
                    // Only backfill historical days absent from the exact ledger so rotated multi-day threads never inflate recorded days
                    if storedMap[dayKey] == nil {
                        storedMap[dayKey] = backfillBucket
                    }
                }
            }
            if !storedMap.isEmpty {
                clients[client.rawValue] = storedMap
            }
            mergedResult[client] = storedMap
        }
        return mergedResult
    }
}

// MARK: - 7-Agent Full-History Collector

public enum LocalTokenUsageCollector {
    public static func buildReport(
        dailyByClient: [TokenClientKind: [String: TokenBucket]],
        availability: [TokenClientKind: ClientTelemetryAvailability] = [:],
        workdays: Set<Int> = [1, 2, 3, 4, 5],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> TokenUsageReport {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        let keyFmt = DateFormatter()
        keyFmt.calendar = cal
        keyFmt.timeZone = timeZone
        keyFmt.dateFormat = "yyyy-MM-dd"

        let shortFmt = DateFormatter()
        shortFmt.calendar = cal
        shortFmt.timeZone = timeZone
        shortFmt.dateFormat = "MM/dd"

        let ymFmt = DateFormatter()
        ymFmt.calendar = cal
        ymFmt.timeZone = timeZone
        ymFmt.dateFormat = "yy/MM"

        let todayStart = cal.startOfDay(for: now)
        let todayKey = keyFmt.string(from: todayStart)
        let yesterdayStart = cal.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
        let rolling7dStart = cal.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        let rolling30dStart = cal.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart

        // Determine earliest historical day across all clients (at least 30 days back so trend always has a clean window)
        var earliestDate = rolling30dStart
        for clientMap in dailyByClient.values {
            for (dayKey, bucket) in clientMap where !bucket.isEmpty && dayKey <= todayKey {
                if let parsed = keyFmt.date(from: dayKey) {
                    let dayStart = cal.startOfDay(for: parsed)
                    if dayStart < earliestDate {
                        earliestDate = dayStart
                    }
                }
            }
        }

        func sumRange(from startDay: Date, to endDay: Date, period: TokenPeriodKind) -> TokenPeriodSummary {
            let startKey = keyFmt.string(from: startDay)
            let endKey = keyFmt.string(from: endDay)
            var sums: [TokenClientKind: TokenBucket] = [:]
            for client in TokenClientKind.allCases {
                guard let map = dailyByClient[client] else { continue }
                var acc = TokenBucket.zero
                for (dayKey, bucket) in map where dayKey >= startKey && dayKey <= endKey {
                    acc = acc + bucket
                }
                if !acc.isEmpty {
                    sums[client] = acc
                }
            }
            let daySpan = max(1, (cal.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1)
            let rLabel: String = {
                if startKey == endKey {
                    return shortFmt.string(from: startDay)
                }
                let sy = cal.component(.year, from: startDay)
                let ey = cal.component(.year, from: endDay)
                if sy != ey {
                    return "\(ymFmt.string(from: startDay))→\(ymFmt.string(from: endDay))"
                }
                return "\(shortFmt.string(from: startDay))→\(shortFmt.string(from: endDay))"
            }()
            return TokenPeriodSummary(
                period: period,
                rangeLabel: rLabel,
                startDateKey: startKey,
                endDateKey: endKey,
                dayCount: daySpan,
                byClient: sums
            )
        }

        let periods: [TokenPeriodSummary] = [
            sumRange(from: todayStart, to: todayStart, period: .today),
            sumRange(from: yesterdayStart, to: yesterdayStart, period: .yesterday),
            sumRange(from: rolling7dStart, to: todayStart, period: .rolling7d),
            sumRange(from: rolling30dStart, to: todayStart, period: .rolling30d),
            sumRange(from: earliestDate, to: todayStart, period: .allTime),
        ]

        let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        var trend: [DailyTokenPoint] = []
        var cursor = earliestDate
        while cursor <= todayStart {
            let k = keyFmt.string(from: cursor)
            let wk = cal.component(.weekday, from: cursor)
            let isoWk = (wk == 1) ? 7 : (wk - 1)
            let wkLabel = weekdayNames[max(0, min(6, wk - 1))]
            let isFirst = cal.component(.day, from: cursor) == 1
            var perClient: [TokenClientKind: TokenBucket] = [:]
            for client in TokenClientKind.allCases {
                if let b = dailyByClient[client]?[k], !b.isEmpty {
                    perClient[client] = b
                }
            }
            trend.append(DailyTokenPoint(
                id: k,
                date: cursor,
                dateLabel: shortFmt.string(from: cursor),
                yearMonthLabel: ymFmt.string(from: cursor),
                isFirstOfMonth: isFirst,
                weekdayLabel: wkLabel,
                isWorkday: workdays.contains(isoWk),
                byClient: perClient
            ))
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        var resolvedAvail: [TokenClientKind: ClientTelemetryAvailability] = [:]
        for client in TokenClientKind.allCases {
            resolvedAvail[client] = availability[client] ?? .available
        }

        return TokenUsageReport(
            periods: periods,
            dailyTrend: trend,
            clientAvailability: resolvedAvail
        )
    }

    public static func collect(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        kimiHome: URL,
        codexHome: URL,
        geminiAgyHome: URL,
        dshHome: URL? = nil,
        traeHome: URL? = nil,
        traeCNHome: URL? = nil,
        doubaoWorkAppSupport: URL? = nil,
        cacheFileURL: URL?,
        ledgerFileURL: URL?,
        workdays: Set<Int> = [1, 2, 3, 4, 5],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> TokenUsageReport {
        let resolvedDSHHome = dshHome ?? homeDirectory.appendingPathComponent(".dsh")
        let resolvedTraeHome = traeHome ?? homeDirectory.appendingPathComponent(".trae")
        let resolvedTraeCNHome = traeCNHome ?? homeDirectory.appendingPathComponent(".trae-cn")
        let resolvedTraeCNAppSupport = homeDirectory.appendingPathComponent("Library/Application Support/Trae CN")
        let resolvedDoubaoAppSupport = doubaoWorkAppSupport ?? homeDirectory.appendingPathComponent("Library/Application Support/DoubaoWork")

        let priorCache = cacheFileURL.map { TokenUsageFileCache.load(from: $0, expectedTimeZoneIdentifier: timeZone.identifier) }
            ?? TokenUsageFileCache(timeZoneIdentifier: timeZone.identifier)
        var nextEntries: [String: CachedSessionTokenEntry] = [:]
        var cacheDirty = false

        var freshByClient: [TokenClientKind: [String: TokenBucket]] = [:]
        var sqliteBackfillByClient: [TokenClientKind: [String: TokenBucket]] = [:]
        var availability: [TokenClientKind: ClientTelemetryAvailability] = [:]

        // 1. Antigravity (`~/.gemini/antigravity/token_usage_archive_v2.json`)
        let archiveURL = geminiAgyHome.appendingPathComponent("token_usage_archive_v2.json")
        if let data = try? Data(contentsOf: archiveURL) {
            freshByClient[.antigravity] = parseGeminiArchiveJSON(data)
            availability[.antigravity] = .available
        } else if FileManager.default.fileExists(atPath: geminiAgyHome.path) {
            availability[.antigravity] = .available
        } else {
            availability[.antigravity] = .notInstalled
        }

        // 2. Codex (`~/.codex/sessions`, `archived_sessions`, + `state_5.sqlite` rotated-thread backfill)
        if FileManager.default.fileExists(atPath: codexHome.path) {
            let codexRes = collectCodexFamily(
                root: codexHome,
                cachePrefix: "codex",
                sessionSubpaths: ["sessions", "archived_sessions"],
                sqliteSubpaths: ["state_5.sqlite"],
                priorCache: priorCache,
                nextEntries: &nextEntries,
                cacheDirty: &cacheDirty,
                timeZone: timeZone
            )
            freshByClient[.codex] = codexRes.exact
            sqliteBackfillByClient[.codex] = codexRes.sqliteBackfill
            availability[.codex] = .available
        } else {
            availability[.codex] = .notInstalled
        }

        // 3. DSH (`~/.dsh/sessions/**/session*.jsonl.zstd`, excluding synthetic tmp/verify-e2e runs)
        if FileManager.default.fileExists(atPath: resolvedDSHHome.path) {
            freshByClient[.dsh] = collectDSHSessions(
                dshHome: resolvedDSHHome,
                priorCache: priorCache,
                nextEntries: &nextEntries,
                cacheDirty: &cacheDirty,
                timeZone: timeZone
            )
            availability[.dsh] = .available
        } else {
            availability[.dsh] = .notInstalled
        }

        // 4. Kimi Code (`~/.kimi-code/sessions/**/wire.jsonl`)
        if FileManager.default.fileExists(atPath: kimiHome.path) {
            freshByClient[.kimiCode] = collectKimiSessions(
                kimiHome: kimiHome,
                priorCache: priorCache,
                nextEntries: &nextEntries,
                cacheDirty: &cacheDirty,
                timeZone: timeZone
            )
            availability[.kimiCode] = .available
        } else {
            availability[.kimiCode] = .notInstalled
        }

        // 5. Trae (`~/.trae/cli/sessions`, `archived_sessions`, + `cli/state_5.sqlite` rotated-thread backfill)
        if FileManager.default.fileExists(atPath: resolvedTraeHome.path) {
            let traeRes = collectCodexFamily(
                root: resolvedTraeHome,
                cachePrefix: "trae",
                sessionSubpaths: ["cli/sessions", "cli/archived_sessions", "sessions", "archived_sessions"],
                sqliteSubpaths: ["cli/state_5.sqlite", "state_5.sqlite"],
                priorCache: priorCache,
                nextEntries: &nextEntries,
                cacheDirty: &cacheDirty,
                timeZone: timeZone
            )
            freshByClient[.trae] = traeRes.exact
            sqliteBackfillByClient[.trae] = traeRes.sqliteBackfill
            availability[.trae] = .available
        } else {
            availability[.trae] = .notInstalled
        }

        // 6. Trae CN (check for any unencrypted `.jsonl` usage logs first; otherwise flag SQLCipher DB honestly)
        let traeCNInstalled = FileManager.default.fileExists(atPath: resolvedTraeCNHome.path)
            || FileManager.default.fileExists(atPath: resolvedTraeCNAppSupport.path)
        if traeCNInstalled {
            let unencryptedTraeCN = collectCodexFamily(
                root: resolvedTraeCNHome,
                cachePrefix: "traecn",
                sessionSubpaths: ["cli/sessions", "sessions"],
                sqliteSubpaths: ["cli/state_5.sqlite", "state_5.sqlite"],
                priorCache: priorCache,
                nextEntries: &nextEntries,
                cacheDirty: &cacheDirty,
                timeZone: timeZone
            )
            if !unencryptedTraeCN.exact.isEmpty || !unencryptedTraeCN.sqliteBackfill.isEmpty {
                freshByClient[.traeCN] = unencryptedTraeCN.exact
                sqliteBackfillByClient[.traeCN] = unencryptedTraeCN.sqliteBackfill
                availability[.traeCN] = .available
            } else {
                availability[.traeCN] = .encryptedOrUnavailable(
                    "原因：ai-agent/database.db 为 SQLCipher 加密且无明文日志，遵循零秘钥原则不解密"
                )
            }
        } else {
            availability[.traeCN] = .notInstalled
        }

        // 7. DoubaoWork (check `trajectory.jsonl` if future versions add `usage`; otherwise flag SQLCipher + missing usage field honestly)
        let doubaoInstalled = FileManager.default.fileExists(atPath: resolvedDoubaoAppSupport.path)
            || FileManager.default.fileExists(atPath: homeDirectory.appendingPathComponent("DoubaoWork").path)
        if doubaoInstalled {
            let doubaoTokens = collectDoubaoWorkPlaintextIfAny(
                appSupportRoot: resolvedDoubaoAppSupport,
                priorCache: priorCache,
                nextEntries: &nextEntries,
                cacheDirty: &cacheDirty,
                timeZone: timeZone
            )
            if !doubaoTokens.isEmpty {
                freshByClient[.doubaoWork] = doubaoTokens
                availability[.doubaoWork] = .available
            } else {
                availability[.doubaoWork] = .encryptedOrUnavailable(
                    "原因：messages.db 加密且 trajectory.jsonl 无服务端 Token 字段，不伪造估算值"
                )
            }
        } else {
            availability[.doubaoWork] = .notInstalled
        }

        if let cacheFileURL, (cacheDirty || nextEntries.count != priorCache.entries.count) {
            TokenUsageFileCache(timeZoneIdentifier: timeZone.identifier, entries: nextEntries).save(to: cacheFileURL)
        }

        // Merge with permanent daily historical ledger so rotated raw logs are never lost or double-counted
        var ledger = ledgerFileURL.map { PersistentDailyTokenLedger.load(from: $0) } ?? PersistentDailyTokenLedger()
        let beforeLedger = ledger
        let mergedByClient = ledger.merge(fresh: freshByClient, sqliteBackfill: sqliteBackfillByClient)
        if let ledgerFileURL, ledger != beforeLedger {
            ledger.save(to: ledgerFileURL)
        }

        // If persistent ledger already holds historical tokens for an agent, mark it available
        for client in TokenClientKind.allCases {
            if let map = mergedByClient[client], map.values.contains(where: { !$0.isEmpty }) {
                availability[client] = .available
            }
        }

        return buildReport(
            dailyByClient: mergedByClient,
            availability: availability,
            workdays: workdays,
            now: now,
            timeZone: timeZone
        )
    }

    // MARK: - Client-Specific Non-Secret Collectors

    private static func collectCodexFamily(
        root: URL,
        cachePrefix: String,
        sessionSubpaths: [String],
        sqliteSubpaths: [String],
        priorCache: TokenUsageFileCache,
        nextEntries: inout [String: CachedSessionTokenEntry],
        cacheDirty: inout Bool,
        timeZone: TimeZone
    ) -> (exact: [String: TokenBucket], sqliteBackfill: [String: TokenBucket]) {
        var exactDaily: [String: TokenBucket] = [:]
        var sqliteBackfillDaily: [String: TokenBucket] = [:]
        var existingRolloutPaths = Set<String>()
        var seenCanonicalFiles = Set<String>()

        for sub in sessionSubpaths {
            let subRoot = root.appendingPathComponent(sub)
            guard let enumerator = FileManager.default.enumerator(
                at: subRoot,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator where fileURL.pathExtension == "jsonl" {
                let canonical = fileURL.resolvingSymlinksInPath().path
                guard seenCanonicalFiles.insert(canonical).inserted else { continue }
                guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                      vals.isRegularFile == true,
                      let mtime = vals.contentModificationDate
                else { continue }

                existingRolloutPaths.insert(fileURL.path)
                existingRolloutPaths.insert(fileURL.standardizedFileURL.path)
                existingRolloutPaths.insert(canonical)

                let size = UInt64(max(0, vals.fileSize ?? 0))
                let mtimeMs = Int64((mtime.timeIntervalSince1970 * 1000.0).rounded())
                let relKey = relativeKey(for: fileURL, base: subRoot, prefix: "\(cachePrefix):\(sub)")

                let fileBuckets: [String: TokenBucket]
                if let hit = priorCache.entries[relKey], hit.mtimeMs == mtimeMs, hit.fileSize == size {
                    fileBuckets = hit.dailyBuckets
                } else {
                    fileBuckets = parseCodexSessionFile(fileURL, timeZone: timeZone)
                    cacheDirty = true
                }
                nextEntries[relKey] = CachedSessionTokenEntry(mtimeMs: mtimeMs, fileSize: size, dailyBuckets: fileBuckets)
                for (dayKey, bucket) in fileBuckets {
                    exactDaily[dayKey] = (exactDaily[dayKey] ?? .zero) + bucket
                }
            }
        }

        // Backfill older threads from `state_5.sqlite` whose raw rollout `.jsonl` files were rotated off disk
        var seenThreadIDs = Set<String>()
        var seenCanonicalDBs = Set<String>()
        for sqSub in sqliteSubpaths {
            let dbURL = root.appendingPathComponent(sqSub)
            guard FileManager.default.fileExists(atPath: dbURL.path) else { continue }
            let canonicalDB = dbURL.resolvingSymlinksInPath().path
            guard seenCanonicalDBs.insert(canonicalDB).inserted else { continue }
            let rotatedBuckets = extractRotatedThreadsFromCodexSQLite(
                dbURL: dbURL,
                existingRolloutPaths: existingRolloutPaths,
                seenThreadIDs: &seenThreadIDs,
                timeZone: timeZone
            )
            for (dayKey, bucket) in rotatedBuckets {
                sqliteBackfillDaily[dayKey] = (sqliteBackfillDaily[dayKey] ?? .zero) + bucket
            }
        }

        return (exactDaily, sqliteBackfillDaily)
    }

    public static func extractRotatedThreadsFromCodexSQLite(
        dbURL: URL,
        existingRolloutPaths: Set<String>,
        timeZone: TimeZone = .current
    ) -> [String: TokenBucket] {
        var seen = Set<String>()
        return extractRotatedThreadsFromCodexSQLite(
            dbURL: dbURL,
            existingRolloutPaths: existingRolloutPaths,
            seenThreadIDs: &seen,
            timeZone: timeZone
        )
    }

    /// Reads `threads` + `thread_spawn_edges` in read-only mode to recover rotated historical threads
    /// while subtracting fork-inherited baselines and distributing multi-day threads across their active days.
    public static func extractRotatedThreadsFromCodexSQLite(
        dbURL: URL,
        existingRolloutPaths: Set<String>,
        seenThreadIDs: inout Set<String>,
        timeZone: TimeZone = .current
    ) -> [String: TokenBucket] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db
        else { return [:] }
        defer { sqlite3_close(db) }

        // Check whether `attached_thread_parent_id` column exists on `threads`
        var hasAttachedParentCol = false
        var pragmaStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(threads);", -1, &pragmaStmt, nil) == SQLITE_OK, let pragmaStmt {
            defer { sqlite3_finalize(pragmaStmt) }
            while sqlite3_step(pragmaStmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(pragmaStmt, 1),
                   String(cString: cStr) == "attached_thread_parent_id"
                {
                    hasAttachedParentCol = true
                }
            }
        }

        var parentByChild: [String: String] = [:]
        var edgeStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT parent_thread_id, child_thread_id FROM thread_spawn_edges;", -1, &edgeStmt, nil) == SQLITE_OK,
           let edgeStmt
        {
            defer { sqlite3_finalize(edgeStmt) }
            while sqlite3_step(edgeStmt) == SQLITE_ROW {
                if let pPtr = sqlite3_column_text(edgeStmt, 0),
                   let cPtr = sqlite3_column_text(edgeStmt, 1)
                {
                    parentByChild[String(cString: cPtr)] = String(cString: pPtr)
                }
            }
        }

        struct ThreadRow {
            let createdAt: Int64
            let updatedAt: Int64
            let tokensUsed: Int64
            let rolloutPath: String
        }

        var threads: [String: ThreadRow] = [:]
        let sql = hasAttachedParentCol
            ? "SELECT id, created_at, updated_at, tokens_used, rollout_path, attached_thread_parent_id FROM threads WHERE tokens_used > 0;"
            : "SELECT id, created_at, updated_at, tokens_used, rollout_path FROM threads WHERE tokens_used > 0;"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
            let tid = String(cString: idPtr)
            let created = sqlite3_column_int64(stmt, 1)
            let updated = sqlite3_column_int64(stmt, 2)
            let tokens = sqlite3_column_int64(stmt, 3)
            let rPath = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
            if hasAttachedParentCol, let attPtr = sqlite3_column_text(stmt, 5) {
                let att = String(cString: attPtr)
                if !att.isEmpty && parentByChild[tid] == nil {
                    parentByChild[tid] = att
                }
            }
            threads[tid] = ThreadRow(createdAt: created, updatedAt: updated, tokensUsed: tokens, rolloutPath: rPath)
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let dayFmt = DateFormatter()
        dayFmt.calendar = cal
        dayFmt.timeZone = timeZone
        dayFmt.dateFormat = "yyyy-MM-dd"

        func normalizeEpochSeconds(_ raw: Int64) -> TimeInterval {
            guard raw > 0 else { return 0 }
            return raw > 10_000_000_000 ? (Double(raw) / 1000.0) : Double(raw)
        }

        var daily: [String: TokenBucket] = [:]
        for (tid, row) in threads {
            guard seenThreadIDs.insert(tid).inserted else { continue }
            if !row.rolloutPath.isEmpty {
                if existingRolloutPaths.contains(row.rolloutPath)
                    || FileManager.default.fileExists(atPath: row.rolloutPath)
                {
                    continue // Already accounted with exact per-step cache/output breakdown from `.jsonl`
                }
            }
            var baseline: Int64 = 0
            if let pid = parentByChild[tid], let pRow = threads[pid] {
                let pCreated = normalizeEpochSeconds(pRow.createdAt)
                let pUpdated = max(pCreated, normalizeEpochSeconds(pRow.updatedAt))
                let cCreated = normalizeEpochSeconds(row.createdAt)
                if pRow.tokensUsed <= row.tokensUsed && (pUpdated <= cCreated + 60 || cCreated <= 0) {
                    baseline = pRow.tokensUsed
                } else if cCreated > pCreated && pUpdated > pCreated {
                    // Parent continued running after forking child: estimate parent's pre-fork tokens proportionally
                    let preForkFrac = min(max((cCreated - pCreated) / (pUpdated - pCreated), 0.0), 1.0)
                    baseline = min(row.tokensUsed, Int64((Double(pRow.tokensUsed) * preForkFrac).rounded()))
                }
            }
            let delta = max(0, row.tokensUsed - baseline)
            guard delta > 0 else { continue }

            let endSec = normalizeEpochSeconds(row.updatedAt > 0 ? row.updatedAt : row.createdAt)
            let startSec = normalizeEpochSeconds(row.createdAt > 0 ? row.createdAt : row.updatedAt)
            guard endSec > 0 else { continue }

            let startDay = cal.startOfDay(for: Date(timeIntervalSince1970: min(startSec > 0 ? startSec : endSec, endSec)))
            let endDay = cal.startOfDay(for: Date(timeIntervalSince1970: endSec))
            let spanDays = min(60, max(1, (cal.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1))

            let perDayBase = delta / Int64(spanDays)
            let remainder = delta - (perDayBase * Int64(spanDays))
            for idx in 0..<spanDays {
                guard let d = cal.date(byAdding: .day, value: idx, to: startDay) else { continue }
                let dayDelta = perDayBase + (idx == spanDays - 1 ? remainder : 0)
                guard dayDelta > 0 else { continue }
                let dayKey = dayFmt.string(from: d)
                let estCached = Int64((Double(dayDelta) * 0.90).rounded(.down))
                let estOutput = Int64((Double(dayDelta) * 0.005).rounded(.down))
                let estUncached = max(0, dayDelta - estCached - estOutput)
                let bucket = TokenBucket(uncachedInputTokens: estUncached, cachedInputTokens: estCached, outputTokens: estOutput)
                daily[dayKey] = (daily[dayKey] ?? .zero) + bucket
            }
        }

        return daily
    }

    private static func collectDSHSessions(
        dshHome: URL,
        priorCache: TokenUsageFileCache,
        nextEntries: inout [String: CachedSessionTokenEntry],
        cacheDirty: inout Bool,
        timeZone: TimeZone
    ) -> [String: TokenBucket] {
        let sessionsRoot = dshHome.appendingPathComponent("sessions")
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        let zstdBin = resolveZstdExecutable()
        var daily: [String: TokenBucket] = [:]

        for case let fileURL as URL in enumerator where fileURL.path.hasSuffix(".jsonl.zstd") {
            let fullPath = fileURL.path
            // Exclude synthetic automated E2E / temp verification sessions
            if fullPath.contains("verify-e2e") || fullPath.contains("--private-tmp-") || fullPath.contains("--private-var-folders-") {
                continue
            }
            guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate
            else { continue }

            let size = UInt64(max(0, vals.fileSize ?? 0))
            let mtimeMs = Int64((mtime.timeIntervalSince1970 * 1000.0).rounded())
            let relKey = relativeKey(for: fileURL, base: sessionsRoot, prefix: "dsh:sessions")

            let fileBuckets: [String: TokenBucket]
            if let hit = priorCache.entries[relKey], hit.mtimeMs == mtimeMs, hit.fileSize == size {
                fileBuckets = hit.dailyBuckets
            } else if let zstdBin, let decompressed = decompressZstdFile(at: fileURL, zstdExecutable: zstdBin) {
                fileBuckets = parseDSHJSONLLines(
                    decompressed.split(whereSeparator: \.isNewline),
                    fallbackDate: mtime,
                    timeZone: timeZone
                )
                cacheDirty = true
            } else {
                continue
            }

            nextEntries[relKey] = CachedSessionTokenEntry(mtimeMs: mtimeMs, fileSize: size, dailyBuckets: fileBuckets)
            for (dayKey, bucket) in fileBuckets {
                daily[dayKey] = (daily[dayKey] ?? .zero) + bucket
            }
        }
        return daily
    }

    private static func collectKimiSessions(
        kimiHome: URL,
        priorCache: TokenUsageFileCache,
        nextEntries: inout [String: CachedSessionTokenEntry],
        cacheDirty: inout Bool,
        timeZone: TimeZone
    ) -> [String: TokenBucket] {
        var daily: [String: TokenBucket] = [:]
        let sessionsRoot = kimiHome.appendingPathComponent("sessions")
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "wire.jsonl" {
            guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate
            else { continue }

            let size = UInt64(max(0, vals.fileSize ?? 0))
            let mtimeMs = Int64((mtime.timeIntervalSince1970 * 1000.0).rounded())
            let relKey = relativeKey(for: fileURL, base: sessionsRoot, prefix: "kimi:sessions")

            let fileBuckets: [String: TokenBucket]
            if let hit = priorCache.entries[relKey], hit.mtimeMs == mtimeMs, hit.fileSize == size {
                fileBuckets = hit.dailyBuckets
            } else {
                fileBuckets = parseKimiWireFile(fileURL, fallbackDate: mtime, timeZone: timeZone)
                cacheDirty = true
            }
            nextEntries[relKey] = CachedSessionTokenEntry(mtimeMs: mtimeMs, fileSize: size, dailyBuckets: fileBuckets)
            for (dayKey, bucket) in fileBuckets {
                daily[dayKey] = (daily[dayKey] ?? .zero) + bucket
            }
        }
        return daily
    }

    private static func collectDoubaoWorkPlaintextIfAny(
        appSupportRoot: URL,
        priorCache: TokenUsageFileCache,
        nextEntries: inout [String: CachedSessionTokenEntry],
        cacheDirty: inout Bool,
        timeZone: TimeZone
    ) -> [String: TokenBucket] {
        let sessionsRoot = appSupportRoot.appendingPathComponent("Default/.doubaowork/agent_mode/workspace/.sessions")
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: []
        ) else { return [:] }

        var daily: [String: TokenBucket] = [:]
        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "trajectory.jsonl" {
            guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate
            else { continue }

            let size = UInt64(max(0, vals.fileSize ?? 0))
            let mtimeMs = Int64((mtime.timeIntervalSince1970 * 1000.0).rounded())
            let relKey = relativeKey(for: fileURL, base: sessionsRoot, prefix: "doubaowork:sessions")

            let fileBuckets: [String: TokenBucket]
            if let hit = priorCache.entries[relKey], hit.mtimeMs == mtimeMs, hit.fileSize == size {
                fileBuckets = hit.dailyBuckets
            } else {
                fileBuckets = parseKimiWireFile(fileURL, fallbackDate: mtime, timeZone: timeZone)
                cacheDirty = true
            }
            nextEntries[relKey] = CachedSessionTokenEntry(mtimeMs: mtimeMs, fileSize: size, dailyBuckets: fileBuckets)
            for (dayKey, bucket) in fileBuckets {
                daily[dayKey] = (daily[dayKey] ?? .zero) + bucket
            }
        }
        return daily
    }

    // MARK: - Zero-Secret Parsers (Public for Deterministic Unit Tests)

    public static func parseGeminiArchiveJSON(_ data: Data) -> [String: TokenBucket] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dailyBySource = root["dailyMapBySource"] as? [String: Any],
              let allDays = dailyBySource["all"] as? [String: Any]
        else { return [:] }

        var result: [String: TokenBucket] = [:]
        for (dayKey, rawRow) in allDays {
            guard let row = rawRow as? [String: Any] else { continue }
            let uncached = int64Value(row["input"])
            let cached = int64Value(row["cache"])
            let output = int64Value(row["output"])
            let bucket = TokenBucket(uncachedInputTokens: uncached, cachedInputTokens: cached, outputTokens: output)
            if !bucket.isEmpty {
                result[dayKey] = bucket
            }
        }
        return result
    }

    public static func parseCodexJSONLLines(_ lines: [Substring], timeZone: TimeZone = .current) -> [String: TokenBucket] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let dayFmt = DateFormatter()
        dayFmt.calendar = cal
        dayFmt.timeZone = timeZone
        dayFmt.dateFormat = "yyyy-MM-dd"

        var result: [String: TokenBucket] = [:]
        var seenTotalTokens = Set<Int64>()

        for line in lines {
            guard line.contains("\"token_count\""), line.contains("\"last_token_usage\"") else {
                continue
            }
            guard let data = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  (payload["type"] as? String) == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let lastUsage = info["last_token_usage"] as? [String: Any]
            else { continue }

            if let totalUsage = info["total_token_usage"] as? [String: Any] {
                let totalTok = int64Value(totalUsage["total_tokens"])
                if totalTok > 0 && !seenTotalTokens.insert(totalTok).inserted {
                    continue
                }
            }

            guard let tsRaw = obj["timestamp"] as? String,
                  let tsDate = QuotaDateParser.parseISO8601(tsRaw)
            else { continue }

            let inputTotal = int64Value(lastUsage["input_tokens"])
            let cached = int64Value(lastUsage["cached_input_tokens"])
            let output = int64Value(lastUsage["output_tokens"])
            let uncached = max(0, inputTotal - cached)
            let bucket = TokenBucket(uncachedInputTokens: uncached, cachedInputTokens: cached, outputTokens: output)
            if !bucket.isEmpty {
                let dayKey = dayFmt.string(from: tsDate)
                result[dayKey] = (result[dayKey] ?? .zero) + bucket
            }
        }
        return result
    }

    /// Parses DSH v4 `assistant/message` numeric `data.usage` counters (`inputTokens` + `cacheReadTokens` + `outputTokens`), deduplicated by `message.id`.
    public static func parseDSHJSONLLines(
        _ lines: [Substring],
        fallbackDate: Date = Date(),
        timeZone: TimeZone = .current
    ) -> [String: TokenBucket] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let dayFmt = DateFormatter()
        dayFmt.calendar = cal
        dayFmt.timeZone = timeZone
        dayFmt.dateFormat = "yyyy-MM-dd"
        let fallbackDay = dayFmt.string(from: fallbackDate)

        var seenMessageIDs = Set<String>()
        var result: [String: TokenBucket] = [:]

        for line in lines {
            guard line.contains("\"assistant/message\""), line.contains("\"usage\"") else {
                continue
            }
            guard let data = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["type"] as? String) == "assistant/message",
                  let d = obj["data"] as? [String: Any],
                  let u = d["usage"] as? [String: Any]
            else { continue }

            let msgID: String = {
                if let msg = d["message"] as? [String: Any], let mid = msg["id"] as? String, !mid.isEmpty {
                    return mid
                }
                let turn = int64Value(d["turn"])
                let step = int64Value(d["step"])
                let seq = int64Value(obj["seq"])
                return "\(turn):\(step):\(seq)"
            }()
            guard seenMessageIDs.insert(msgID).inserted else { continue }

            let uncached = int64Value(u["inputTokens"]) + int64Value(u["cacheCreationTokens"] ?? u["cacheWriteTokens"])
            let cached = int64Value(u["cacheReadTokens"] ?? u["cachedInputTokens"])
            let output = int64Value(u["outputTokens"])
            let bucket = TokenBucket(uncachedInputTokens: uncached, cachedInputTokens: cached, outputTokens: output)
            guard !bucket.isEmpty else { continue }

            let dayKey = resolveEventDayKey(
                rawTime: obj["time"] ?? obj["timestamp"] ?? d["time"],
                dayFormatter: dayFmt,
                fallbackDay: fallbackDay
            )
            result[dayKey] = (result[dayKey] ?? .zero) + bucket
        }
        return result
    }

    public static func parseKimiWireLines(
        _ lines: [Substring],
        fallbackDate: Date = Date(),
        timeZone: TimeZone = .current
    ) -> [String: TokenBucket] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let dayFmt = DateFormatter()
        dayFmt.calendar = cal
        dayFmt.timeZone = timeZone
        dayFmt.dateFormat = "yyyy-MM-dd"
        let fallbackDay = dayFmt.string(from: fallbackDate)

        var seenEventKeys = Set<String>()
        var result: [String: TokenBucket] = [:]
        for line in lines {
            guard line.contains("\"usage\""),
                  line.contains("inputOther") || line.contains("input_other") || line.contains("prompt_tokens") || line.contains("input_tokens")
            else { continue }
            guard let data = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            if let scope = ((obj["usageScope"] as? String) ?? (obj["usage_scope"] as? String))?.lowercased(),
               scope == "session" || scope == "summary" || scope == "total"
            {
                continue
            }

            let usageDict: [String: Any]?
            let rawTime: Any?
            if let direct = obj["usage"] as? [String: Any] {
                usageDict = direct
                rawTime = obj["time"] ?? obj["timestamp"] ?? obj["created_at"]
            } else if let msg = obj["message"] as? [String: Any], let nested = msg["usage"] as? [String: Any] {
                usageDict = nested
                rawTime = msg["time"] ?? msg["timestamp"] ?? obj["time"] ?? obj["timestamp"]
            } else {
                usageDict = nil
                rawTime = nil
            }

            guard let u = usageDict else { continue }
            let inOther = int64Value(u["inputOther"] ?? u["input_other"] ?? u["prompt_tokens"] ?? u["input_tokens"])
            let cCreate = int64Value(u["inputCacheCreation"] ?? u["input_cache_creation"])
            let cRead = int64Value(u["inputCacheRead"] ?? u["input_cache_read"] ?? u["cached_tokens"])
            let out = int64Value(u["output"] ?? u["completion_tokens"] ?? u["output_tokens"])
            let bucket = TokenBucket(
                uncachedInputTokens: inOther + cCreate,
                cachedInputTokens: cRead,
                outputTokens: out
            )
            guard !bucket.isEmpty else { continue }

            if let eid = (obj["id"] as? String) ?? (obj["event_id"] as? String) ?? ((obj["message"] as? [String: Any])?["id"] as? String),
               !eid.isEmpty
            {
                guard seenEventKeys.insert(eid).inserted else { continue }
            }

            let dayKey = resolveEventDayKey(rawTime: rawTime, dayFormatter: dayFmt, fallbackDay: fallbackDay)
            result[dayKey] = (result[dayKey] ?? .zero) + bucket
        }
        return result
    }

    private static func resolveEventDayKey(rawTime: Any?, dayFormatter: DateFormatter, fallbackDay: String) -> String {
        if let num = (rawTime as? NSNumber)?.doubleValue, num > 0 {
            if num > 10_000_000_000 {
                return dayFormatter.string(from: Date(timeIntervalSince1970: num / 1000.0))
            } else if num > 1_000_000_000 {
                return dayFormatter.string(from: Date(timeIntervalSince1970: num))
            }
        }
        if let str = rawTime as? String {
            if let isoDate = QuotaDateParser.parseISO8601(str) {
                return dayFormatter.string(from: isoDate)
            }
            if let num = Double(str), num > 1_000_000_000 {
                let sec = num > 10_000_000_000 ? (num / 1000.0) : num
                return dayFormatter.string(from: Date(timeIntervalSince1970: sec))
            }
        }
        return fallbackDay
    }

    // MARK: - Private File & Decompression Helpers

    private static func parseCodexSessionFile(_ url: URL, timeZone: TimeZone) -> [String: TokenBucket] {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              let text = String(data: data, encoding: .utf8)
        else { return [:] }
        return parseCodexJSONLLines(text.split(whereSeparator: \.isNewline), timeZone: timeZone)
    }

    private static func parseKimiWireFile(_ url: URL, fallbackDate: Date, timeZone: TimeZone) -> [String: TokenBucket] {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              let text = String(data: data, encoding: .utf8)
        else { return [:] }
        return parseKimiWireLines(text.split(whereSeparator: \.isNewline), fallbackDate: fallbackDate, timeZone: timeZone)
    }

    private static func resolveZstdExecutable() -> String? {
        let candidates = [
            "/opt/homebrew/bin/zstd",
            "/usr/local/bin/zstd",
            "/usr/bin/zstd",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func decompressZstdFile(at url: URL, zstdExecutable: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: zstdExecutable)
        proc.arguments = ["-dc", "-q", url.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func relativeKey(for fileURL: URL, base: URL, prefix: String) -> String {
        let full = fileURL.standardizedFileURL.path
        let root = base.standardizedFileURL.path
        if full.hasPrefix(root + "/") {
            let sub = String(full.dropFirst(root.count + 1))
            return "\(prefix)/\(sub)"
        }
        return "\(prefix)/\(fileURL.lastPathComponent)"
    }

    private static func int64Value(_ raw: Any?) -> Int64 {
        if let v = raw as? Int64 { return max(0, v) }
        if let v = raw as? Int { return Int64(max(0, v)) }
        if let n = raw as? NSNumber { return max(0, n.int64Value) }
        if let s = raw as? String, let v = Int64(s) { return max(0, v) }
        return 0
    }
}
