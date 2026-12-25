import AgentPlaneCore
import AppKit
import Foundation
import SwiftUI
import UserNotifications

final class AgentPlaneStore {
    private let config: AgentPlaneRuntimeConfig
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(config: AgentPlaneRuntimeConfig) {
        self.config = config
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func previousAlertSnapshot() -> PersistedAlertSnapshot? {
        let url = config.stateDirectory.appendingPathComponent("latest-alert-state.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? decoder.decode(PersistedAlertSnapshot.self, from: data)
        {
            return decoded
        }
        let legacyURL = config.stateDirectory.appendingPathComponent("latest-snapshot.json")
        if let data = try? Data(contentsOf: legacyURL),
           let legacy = try? decoder.decode(EgressSnapshot.self, from: data)
        {
            return PersistedAlertSnapshot(egress: legacy)
        }
        return nil
    }

    func loadBurnHistory() -> [RecordedWindowPoint] {
        let url = config.stateDirectory.appendingPathComponent("quota-burn-history.json")
        guard let data = try? Data(contentsOf: url),
              let points = try? decoder.decode([RecordedWindowPoint].self, from: data)
        else { return [] }
        return points
    }

    func saveBurnHistory(_ points: [RecordedWindowPoint]) {
        try? FileManager.default.createDirectory(at: config.stateDirectory, withIntermediateDirectories: true)
        if let data = try? encoder.encode(points) {
            try? data.write(to: config.stateDirectory.appendingPathComponent("quota-burn-history.json"), options: .atomic)
        }
    }

    func loadMonthlyCycleLedger() -> [PersistedWeeklyCycleEntry] {
        let url = config.stateDirectory.appendingPathComponent("monthly-cycle-ledger.json")
        guard let data = try? Data(contentsOf: url),
              let entries = try? decoder.decode([PersistedWeeklyCycleEntry].self, from: data)
        else { return [] }
        return entries
    }

    func saveMonthlyCycleLedger(_ entries: [PersistedWeeklyCycleEntry]) {
        try? FileManager.default.createDirectory(at: config.stateDirectory, withIntermediateDirectories: true)
        if let data = try? encoder.encode(entries) {
            try? data.write(to: config.stateDirectory.appendingPathComponent("monthly-cycle-ledger.json"), options: .atomic)
        }
    }

    func persist(_ state: AgentPlaneState, alertSnapshot: PersistedAlertSnapshot) {
        try? FileManager.default.createDirectory(at: config.logDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: config.stateDirectory, withIntermediateDirectories: true)

        if let data = try? encoder.encode(alertSnapshot) {
            try? data.write(to: config.stateDirectory.appendingPathComponent("latest-alert-state.json"), options: .atomic)
        }
        writeLatestText(state)
        appendJSONL(state)
    }

    private func writeLatestText(_ state: AgentPlaneState) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let quotaLines = state.dispatchPlan.agentForecasts.map { af -> String in
            let snap = af.snapshot
            let winDesc = af.windowForecasts.map {
                String(format: "%@=%d%%(%.1fCU)", $0.window.label, $0.window.remainingPercentInt, $0.remainingCU)
            }.joined(separator: ",")
            let m = af.monthlySupply
            return String(
                format: "quota_%@: regime=%@ topology=%@ billing=%@ monthly_deliverable=%.1f/%.1fCU(%d%%) monthly_consumed=%.1fCU(%d%%) gates=[%@]",
                snap.agent.rawValue,
                af.regime.badgeText,
                m.topology.shortLabel,
                m.billingCycle.periodLabel(),
                m.monthlyDeliverableCU,
                m.monthlyTotalCU,
                m.deliverablePercentInt,
                m.monthlyConsumedCU,
                m.consumedPercentInt,
                winDesc
            )
        }.joined(separator: "\n")

        let g = state.glyphSpec
        let p = state.dispatchPlan
        let tokenLines = state.tokenUsage.periods.map { s -> String in
            String(
                format: "tokens_%@: range=%@ total=%@ cu=%.1f codex=%@ antigravity=%@ dsh=%@ kimi=%@ trae=%@",
                s.period.rawValue,
                s.rangeLabel,
                TokenBucket.formatCompact(s.total.totalTokens),
                s.total.equivalentCU,
                TokenBucket.formatCompact(s.bucket(for: .codex).totalTokens),
                TokenBucket.formatCompact(s.bucket(for: .antigravity).totalTokens),
                TokenBucket.formatCompact(s.bucket(for: .dsh).totalTokens),
                TokenBucket.formatCompact(s.bucket(for: .kimiCode).totalTokens),
                TokenBucket.formatCompact(s.bucket(for: .trae).totalTokens)
            )
        }.joined(separator: "\n")
        let text = """
        oh-my-agent-plane status
        time: \(formatter.string(from: state.timestamp))
        menu_glyph: core=\(g.coreShape.rawValue) kimi=\(g.kimiArc.state.rawValue)(\(Int((g.kimiArc.fillFraction*100).rounded()))%) gemini=\(g.geminiArc.state.rawValue)(\(Int((g.geminiArc.fillFraction*100).rounded()))%) chatgpt=\(g.chatGPTArc.state.rawValue)(\(Int((g.chatGPTArc.fillFraction*100).rounded()))%)
        portfolio_compute: instant_burst=\(String(format: "%.2f", p.portfolioInstantBurstCU))CU monthly_deliverable=\(String(format: "%.1f/%.1f", p.portfolioMonthlyDeliverableCU, p.portfolioMonthlyTotalCU))CU daily_workday_budget=\(String(format: "%.2f", p.dailyWorkdayBudgetCU))CU
        dispatch_recommendation: \(p.headlineRecommendation)
        \(quotaLines)
        \(tokenLines)
        public_ip: \(state.publicInfo?.ip ?? "UNKNOWN")
        public_country: \(state.publicInfo?.country ?? "UNKNOWN")
        public_city: \(state.publicInfo?.city ?? "UNKNOWN")
        public_provider: \(state.publicProvider ?? "UNKNOWN")
        chatgpt_trace_ip: \(state.chatGPTTrace?.ip ?? "UNKNOWN")
        chatgpt_trace_country: \(state.chatGPTTrace?.country ?? "UNKNOWN")
        chatgpt_trace_colo: \(state.chatGPTTrace?.colo ?? "UNKNOWN")
        chatgpt_api_colo: \(state.chatGPTAPIColo ?? "UNKNOWN")
        gemini_edge_ip: \(state.geminiEdge?.ip ?? "UNKNOWN")
        gemini_edge_country: \(state.geminiEdge?.country ?? "UNKNOWN")
        gemini_edge_server: \(state.geminiEdge?.edgeServer ?? "UNKNOWN")
        gemini_eligibility: \(state.geminiEdge?.eligibility.badgeText ?? "UNKNOWN")
        public_error: \(state.publicError ?? "")
        chatgpt_trace_error: \(state.chatGPTTraceError ?? "")
        gemini_edge_error: \(state.geminiEdgeError ?? "")
        """
        try? text.write(to: config.logDirectory.appendingPathComponent("latest.txt"), atomically: true, encoding: .utf8)
    }

    private func appendJSONL(_ state: AgentPlaneState) {
        var quotaSummary: [String: Any] = [:]
        for af in state.dispatchPlan.agentForecasts {
            let snap = af.snapshot
            var winMap: [String: Int] = [:]
            for w in snap.windows {
                winMap[w.label] = w.remainingPercentInt
            }
            quotaSummary[snap.agent.rawValue] = [
                "status": snap.status.statusText,
                "plan": snap.planLabel ?? "",
                "regime": af.regime.rawValue,
                "topology": af.monthlySupply.topology.rawValue,
                "billing_cycle": af.monthlySupply.billingCycle.periodLabel(),
                "monthly_deliverable_pct": af.monthlySupply.deliverablePercentInt,
                "monthly_consumed_pct": af.monthlySupply.consumedPercentInt,
                "gates": winMap,
            ]
        }

        let record: [String: Any] = [
            "timestamp": ISO8601DateFormatter().string(from: state.timestamp),
            "glyph_core": state.glyphSpec.coreShape.rawValue,
            "recommended_agent": state.dispatchPlan.recommendedPrimary?.rawValue ?? "",
            "headline": state.dispatchPlan.headlineRecommendation,
            "public_ip": state.publicInfo?.ip ?? "",
            "public_country": state.publicInfo?.country ?? "",
            "chatgpt_country": state.chatGPTTrace?.country ?? "",
            "chatgpt_colo": state.chatGPTTrace?.colo ?? "",
            "gemini_country": state.geminiEdge?.country ?? "",
            "gemini_eligibility": state.geminiEdge?.eligibility.badgeText ?? "",
            "quotas": quotaSummary,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8)
        else { return }

        let url = config.logDirectory.appendingPathComponent("agent-plane.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((json + "\n").utf8))
        }
    }
}

struct LaunchAtLoginManager {
    private let label = "com.local.oh-my-agent-plane"
    private let legacyLabels = [
        "com.local.egress-monitor",
        "com.local.openai-egress-status",
        "com.local.openai-egress-monitor",
    ]

