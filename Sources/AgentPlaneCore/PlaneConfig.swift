import Foundation

// MARK: - Privacy & Portable Path Hygiene

public enum PrivacyMasker {
    public static let maskedIPv4 = "***.***.***.**"
    public static let maskedIPv6 = "****:****:****:**"

    public static func maskIP(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return raw }
        let upper = trimmed.uppercased()
        if upper == "UNKNOWN" || upper == "--" || trimmed.contains("*") {
            return trimmed
        }
        if trimmed.contains(":") {
            return maskedIPv6
        }
        return maskedIPv4
    }
}

public enum PlaneConfigParser {
    public static func parseShellConfig(
        _ content: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [String: String] {
        let doc = PlaneConfigDocument.parse(content)
        var values: [String: String] = [:]
        for (k, rawVal) in doc.rawValues {
            values[k] = expandPath(rawVal, homeDirectory: homeDirectory)
        }
        return values
    }

    public static func expandPath(
        _ raw: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        if raw == "$HOME" || raw == "~" { return homeDirectory }
        if raw.hasPrefix("$HOME/") { return homeDirectory + String(raw.dropFirst("$HOME".count)) }
        if raw.hasPrefix("~/") { return homeDirectory + String(raw.dropFirst(1)) }
        return raw
    }

    /// Collapses machine-specific user home prefixes back to `$HOME/...` so `.conf` files never persist personal paths.
    public static func collapseHomePath(
        _ raw: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normHome = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        guard !normHome.isEmpty else { return trimmed }
        if trimmed == normHome || trimmed == "~" {
            return "$HOME"
        }
        if trimmed.hasPrefix(normHome + "/") {
            return "$HOME/" + String(trimmed.dropFirst(normHome.count + 1))
        }
        if trimmed.hasPrefix("~/") {
            return "$HOME/" + String(trimmed.dropFirst(2))
        }
        return trimmed
    }

    public static func splitWords(_ value: String) -> [String] {
        value.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).map(String.init)
    }

    public static func boolValue(_ value: String?, default defaultValue: Bool) -> Bool {
        switch value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        case "0", "false", "no", "off":
            return false
        default:
            return defaultValue
        }
    }

    public static func doubleValue(
        _ value: String?,
        default defaultValue: Double,
        min minValue: Double? = nil,
        max maxValue: Double? = nil
    ) -> Double {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = Double(raw),
              parsed.isFinite
        else {
            return defaultValue
        }
        var result = parsed
        if let minValue { result = Swift.max(result, minValue) }
        if let maxValue { result = Swift.min(result, maxValue) }
        return result
    }

    public static func intValue(
        _ value: String?,
        default defaultValue: Int,
        min minValue: Int? = nil,
        max maxValue: Int? = nil
    ) -> Int {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = Int(raw)
        else {
            return defaultValue
        }
        var result = parsed
        if let minValue { result = Swift.max(result, minValue) }
        if let maxValue { result = Swift.min(result, maxValue) }
        return result
    }
}

// MARK: - Lossless Round-Trip `.conf` Document AST

public struct PlaneConfigDocument: Equatable, Sendable {
    public enum Line: Equatable, Sendable {
        case raw(String)
        case assignment(key: String, rawValue: String, quote: Character?, inlineComment: String?)
    }

    public private(set) var lines: [Line]

    public init(lines: [Line] = []) {
        self.lines = lines
    }

    public static func parse(_ content: String) -> PlaneConfigDocument {
        var parsedLines: [Line] = []
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                parsedLines.append(.raw(rawLine))
                continue
            }
            guard let eqIdx = rawLine.firstIndex(of: "=") else {
                parsedLines.append(.raw(rawLine))
                continue
            }
            let keyCandidate = rawLine[..<eqIdx].trimmingCharacters(in: .whitespaces)
            guard !keyCandidate.isEmpty,
                  keyCandidate.unicodeScalars.allSatisfy({
                      ($0.value >= 65 && $0.value <= 90)
                          || ($0.value >= 97 && $0.value <= 122)
                          || ($0.value >= 48 && $0.value <= 57)
                          || $0 == "_"
                  })
            else {
                parsedLines.append(.raw(rawLine))
                continue
            }

