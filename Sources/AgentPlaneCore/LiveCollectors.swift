import Foundation

public struct AgentPlaneRuntimeConfig: Equatable, Sendable {
    public let publicIPProbes: [PublicIPProbe]
    public let chatGPTTraceURL: URL
    public let chatGPTAPIURL: URL
    public let geminiEdgeTraceURL: URL
    public let geminiWebURL: URL
    public let notificationOpenURL: URL
    public let expectedCountries: Set<String>
    public let refreshInterval: TimeInterval

    public let enableKimiQuota: Bool
    public let enableChatGPTQuota: Bool
    public let enableGeminiQuota: Bool

    public let kimiBinPath: String
    public let codexBinPath: String
    public let agyBinPath: String
    public let kimiHome: URL
    public let codexHome: URL
    public let geminiAgyHome: URL
    public let dshHome: URL
    public let traeHome: URL
    public let traeCNHome: URL
    public let doubaoWorkAppSupport: URL

    public let workSchedule: WorkScheduleConfig
    public let forecastPolicy: ForecastPolicyConfig
    public let billingConfig: BillingCycleConfig
    public let quotaPolicyConfig: PlanQuotaPolicyConfig
    public let computeProfile: ComputeCapacityProfile

    public let notifyOnChange: Bool
    public let notifyOnUnexpected: Bool
    public let notifyOnQuotaRisk: Bool
    public let maskLoggedIPs: Bool
    public let logDirectory: URL
    public let stateDirectory: URL
    public let primaryConfigURL: URL
    public let primaryCapacityURL: URL

