import Foundation

public struct AgentPlaneRuntimeConfig: Sendable {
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
    public let computeProfile: ComputeCapacityProfile

    public let notifyOnChange: Bool
    public let notifyOnUnexpected: Bool
    public let notifyOnQuotaRisk: Bool
    public let logDirectory: URL
    public let stateDirectory: URL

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

        let traceURL = urlValue(
            values["CHATGPT_TRACE_URL"] ?? values["TRACE_URL"],
            default: "https://chatgpt.com/cdn-cgi/trace"
        )
        let apiURL = urlValue(
            values["CHATGPT_API_URL"] ?? values["API_URL"],
            default: "https://api.openai.com"
        )
        let geminiTraceURL = urlValue(
            values["GEMINI_EDGE_TRACE_URL"],
            default: "https://www.youtube.com/sw.js_data"
        )
        let geminiWebURL = urlValue(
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

        var capacityCandidates: [URL] = []
        if let customCap = values["COMPUTE_CAPACITY_FILE"], !customCap.isEmpty {
            capacityCandidates.append(URL(fileURLWithPath: PlaneConfigParser.expandPath(customCap, homeDirectory: homeDirectory.path)))
        }
        capacityCandidates.append(appSupport.appendingPathComponent("compute-capacity.json"))
        if let bundledCap = Bundle.main.resourceURL?.appendingPathComponent("compute-capacity.json") {
            capacityCandidates.append(bundledCap)
        }
        capacityCandidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("config/compute-capacity.json"))