            let rhs = String(rawLine[rawLine.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            let (val, quote, comment) = splitValueAndInlineComment(rhs)
            parsedLines.append(.assignment(key: keyCandidate, rawValue: val, quote: quote, inlineComment: comment))
        }
        return PlaneConfigDocument(lines: parsedLines)
    }

    public var rawValues: [String: String] {
        var out: [String: String] = [:]
        for line in lines {
            if case let .assignment(key, rawValue, _, _) = line {
                out[key] = rawValue
            }
        }
        return out
    }

    public mutating func set(_ key: String, value: String) {
        var updatedLast = false
        for idx in lines.indices.reversed() {
            if case let .assignment(existingKey, _, quote, comment) = lines[idx], existingKey == key {
                if !updatedLast {
                    lines[idx] = .assignment(
                        key: key,
                        rawValue: value,
                        quote: quote ?? "\"",
                        inlineComment: comment
                    )
                    updatedLast = true
                } else {
                    // Deduplicate accidental repeated assignments of the same key
                    lines.remove(at: idx)
                }
            }
        }
        if !updatedLast {
            if let last = lines.last, case .raw(let text) = last, text.isEmpty {
                lines.insert(.assignment(key: key, rawValue: value, quote: "\"", inlineComment: nil), at: lines.count - 1)
            } else {
                lines.append(.assignment(key: key, rawValue: value, quote: "\"", inlineComment: nil))
            }
        }
    }

    public mutating func remove(_ key: String) {
        lines.removeAll { line in
            if case let .assignment(existingKey, _, _, _) = line {
                return existingKey == key
            }
            return false
        }
    }

    public func render() -> String {
        var rendered = lines.map { line -> String in
            switch line {
            case .raw(let s):
                return s
            case let .assignment(key, rawValue, quote, inlineComment):
                let q = quote ?? "\""
                let escaped: String
                if q == "\"" {
                    escaped = rawValue.replacingOccurrences(of: "\"", with: "\\\"")
                } else {
                    escaped = rawValue
                }
                let base = "\(key)=\(q)\(escaped)\(q)"
                if let comment = inlineComment, !comment.isEmpty {
                    return "\(base) \(comment)"
                }
                return base
            }
        }.joined(separator: "\n")

        if !rendered.hasSuffix("\n") {
            rendered.append("\n")
        }
        return rendered
    }

    private static func splitValueAndInlineComment(_ rhs: String) -> (value: String, quote: Character?, inlineComment: String?) {
        guard let first = rhs.first else {
            return ("", "\"", nil)
        }
        if first == "\"" || first == "'" {
            let quote = first
            var idx = rhs.index(after: rhs.startIndex)
            var valueBuf = ""
            var closedAt: String.Index?
            while idx < rhs.endIndex {
                let ch = rhs[idx]
                if ch == "\\" && quote == "\"" {
                    let next = rhs.index(after: idx)
                    if next < rhs.endIndex {
                        valueBuf.append(rhs[next])
                        idx = rhs.index(after: next)
                        continue
                    }
                }
                if ch == quote {
                    closedAt = idx
                    break
                }
                valueBuf.append(ch)
                idx = rhs.index(after: idx)
            }
            if let closedAt {
                let trailing = String(rhs[rhs.index(after: closedAt)...]).trimmingCharacters(in: .whitespaces)
                let comment = trailing.hasPrefix("#") ? trailing : nil
                return (valueBuf, quote, comment)
            }
        }

        // Unquoted value: split at first whitespace-preceded `#`
        var prevWasSpace = false
        for idx in rhs.indices {
            let ch = rhs[idx]
            if ch == "#" && prevWasSpace {
                let valPart = String(rhs[..<idx]).trimmingCharacters(in: .whitespaces)
                let commentPart = String(rhs[idx...]).trimmingCharacters(in: .whitespaces)
                return (valPart, nil, commentPart)
            }
            prevWasSpace = ch.isWhitespace
        }
        return (rhs.trimmingCharacters(in: .whitespaces), nil, nil)
    }
}

// MARK: - Editable UI Draft Model & Non-Mutating Validator

public struct ConfigValidationIssue: Equatable, Sendable, Identifiable {
    public enum Severity: String, Equatable, Sendable {
        case error
        case warning
    }

    public let id: String
    public let severity: Severity
    public let field: String
    public let message: String

    public init(id: String, severity: Severity, field: String, message: String) {
        self.id = id
        self.severity = severity
        self.field = field
        self.message = message
    }
}