    var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            install()
        } else {
            uninstall()
        }
    }

    private func install() {
        guard let executableURL = Bundle.main.executableURL else { return }
        let directory = plistURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for oldLabel in legacyLabels {
            let oldPlist = directory.appendingPathComponent("\(oldLabel).plist")
            if FileManager.default.fileExists(atPath: oldPlist.path) {
                _ = runLaunchctl(["bootout", "gui/\(getuid())", oldPlist.path])
                try? FileManager.default.removeItem(at: oldPlist)
            }
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executableURL.path],
            "EnvironmentVariables": [
                "HOME": home,
                "PATH": "\(home)/.local/bin:\(home)/.kimi-code/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            ],
            "RunAtLoad": true,
            "StandardOutPath": "/tmp/oh-my-agent-plane.out",
            "StandardErrorPath": "/tmp/oh-my-agent-plane.err",
        ]

        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return
        }

        try? data.write(to: plistURL, options: .atomic)
        _ = runLaunchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
        _ = runLaunchctl(["enable", "gui/\(getuid())/\(label)"])
    }

    private func uninstall() {
        _ = runLaunchctl(["bootout", "gui/\(getuid())", plistURL.path])
        try? FileManager.default.removeItem(at: plistURL)
    }

    private func runLaunchctl(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var viewModel: PlaneViewModel!
    private var refreshTimer: Timer?

    private let config = AgentPlaneRuntimeConfig.load()
    private lazy var store = AgentPlaneStore(config: config)
    private lazy var notificationDelegate = NotificationDelegate(openURL: config.notificationOpenURL)
    private let launchAtLoginManager = LaunchAtLoginManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = notificationDelegate
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }

        viewModel = PlaneViewModel(
            expectedCountries: config.expectedCountries,
            launchAtLogin: launchAtLoginManager.isEnabled
        )
        viewModel.onRefresh = { [weak self] in self?.refreshNow() }
        viewModel.onOpenTrace = { [weak self] in self?.openTrace() }
        viewModel.onOpenLogs = { [weak self] in self?.openLogs() }
        viewModel.onToggleLaunchAtLogin = { [weak self] in self?.toggleLaunchAtLogin() }
        viewModel.onQuit = { [weak self] in self?.quit() }

        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: PlanePopoverView(model: viewModel))

        // Single square icon-only status bar item — zero text elements
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.image = MenuBarGlyphRenderer.render(MenuBarGlyphSpec())
            button.toolTip = "oh-my-agent-plane"
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        refreshNow()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: config.refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.refreshNow()
            }
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            let quickMenu = NSMenu()
            quickMenu.addItem(withTitle: "立即刷新", action: #selector(refreshNowFromMenu), keyEquivalent: "r").target = self
            quickMenu.addItem(withTitle: "打开日志目录", action: #selector(openLogs), keyEquivalent: "l").target = self
            quickMenu.addItem(.separator())
            quickMenu.addItem(withTitle: "退出 oh-my-agent-plane", action: #selector(quit), keyEquivalent: "q").target = self
            statusItem.menu = quickMenu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }

        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            // Stale-on-open guard: refresh silently if data is older than 60% of polling interval (or after sleep)
            let age = Date().timeIntervalSince(viewModel.state.timestamp)
            if age >= max(60, config.refreshInterval * 0.6) {
                refreshNow()
            }
        }
    }

    @objc func refreshNowFromMenu() {
        refreshNow()
    }

    @objc func openTrace() {
        NSWorkspace.shared.open(config.notificationOpenURL)
    }

    @objc func openLogs() {
        try? FileManager.default.createDirectory(at: config.logDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(config.logDirectory)
    }

    @objc func toggleLaunchAtLogin() {
        launchAtLoginManager.setEnabled(!launchAtLoginManager.isEnabled)
        viewModel.launchAtLogin = launchAtLoginManager.isEnabled
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }

    private func refreshNow() {
        guard !viewModel.isRefreshing else { return }
        viewModel.isRefreshing = true

        Task {
            let previous = store.previousAlertSnapshot()
            let priorHistory = store.loadBurnHistory()
            let priorCycles = store.loadMonthlyCycleLedger()

            var rawState = await AgentPlaneCollector.collectAll(config: config)
            let (enrichedQuotas, updatedHistory, updatedCycles) = QuotaHistoryTracker.enrichAndRecord(
                snapshots: rawState.quotas,
                priorPoints: priorHistory,
                priorCycles: priorCycles,
                now: rawState.timestamp
            )
            store.saveBurnHistory(updatedHistory)
            store.saveMonthlyCycleLedger(updatedCycles)

            rawState.quotas = enrichedQuotas
            rawState.dispatchPlan = ForecastEngine.evaluate(
                snapshots: enrichedQuotas,
                schedule: config.workSchedule,
                policy: config.forecastPolicy,
                billingConfig: config.billingConfig,
                computeProfile: config.computeProfile,
                now: rawState.timestamp
            )
            rawState.glyphSpec = MenuBarGlyphBuilder.build(
                publicCountry: rawState.publicInfo?.country,
                chatGPTCountry: rawState.chatGPTTrace?.country,
                geminiEdge: rawState.geminiEdge,
                expectedCountries: config.expectedCountries,
                plan: rawState.dispatchPlan
            )

            let currentEgress = EgressSnapshot(
                publicCountry: rawState.publicInfo?.country,
                traceCountry: rawState.chatGPTTrace?.country,
                geminiCountry: rawState.geminiEdge?.country,
                geminiLocationBlocked: rawState.geminiEdge?.eligibility.isBlocked
            )
            let currentRiskyKeys = Set(
                rawState.dispatchPlan.agentForecasts
                    .flatMap(\.windowForecasts)
                    .filter { $0.riskLevel >= .danger }
                    .map { "\($0.agent.rawValue):\($0.window.id):\($0.riskLevel.rawValue)" }
            )
            let currentAlert = PersistedAlertSnapshot(egress: currentEgress, riskyWindowKeys: currentRiskyKeys)

            store.persist(rawState, alertSnapshot: currentAlert)
            viewModel.state = rawState
            viewModel.isRefreshing = false
            statusItem.button?.image = MenuBarGlyphRenderer.render(rawState.glyphSpec)
            statusItem.button?.toolTip = rawState.dispatchPlan.headlineRecommendation

            sendNotificationsIfNeeded(previous: previous, currentAlert: currentAlert, state: rawState)
        }
    }

    private func sendNotificationsIfNeeded(
        previous: PersistedAlertSnapshot?,
        currentAlert: PersistedAlertSnapshot,
        state: AgentPlaneState
    ) {
        if config.notifyOnUnexpected {
            if let chatCountry = state.chatGPTTrace?.country,
               !EgressAlertPolicy.isCountryExpected(chatCountry, expectedCountries: config.expectedCountries)
            {
                notify(title: "ChatGPT 出口偏离预期", body: "loc=\(chatCountry), colo=\(state.chatGPTTrace?.colo ?? "UNKNOWN")")
                return
            }
            if let gemCountry = state.geminiEdge?.country,
               !EgressAlertPolicy.isCountryExpected(gemCountry, expectedCountries: config.expectedCountries)
            {
                notify(title: "Gemini 出口偏离预期", body: "loc=\(gemCountry)")
                return
            }
            if state.geminiEdge?.eligibility.isBlocked == true && previous?.egress.geminiLocationBlocked != true {
                notify(title: "Gemini 出口地区受限", body: state.dispatchPlan.headlineRecommendation)
                return
            }
        }

        if config.notifyOnChange,
           EgressAlertPolicy.shouldNotifyCountryChange(previous: previous?.egress, current: currentAlert.egress)
        {
            notify(
                title: "Agent 出口国家变更",
                body: "ChatGPT: \(currentAlert.egress.traceCountry ?? "?") · Gemini: \(currentAlert.egress.geminiCountry ?? "?")"
            )
        }

        if config.notifyOnQuotaRisk {
            let newlyEnteredRisks = currentAlert.riskyWindowKeys.subtracting(previous?.riskyWindowKeys ?? [])
            if !newlyEnteredRisks.isEmpty {
                notify(title: "Agent 供给撞墙预警", body: state.dispatchPlan.headlineRecommendation)
            }
        }
    }

    private func notify(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["openURL": config.notificationOpenURL.absoluteString]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let openURL: URL

    init(openURL: URL) {
        self.openURL = openURL
        super.init()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let fallbackURL = openURL
        let raw = response.notification.request.content.userInfo["openURL"] as? String
        let url = raw.flatMap(URL.init(string:)) ?? fallbackURL
        Task.detached { @MainActor in NSWorkspace.shared.open(url) }
        completionHandler()
    }
}

@MainActor
private func renderSanitizedPreviewAndExit(
    outputPath: String,
    expandTokenTrend: Bool = false,
    scrollEarliestHistory: Bool = false
) {
    let config = AgentPlaneRuntimeConfig.load()
    let store = AgentPlaneStore(config: config)

    Task { @MainActor in
        let priorHistory = store.loadBurnHistory()
        let priorCycles = store.loadMonthlyCycleLedger()
        var state = await AgentPlaneCollector.collectAll(config: config)
        let (enriched, _, _) = QuotaHistoryTracker.enrichAndRecord(
            snapshots: state.quotas,
            priorPoints: priorHistory,
            priorCycles: priorCycles,
            now: state.timestamp
        )
        state.quotas = enriched
        state.dispatchPlan = ForecastEngine.evaluate(
            snapshots: enriched,
            schedule: config.workSchedule,
            policy: config.forecastPolicy,
            billingConfig: config.billingConfig,
            computeProfile: config.computeProfile,
            now: state.timestamp
        )
        state.glyphSpec = MenuBarGlyphBuilder.build(
            publicCountry: state.publicInfo?.country,
            chatGPTCountry: state.chatGPTTrace?.country,
            geminiEdge: state.geminiEdge,
            expectedCountries: config.expectedCountries,
            plan: state.dispatchPlan
        )

        // Explicitly mask public IPs in public README preview screenshots
        let maskedIP = "***.***.***.**"
        if let pub = state.publicInfo {
            state.publicInfo = IPInfo(
                ip: maskedIP,
                city: pub.city,
                region: pub.region,
                country: pub.country,
                loc: pub.loc,
                org: pub.org,
                timezone: pub.timezone
            )
        }
        if let tr = state.chatGPTTrace {
            var vals = tr.values
            vals["ip"] = maskedIP
            state.chatGPTTrace = ChatGPTTrace(values: vals)
        }
        if let gem = state.geminiEdge {
            state.geminiEdge = GeminiEdgeTrace(
                ip: maskedIP,
                country: gem.country,
                locale: gem.locale,
                edgeServer: gem.edgeServer,
                webHTTPStatus: gem.webHTTPStatus,
                eligibility: gem.eligibility
            )
        }

        let vm = PlaneViewModel(expectedCountries: config.expectedCountries, launchAtLogin: true)
        vm.state = state
        vm.forceShowTokenTrendPreview = expandTokenTrend
        vm.previewScrollToEarliestHistory = scrollEarliestHistory
        let glyphImg = MenuBarGlyphRenderer.render(state.glyphSpec)

        let showcase = VStack(spacing: 8) {
            // Mock macOS top menu bar strip highlighting the single geometric icon
            HStack(spacing: 14) {
                Text("oh-my-agent-plane")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    Text("macOS Menu Bar (Single Glyph)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Image(nsImage: glyphImg)
                        .interpolation(.high)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .frame(width: 420)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            )

            PlanePopoverView(model: vm)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
                )
        }
        .padding(20)
        .background(Color(red: 0.94, green: 0.96, blue: 0.99))
        .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: showcase)
        renderer.scale = 2.0
        if let cgImage = renderer.cgImage {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
                print("Rendered preview PNG to \(outputPath)")
            }
        }
        NSApp.terminate(nil)
    }
}

let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
    let outPath = args[idx + 1]
    let expandTrend = args.contains("--hover-token-trend")
    let scrollEarliest = args.contains("--scroll-token-start")
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        renderSanitizedPreviewAndExit(
            outputPath: outPath,
            expandTokenTrend: expandTrend,
            scrollEarliestHistory: scrollEarliest
        )
    }
    app.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