        return AgentPlaneRuntimeConfig(
            publicIPProbes: publicIPProbes(from: values),
            chatGPTTraceURL: traceURL,
            chatGPTAPIURL: apiURL,
            geminiEdgeTraceURL: geminiTraceURL,
            geminiWebURL: geminiWebURL,
            notificationOpenURL: urlValue(values["NOTIFICATION_OPEN_URL"], default: traceURL.absoluteString),
            expectedCountries: Set(PlaneConfigParser.splitWords(values["EXPECTED_LOCS"] ?? "JP SG").map { $0.uppercased() }),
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
            computeProfile: ComputeCapacityProfile.load(candidateURLs: capacityCandidates),
            notifyOnChange: PlaneConfigParser.boolValue(values["NOTIFY_ON_CHANGE"], default: true),
            notifyOnUnexpected: PlaneConfigParser.boolValue(values["NOTIFY_ON_UNEXPECTED"], default: true),
            notifyOnQuotaRisk: PlaneConfigParser.boolValue(values["NOTIFY_ON_QUOTA_RISK"], default: true),
            logDirectory: URL(fileURLWithPath: resolvedLogPath),
            stateDirectory: appSupport
        )
    }

    private static func urlValue(_ value: String?, default defaultValue: String) -> URL {
        URL(string: value ?? defaultValue) ?? URL(string: defaultValue)!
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
        let legacyURL = urlValue(values["IPINFO_URL"], default: "https://ipinfo.io/json")
        return [
            PublicIPProbe(adapter: .ipinfoJSON, url: legacyURL),
            PublicIPProbe(adapter: .ipapiJSON, url: URL(string: "https://ipapi.co/json/")!),
            PublicIPProbe(adapter: .ipwhoisJSON, url: URL(string: "https://ipwho.is/")!),
        ]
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

public enum AgentPlaneCollector {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    public static func collectAll(config: AgentPlaneRuntimeConfig, now: Date = Date()) async -> AgentPlaneState {
        async let publicTask = fetchPublicIP(probes: config.publicIPProbes)
        async let chatTraceTask = fetchChatGPTTrace(traceURL: config.chatGPTTraceURL, apiURL: config.chatGPTAPIURL)
        async let geminiProbeTask = fetchGeminiEdge(edgeURL: config.geminiEdgeTraceURL, webURL: config.geminiWebURL)
        async let quotasTask = collectQuotas(config: config, now: now)
        async let tokenUsageTask = collectTokenUsage(config: config, now: now)

        let pub = await publicTask
        let chat = await chatTraceTask
        let gemProbe = await geminiProbeTask
        let quotas = await quotasTask
        let tokenUsage = await tokenUsageTask

        var resolvedGeminiEdge = gemProbe.trace
        if let geminiQuota = quotas.first(where: { $0.agent == .gemini }) {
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
            snapshots: quotas,
            schedule: config.workSchedule,
            policy: config.forecastPolicy,
            billingConfig: config.billingConfig,
            computeProfile: config.computeProfile,
            now: now
        )

        let glyph = MenuBarGlyphBuilder.build(
            publicCountry: pub.info?.country,
            chatGPTCountry: chat.trace?.country,
            geminiEdge: resolvedGeminiEdge,
            expectedCountries: config.expectedCountries,
            plan: plan
        )

        return AgentPlaneState(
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
            quotas: quotas,
            dispatchPlan: plan,
            tokenUsage: tokenUsage,
            glyphSpec: glyph
        )
    }

    private static func collectTokenUsage(config: AgentPlaneRuntimeConfig, now: Date) async -> TokenUsageReport {
        await Task.detached(priority: .utility) {
            let cacheURL = config.stateDirectory.appendingPathComponent("token-usage-cache-v2.json")
            let ledgerURL = config.stateDirectory.appendingPathComponent("token-daily-ledger-v1.json")
            return LocalTokenUsageCollector.collect(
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
        }.value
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
                kimiHome: config.kimiHome,
                anchorDay: config.billingConfig.kimiAnchorDay,
                timeZone: tz,
                now: now
            )
            : nil
        async let chatTask: AgentQuotaSnapshot? = config.enableChatGPTQuota
            ? fetchChatGPTQuotaViaCLI(
                codexBin: config.codexBinPath,
                codexHome: config.codexHome,
                anchorDay: config.billingConfig.chatGPTAnchorDay,
                timeZone: tz,
                now: now
            )
            : nil
        async let geminiTask: AgentQuotaSnapshot? = config.enableGeminiQuota
            ? fetchGeminiQuotaViaCLI(
                agyHome: config.geminiAgyHome,
                agyBin: config.agyBinPath,
                anchorDay: config.billingConfig.geminiAnchorDay,
                timeZone: tz,
                now: now
            )
            : nil

        let results = await [kimiTask, chatTask, geminiTask]
        return results.compactMap { $0 }
    }

    // MARK: 1. Kimi (`kimi web --no-open --port 0` -> `GET /api/v1/oauth/usage` + SQLite session index)

    private static func fetchKimiQuotaViaCLI(
        kimiBin: String,
        kimiHome: URL,
        anchorDay: Int,
        timeZone: TimeZone,
        now: Date
    ) async -> AgentQuotaSnapshot {
        let monthly = LocalMonthlyHistoryExtractor.extractKimiHistory(
            kimiHome: kimiHome,
            configuredAnchorDay: anchorDay,
            now: now,
            timeZone: timeZone
        )

        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let bin = resolveExecutablePath(preferred: kimiBin, fallbacks: [
            home.appendingPathComponent(".kimi-code/bin/kimi").path,
            home.appendingPathComponent(".local/bin/kimi").path,
            "/opt/homebrew/bin/kimi",
            "/usr/local/bin/kimi",
        ]) else {
            return AgentQuotaSnapshot(
                agent: .kimi,
                planLabel: "Kimi Code",
                status: .notLoggedIn,
                windows: [],
                billingCycle: monthly.cycle,
                monthlyHistory: monthly.history,
                statusDetail: "未检测到 kimi CLI",
                updatedAt: now
            )
        }

        guard let usageJSON = await queryKimiLocalServerUsage(executable: bin, timeoutSeconds: 10),
              let parsed = try? KimiQuotaParser.parseLocalServerUsageJSON(usageJSON, now: now)
        else {
            return AgentQuotaSnapshot(
                agent: .kimi,
                planLabel: "Kimi Code",
                status: .error("CLI接口异常"),
                windows: [],
                billingCycle: monthly.cycle,
                monthlyHistory: monthly.history,
                updatedAt: now
            )
        }

        return parsed.withMonthlyContext(cycle: monthly.cycle, history: monthly.history)
    }

    private static func queryKimiLocalServerUsage(executable: String, timeoutSeconds: TimeInterval) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = ["web", "--no-open", "--port", "0"]
                proc.environment = buildCLIEnvironment()

                let outPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = outPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                defer {
                    if proc.isRunning {
                        proc.terminate()
                    }
                }

                let handle = outPipe.fileHandleForReading
                let deadline = Date().addingTimeInterval(timeoutSeconds)
                var buffer = ""
                var loopbackURL: String?
                var loopbackToken: String?

                while Date() < deadline {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer += String(data: chunk, encoding: .utf8) ?? ""
                    if let match = extractKimiLoopbackEndpoint(from: buffer) {
                        loopbackURL = match.baseURL
                        loopbackToken = match.token
                        break
                    }
                }

                guard let baseURL = loopbackURL,
                      let endpoint = URL(string: "\(baseURL)/api/v1/oauth/usage")
                else {
                    continuation.resume(returning: nil)
                    return
                }

                var req = URLRequest(url: endpoint)
                req.timeoutInterval = 6
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                if let token = loopbackToken, !token.isEmpty {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }

                let sem = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var responseData: Data?
                let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
                    if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                        responseData = data
                    }
                    sem.signal()
                }
                task.resume()
                _ = sem.wait(timeout: .now() + 7)
                continuation.resume(returning: responseData)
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

    // MARK: 2. ChatGPT / Codex (`codex app-server` `account/rateLimits/read` + monthly session cycle reconstruction)

    private static func fetchChatGPTQuotaViaCLI(
        codexBin: String,
        codexHome: URL,
        anchorDay: Int,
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
            if let rpcLine = await queryCodexAppServerRateLimits(executable: bin, timeoutSeconds: 8),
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

        let resolved = baseSnapshot ?? AgentQuotaSnapshot(
            agent: .chatgpt,
            planLabel: "ChatGPT",
            status: .notLoggedIn,
            windows: [],
            statusDetail: "未检测到 codex 登录状态",
            updatedAt: now
        )

        let activeWeeklyReset = resolved.windows.first(where: { $0.kind == .weekly })?.resetAt
        let monthly = LocalMonthlyHistoryExtractor.extractChatGPTHistory(
            codexHome: codexHome,
            currentWeeklyResetAt: activeWeeklyReset,
            configuredAnchorDay: anchorDay,
            now: now,
            timeZone: timeZone
        )
        return resolved.withMonthlyContext(cycle: monthly.cycle, history: monthly.history)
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

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                defer {
                    try? inPipe.fileHandleForWriting.close()
                    if proc.isRunning {
                        proc.terminate()
                    }
                }

                let initReq = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"oh-my-agent-plane","version":"2.0.0"}}}"# + "\n"
                try? inPipe.fileHandleForWriting.write(contentsOf: Data(initReq.utf8))

                let outHandle = outPipe.fileHandleForReading
                let deadline = Date().addingTimeInterval(timeoutSeconds)
                var buffer = ""
                var sentRateLimitsRequest = false

                while Date() < deadline {
                    let chunk = outHandle.availableData
                    if chunk.isEmpty { break }
                    buffer += String(data: chunk, encoding: .utf8) ?? ""

                    while let newlineIndex = buffer.firstIndex(of: "\n") {
                        let line = String(buffer[..<newlineIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                        buffer = String(buffer[buffer.index(after: newlineIndex)...])
                        guard !line.isEmpty else { continue }

                        if !sentRateLimitsRequest && (line.contains("\"id\":1") || line.contains("\"id\": 1")) {
                            sentRateLimitsRequest = true
                            let followUp = #"{"jsonrpc":"2.0","method":"initialized","params":{}}"# + "\n"
                                + #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"# + "\n"
                            try? inPipe.fileHandleForWriting.write(contentsOf: Data(followUp.utf8))
                        } else if line.contains("\"id\":2") || line.contains("\"id\": 2") {
                            continuation.resume(returning: line)
                            return
                        }
                    }
                }

                continuation.resume(returning: nil)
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
        timeZone: TimeZone,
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
            if let output = await runCommandWithTimeout(executable: bin, arguments: ["usage"], timeoutSeconds: 8) {
                cliParsed = GeminiQuotaParser.parseAgyUsageOutput(output)
            }
        }

        let base = GeminiQuotaParser.combine(
            cliResult: cliParsed,
            localCyclesData: cyclesData,
            archiveData: archiveData,
            now: now
        )
        let monthly = LocalMonthlyHistoryExtractor.extractGeminiHistory(
            archiveData: archiveData,
            cyclesData: cyclesData,
            configuredAnchorDay: anchorDay,
            now: now,
            timeZone: timeZone
        )
        return base.withMonthlyContext(cycle: monthly.cycle, history: monthly.history)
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

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                let deadline = DispatchTime.now() + timeoutSeconds
                let group = DispatchGroup()
                group.enter()
                proc.terminationHandler = { _ in
                    group.leave()
                }

                if group.wait(timeout: deadline) == .timedOut {
                    proc.terminate()
                    continuation.resume(returning: nil)
                    return
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let combined = (String(data: outData, encoding: .utf8) ?? "")
                    + "\n"
                    + (String(data: errData, encoding: .utf8) ?? "")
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
                return try await URLSession.shared.data(for: req)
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
        guard let url = request.url, FileManager.default.isExecutableFile(atPath: "/usr/bin/curl") else {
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
                args.append(url.absoluteString)

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                proc.arguments = args
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let group = DispatchGroup()
                group.enter()
                proc.terminationHandler = { _ in group.leave() }
                if group.wait(timeout: .now() + 12) == .timedOut {
                    proc.terminate()
                    continuation.resume(returning: nil)
                    return
                }
                guard proc.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }

                let bodyData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let rawHeaders = (try? String(contentsOf: headerTmp, encoding: .utf8)) ?? ""
                let (statusCode, headers, finalLocation) = parseCurlHeaders(rawHeaders, originalURL: url)
                let resp = HTTPURLResponse(
                    url: finalLocation,
                    statusCode: statusCode,
                    httpVersion: "HTTP/2",
                    headerFields: headers
                ) ?? URLResponse(url: finalLocation, mimeType: nil, expectedContentLength: bodyData.count, textEncodingName: "utf-8")
                continuation.resume(returning: (bodyData, resp))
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
                // Reset headers on redirect hop so final response headers win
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