public struct EditableAgentComputeDraft: Equatable, Sendable {
    public var tier: String
    public var burst5hCU: String
    public var weeklyPoolCU: String
    public var monthlyCapCU: String

    public init(tier: String, burst5hCU: String, weeklyPoolCU: String, monthlyCapCU: String) {
        self.tier = tier
        self.burst5hCU = burst5hCU
        self.weeklyPoolCU = weeklyPoolCU
        self.monthlyCapCU = monthlyCapCU
    }

    public static func from(spec: AgentComputeSpec) -> EditableAgentComputeDraft {
        EditableAgentComputeDraft(
            tier: spec.tier,
            burst5hCU: spec.burst5hCU.map { String(format: "%.1f", $0) } ?? "",
            weeklyPoolCU: spec.weeklyPoolCU.map { String(format: "%.1f", $0) } ?? "",
            monthlyCapCU: spec.monthlyCapCU.map { String(format: "%.1f", $0) } ?? ""
        )
    }

    public func toSpec(fallbackTier: String) -> AgentComputeSpec {
        func parseOpt(_ raw: String) -> Double? {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, let v = Double(t), v > 0 else { return nil }
            return v
        }
        let cleanTier = tier.trimmingCharacters(in: .whitespacesAndNewlines)
        return AgentComputeSpec(
            tier: cleanTier.isEmpty ? fallbackTier : cleanTier,
            burst5hCU: parseOpt(burst5hCU),
            weeklyPoolCU: parseOpt(weeklyPoolCU),
            monthlyCapCU: parseOpt(monthlyCapCU)
        )
    }
}

public struct EditablePlaneSettings: Equatable, Sendable {
    // Tab 1: Subscriptions, Gates, Billing Anchors & Shared Pool Calibration
    public var enableKimiQuota: Bool
    public var enableChatGPTQuota: Bool
    public var enableGeminiQuota: Bool

    public var kimiQuotaWindows: String
    public var chatGPTQuotaWindows: String
    public var geminiQuotaWindows: String

    public var kimiAnchorDay: Int
    public var kimiAnchorTime: String
    public var chatGPTAnchorDay: Int
    public var chatGPTAnchorTime: String
    public var geminiAnchorDay: Int
    public var geminiAnchorTime: String

    public var enableKimiSharedPoolCalibration: Bool
    public var kimiBaselineUsedPercent: String
    public var kimiBaselineRecordedAt: String
    public var kimiBaselineCLICU: String

    // Tab 2: Normalized Equivalent Compute (CU) Profile
    public var kimiCompute: EditableAgentComputeDraft
    public var chatGPTCompute: EditableAgentComputeDraft
    public var geminiCompute: EditableAgentComputeDraft

    // Tab 3: Work Schedule & Alert/Surplus Thresholds
    public var workdays: Set<Int>
    public var workHours: String
    public var offHoursWeight: String
    public var nonWorkdayWeight: String

    public var hourWarnRemainingPct: String
    public var weekWarnRemainingPct: String
    public var monthWarnRemainingPct: String
    public var paceOverburnRatio: String
    public var surplusNearResetPct: String
    public var surplusMinRemainingPct: String

    // Tab 4: Egress, Polling, Privacy, Notifications & Local Paths
    public var expectedCountriesText: String
    public var refreshIntervalSeconds: String
    public var notifyOnChange: Bool
    public var notifyOnUnexpected: Bool
    public var notifyOnQuotaRisk: Bool
    public var maskLoggedIPs: Bool

    public var kimiBinPath: String
    public var codexBinPath: String
    public var agyBinPath: String
    public var kimiHomePath: String
    public var codexHomePath: String
    public var geminiAgyHomePath: String
    public var dshHomePath: String
    public var traeHomePath: String