    public static func load(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> AgentPlaneRuntimeConfig {
        let appSupport = homeDirectory.appendingPathComponent("Library/Application Support/oh-my-agent-plane")
        let legacySupport = homeDirectory.appendingPathComponent("Library/Application Support/openai-egress-monitor")
        let defaultLogDir = homeDirectory.appendingPathComponent("Library/Logs/oh-my-agent-plane")

        let primaryConf = appSupport.appendingPathComponent("oh-my-agent-plane.conf")
        let legacyConf = legacySupport.appendingPathComponent("openai-egress-monitor.conf")

        var values: [String: String] = [:]
        if let legacyText = try? String(contentsOf: legacyConf, encoding: .utf8) {
            values.merge(PlaneConfigParser.parseShellConfig(legacyText, homeDirectory: homeDirectory.path)) { _, new in new }
        }
        if let primaryText = try? String(contentsOf: primaryConf, encoding: .utf8) {
            values.merge(PlaneConfigParser.parseShellConfig(primaryText, homeDirectory: homeDirectory.path)) { _, new in new }
        }

        return fromParsedValues(
            values,
            homeDirectory: homeDirectory,
            primaryConfigURL: primaryConf,
            appSupportDirectory: appSupport,
            defaultLogDirectory: defaultLogDir
        )
    }

    public static func fromParsedValues(
        _ values: [String: String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        primaryConfigURL: URL? = nil,
        appSupportDirectory: URL? = nil,
        defaultLogDirectory: URL? = nil
    ) -> AgentPlaneRuntimeConfig {
        let appSupport = appSupportDirectory ?? homeDirectory.appendingPathComponent("Library/Application Support/oh-my-agent-plane")
        let defaultLogDir = defaultLogDirectory ?? homeDirectory.appendingPathComponent("Library/Logs/oh-my-agent-plane")
        let resolvedConfURL = primaryConfigURL ?? appSupport.appendingPathComponent("oh-my-agent-plane.conf")

        let traceURL = httpURLValue(
            values["CHATGPT_TRACE_URL"] ?? values["TRACE_URL"],
            default: "https://chatgpt.com/cdn-cgi/trace"
        )
        let apiURL = httpURLValue(
            values["CHATGPT_API_URL"] ?? values["API_URL"],
            default: "https://api.openai.com"
        )
        let geminiTraceURL = httpURLValue(
            values["GEMINI_EDGE_TRACE_URL"],
            default: "https://www.youtube.com/sw.js_data"
        )
        let geminiWebURL = httpURLValue(
            values["GEMINI_WEB_URL"],
            default: "https://gemini.google.com/"
        )

        let rawLogDir = values["LOG_DIR"]
        let resolvedLogPath: String = {
            guard let rawLogDir, !rawLogDir.contains("openai-egress-monitor") else {
                return defaultLogDir.path
            }
            return PlaneConfigParser.expandPath(rawLogDir, homeDirectory: homeDirectory.path)
        }()

        let primaryCapURL: URL = {
            if let customCap = values["COMPUTE_CAPACITY_FILE"], !customCap.isEmpty {
                return URL(fileURLWithPath: PlaneConfigParser.expandPath(customCap, homeDirectory: homeDirectory.path))
            }
            return appSupport.appendingPathComponent("compute-capacity.json")
        }()

        var capacityCandidates: [URL] = [primaryCapURL, appSupport.appendingPathComponent("compute-capacity.json")]
        if let bundledCap = Bundle.main.resourceURL?.appendingPathComponent("compute-capacity.json") {
            capacityCandidates.append(bundledCap)
        }
        capacityCandidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("config/compute-capacity.json"))

        let parsedCountries = Set(
            PlaneConfigParser.splitWords(values["EXPECTED_LOCS"] ?? "JP SG")
                .map { $0.uppercased() }
                .filter { $0.count == 2 }
        )

        return AgentPlaneRuntimeConfig(
            publicIPProbes: publicIPProbes(from: values),
            chatGPTTraceURL: traceURL,
            chatGPTAPIURL: apiURL,
            geminiEdgeTraceURL: geminiTraceURL,
            geminiWebURL: geminiWebURL,
            notificationOpenURL: httpURLValue(values["NOTIFICATION_OPEN_URL"], default: traceURL.absoluteString),
            expectedCountries: parsedCountries.isEmpty ? ["JP", "SG"] : parsedCountries,
            refreshInterval: TimeInterval(PlaneConfigParser.intValue(values["REFRESH_INTERVAL_SECONDS"], default: 300, min: 30)),
            enableKimiQuota: PlaneConfigParser.boolValue(values["ENABLE_KIMI_QUOTA"], default: true),
            enableChatGPTQuota: PlaneConfigParser.boolValue(values["ENABLE_CHATGPT_QUOTA"], default: true),
            enableGeminiQuota: PlaneConfigParser.boolValue(values["ENABLE_GEMINI_QUOTA"], default: true),
            kimiBinPath: values["KIMI_BIN"] ?? homeDirectory.appendingPathComponent(".kimi-code/bin/kimi").path,
            codexBinPath: values["CODEX_BIN"] ?? homeDirectory.appendingPathComponent(".local/bin/codex").path,
            agyBinPath: values["AGY_BIN"] ?? homeDirectory.appendingPathComponent(".local/bin/agy").path,
            kimiHome: URL(fileURLWithPath: values["KIMI_HOME"] ?? homeDirectory.appendingPathComponent(".kimi-code").path),
            codexHome: URL(fileURLWithPath: values["CODEX_HOME"] ?? homeDirectory.appendingPathComponent(".codex").path),
            geminiAgyHome: URL(fileURLWithPath: values["GEMINI_AGY_HOME"] ?? homeDirectory.appendingPathComponent(".gemini/antigravity").path),
            dshHome: URL(fileURLWithPath: values["DSH_HOME"] ?? homeDirectory.appendingPathComponent(".dsh").path),
            traeHome: URL(fileURLWithPath: values["TRAE_HOME"] ?? homeDirectory.appendingPathComponent(".trae").path),
            traeCNHome: URL(fileURLWithPath: values["TRAE_CN_HOME"] ?? homeDirectory.appendingPathComponent(".trae-cn").path),
            doubaoWorkAppSupport: URL(fileURLWithPath: values["DOUBAOWORK_HOME"] ?? homeDirectory.appendingPathComponent("Library/Application Support/DoubaoWork").path),
            workSchedule: WorkScheduleConfig.fromConfigValues(values),
            forecastPolicy: ForecastPolicyConfig.fromConfigValues(values),
            billingConfig: BillingCycleConfig.fromConfigValues(values),
            quotaPolicyConfig: PlanQuotaPolicyConfig.fromConfigValues(values),
            computeProfile: ComputeCapacityProfile.load(candidateURLs: capacityCandidates),
            notifyOnChange: PlaneConfigParser.boolValue(values["NOTIFY_ON_CHANGE"], default: true),
            notifyOnUnexpected: PlaneConfigParser.boolValue(values["NOTIFY_ON_UNEXPECTED"], default: true),
            notifyOnQuotaRisk: PlaneConfigParser.boolValue(values["NOTIFY_ON_QUOTA_RISK"], default: true),
            maskLoggedIPs: PlaneConfigParser.boolValue(values["MASK_LOGGED_IPS"], default: true),
            logDirectory: URL(fileURLWithPath: resolvedLogPath),
            stateDirectory: appSupport,
            primaryConfigURL: resolvedConfURL,
            primaryCapacityURL: primaryCapURL
        )
    }

    /// True only when network probe endpoints, enabled CLI collectors, window filtering policies, or local agent directories changed.
    public func requiresCollectorReload(comparedTo other: AgentPlaneRuntimeConfig) -> Bool {
        publicIPProbes != other.publicIPProbes
            || chatGPTTraceURL != other.chatGPTTraceURL
            || chatGPTAPIURL != other.chatGPTAPIURL
            || geminiEdgeTraceURL != other.geminiEdgeTraceURL
            || geminiWebURL != other.geminiWebURL
            || enableKimiQuota != other.enableKimiQuota
            || enableChatGPTQuota != other.enableChatGPTQuota
            || enableGeminiQuota != other.enableGeminiQuota
            || quotaPolicyConfig != other.quotaPolicyConfig
            || kimiBinPath != other.kimiBinPath
            || codexBinPath != other.codexBinPath
            || agyBinPath != other.agyBinPath
            || kimiHome != other.kimiHome
            || codexHome != other.codexHome
            || geminiAgyHome != other.geminiAgyHome
            || dshHome != other.dshHome
            || traeHome != other.traeHome
            || traeCNHome != other.traeCNHome
            || doubaoWorkAppSupport != other.doubaoWorkAppSupport
    }

    private static func httpURLValue(_ value: String?, default defaultValue: String) -> URL {
        if let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let candidate = URL(string: raw),
           let scheme = candidate.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           candidate.host != nil
        {
            return candidate
        }
        return URL(string: defaultValue)!
    }

    private static func publicIPProbes(from values: [String: String]) -> [PublicIPProbe] {
        if let raw = values["PUBLIC_IP_PROBES"] {
            let probes = raw
                .split(separator: ";")
                .compactMap { PublicIPProbe.parse(String($0)) }
            if !probes.isEmpty {
                return probes
            }
        }
        let legacyURL = httpURLValue(values["IPINFO_URL"], default: "https://ipinfo.io/json")
        return [
            PublicIPProbe(adapter: .ipinfoJSON, url: legacyURL),
            PublicIPProbe(adapter: .ipapiJSON, url: URL(string: "https://ipapi.co/json/")!),
            PublicIPProbe(adapter: .ipwhoisJSON, url: URL(string: "https://ipwho.is/")!),
        ]
    }
}

// MARK: - Round-Trip Config & Compute-Capacity Store

public enum PlaneConfigStore {
    public static func editableSettings(
        from config: AgentPlaneRuntimeConfig,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> EditablePlaneSettings {
        let homePath = homeDirectory.path
        let rawDoc: PlaneConfigDocument = {
            if let text = try? String(contentsOf: config.primaryConfigURL, encoding: .utf8) {
                return PlaneConfigDocument.parse(text)
            }
            return PlaneConfigDocument()
        }()
        let rawMap = rawDoc.rawValues

        func formatWindows(_ policy: QuotaWindowPolicy, rawKey: String, defaultText: String) -> String {
            if let raw = rawMap[rawKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                return raw
            }
            guard let kinds = policy.allowedKinds else { return "auto" }
            var parts: [String] = []
            if kinds.contains(.hourly) { parts.append("5h") }
            if kinds.contains(.daily) { parts.append("day") }
            if kinds.contains(.weekly) { parts.append("weekly") }
            if kinds.contains(.monthly) { parts.append("monthly") }
            return parts.isEmpty ? defaultText : parts.joined(separator: ",")
        }

        let workSegString: String = {
            if let raw = rawMap["WORK_HOURS"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                return raw
            }
            return config.workSchedule.workSegments.map { seg in
                String(
                    format: "%02d:%02d-%02d:%02d",
                    seg.startMinuteOfDay / 60, seg.startMinuteOfDay % 60,
                    seg.endMinuteOfDay / 60, seg.endMinuteOfDay % 60
                )
            }.joined(separator: ",")
        }()

        let iso = ISO8601DateFormatter()
        iso.timeZone = config.workSchedule.timeZone
        iso.formatOptions = [.withInternetDateTime]

        let kimiCal = config.billingConfig.kimiMonthlyCalibration
        let kimiSpec = config.computeProfile.spec(for: .kimi, planLabel: nil)
        let chatSpec = config.computeProfile.spec(for: .chatgpt, planLabel: nil)
        let gemSpec = config.computeProfile.spec(for: .gemini, planLabel: nil)

        return EditablePlaneSettings(
            enableKimiQuota: config.enableKimiQuota,
            enableChatGPTQuota: config.enableChatGPTQuota,
            enableGeminiQuota: config.enableGeminiQuota,
            kimiQuotaWindows: formatWindows(config.quotaPolicyConfig.kimi, rawKey: "KIMI_QUOTA_WINDOWS", defaultText: "5h,monthly"),
            chatGPTQuotaWindows: formatWindows(config.quotaPolicyConfig.chatgpt, rawKey: "CHATGPT_QUOTA_WINDOWS", defaultText: "auto"),
            geminiQuotaWindows: formatWindows(config.quotaPolicyConfig.gemini, rawKey: "GEMINI_QUOTA_WINDOWS", defaultText: "auto"),
            kimiAnchorDay: config.billingConfig.kimiAnchorDay,
            kimiAnchorTime: BillingCycleConfig.formatAnchorTime(config.billingConfig.kimiAnchorMinute),
            chatGPTAnchorDay: config.billingConfig.chatGPTAnchorDay,
            chatGPTAnchorTime: BillingCycleConfig.formatAnchorTime(config.billingConfig.chatGPTAnchorMinute),
            geminiAnchorDay: config.billingConfig.geminiAnchorDay,
            geminiAnchorTime: BillingCycleConfig.formatAnchorTime(config.billingConfig.geminiAnchorMinute),
            enableKimiSharedPoolCalibration: kimiCal != nil,
            kimiBaselineUsedPercent: kimiCal.map { String(format: "%.2f", $0.usedPercent) } ?? "",
            kimiBaselineRecordedAt: kimiCal.map { iso.string(from: $0.recordedAt) } ?? "",
            kimiBaselineCLICU: kimiCal?.baselineCLICU.map { String(format: "%.2f", $0) } ?? "",
            kimiCompute: .from(spec: kimiSpec),
            chatGPTCompute: .from(spec: chatSpec),
            geminiCompute: .from(spec: gemSpec),
            workdays: config.workSchedule.workdays,
            workHours: workSegString,
            offHoursWeight: String(format: "%.2f", config.workSchedule.offHoursWeight),
            nonWorkdayWeight: String(format: "%.2f", config.workSchedule.nonWorkdayWeight),
            hourWarnRemainingPct: String(format: "%.0f", (config.forecastPolicy.hourWindowWarnRemaining * 100.0).rounded()),
            weekWarnRemainingPct: String(format: "%.0f", (config.forecastPolicy.weekWindowWarnRemaining * 100.0).rounded()),
            monthWarnRemainingPct: String(format: "%.0f", (config.forecastPolicy.monthWindowWarnRemaining * 100.0).rounded()),
            paceOverburnRatio: String(format: "%.2f", config.forecastPolicy.paceOverburnRatio),
            surplusNearResetPct: String(format: "%.0f", (config.forecastPolicy.surplusNearResetFraction * 100.0).rounded()),
            surplusMinRemainingPct: String(format: "%.0f", (config.forecastPolicy.surplusMinRemaining * 100.0).rounded()),
            expectedCountriesText: config.expectedCountries.sorted().joined(separator: " "),
            refreshIntervalSeconds: "\(Int(config.refreshInterval.rounded()))",
            notifyOnChange: config.notifyOnChange,
            notifyOnUnexpected: config.notifyOnUnexpected,
            notifyOnQuotaRisk: config.notifyOnQuotaRisk,
            maskLoggedIPs: config.maskLoggedIPs,
            kimiBinPath: PlaneConfigParser.collapseHomePath(config.kimiBinPath, homeDirectory: homePath),
            codexBinPath: PlaneConfigParser.collapseHomePath(config.codexBinPath, homeDirectory: homePath),
            agyBinPath: PlaneConfigParser.collapseHomePath(config.agyBinPath, homeDirectory: homePath),
            kimiHomePath: PlaneConfigParser.collapseHomePath(config.kimiHome.path, homeDirectory: homePath),
            codexHomePath: PlaneConfigParser.collapseHomePath(config.codexHome.path, homeDirectory: homePath),
            geminiAgyHomePath: PlaneConfigParser.collapseHomePath(config.geminiAgyHome.path, homeDirectory: homePath),
            dshHomePath: PlaneConfigParser.collapseHomePath(config.dshHome.path, homeDirectory: homePath),
            traeHomePath: PlaneConfigParser.collapseHomePath(config.traeHome.path, homeDirectory: homePath)
        )
    }

    /// Saves validated settings to `.conf` (preserving comments & collapsing `$HOME`) and `compute-capacity.json`, returning the reloaded config.
    @discardableResult
    public static func save(
        draft: EditablePlaneSettings,
        currentConfig: AgentPlaneRuntimeConfig,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date()
    ) throws -> AgentPlaneRuntimeConfig {
        let homePath = homeDirectory.path
        let errors = PlaneConfigValidator.validate(draft, homeDirectory: homePath).filter { $0.severity == .error }
        if let firstErr = errors.first {
            throw NSError(domain: "PlaneConfigStore", code: 1, userInfo: [NSLocalizedDescriptionKey: firstErr.message])
        }

        let confURL = currentConfig.primaryConfigURL
        let capURL = currentConfig.primaryCapacityURL
        try FileManager.default.createDirectory(at: confURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: capURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let existingConf = (try? String(contentsOf: confURL, encoding: .utf8)) ?? "# oh-my-agent-plane configuration\n"
        var doc = PlaneConfigDocument.parse(existingConf)

        doc.set("ENABLE_KIMI_QUOTA", value: draft.enableKimiQuota ? "1" : "0")
        doc.set("ENABLE_CHATGPT_QUOTA", value: draft.enableChatGPTQuota ? "1" : "0")
        doc.set("ENABLE_GEMINI_QUOTA", value: draft.enableGeminiQuota ? "1" : "0")

        doc.set("KIMI_QUOTA_WINDOWS", value: draft.kimiQuotaWindows.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("CHATGPT_QUOTA_WINDOWS", value: draft.chatGPTQuotaWindows.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("GEMINI_QUOTA_WINDOWS", value: draft.geminiQuotaWindows.trimmingCharacters(in: .whitespacesAndNewlines))

        doc.set("KIMI_BILLING_ANCHOR_DAY", value: "\(min(max(draft.kimiAnchorDay, 0), 31))")
        doc.set("KIMI_BILLING_ANCHOR_TIME", value: draft.kimiAnchorTime.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("CHATGPT_BILLING_ANCHOR_DAY", value: "\(min(max(draft.chatGPTAnchorDay, 0), 31))")
        doc.set("CHATGPT_BILLING_ANCHOR_TIME", value: draft.chatGPTAnchorTime.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("GEMINI_BILLING_ANCHOR_DAY", value: "\(min(max(draft.geminiAnchorDay, 0), 31))")
        doc.set("GEMINI_BILLING_ANCHOR_TIME", value: draft.geminiAnchorTime.trimmingCharacters(in: .whitespacesAndNewlines))

        if draft.enableKimiSharedPoolCalibration {
            doc.set("KIMI_MONTHLY_USED_BASELINE_PCT", value: draft.kimiBaselineUsedPercent.trimmingCharacters(in: .whitespacesAndNewlines))
            doc.set("KIMI_MONTHLY_USED_BASELINE_AT", value: draft.kimiBaselineRecordedAt.trimmingCharacters(in: .whitespacesAndNewlines))
            let cliCU = draft.kimiBaselineCLICU.trimmingCharacters(in: .whitespacesAndNewlines)
            if cliCU.isEmpty {
                doc.remove("KIMI_MONTHLY_USED_BASELINE_CLI_CU")
            } else {
                doc.set("KIMI_MONTHLY_USED_BASELINE_CLI_CU", value: cliCU)
            }
        } else {
            doc.remove("KIMI_MONTHLY_USED_BASELINE_PCT")
            doc.remove("KIMI_MONTHLY_USED_BASELINE_AT")
            doc.remove("KIMI_MONTHLY_USED_BASELINE_CLI_CU")
        }

        let sortedWorkdays = draft.workdays.filter { (1...7).contains($0) }.sorted().map(String.init).joined(separator: " ")
        doc.set("WORKDAYS", value: sortedWorkdays)
        doc.set("WORK_HOURS", value: draft.workHours.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("OFF_HOURS_WEIGHT", value: draft.offHoursWeight.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("NON_WORKDAY_WEIGHT", value: draft.nonWorkdayWeight.trimmingCharacters(in: .whitespacesAndNewlines))

        func pctToFracString(_ raw: String) -> String {
            let v = (Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 15.0) / 100.0
            return String(format: "%.2f", min(max(v, 0.01), 0.99))
        }
        doc.set("HOUR_WINDOW_WARN_REMAINING", value: pctToFracString(draft.hourWarnRemainingPct))
        doc.set("WEEK_WINDOW_WARN_REMAINING", value: pctToFracString(draft.weekWarnRemainingPct))
        doc.set("MONTH_WINDOW_WARN_REMAINING", value: pctToFracString(draft.monthWarnRemainingPct))
        doc.set("PACE_OVERBURN_RATIO", value: draft.paceOverburnRatio.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("SURPLUS_NEAR_RESET_FRACTION", value: pctToFracString(draft.surplusNearResetPct))
        doc.set("SURPLUS_MIN_REMAINING", value: pctToFracString(draft.surplusMinRemainingPct))

        let normCountries = PlaneConfigParser.splitWords(draft.expectedCountriesText)
            .map { $0.uppercased() }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        doc.set("EXPECTED_LOCS", value: normCountries)
        doc.set("REFRESH_INTERVAL_SECONDS", value: draft.refreshIntervalSeconds.trimmingCharacters(in: .whitespacesAndNewlines))
        doc.set("NOTIFY_ON_CHANGE", value: draft.notifyOnChange ? "1" : "0")
        doc.set("NOTIFY_ON_UNEXPECTED", value: draft.notifyOnUnexpected ? "1" : "0")
        doc.set("NOTIFY_ON_QUOTA_RISK", value: draft.notifyOnQuotaRisk ? "1" : "0")
        doc.set("MASK_LOGGED_IPS", value: draft.maskLoggedIPs ? "1" : "0")

        doc.set("KIMI_BIN", value: PlaneConfigParser.collapseHomePath(draft.kimiBinPath, homeDirectory: homePath))
        doc.set("CODEX_BIN", value: PlaneConfigParser.collapseHomePath(draft.codexBinPath, homeDirectory: homePath))
        doc.set("AGY_BIN", value: PlaneConfigParser.collapseHomePath(draft.agyBinPath, homeDirectory: homePath))
        doc.set("KIMI_HOME", value: PlaneConfigParser.collapseHomePath(draft.kimiHomePath, homeDirectory: homePath))
        doc.set("CODEX_HOME", value: PlaneConfigParser.collapseHomePath(draft.codexHomePath, homeDirectory: homePath))
        doc.set("GEMINI_AGY_HOME", value: PlaneConfigParser.collapseHomePath(draft.geminiAgyHomePath, homeDirectory: homePath))
        doc.set("DSH_HOME", value: PlaneConfigParser.collapseHomePath(draft.dshHomePath, homeDirectory: homePath))
        doc.set("TRAE_HOME", value: PlaneConfigParser.collapseHomePath(draft.traeHomePath, homeDirectory: homePath))
        doc.set("COMPUTE_CAPACITY_FILE", value: PlaneConfigParser.collapseHomePath(capURL.path, homeDirectory: homePath))

        try doc.render().write(to: confURL, atomically: true, encoding: .utf8)

        let updatedCapProfile = currentConfig.computeProfile.updatingActiveSpecs(
            kimi: draft.kimiCompute.toSpec(fallbackTier: "Moderato"),
            chatgpt: draft.chatGPTCompute.toSpec(fallbackTier: "Pro Lite"),
            gemini: draft.geminiCompute.toSpec(fallbackTier: "Ultra 5x")
        )
        let existingCapData = try? Data(contentsOf: capURL)
        if let serializedCap = updatedCapProfile.serializeJSON(preservingExisting: existingCapData, now: now) {
            try serializedCap.write(to: capURL, options: .atomic)
        }

        let parsedMap = PlaneConfigParser.parseShellConfig(doc.render(), homeDirectory: homePath)
        return AgentPlaneRuntimeConfig.fromParsedValues(
            parsedMap,
            homeDirectory: homeDirectory,
            primaryConfigURL: confURL,
            appSupportDirectory: currentConfig.stateDirectory,
            defaultLogDirectory: currentConfig.logDirectory
        )
    }
}

public struct AgentPlaneState: Sendable {
    public var timestamp: Date
    public var publicInfo: IPInfo?
    public var publicProvider: String?
    public var publicProviderURL: String?
    public var publicError: String?

    public var chatGPTTrace: ChatGPTTrace?
    public var chatGPTAPIColo: String?
    public var chatGPTAPICFRay: String?
    public var chatGPTTraceError: String?
    public var chatGPTAPIError: String?

    public var geminiEdge: GeminiEdgeTrace?
    public var geminiEdgeError: String?

    public var quotas: [AgentQuotaSnapshot]
    public var dispatchPlan: DispatchPlan
    public var tokenUsage: TokenUsageReport
    public var glyphSpec: MenuBarGlyphSpec

    public init(
        timestamp: Date = Date(),
        publicInfo: IPInfo? = nil,
        publicProvider: String? = nil,
        publicProviderURL: String? = nil,
        publicError: String? = nil,
        chatGPTTrace: ChatGPTTrace? = nil,
        chatGPTAPIColo: String? = nil,
        chatGPTAPICFRay: String? = nil,
        chatGPTTraceError: String? = nil,
        chatGPTAPIError: String? = nil,
        geminiEdge: GeminiEdgeTrace? = nil,
        geminiEdgeError: String? = nil,
        quotas: [AgentQuotaSnapshot] = [],
        dispatchPlan: DispatchPlan = DispatchPlan(
            workSlotText: "--",
            recommendedPrimary: nil,
            headlineRecommendation: "正在同步三端订阅供给与月度账期...",
            insights: [],
            agentForecasts: []
        ),
        tokenUsage: TokenUsageReport = .empty,
        glyphSpec: MenuBarGlyphSpec = MenuBarGlyphSpec()
    ) {
        self.timestamp = timestamp
        self.publicInfo = publicInfo
        self.publicProvider = publicProvider
        self.publicProviderURL = publicProviderURL
        self.publicError = publicError
        self.chatGPTTrace = chatGPTTrace
        self.chatGPTAPIColo = chatGPTAPIColo
        self.chatGPTAPICFRay = chatGPTAPICFRay
        self.chatGPTTraceError = chatGPTTraceError
        self.chatGPTAPIError = chatGPTAPIError
        self.geminiEdge = geminiEdge
        self.geminiEdgeError = geminiEdgeError
        self.quotas = quotas
        self.dispatchPlan = dispatchPlan
        self.tokenUsage = tokenUsage
        self.glyphSpec = glyphSpec
    }
}

// MARK: - Unified Single-Pass Evaluation & Instant Recompute Engine

public enum AgentPlaneEngine {
    /// Instantaneous (<2ms) pure in-memory recomputation when schedule, thresholds, billing anchors, CU profile, or expected countries change.
    public static func recompute(
        state: AgentPlaneState,
        config: AgentPlaneRuntimeConfig,
        now: Date = Date()
    ) -> AgentPlaneState {
        let updatedTokens = state.tokenUsage.recomputingWorkdays(
            config.workSchedule.workdays,
            timeZone: config.workSchedule.timeZone
        )
        let plan = ForecastEngine.evaluate(
            snapshots: state.quotas,
            schedule: config.workSchedule,
            policy: config.forecastPolicy,
            billingConfig: config.billingConfig,
            computeProfile: config.computeProfile,
            tokenUsage: updatedTokens,
            now: now
        )
        let glyph = MenuBarGlyphBuilder.build(
            publicCountry: state.publicInfo?.country,
            chatGPTCountry: state.chatGPTTrace?.country,
            geminiEdge: state.geminiEdge,
            expectedCountries: config.expectedCountries,
            plan: plan
        )
        var next = state
        next.timestamp = now
        next.tokenUsage = updatedTokens
        next.dispatchPlan = plan
        next.glyphSpec = glyph
        return next
    }
}

public enum AgentPlaneCollector {
    private static let ephemeralSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    public static func collectAll(config: AgentPlaneRuntimeConfig, now: Date = Date()) async -> AgentPlaneState {
        let burnURL = config.stateDirectory.appendingPathComponent("quota-burn-history.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let priorPoints = (try? Data(contentsOf: burnURL)).flatMap { try? decoder.decode([RecordedWindowPoint].self, from: $0) } ?? []
        let result = await collectAndEvaluate(config: config, priorBurnPoints: priorPoints, now: now)
        return result.state
    }

    /// Unified single-pass pipeline: concurrent telemetry collection -> history enrichment -> forecast synthesis -> glyph build.
    public static func collectAndEvaluate(
        config: AgentPlaneRuntimeConfig,
        priorBurnPoints: [RecordedWindowPoint],
        now: Date = Date()
    ) async -> (state: AgentPlaneState, updatedBurnPoints: [RecordedWindowPoint]) {
        async let publicTask = fetchPublicIP(probes: config.publicIPProbes)
        async let chatTraceTask = fetchChatGPTTrace(traceURL: config.chatGPTTraceURL, apiURL: config.chatGPTAPIURL)
        async let geminiProbeTask = fetchGeminiEdge(edgeURL: config.geminiEdgeTraceURL, webURL: config.geminiWebURL)
        async let quotasTask = collectQuotas(config: config, now: now)
        async let tokenUsageTask = collectTokenUsage(config: config, now: now)

        let pub = await publicTask
        let chat = await chatTraceTask
        let gemProbe = await geminiProbeTask
        let rawQuotas = await quotasTask
        let tokenUsage = await tokenUsageTask

        let (enrichedQuotas, updatedBurnPoints) = QuotaHistoryTracker.enrichAndRecord(
            snapshots: rawQuotas,
            priorPoints: priorBurnPoints,
            now: now
        )

        var resolvedGeminiEdge = gemProbe.trace
        if let geminiQuota = enrichedQuotas.first(where: { $0.agent == .gemini }) {
            let mergedEligibility: GeminiEligibilityStatus = {
                if case .locationBlocked(let reason) = geminiQuota.status {
                    return .locationBlocked(reason)
                }
                if let current = resolvedGeminiEdge?.eligibility, case .locationBlocked = current {
                    return current
                }
                if case .live = geminiQuota.status {
                    return .eligible
                }
                return resolvedGeminiEdge?.eligibility ?? .reachableOnly
            }()
            if let existing = resolvedGeminiEdge {
                resolvedGeminiEdge = GeminiEdgeTrace(
                    ip: existing.ip,
                    country: existing.country,
                    locale: existing.locale,
                    edgeServer: existing.edgeServer,
                    webHTTPStatus: existing.webHTTPStatus,
                    eligibility: mergedEligibility
                )
            } else if case .locationBlocked(let reason) = geminiQuota.status {
                resolvedGeminiEdge = GeminiEdgeTrace(
                    ip: nil,
                    country: nil,
                    eligibility: .locationBlocked(reason)
                )
            }
        }

        let plan = ForecastEngine.evaluate(
            snapshots: enrichedQuotas,
            schedule: config.workSchedule,
            policy: config.forecastPolicy,
            billingConfig: config.billingConfig,
            computeProfile: config.computeProfile,
            tokenUsage: tokenUsage,
            now: now
        )

        let glyph = MenuBarGlyphBuilder.build(
            publicCountry: pub.info?.country,
            chatGPTCountry: chat.trace?.country,
            geminiEdge: resolvedGeminiEdge,
            expectedCountries: config.expectedCountries,
            plan: plan
        )

        let state = AgentPlaneState(
            timestamp: now,
            publicInfo: pub.info,
            publicProvider: pub.provider,
            publicProviderURL: pub.providerURL,
            publicError: pub.error,
            chatGPTTrace: chat.trace,
            chatGPTAPIColo: chat.apiColo,
            chatGPTAPICFRay: chat.apiCFRay,
            chatGPTTraceError: chat.traceError,
            chatGPTAPIError: chat.apiError,
            geminiEdge: resolvedGeminiEdge,
            geminiEdgeError: gemProbe.error,
            quotas: enrichedQuotas,
            dispatchPlan: plan,
            tokenUsage: tokenUsage,
            glyphSpec: glyph
        )
        return (state, updatedBurnPoints)
    }

    private static func collectTokenUsage(config: AgentPlaneRuntimeConfig, now: Date) async -> TokenUsageReport {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let cacheURL = config.stateDirectory.appendingPathComponent("token-usage-cache-v2.json")
                let ledgerURL = config.stateDirectory.appendingPathComponent("token-daily-ledger-v1.json")
                let report = LocalTokenUsageCollector.collect(
                    kimiHome: config.kimiHome,
                    codexHome: config.codexHome,
                    geminiAgyHome: config.geminiAgyHome,
                    dshHome: config.dshHome,
                    traeHome: config.traeHome,
                    traeCNHome: config.traeCNHome,
                    doubaoWorkAppSupport: config.doubaoWorkAppSupport,
                    cacheFileURL: cacheURL,
                    ledgerFileURL: ledgerURL,
                    workdays: config.workSchedule.workdays,
                    now: now,
                    timeZone: config.workSchedule.timeZone
                )
                continuation.resume(returning: report)
            }
        }
    }

    // MARK: - Egress Probes

    private static func fetchPublicIP(probes: [PublicIPProbe]) async -> (info: IPInfo?, provider: String?, providerURL: String?, error: String?) {
        var errors: [String] = []
        for probe in probes {
            do {
                let (data, _) = try await fetchData(from: probe.url)
                let decoded = try probe.adapter.decode(data)
                return (decoded, probe.adapter.rawValue, probe.url.absoluteString, nil)
            } catch {
                errors.append("\(probe.adapter.rawValue): \(error.localizedDescription)")
            }
        }
        return (nil, nil, nil, errors.joined(separator: " | "))
    }

    private static func fetchChatGPTTrace(traceURL: URL, apiURL: URL) async -> (trace: ChatGPTTrace?, apiColo: String?, apiCFRay: String?, traceError: String?, apiError: String?) {
        var trace: ChatGPTTrace?
        var traceError: String?
        do {
            let (data, _) = try await fetchData(from: traceURL)
            trace = ChatGPTTrace.parse(String(data: data, encoding: .utf8) ?? "")
        } catch {
            traceError = error.localizedDescription
        }

        var apiColo: String?
        var apiCFRay: String?
        var apiError: String?
        do {
            var req = URLRequest(url: apiURL)
            req.httpMethod = "HEAD"
            let (_, resp) = try await fetchRequest(req)
            if let http = resp as? HTTPURLResponse {
                apiCFRay = http.value(forHTTPHeaderField: "cf-ray")
                apiColo = apiCFRay?.split(separator: "-").last.map(String.init)
            }
        } catch {
            apiError = error.localizedDescription
        }
        return (trace, apiColo, apiCFRay, traceError, apiError)
    }

    private static func fetchGeminiEdge(edgeURL: URL, webURL: URL) async -> (trace: GeminiEdgeTrace?, error: String?) {
        async let swTask: Result<(String?, String?, String?, String?), Error> = {
            do {
                var req = URLRequest(url: edgeURL)
                req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await fetchRequest(req)
                let body = String(data: data, encoding: .utf8) ?? ""
                let parsed = GeminiEdgeTrace.parseGoogleSwJsData(body)
                let server = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "server")
                return .success((parsed.ip, parsed.country, parsed.locale, server))
            } catch {
                return .failure(error)
            }
        }()

        async let webTask: Result<(Int, String?, Bool), Error> = {
            do {
                var req = URLRequest(url: webURL)
                req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await fetchRequest(req)
                let http = resp as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                let server = http?.value(forHTTPHeaderField: "server")
                let finalURL = resp.url?.absoluteString.lowercased() ?? ""
                let snippet = String(data: data.prefix(65_536), encoding: .utf8)?.lowercased() ?? ""
                let unavailable = finalURL.contains("/faq") || snippet.contains("app_unavailable")
                return .success((status, server, unavailable))
            } catch {
                return .failure(error)
            }
        }()

        let swRes = await swTask
        let webRes = await webTask

        var ip: String?
        var country: String?
        var locale: String?
        var server: String?
        var statusCode: Int?
        var eligibility: GeminiEligibilityStatus = .reachableOnly
        var errors: [String] = []

        switch swRes {
        case .success(let tuple):
            ip = tuple.0
            country = tuple.1
            locale = tuple.2
            server = tuple.3
        case .failure(let err):
            errors.append(err.localizedDescription)
        }

        switch webRes {
        case .success(let (code, webServer, unavailable)):
            statusCode = code
            if server == nil { server = webServer }
            if unavailable {
                eligibility = .locationBlocked("Gemini Web 地区受限")
            } else if (200..<400).contains(code) {
                eligibility = .reachableOnly
            } else {
                eligibility = .unreachable("HTTP \(code)")
            }
        case .failure(let err):
            errors.append(err.localizedDescription)
            if country == nil {
                eligibility = .unreachable(err.localizedDescription)
            }
        }

        if ip == nil && country == nil && statusCode == nil {
            return (nil, errors.joined(separator: " | "))
        }

        return (
            GeminiEdgeTrace(
                ip: ip,
                country: country,
                locale: locale,
                edgeServer: server,
                webHTTPStatus: statusCode,
                eligibility: eligibility
            ),
            nil
        )
    }

    // MARK: - Pure CLI / Local RPC Quota Collection (Zero Credential File Access)

    private static func collectQuotas(config: AgentPlaneRuntimeConfig, now: Date) async -> [AgentQuotaSnapshot] {
        let tz = config.workSchedule.timeZone
        async let kimiTask: AgentQuotaSnapshot? = config.enableKimiQuota
            ? fetchKimiQuotaViaCLI(
                kimiBin: config.kimiBinPath,
                windowPolicy: config.quotaPolicyConfig.kimi,
                computeProfile: config.computeProfile,
                now: now
            )
            : nil
        async let chatTask: AgentQuotaSnapshot? = config.enableChatGPTQuota
            ? fetchChatGPTQuotaViaCLI(
                codexBin: config.codexBinPath,
                codexHome: config.codexHome,
                anchorDay: config.billingConfig.chatGPTAnchorDay,
                windowPolicy: config.quotaPolicyConfig.chatgpt,
                timeZone: tz,
                now: now
            )
            : nil
        async let geminiTask: AgentQuotaSnapshot? = config.enableGeminiQuota
            ? fetchGeminiQuotaViaCLI(
                agyHome: config.geminiAgyHome,
                agyBin: config.agyBinPath,
                anchorDay: config.billingConfig.geminiAnchorDay,
                windowPolicy: config.quotaPolicyConfig.gemini,
                now: now
            )
            : nil

        let results = await [kimiTask, chatTask, geminiTask]
        return results.compactMap { $0 }
    }

    // MARK: 1. Kimi (`kimi web --no-open --port 0` -> `GET /api/v1/oauth/usage` + `/api/v1/oauth/userinfo` tier name)

    private static func fetchKimiQuotaViaCLI(
        kimiBin: String,
        windowPolicy: QuotaWindowPolicy,
        computeProfile: ComputeCapacityProfile,
        now: Date
    ) async -> AgentQuotaSnapshot {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let bin = resolveExecutablePath(preferred: kimiBin, fallbacks: [
            home.appendingPathComponent(".kimi-code/bin/kimi").path,
            home.appendingPathComponent(".local/bin/kimi").path,
            "/opt/homebrew/bin/kimi",
            "/usr/local/bin/kimi",
        ]) else {
            return AgentQuotaSnapshot(
                agent: .kimi,
                planLabel: computeProfile.spec(for: .kimi, planLabel: nil).tier,
                status: .notLoggedIn,
                windows: [],
                statusDetail: "未检测到 kimi CLI",
                updatedAt: now
            )
        }

        guard let result = await queryKimiLocalServerUsage(executable: bin, timeoutSeconds: 15) else {
            return AgentQuotaSnapshot(
                agent: .kimi,
                planLabel: computeProfile.spec(for: .kimi, planLabel: nil).tier,
                status: .error("CLI接口异常"),
                windows: [],
                updatedAt: now
            )
        }

        let kimiSpec = computeProfile.spec(for: .kimi, planLabel: result.tierName)
        let prefersMonthly = (kimiSpec.monthlyCapCU != nil && kimiSpec.weeklyPoolCU == nil)
        guard let parsed = try? KimiQuotaParser.parseLocalServerUsageJSON(
            result.usageData,
            windowPolicy: windowPolicy,
            prefersMonthlySummary: prefersMonthly,
            detectedTierName: result.tierName,
            now: now
        ) else {
            return AgentQuotaSnapshot(
                agent: .kimi,
                planLabel: result.tierName ?? kimiSpec.tier,
                status: .error("CLI接口解析异常"),
                windows: [],
                updatedAt: now
            )
        }

        return parsed
    }

    private static func queryKimiLocalServerUsage(executable: String, timeoutSeconds: TimeInterval) async -> (usageData: Data, tierName: String?)? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = ["web", "--no-open", "--port", "0"]
                proc.environment = buildCLIEnvironment()

                let outPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = outPipe

                let lock = NSLock()
                let endpointSem = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var buffer = ""
                nonisolated(unsafe) var matchedEndpoint: (baseURL: String, token: String?)?

                let handle = outPipe.fileHandleForReading
                handle.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    guard !chunk.isEmpty else {
                        fh.readabilityHandler = nil
                        endpointSem.signal()
                        return
                    }
                    guard let text = String(data: chunk, encoding: .utf8) else { return }
                    lock.lock()
                    buffer += text
                    if matchedEndpoint == nil, let match = extractKimiLoopbackEndpoint(from: buffer) {
                        matchedEndpoint = match
                        lock.unlock()
                        endpointSem.signal()
                        return
                    }
                    lock.unlock()
                }

                do {
                    try proc.run()
                } catch {
                    handle.readabilityHandler = nil
                    continuation.resume(returning: nil)
                    return
                }
                defer {
                    handle.readabilityHandler = nil
                    if proc.isRunning {
                        proc.terminate()
                    }
                }

                _ = endpointSem.wait(timeout: .now() + timeoutSeconds)
                lock.lock()
                let endpointMatch = matchedEndpoint
                lock.unlock()

                guard let match = endpointMatch,
                      let endpoint = URL(string: "\(match.baseURL)/api/v1/oauth/usage")
                else {
                    continuation.resume(returning: nil)
                    return
                }

                var req = URLRequest(url: endpoint)
                req.timeoutInterval = 6
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                if let token = match.token, !token.isEmpty {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }

                let sem = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var responseData: Data?
                let task = ephemeralSession.dataTask(with: req) { data, resp, _ in
                    if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                        responseData = data
                    }
                    sem.signal()
                }
                task.resume()
                _ = sem.wait(timeout: .now() + 7)

                guard let usageData = responseData else {
                    continuation.resume(returning: nil)
                    return
                }

                // Best-effort non-PII tier lookup (`data.userInfo.userLevelName` only; discard raw JSON immediately).
                var tierName: String?
                if let userInfoURL = URL(string: "\(match.baseURL)/api/v1/oauth/userinfo") {
                    var uReq = URLRequest(url: userInfoURL)
                    uReq.timeoutInterval = 2
                    uReq.setValue("application/json", forHTTPHeaderField: "Accept")
                    if let token = match.token, !token.isEmpty {
                        uReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    }
                    let uSem = DispatchSemaphore(value: 0)
                    nonisolated(unsafe) var extractedTier: String?
                    let uTask = ephemeralSession.dataTask(with: uReq) { uData, uResp, _ in
                        if let uHttp = uResp as? HTTPURLResponse, (200..<300).contains(uHttp.statusCode), let uData {
                            extractedTier = KimiQuotaParser.parseLocalServerUserLevelName(uData)
                        }
                        uSem.signal()
                    }
                    uTask.resume()
                    _ = uSem.wait(timeout: .now() + 2.5)
                    tierName = extractedTier
                }

                continuation.resume(returning: (usageData, tierName))
            }
        }
    }

    private static func extractKimiLoopbackEndpoint(from output: String) -> (baseURL: String, token: String?)? {
        guard let regex = try? NSRegularExpression(pattern: #"http://127\.0\.0\.1:(\d+)/?(?:#token=([A-Za-z0-9._-]+))?"#) else {
            return nil
        }
        let nsRange = NSRange(output.startIndex..<output.endIndex, in: output)
        guard let match = regex.firstMatch(in: output, range: nsRange),
              let portRange = Range(match.range(at: 1), in: output)
        else {
            return nil
        }
        let port = String(output[portRange])
        var token: String?
        if match.numberOfRanges > 2, let tokRange = Range(match.range(at: 2), in: output) {
            token = String(output[tokRange])
        }
        if token == nil { return nil }
        return ("http://127.0.0.1:\(port)", token)
    }

    // MARK: 2. ChatGPT / Codex (`codex app-server` `account/rateLimits/read`)

    private static func fetchChatGPTQuotaViaCLI(
        codexBin: String,
        codexHome: URL,
        anchorDay: Int,
        windowPolicy: QuotaWindowPolicy,
        timeZone: TimeZone,
        now: Date
    ) async -> AgentQuotaSnapshot {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var baseSnapshot: AgentQuotaSnapshot?

        if let bin = resolveExecutablePath(preferred: codexBin, fallbacks: [
            home.appendingPathComponent(".local/bin/codex").path,
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ]) {
            if let rpcLine = await queryCodexAppServerRateLimits(executable: bin, timeoutSeconds: 15),
               let data = rpcLine.data(using: .utf8),
               let parsed = try? ChatGPTQuotaParser.parseAppServerRateLimitsJSON(data, now: now),
               !parsed.windows.isEmpty
            {
                baseSnapshot = parsed
            }
        }

        if baseSnapshot == nil {
            baseSnapshot = readLatestCodexSessionFallback(codexHome: codexHome, now: now)
        }

        let resolved = (baseSnapshot ?? AgentQuotaSnapshot(
            agent: .chatgpt,
            planLabel: "ChatGPT",
            status: .notLoggedIn,
            windows: [],
            statusDetail: "未检测到 codex 登录状态",
            updatedAt: now
        )).applying(windowPolicy: windowPolicy)

        if anchorDay == 0, let infDay = LocalAnchorDayInferrer.inferChatGPTAnchorDay(codexHome: codexHome, timeZone: timeZone) {
            let billing = BillingCycleResolver.resolve(
                agent: .chatgpt,
                configuredAnchorDay: 0,
                inferredAnchorDay: infDay,
                now: now,
                timeZone: timeZone
            )
            return resolved.withMonthlyContext(cycle: billing, history: ObservedMonthlyHistory(inferredAnchorDay: infDay))
        }
        return resolved
    }

    private static func queryCodexAppServerRateLimits(executable: String, timeoutSeconds: TimeInterval) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = ["app-server"]
                proc.environment = buildCLIEnvironment()

                let inPipe = Pipe()
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardInput = inPipe
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let lock = NSLock()
                let doneSem = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var buffer = ""
                nonisolated(unsafe) var sentRateLimitsRequest = false
                nonisolated(unsafe) var resultLine: String?

                let outHandle = outPipe.fileHandleForReading
                let errHandle = errPipe.fileHandleForReading
                errHandle.readabilityHandler = { fh in
                    if fh.availableData.isEmpty { fh.readabilityHandler = nil }
                }
                outHandle.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    guard !chunk.isEmpty else {
                        fh.readabilityHandler = nil
                        doneSem.signal()
                        return
                    }
                    guard let text = String(data: chunk, encoding: .utf8) else { return }
                    lock.lock()
                    buffer += text
                    while let newlineIndex = buffer.firstIndex(of: "\n") {
                        let line = String(buffer[..<newlineIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                        buffer = String(buffer[buffer.index(after: newlineIndex)...])
                        guard !line.isEmpty else { continue }

                        if !sentRateLimitsRequest && (line.contains("\"id\":1") || line.contains("\"id\": 1")) {
                            sentRateLimitsRequest = true
                            let followUp = #"{"jsonrpc":"2.0","method":"initialized","params":{}}"# + "\n"
                                + #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"# + "\n"
                            try? inPipe.fileHandleForWriting.write(contentsOf: Data(followUp.utf8))
                        } else if resultLine == nil && (line.contains("\"id\":2") || line.contains("\"id\": 2")) {
                            resultLine = line
                            lock.unlock()
                            doneSem.signal()
                            return
                        }
                    }
                    lock.unlock()
                }

                do {
                    try proc.run()
                } catch {
                    outHandle.readabilityHandler = nil
                    errHandle.readabilityHandler = nil
                    continuation.resume(returning: nil)
                    return
                }
                defer {
                    outHandle.readabilityHandler = nil
                    errHandle.readabilityHandler = nil
                    try? inPipe.fileHandleForWriting.close()
                    if proc.isRunning {
                        proc.terminate()
                    }
                }

                let initReq = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"oh-my-agent-plane","version":"2.2.0"}}}"# + "\n"
                try? inPipe.fileHandleForWriting.write(contentsOf: Data(initReq.utf8))

