import AgentPlaneCore
import AppKit
import Foundation
import SwiftUI
import UserNotifications

final class AgentPlaneStore: @unchecked Sendable {
    private let lock = NSLock()
    private var _config: AgentPlaneRuntimeConfig
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    var config: AgentPlaneRuntimeConfig {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _config
        }
        set {
            lock.lock()
            _config = newValue
            lock.unlock()
        }
    }

    init(config: AgentPlaneRuntimeConfig) {
        self._config = config
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    func previousAlertSnapshot() -> PersistedAlertSnapshot? {
        let cfg = config
        let url = cfg.stateDirectory.appendingPathComponent("latest-alert-state.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? decoder.decode(PersistedAlertSnapshot.self, from: data)
        {
            return decoded
        }
        let legacyURL = cfg.stateDirectory.appendingPathComponent("latest-snapshot.json")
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
        let dir = config.stateDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? encoder.encode(points) {
            try? data.write(to: dir.appendingPathComponent("quota-burn-history.json"), options: .atomic)
        }
    }

    func persist(_ state: AgentPlaneState, alertSnapshot: PersistedAlertSnapshot) {
        let cfg = config
        try? FileManager.default.createDirectory(at: cfg.logDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cfg.stateDirectory, withIntermediateDirectories: true)

        if let data = try? encoder.encode(alertSnapshot) {
            try? data.write(to: cfg.stateDirectory.appendingPathComponent("latest-alert-state.json"), options: .atomic)
        }
        writeLatestText(state, config: cfg)
        appendJSONL(state, config: cfg)
    }

    private func formatLoggedIP(_ ip: String?, mask: Bool) -> String {
        guard let ip, !ip.isEmpty else { return "UNKNOWN" }
        return mask ? (PrivacyMasker.maskIP(ip) ?? "UNKNOWN") : ip
    }

    private func writeLatestText(_ state: AgentPlaneState, config: AgentPlaneRuntimeConfig) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let quotaLines = state.dispatchPlan.agentForecasts.map { af -> String in
            let snap = af.snapshot
            let winDesc = af.windowForecasts.map {
                String(format: "%@=%d%%(%.1fCU)", $0.window.label, $0.window.remainingPercentInt, $0.remainingCU)
            }.joined(separator: ",")
            let s = af.supply
            let sub = s.subscriptionProgress
            let agent7d = state.dispatchPlan.sevenDayTimeline.reduce(0.0) { $0 + $1.cu(for: snap.agent) }
            let billingTag = String(
                format: " billing=%@(time=%d%%,work=%d%%,used=%@/%.1fCU)",
                sub.billingCycle.periodLabel(),
                sub.calendarElapsedPercentInt,
                sub.workHourElapsedPercentInt,
                TokenBucket.formatCompact(sub.consumedTokens.totalTokens),
                sub.consumedCU
            )
            return String(
                format: "quota_%@: regime=%@ topology=%@ plan=%@%@ reservoir=[%@] seven_day=%.1fCU gates=[%@]",
                snap.agent.rawValue,
                af.regime.badgeText,
                s.topology.shortLabel,
                snap.planLabel ?? "-",
                billingTag,
                s.reservoirDetailText(),
                agent7d,
                winDesc
            )
        }.joined(separator: "\n")

        let g = state.glyphSpec
        let p = state.dispatchPlan
        let empStr = p.empiricalWorkdayDemandCU.map { String(format: "%.2fCU", $0) } ?? "N/A"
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

        let mask = config.maskLoggedIPs
        let text = """
        oh-my-agent-plane status
        time: \(formatter.string(from: state.timestamp))
        menu_glyph: core=\(g.coreShape.rawValue) kimi=\(g.kimiArc.state.rawValue)(\(Int((g.kimiArc.fillFraction*100).rounded()))%) gemini=\(g.geminiArc.state.rawValue)(\(Int((g.geminiArc.fillFraction*100).rounded()))%) chatgpt=\(g.chatGPTArc.state.rawValue)(\(Int((g.chatGPTArc.fillFraction*100).rounded()))%)
        portfolio_compute: instant_burst=\(String(format: "%.2f", p.portfolioInstantBurstCU))CU seven_day_deliverable=\(String(format: "%.1f", p.portfolioSevenDayDeliverableCU))CU sustainable_supply=\(String(format: "%.2f", p.sustainableDailySupplyCU))CU empirical_demand=\(empStr)
        dispatch_recommendation: \(p.headlineRecommendation)
        \(quotaLines)
        \(tokenLines)
        public_ip: \(formatLoggedIP(state.publicInfo?.ip, mask: mask))
        public_country: \(state.publicInfo?.country ?? "UNKNOWN")
        public_city: \(state.publicInfo?.city ?? "UNKNOWN")
        public_provider: \(state.publicProvider ?? "UNKNOWN")
        chatgpt_trace_ip: \(formatLoggedIP(state.chatGPTTrace?.ip, mask: mask))
        chatgpt_trace_country: \(state.chatGPTTrace?.country ?? "UNKNOWN")
        chatgpt_trace_colo: \(state.chatGPTTrace?.colo ?? "UNKNOWN")
        chatgpt_api_colo: \(state.chatGPTAPIColo ?? "UNKNOWN")
        gemini_edge_ip: \(formatLoggedIP(state.geminiEdge?.ip, mask: mask))
        gemini_edge_country: \(state.geminiEdge?.country ?? "UNKNOWN")
        gemini_edge_server: \(state.geminiEdge?.edgeServer ?? "UNKNOWN")
        gemini_eligibility: \(state.geminiEdge?.eligibility.badgeText ?? "UNKNOWN")
        public_error: \(state.publicError ?? "")
        chatgpt_trace_error: \(state.chatGPTTraceError ?? "")
        gemini_edge_error: \(state.geminiEdgeError ?? "")
        """
        try? text.write(to: config.logDirectory.appendingPathComponent("latest.txt"), atomically: true, encoding: .utf8)
    }

    private func appendJSONL(_ state: AgentPlaneState, config: AgentPlaneRuntimeConfig) {
        var quotaSummary: [String: Any] = [:]
        for af in state.dispatchPlan.agentForecasts {
            let snap = af.snapshot
            var winMap: [String: Int] = [:]
            for w in snap.windows {
                winMap[w.label] = w.remainingPercentInt
            }
            let sub = af.supply.subscriptionProgress
            let entry: [String: Any] = [
                "status": snap.status.statusText,
                "plan": snap.planLabel ?? "",
                "regime": af.regime.rawValue,
                "topology": af.supply.topology.rawValue,
                "reservoir": af.supply.reservoirDetailText(),
                "billing_cycle": sub.billingCycle.periodLabel(),
                "billing_elapsed_pct": sub.calendarElapsedPercentInt,
                "billing_work_elapsed_pct": sub.workHourElapsedPercentInt,
                "billing_consumed_tokens": sub.consumedTokens.totalTokens,
                "billing_consumed_cu": (sub.consumedCU * 10.0).rounded() / 10.0,
                "seven_day_deliverable_cu": state.dispatchPlan.sevenDayTimeline.reduce(0.0) { $0 + $1.cu(for: snap.agent) },
                "gates": winMap,
            ]
            quotaSummary[snap.agent.rawValue] = entry
        }

        let loggedPubIP: String = {
            guard let raw = state.publicInfo?.ip, !raw.isEmpty else { return "" }
            return config.maskLoggedIPs ? (PrivacyMasker.maskIP(raw) ?? "") : raw
        }()

        let record: [String: Any] = [
            "timestamp": ISO8601DateFormatter().string(from: state.timestamp),
            "glyph_core": state.glyphSpec.coreShape.rawValue,
            "recommended_agent": state.dispatchPlan.recommendedPrimary?.rawValue ?? "",
            "headline": state.dispatchPlan.headlineRecommendation,
            "public_ip": loggedPubIP,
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
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((json + "\n").utf8))
            try? handle.close()
        }

        // Bounded JSONL retention: when file grows past 2 MB, retain latest 1,000 entries atomically
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value,
           size > 2_097_152,
           let content = try? String(contentsOf: url, encoding: .utf8)
        {
            let tailLines = content.split(whereSeparator: \.isNewline).suffix(1000)
            let compacted = tailLines.joined(separator: "\n") + "\n"
            try? compacted.write(to: url, atomically: true, encoding: .utf8)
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
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let directory = plistURL.deletingLastPathComponent()
        let logDir = homeURL.appendingPathComponent("Library/Logs/oh-my-agent-plane")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)

        for oldLabel in legacyLabels {
            let oldPlist = directory.appendingPathComponent("\(oldLabel).plist")
            if FileManager.default.fileExists(atPath: oldPlist.path) {
                _ = runLaunchctl(["bootout", "gui/\(getuid())", oldPlist.path])
                try? FileManager.default.removeItem(at: oldPlist)
            }
        }

        let home = homeURL.path
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executableURL.path],
            "EnvironmentVariables": [
                "HOME": home,
                "PATH": "\(home)/.local/bin:\(home)/.kimi-code/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            ],
            "RunAtLoad": true,
            "StandardOutPath": logDir.appendingPathComponent("daemon.out").path,
            "StandardErrorPath": logDir.appendingPathComponent("daemon.err").path,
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
    private var preferencesController: PreferencesWindowController?
    private var refreshTimer: Timer?
    private var refreshGeneration: UInt64 = 0

    private var config = AgentPlaneRuntimeConfig.load()
    private lazy var store = AgentPlaneStore(config: config)
    private lazy var notificationDelegate = NotificationDelegate(openURL: config.notificationOpenURL)
    private let launchAtLoginManager = LaunchAtLoginManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installStandardMainMenu()

        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = notificationDelegate
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }

        viewModel = PlaneViewModel(
            expectedCountries: config.expectedCountries,
            launchAtLogin: launchAtLoginManager.isEnabled
        )
        viewModel.onRefresh = { [weak self] in self?.refreshNow() }
        viewModel.onOpenSettings = { [weak self] in self?.openSettings() }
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
        schedulePollingTimer(interval: config.refreshInterval)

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

    /// Installs App + Edit responder-chain menus so `Cmd+C / V / X / A / Z / W / , / Q` work inside Preferences `TextField`s in `.accessory` mode.
    private func installStandardMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let prefsItem = NSMenuItem(title: "偏好设置...", action: #selector(openSettings), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 oh-my-agent-plane", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func schedulePollingTimer(interval: TimeInterval) {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: max(30, interval), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            let quickMenu = NSMenu()
            quickMenu.addItem(withTitle: "立即刷新", action: #selector(refreshNowFromMenu), keyEquivalent: "r").target = self
            quickMenu.addItem(withTitle: "偏好设置...", action: #selector(openSettings), keyEquivalent: ",").target = self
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

    @objc func openSettings() {
        if popover.isShown {
            popover.performClose(nil)
        }
        if preferencesController == nil {
            let pvm = PreferencesViewModel(
                configProvider: { [weak self] in self?.config ?? AgentPlaneRuntimeConfig.load() },
                stateProvider: { [weak self] in self?.viewModel.state ?? AgentPlaneState() },
                onSaveAndApply: { [weak self] updatedConfig in
                    self?.applyUpdatedConfig(updatedConfig)
                }
            )
            preferencesController = PreferencesWindowController(viewModel: pvm)
        }
        preferencesController?.show()
    }

    private func applyUpdatedConfig(_ newConfig: AgentPlaneRuntimeConfig) {
        let oldConfig = self.config
        self.config = newConfig
        self.store.config = newConfig
        self.notificationDelegate.openURL = newConfig.notificationOpenURL
        self.viewModel.expectedCountries = newConfig.expectedCountries

        if abs(newConfig.refreshInterval - oldConfig.refreshInterval) > 0.5 {
            schedulePollingTimer(interval: newConfig.refreshInterval)
        }

        // 1. Instant (<2ms) pure in-memory recompute so status bar glyph, cards, and 7-day timeline update immediately
        let recomputed = AgentPlaneEngine.recompute(state: viewModel.state, config: newConfig)
        viewModel.state = recomputed
        statusItem.button?.image = MenuBarGlyphRenderer.render(recomputed.glyphSpec)
        statusItem.button?.toolTip = recomputed.dispatchPlan.headlineRecommendation

        let currentAlert = buildAlertSnapshot(from: recomputed)
        let storeRef = self.store
        Task.detached(priority: .utility) {
            storeRef.persist(recomputed, alertSnapshot: currentAlert)
        }

        // 2. Only spawn CLI/network collectors if enabled providers, window filters, or local paths changed
        if newConfig.requiresCollectorReload(comparedTo: oldConfig) {
            refreshNow(forceReload: true)
        }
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

    private func buildAlertSnapshot(from state: AgentPlaneState) -> PersistedAlertSnapshot {
        let currentEgress = EgressSnapshot(
            publicCountry: state.publicInfo?.country,
            traceCountry: state.chatGPTTrace?.country,
            geminiCountry: state.geminiEdge?.country,
            geminiLocationBlocked: state.geminiEdge?.eligibility.isBlocked
        )
        let currentRiskyKeys = Set(
            state.dispatchPlan.agentForecasts
                .flatMap(\.windowForecasts)
                .filter { $0.riskLevel >= .danger }
                .map { "\($0.agent.rawValue):\($0.window.id):\($0.riskLevel.rawValue)" }
        )
        return PersistedAlertSnapshot(egress: currentEgress, riskyWindowKeys: currentRiskyKeys)
    }

    private func refreshNow(forceReload: Bool = false) {
        if viewModel.isRefreshing && !forceReload { return }
        refreshGeneration &+= 1
        let gen = refreshGeneration
        let activeConfig = self.config
        let storeRef = self.store
        viewModel.isRefreshing = true

        Task {
            let (previous, priorBurnPoints) = await Task.detached(priority: .utility) {
                (storeRef.previousAlertSnapshot(), storeRef.loadBurnHistory())
            }.value

            let (newState, updatedBurnPoints) = await AgentPlaneCollector.collectAndEvaluate(
                config: activeConfig,
                priorBurnPoints: priorBurnPoints
            )

            guard gen == self.refreshGeneration else { return }

            // Re-apply latest runtime config in case user saved settings while async collection was in flight
            let finalState = (self.config == activeConfig)
                ? newState
                : AgentPlaneEngine.recompute(state: newState, config: self.config, now: newState.timestamp)
            let currentAlert = self.buildAlertSnapshot(from: finalState)

            self.viewModel.state = finalState
            self.viewModel.isRefreshing = false
            self.statusItem.button?.image = MenuBarGlyphRenderer.render(finalState.glyphSpec)
            self.statusItem.button?.toolTip = finalState.dispatchPlan.headlineRecommendation
            self.sendNotificationsIfNeeded(previous: previous, currentAlert: currentAlert, state: finalState)

            Task.detached(priority: .utility) {
                storeRef.saveBurnHistory(updatedBurnPoints)
                storeRef.persist(finalState, alertSnapshot: currentAlert)
            }
        }
    }

    private func sendNotificationsIfNeeded(
        previous: PersistedAlertSnapshot?,
        currentAlert: PersistedAlertSnapshot,
        state: AgentPlaneState
    ) {
        var sentEgressUnexpected = false
        if config.notifyOnUnexpected {
            if EgressAlertPolicy.shouldNotifyUnexpectedTransition(
                previousCountry: previous?.egress.traceCountry,
                currentCountry: state.chatGPTTrace?.country,
                expectedCountries: config.expectedCountries
            ) {
                notify(title: "ChatGPT 出口偏离预期", body: "loc=\(state.chatGPTTrace?.country ?? "?"), colo=\(state.chatGPTTrace?.colo ?? "UNKNOWN")")
                sentEgressUnexpected = true
            } else if EgressAlertPolicy.shouldNotifyUnexpectedTransition(
                previousCountry: previous?.egress.geminiCountry,
                currentCountry: state.geminiEdge?.country,
                expectedCountries: config.expectedCountries
            ) {
                notify(title: "Gemini 出口偏离预期", body: "loc=\(state.geminiEdge?.country ?? "?")")
                sentEgressUnexpected = true
            } else if state.geminiEdge?.eligibility.isBlocked == true && previous?.egress.geminiLocationBlocked != true {
                notify(title: "Gemini 出口地区受限", body: state.dispatchPlan.headlineRecommendation)
                sentEgressUnexpected = true
            }
        }

        if !sentEgressUnexpected,
           config.notifyOnChange,
           EgressAlertPolicy.shouldNotifyCountryChange(previous: previous?.egress, current: currentAlert.egress)
        {
            notify(
                title: "Agent 出口国家变更",
                body: "ChatGPT: \(currentAlert.egress.traceCountry ?? "?") · Gemini: \(currentAlert.egress.geminiCountry ?? "?")"
            )
        }

        // Never skip quota-wall notifications when an egress alert fired on the same cycle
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

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _openURL: URL

    var openURL: URL {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _openURL
        }
        set {
            lock.lock()
            _openURL = newValue
            lock.unlock()
        }
    }

    init(openURL: URL) {
        self._openURL = openURL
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
    scrollEarliestHistory: Bool = false
) {
    let config = AgentPlaneRuntimeConfig.load()
    let store = AgentPlaneStore(config: config)

    Task { @MainActor in
        let priorBurn = store.loadBurnHistory()
        var (state, _) = await AgentPlaneCollector.collectAndEvaluate(config: config, priorBurnPoints: priorBurn)

        // Mask public IPs (both IPv4 & IPv6) in public README preview screenshots
        if let pub = state.publicInfo {
            state.publicInfo = IPInfo(
                ip: PrivacyMasker.maskIP(pub.ip) ?? PrivacyMasker.maskedIPv4,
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
            vals["ip"] = PrivacyMasker.maskIP(tr.ip) ?? PrivacyMasker.maskedIPv4
            state.chatGPTTrace = ChatGPTTrace(values: vals)
        }
        if let gem = state.geminiEdge {
            state.geminiEdge = GeminiEdgeTrace(
                ip: PrivacyMasker.maskIP(gem.ip) ?? PrivacyMasker.maskedIPv4,
                country: gem.country,
                locale: gem.locale,
                edgeServer: gem.edgeServer,
                webHTTPStatus: gem.webHTTPStatus,
                eligibility: gem.eligibility
            )
        }

        let vm = PlaneViewModel(expectedCountries: config.expectedCountries, launchAtLogin: true)
        vm.state = state
        vm.previewScrollToEarliestHistory = scrollEarliestHistory
        let glyphImg = MenuBarGlyphRenderer.render(state.glyphSpec)

        let showcase = VStack(spacing: 8) {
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

@MainActor
private func renderSettingsPreviewAndExit(outputPath: String, tabRaw: Int) {
    let config = AgentPlaneRuntimeConfig.load()
    let tab = PreferencesTab(rawValue: tabRaw) ?? .subscriptions
    // Sanitize home directory in preview so rendered paths always display portable `$HOME/...`
    var previewDraft = PlaneConfigStore.editableSettings(from: config)
    let homePath = FileManager.default.homeDirectoryForCurrentUser.path
    previewDraft.kimiBinPath = PlaneConfigParser.collapseHomePath(previewDraft.kimiBinPath, homeDirectory: homePath)
    previewDraft.codexBinPath = PlaneConfigParser.collapseHomePath(previewDraft.codexBinPath, homeDirectory: homePath)
    previewDraft.agyBinPath = PlaneConfigParser.collapseHomePath(previewDraft.agyBinPath, homeDirectory: homePath)

    let pvm = PreferencesViewModel(
        initialTab: tab,
        configProvider: { config },
        stateProvider: { AgentPlaneState() }
    )
    pvm.draft = previewDraft

    let rootView = PreferencesView(model: pvm)
        .environment(\.colorScheme, .light)

    let winSize = NSSize(width: 660, height: 560)
    let hosting = NSHostingView(rootView: rootView)
    hosting.frame = NSRect(origin: .zero, size: winSize)
    hosting.appearance = NSAppearance(named: .aqua)

    let offscreenWin = NSWindow(
        contentRect: NSRect(x: -16000, y: -16000, width: winSize.width, height: winSize.height),
        styleMask: [.titled, .closable, .miniaturizable],
        backing: .buffered,
        defer: false
    )
    offscreenWin.appearance = NSAppearance(named: .aqua)
    offscreenWin.title = "oh-my-agent-plane 偏好设置"
    offscreenWin.contentView = hosting
    offscreenWin.orderBack(nil)
    hosting.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
    hosting.layoutSubtreeIfNeeded()

    let pixelW = Int(winSize.width * 2)
    let pixelH = Int(winSize.height * 2)
    if let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) {
        rep.size = winSize
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            print("Rendered settings preview PNG to \(outputPath)")
        }
    }
    offscreenWin.orderOut(nil)
    NSApp.terminate(nil)
}

let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
    let outPath = args[idx + 1]
    let scrollEarliest = args.contains("--scroll-token-start")
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        renderSanitizedPreviewAndExit(
            outputPath: outPath,
            scrollEarliestHistory: scrollEarliest
        )
    }
    app.run()
} else if let idx = args.firstIndex(of: "--render-settings-preview"), idx + 1 < args.count {
    let outPath = args[idx + 1]
    let tabVal: Int = {
        if let tIdx = args.firstIndex(of: "--tab"), tIdx + 1 < args.count, let v = Int(args[tIdx + 1]) {
            return v
        }
        return 0
    }()
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        renderSettingsPreviewAndExit(outputPath: outPath, tabRaw: tabVal)
    }
    app.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