    public init(
        enableKimiQuota: Bool = true,
        enableChatGPTQuota: Bool = true,
        enableGeminiQuota: Bool = true,
        kimiQuotaWindows: String = "5h,monthly",
        chatGPTQuotaWindows: String = "auto",
        geminiQuotaWindows: String = "auto",
        kimiAnchorDay: Int = 0,
        kimiAnchorTime: String = "00:00",
        chatGPTAnchorDay: Int = 0,
        chatGPTAnchorTime: String = "00:00",
        geminiAnchorDay: Int = 0,
        geminiAnchorTime: String = "00:00",
        enableKimiSharedPoolCalibration: Bool = false,
        kimiBaselineUsedPercent: String = "",
        kimiBaselineRecordedAt: String = "",
        kimiBaselineCLICU: String = "",
        kimiCompute: EditableAgentComputeDraft = .from(spec: ComputeCapacityProfile.defaultCalibrated.spec(for: .kimi, planLabel: nil)),
        chatGPTCompute: EditableAgentComputeDraft = .from(spec: ComputeCapacityProfile.defaultCalibrated.spec(for: .chatgpt, planLabel: nil)),
        geminiCompute: EditableAgentComputeDraft = .from(spec: ComputeCapacityProfile.defaultCalibrated.spec(for: .gemini, planLabel: nil)),
        workdays: Set<Int> = [1, 2, 3, 4, 5],
        workHours: String = "09:30-12:30,14:00-19:00,20:30-23:00",
        offHoursWeight: String = "0.15",
        nonWorkdayWeight: String = "0.25",
        hourWarnRemainingPct: String = "25",
        weekWarnRemainingPct: String = "15",
        monthWarnRemainingPct: String = "12",
        paceOverburnRatio: String = "1.25",
        surplusNearResetPct: String = "35",
        surplusMinRemainingPct: String = "45",
        expectedCountriesText: String = "JP SG",
        refreshIntervalSeconds: String = "300",
        notifyOnChange: Bool = true,
        notifyOnUnexpected: Bool = true,
        notifyOnQuotaRisk: Bool = true,
        maskLoggedIPs: Bool = true,
        kimiBinPath: String = "$HOME/.kimi-code/bin/kimi",
        codexBinPath: String = "$HOME/.local/bin/codex",
        agyBinPath: String = "$HOME/.local/bin/agy",
        kimiHomePath: String = "$HOME/.kimi-code",
        codexHomePath: String = "$HOME/.codex",
        geminiAgyHomePath: String = "$HOME/.gemini/antigravity",
        dshHomePath: String = "$HOME/.dsh",
        traeHomePath: String = "$HOME/.trae"
    ) {
        self.enableKimiQuota = enableKimiQuota
        self.enableChatGPTQuota = enableChatGPTQuota
        self.enableGeminiQuota = enableGeminiQuota
        self.kimiQuotaWindows = kimiQuotaWindows
        self.chatGPTQuotaWindows = chatGPTQuotaWindows
        self.geminiQuotaWindows = geminiQuotaWindows
        self.kimiAnchorDay = kimiAnchorDay
        self.kimiAnchorTime = kimiAnchorTime
        self.chatGPTAnchorDay = chatGPTAnchorDay
        self.chatGPTAnchorTime = chatGPTAnchorTime
        self.geminiAnchorDay = geminiAnchorDay
        self.geminiAnchorTime = geminiAnchorTime
        self.enableKimiSharedPoolCalibration = enableKimiSharedPoolCalibration
        self.kimiBaselineUsedPercent = kimiBaselineUsedPercent
        self.kimiBaselineRecordedAt = kimiBaselineRecordedAt
        self.kimiBaselineCLICU = kimiBaselineCLICU
        self.kimiCompute = kimiCompute
        self.chatGPTCompute = chatGPTCompute
        self.geminiCompute = geminiCompute
        self.workdays = workdays
        self.workHours = workHours
        self.offHoursWeight = offHoursWeight
        self.nonWorkdayWeight = nonWorkdayWeight
        self.hourWarnRemainingPct = hourWarnRemainingPct
        self.weekWarnRemainingPct = weekWarnRemainingPct
        self.monthWarnRemainingPct = monthWarnRemainingPct
        self.paceOverburnRatio = paceOverburnRatio
        self.surplusNearResetPct = surplusNearResetPct
        self.surplusMinRemainingPct = surplusMinRemainingPct
        self.expectedCountriesText = expectedCountriesText
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.notifyOnChange = notifyOnChange
        self.notifyOnUnexpected = notifyOnUnexpected
        self.notifyOnQuotaRisk = notifyOnQuotaRisk
        self.maskLoggedIPs = maskLoggedIPs
        self.kimiBinPath = kimiBinPath
        self.codexBinPath = codexBinPath
        self.agyBinPath = agyBinPath
        self.kimiHomePath = kimiHomePath
        self.codexHomePath = codexHomePath
        self.geminiAgyHomePath = geminiAgyHomePath
        self.dshHomePath = dshHomePath
        self.traeHomePath = traeHomePath
    }
}