                _ = doneSem.wait(timeout: .now() + timeoutSeconds)
                lock.lock()
                let finalLine = resultLine
                lock.unlock()
                continuation.resume(returning: finalLine)
            }
        }
    }

    private static func readLatestCodexSessionFallback(codexHome: URL, now: Date) -> AgentQuotaSnapshot? {
        let sessionsRoot = codexHome.appendingPathComponent("sessions")
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var candidates: [(URL, Date)] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "jsonl" {
            if let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
               vals.isRegularFile == true,
               let mtime = vals.contentModificationDate
            {
                candidates.append((fileURL, mtime))
            }
        }
        candidates.sort { $0.1 > $1.1 }

        for (fileURL, _) in candidates.prefix(4) {
            guard let handle = try? FileHandle(forReadingFrom: fileURL) else { continue }
            defer { try? handle.close() }
            if let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.uint64Value,
               size > 262_144
            {
                try? handle.seek(toOffset: size - 262_144)
            }
            guard let tailData = try? handle.readToEnd(),
                  let text = String(data: tailData, encoding: .utf8)
            else { continue }
            let lines = text.components(separatedBy: .newlines)
            if let parsed = ChatGPTQuotaParser.parseSessionJSONLLines(lines, now: now) {
                return parsed
            }
        }
        return nil
    }

    // MARK: 3. Gemini / Antigravity (`agy usage` CLI + `quota_cycles_v1.json` + `token_usage_archive_v2.json`)

    private static func fetchGeminiQuotaViaCLI(
        agyHome: URL,
        agyBin: String,
        anchorDay: Int,
        windowPolicy: QuotaWindowPolicy,
        now: Date
    ) async -> AgentQuotaSnapshot {
        let cyclesData = try? Data(contentsOf: agyHome.appendingPathComponent("quota_cycles_v1.json"))
        let archiveData = try? Data(contentsOf: agyHome.appendingPathComponent("token_usage_archive_v2.json"))

        let resolvedBin = resolveExecutablePath(preferred: agyBin, fallbacks: [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ])

        var cliParsed: GeminiUsageCLIParseResult?
        if let bin = resolvedBin {
            if let output = await runCommandWithTimeout(executable: bin, arguments: ["usage"], timeoutSeconds: 15) {
                cliParsed = GeminiQuotaParser.parseAgyUsageOutput(output)
            }
        }

        let base = GeminiQuotaParser.combine(
            cliResult: cliParsed,
            localCyclesData: cyclesData,
            archiveData: archiveData,
            now: now
        ).applying(windowPolicy: windowPolicy)

        if anchorDay == 0, let infDay = LocalAnchorDayInferrer.inferGeminiAnchorDay(archiveData: archiveData) {
            let billing = BillingCycleResolver.resolve(
                agent: .gemini,
                configuredAnchorDay: 0,
                inferredAnchorDay: infDay,
                now: now
            )
            return base.withMonthlyContext(cycle: billing, history: ObservedMonthlyHistory(inferredAnchorDay: infDay))
        }
        return base
    }

    private static func buildCLIEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPath = "\(home)/.local/bin:\(home)/.kimi-code/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = env["PATH"].map { "\(extraPath):\($0)" } ?? extraPath
        return env
    }

    private static func resolveExecutablePath(preferred: String, fallbacks: [String]) -> String? {
        for path in [preferred] + fallbacks {
            if !path.isEmpty && FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Non-blocking drain + deadline timeout prevents 64KB pipe buffer deadlocks and hung child processes.
    private static func runCommandWithTimeout(executable: String, arguments: [String], timeoutSeconds: TimeInterval) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                proc.environment = buildCLIEnvironment()

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let lock = NSLock()
                nonisolated(unsafe) var outData = Data()
                nonisolated(unsafe) var errData = Data()

                let outHandle = outPipe.fileHandleForReading
                let errHandle = errPipe.fileHandleForReading
                outHandle.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    if chunk.isEmpty {
                        fh.readabilityHandler = nil
                        return
                    }
                    lock.lock()
                    if outData.count < 524_288 { outData.append(chunk) }
                    lock.unlock()
                }
                errHandle.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    if chunk.isEmpty {
                        fh.readabilityHandler = nil
                        return
                    }
                    lock.lock()
                    if errData.count < 524_288 { errData.append(chunk) }
                    lock.unlock()
                }

                let group = DispatchGroup()
                group.enter()
                proc.terminationHandler = { _ in
                    group.leave()
                }

                do {
                    try proc.run()
                } catch {
                    outHandle.readabilityHandler = nil
                    errHandle.readabilityHandler = nil
                    group.leave()
                    continuation.resume(returning: nil)
                    return
                }

                if group.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                    outHandle.readabilityHandler = nil
                    errHandle.readabilityHandler = nil
                    proc.terminate()
                    continuation.resume(returning: nil)
                    return
                }

                outHandle.readabilityHandler = nil
                errHandle.readabilityHandler = nil
                let remOut = outHandle.availableData
                let remErr = errHandle.availableData
                lock.lock()
                if !remOut.isEmpty && outData.count < 524_288 { outData.append(remOut) }
                if !remErr.isEmpty && errData.count < 524_288 { errData.append(remErr) }
                let finalOut = outData
                let finalErr = errData
                lock.unlock()

                let combined = (String(data: finalOut, encoding: .utf8) ?? "")
                    + "\n"
                    + (String(data: finalErr, encoding: .utf8) ?? "")
                continuation.resume(returning: combined)
            }
        }
    }

    private static func fetchData(from url: URL, attempts: Int = 2) async throws -> (Data, URLResponse) {
        try await fetchRequest(URLRequest(url: url), attempts: attempts)
    }

    private static func fetchRequest(_ request: URLRequest, attempts: Int = 2) async throws -> (Data, URLResponse) {
        var req = request
        if req.timeoutInterval <= 0 || req.timeoutInterval > 15 {
            req.timeoutInterval = 10
        }
        var lastError: Error?
        for attempt in 1...attempts {
            do {
                return try await ephemeralSession.data(for: req)
            } catch {
                lastError = error
                // Fallback to POSIX-socket /usr/bin/curl if CFNetwork/NECP drops ad-hoc app bundle URLSession
                if let curlResult = await fetchViaCurlFallback(req) {
                    return curlResult
                }
                if attempt < attempts {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    private static func fetchViaCurlFallback(_ request: URLRequest) async -> (Data, URLResponse)? {
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/curl")
        else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let headerTmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("omap-hdr-\(UUID().uuidString).txt")
                defer { try? FileManager.default.removeItem(at: headerTmp) }

                var args = [
                    "-sSL",
                    "--max-time", "10",
                    "-D", headerTmp.path,
                ]
                if request.httpMethod == "HEAD" {
                    args.append("-I")
                }
                if let ua = request.value(forHTTPHeaderField: "User-Agent"), !ua.isEmpty {
                    args.append(contentsOf: ["-A", ua])
                }
                args.append("--")
                args.append(url.absoluteString)

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                proc.arguments = args
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let lock = NSLock()
                nonisolated(unsafe) var bodyData = Data()
                let outHandle = outPipe.fileHandleForReading
                let errHandle = errPipe.fileHandleForReading
                outHandle.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    if chunk.isEmpty { fh.readabilityHandler = nil; return }
                    lock.lock()
                    if bodyData.count < 1_048_576 { bodyData.append(chunk) }
                    lock.unlock()
                }
                errHandle.readabilityHandler = { fh in
                    if fh.availableData.isEmpty { fh.readabilityHandler = nil }
                }

                let group = DispatchGroup()
                group.enter()
                proc.terminationHandler = { _ in group.leave() }

                do {
                    try proc.run()
                } catch {
                    outHandle.readabilityHandler = nil
                    errHandle.readabilityHandler = nil
                    group.leave()
                    continuation.resume(returning: nil)
                    return
                }

                if group.wait(timeout: .now() + 12) == .timedOut {
                    outHandle.readabilityHandler = nil
                    errHandle.readabilityHandler = nil
                    proc.terminate()
                    continuation.resume(returning: nil)
                    return
                }
                outHandle.readabilityHandler = nil
                errHandle.readabilityHandler = nil
                guard proc.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }

                let rem = outHandle.availableData
                lock.lock()
                if !rem.isEmpty && bodyData.count < 1_048_576 { bodyData.append(rem) }
                let finalBody = bodyData
                lock.unlock()

                let rawHeaders = (try? String(contentsOf: headerTmp, encoding: .utf8)) ?? ""
                let (statusCode, headers, finalLocation) = parseCurlHeaders(rawHeaders, originalURL: url)
                let resp = HTTPURLResponse(
                    url: finalLocation,
                    statusCode: statusCode,
                    httpVersion: "HTTP/2",
                    headerFields: headers
                ) ?? URLResponse(url: finalLocation, mimeType: nil, expectedContentLength: finalBody.count, textEncodingName: "utf-8")
                continuation.resume(returning: (finalBody, resp))
            }
        }
    }

    private static func parseCurlHeaders(_ raw: String, originalURL: URL) -> (Int, [String: String], URL) {
        var statusCode = 200
        var headers: [String: String] = [:]
        var effectiveURL = originalURL

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.uppercased().hasPrefix("HTTP/") {
                headers.removeAll()
                let parts = trimmed.split(separator: " ")
                if parts.count >= 2, let code = Int(parts[1]) {
                    statusCode = code
                }
            } else if let colon = trimmed.firstIndex(of: ":") {
                let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                let val = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[key] = val
                if key.lowercased() == "location", let nextURL = URL(string: val, relativeTo: effectiveURL)?.absoluteURL {
                    effectiveURL = nextURL
                }
            }
        }
        return (statusCode, headers, effectiveURL)
    }
}