public enum PlaneConfigValidator {
    public static func validate(
        _ draft: EditablePlaneSettings,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [ConfigValidationIssue] {
        var issues: [ConfigValidationIssue] = []

        // 1. Quota windows syntax
        for (label, raw) in [("Kimi 限额窗口", draft.kimiQuotaWindows), ("ChatGPT 限额窗口", draft.chatGPTQuotaWindows), ("Gemini 限额窗口", draft.geminiQuotaWindows)] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                issues.append(ConfigValidationIssue(id: "win-\(label)", severity: .error, field: label, message: "\(label)不能为空（填 auto 或 5h,weekly,monthly 组合）"))
            } else if trimmed.lowercased() != "auto", QuotaWindowPolicy.parse(trimmed, defaultPolicy: QuotaWindowPolicy(allowedKinds: [])).allowedKinds?.isEmpty == true {
                issues.append(ConfigValidationIssue(id: "win-\(label)", severity: .error, field: label, message: "\(label)未识别有效窗口（支持 auto / 5h / day / weekly / monthly）"))
            }
        }

        // 2. Billing anchor times (HH:MM)
        for (label, raw) in [("Kimi 续期时刻", draft.kimiAnchorTime), ("ChatGPT 续期时刻", draft.chatGPTAnchorTime), ("Gemini 续期时刻", draft.geminiAnchorTime)] {
            if !isValidHHMM(raw) {
                issues.append(ConfigValidationIssue(id: "time-\(label)", severity: .error, field: label, message: "\(label)格式需为 HH:MM（00:00 ~ 23:59）"))
            }
        }

        // 3. Shared monthly pool calibration anchor
        if draft.enableKimiSharedPoolCalibration {
            if let pct = Double(draft.kimiBaselineUsedPercent.trimmingCharacters(in: .whitespacesAndNewlines)), (0.0...100.0).contains(pct) {
                // valid
            } else {
                issues.append(ConfigValidationIssue(id: "kimi-cal-pct", severity: .error, field: "共享月池已用%", message: "共享月池已用比例需为 0 ~ 100 之间的数字（如 61.04）"))
            }
            if QuotaDateParser.parseISO8601(draft.kimiBaselineRecordedAt) == nil {
                issues.append(ConfigValidationIssue(id: "kimi-cal-at", severity: .error, field: "校准记录时间", message: "校准时间需为 ISO-8601 格式（可点「按当前时刻自动记录」）"))
            }
            let cliRaw = draft.kimiBaselineCLICU.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cliRaw.isEmpty, (Double(cliRaw) == nil || (Double(cliRaw) ?? -1) < 0) {
                issues.append(ConfigValidationIssue(id: "kimi-cal-cu", severity: .error, field: "校准基线CU", message: "校准基线 CU 需为非负数字（留空将按本地账本自动回推）"))
            }
        }

        // 4. CU capacities
        for (agentLabel, specDraft) in [("Kimi", draft.kimiCompute), ("ChatGPT", draft.chatGPTCompute), ("Gemini", draft.geminiCompute)] {
            var validCount = 0
            for (gateName, raw) in [("5h阀", specDraft.burst5hCU), ("7d周限", specDraft.weeklyPoolCU), ("月限额", specDraft.monthlyCapCU)] {
                let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { continue }
                if let val = Double(t), val >= 0.1, val <= 500.0 {
                    validCount += 1
                } else {
                    issues.append(ConfigValidationIssue(
                        id: "cu-\(agentLabel)-\(gateName)",
                        severity: .error,
                        field: "\(agentLabel) \(gateName) CU",
                        message: "\(agentLabel) \(gateName) CU 需留空或填写 0.1 ~ 500 之间的正数"
                    ))
                }
            }
            if validCount == 0 {
                issues.append(ConfigValidationIssue(
                    id: "cu-\(agentLabel)-empty",
                    severity: .error,
                    field: "\(agentLabel) 算力容量",
                    message: "\(agentLabel) 至少需填写一项有效限额 CU 容量（5h / 周 / 月）"
                ))
            }
        }

        // 5. Work schedule & weights
        if draft.workdays.isEmpty {
            issues.append(ConfigValidationIssue(id: "workdays", severity: .error, field: "工作日", message: "请至少勾选 1 个工作日"))
        }
        let parsedSegments = WorkTimeSegment.parseList(draft.workHours)
        if parsedSegments.isEmpty {
            issues.append(ConfigValidationIssue(id: "workhours", severity: .error, field: "工作时段", message: "工作时段格式需如 09:30-12:30,14:00-19:00"))
        }
        validateRange(draft.offHoursWeight, min: 0.01, max: 1.0, id: "off-w", label: "非工作时段权重", issues: &issues)
        validateRange(draft.nonWorkdayWeight, min: 0.01, max: 1.0, id: "nonwork-w", label: "非工作日权重", issues: &issues)

        // 6. Thresholds
        validateRange(draft.hourWarnRemainingPct, min: 2, max: 80, id: "warn-h", label: "5h预警剩余%", issues: &issues)
        validateRange(draft.weekWarnRemainingPct, min: 2, max: 80, id: "warn-w", label: "周限预警剩余%", issues: &issues)
        validateRange(draft.monthWarnRemainingPct, min: 2, max: 80, id: "warn-m", label: "月限预警剩余%", issues: &issues)
        validateRange(draft.paceOverburnRatio, min: 1.05, max: 3.0, id: "pace-r", label: "超配速比阈值", issues: &issues)
        validateRange(draft.surplusNearResetPct, min: 5, max: 80, id: "surplus-win", label: "临期窗口占比%", issues: &issues)
        validateRange(draft.surplusMinRemainingPct, min: 15, max: 95, id: "surplus-rem", label: "临期富余最低剩余%", issues: &issues)

        // 7. Egress & refresh interval
        let countries = PlaneConfigParser.splitWords(draft.expectedCountriesText)
            .map { $0.uppercased() }
            .filter { !$0.isEmpty }
        if countries.isEmpty || !countries.allSatisfy({ $0.count == 2 && $0.unicodeScalars.allSatisfy { $0.value >= 65 && $0.value <= 90 } }) {
            issues.append(ConfigValidationIssue(id: "countries", severity: .error, field: "预期出口国家", message: "预期出口需填写 2 位大写国家码（如 JP SG US）"))
        }
        if let sec = Int(draft.refreshIntervalSeconds.trimmingCharacters(in: .whitespacesAndNewlines)), (30...3600).contains(sec) {
            // valid
        } else {
            issues.append(ConfigValidationIssue(id: "refresh-sec", severity: .error, field: "轮询间隔", message: "轮询间隔需为 30 ~ 3600 秒之间的整数"))
        }

        // Non-blocking warnings for disabled/missing local CLI executables
        let cliChecks: [(Bool, String, String)] = [
            (draft.enableKimiQuota, "kimi CLI", draft.kimiBinPath),
            (draft.enableChatGPTQuota, "codex CLI", draft.codexBinPath),
            (draft.enableGeminiQuota, "agy CLI", draft.agyBinPath),
        ]
        for (enabled, label, rawPath) in cliChecks where enabled {
            let expanded = PlaneConfigParser.expandPath(rawPath.trimmingCharacters(in: .whitespacesAndNewlines), homeDirectory: homeDirectory)
            if expanded.isEmpty || !FileManager.default.isExecutableFile(atPath: expanded) {
                issues.append(ConfigValidationIssue(
                    id: "warn-bin-\(label)",
                    severity: .warning,
                    field: label,
                    message: "当前路径未检测到可执行 \(label)，运行时会自动尝试标准回退路径"
                ))
            }
        }

        return issues
    }

    public static func isValidHHMM(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), (0...23).contains(h),
              let m = Int(parts[1]), (0...59).contains(m)
        else { return false }
        return true
    }

    private static func validateRange(
        _ raw: String,
        min: Double,
        max: Double,
        id: String,
        label: String,
        issues: inout [ConfigValidationIssue]
    ) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(trimmed), v.isFinite, v >= min, v <= max else {
            issues.append(ConfigValidationIssue(
                id: id,
                severity: .error,
                field: label,
                message: "\(label)需在 \(cleanNum(min)) ~ \(cleanNum(max)) 范围内"
            ))
            return
        }
    }

    private static func cleanNum(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", v) : String(format: "%.2f", v)
    }
}
