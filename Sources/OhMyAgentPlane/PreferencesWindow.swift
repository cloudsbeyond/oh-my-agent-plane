import AgentPlaneCore
import AppKit
import SwiftUI

enum PreferencesTab: Int, CaseIterable, Identifiable {
    case subscriptions = 0
    case compute = 1
    case schedule = 2
    case system = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .subscriptions: return "订阅与账期"
        case .compute: return "算力标定 (CU)"
        case .schedule: return "作息与预警"
        case .system: return "出口与系统"
        }
    }

    var symbol: String {
        switch self {
        case .subscriptions: return "slider.horizontal.below.square.filled.and.square"
        case .compute: return "cpu"
        case .schedule: return "calendar.badge.clock"
        case .system: return "network.badge.shield.half.filled"
        }
    }
}

@MainActor
final class PreferencesViewModel: ObservableObject {
    @Published var selectedTab: PreferencesTab
    @Published var draft: EditablePlaneSettings
    @Published private(set) var savedBaseline: EditablePlaneSettings
    @Published var feedbackMessage: String?
    @Published var isFeedbackError: Bool = false

    private let homeDirectory: URL
    var configProvider: () -> AgentPlaneRuntimeConfig
    var stateProvider: () -> AgentPlaneState
    var onSaveAndApply: ((AgentPlaneRuntimeConfig) -> Void)?

    init(
        initialTab: PreferencesTab = .subscriptions,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        configProvider: @escaping () -> AgentPlaneRuntimeConfig,
        stateProvider: @escaping () -> AgentPlaneState,
        onSaveAndApply: ((AgentPlaneRuntimeConfig) -> Void)? = nil
    ) {
        self.selectedTab = initialTab
        self.homeDirectory = homeDirectory
        self.configProvider = configProvider
        self.stateProvider = stateProvider
        self.onSaveAndApply = onSaveAndApply
        let initial = PlaneConfigStore.editableSettings(from: configProvider(), homeDirectory: homeDirectory)
        self.draft = initial
        self.savedBaseline = initial
    }

    var validationIssues: [ConfigValidationIssue] {
        PlaneConfigValidator.validate(draft, homeDirectory: homeDirectory.path)
    }

    var blockingErrors: [ConfigValidationIssue] {
        validationIssues.filter { $0.severity == .error }
    }

    var warnings: [ConfigValidationIssue] {
        validationIssues.filter { $0.severity == .warning }
    }

    var hasUnsavedChanges: Bool {
        draft != savedBaseline
    }

    func reloadFromDisk() {
        let fresh = PlaneConfigStore.editableSettings(from: configProvider(), homeDirectory: homeDirectory)
        draft = fresh
        savedBaseline = fresh
        feedbackMessage = nil
        isFeedbackError = false
    }

    func revertUnsaved() {
        draft = savedBaseline
        feedbackMessage = "已恢复至上次保存的配置"
        isFeedbackError = false
    }

    /// Auto-fills current ISO-8601 timestamp and in-cycle local `Kimi Code` consumed CU so the user only needs to enter the web shared-pool `%`.
    func stampCurrentKimiCalibrationAnchor(now: Date = Date()) {
        let cfg = configProvider()
        let state = stateProvider()
        let tz = cfg.workSchedule.timeZone

        let iso = ISO8601DateFormatter()
        iso.timeZone = tz
        iso.formatOptions = [.withInternetDateTime]
        draft.kimiBaselineRecordedAt = iso.string(from: now)

        let anchorMinute = BillingCycleConfig.parseAnchorMinute(draft.kimiAnchorTime)
        let cycle = BillingCycleResolver.resolve(
            agent: .kimi,
            configuredAnchorDay: draft.kimiAnchorDay,
            configuredAnchorMinute: anchorMinute,
            inferredAnchorDay: nil,
            now: now,
            timeZone: tz
        )

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let startDay = cal.startOfDay(for: cycle.start)
        let endDay = cal.startOfDay(for: cycle.end)
        let nowDay = cal.startOfDay(for: now)

        let cycleCU = state.tokenUsage.dailyTrend.reduce(0.0) { acc, pt in
            let d = cal.startOfDay(for: pt.date)
            guard d >= startDay && (d < endDay || startDay == endDay) && d <= nowDay else { return acc }
            return acc + pt.bucket(for: .kimiCode).equivalentCU
        }
        draft.kimiBaselineCLICU = String(format: "%.2f", cycleCU)
        draft.enableKimiSharedPoolCalibration = true
        feedbackMessage = String(format: "已填入当前时刻与本账期 Code 已耗基线 (%.2f CU)", cycleCU)
        isFeedbackError = false
    }

    func resetComputeToDefaultPriors() {
        let def = ComputeCapacityProfile.defaultCalibrated
        draft.kimiCompute = .from(spec: def.spec(for: .kimi, planLabel: draft.kimiCompute.tier))
        draft.chatGPTCompute = .from(spec: def.spec(for: .chatgpt, planLabel: draft.chatGPTCompute.tier))
        draft.geminiCompute = .from(spec: def.spec(for: .gemini, planLabel: draft.geminiCompute.tier))
        feedbackMessage = "已填入推荐校准容量默认值，点击「保存并立即生效」落盘"
        isFeedbackError = false
    }

    func saveAndApply() {
        do {
            let newConfig = try PlaneConfigStore.save(
                draft: draft,
                currentConfig: configProvider(),
                homeDirectory: homeDirectory
            )
            let normalized = PlaneConfigStore.editableSettings(from: newConfig, homeDirectory: homeDirectory)
            draft = normalized
            savedBaseline = normalized
            feedbackMessage = "已保存并热更新生效"
            isFeedbackError = false
            onSaveAndApply?(newConfig)
        } catch {
            feedbackMessage = error.localizedDescription
            isFeedbackError = true
        }
    }

    func openConfigFileInEditor() {
        let url = configProvider().primaryConfigURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func openCapacityFileInEditor() {
        let url = configProvider().primaryCapacityURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func browsePath(selectDirectories: Bool, currentRaw: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !selectDirectories
        panel.canChooseDirectories = selectDirectories
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let expanded = PlaneConfigParser.expandPath(currentRaw, homeDirectory: homeDirectory.path)
        let startURL = URL(fileURLWithPath: expanded)
        if FileManager.default.fileExists(atPath: startURL.path) {
            panel.directoryURL = selectDirectories ? startURL : startURL.deletingLastPathComponent()
        } else {
            panel.directoryURL = homeDirectory
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let picked = panel.url else {
            return nil
        }
        return PlaneConfigParser.collapseHomePath(picked.path, homeDirectory: homeDirectory.path)
    }

    func pathExists(_ raw: String, expectExecutable: Bool) -> Bool {
        let expanded = PlaneConfigParser.expandPath(raw.trimmingCharacters(in: .whitespacesAndNewlines), homeDirectory: homeDirectory.path)
        guard !expanded.isEmpty else { return false }
        if expectExecutable {
            return FileManager.default.isExecutableFile(atPath: expanded)
        }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) && isDir.boolValue
    }
}

@MainActor
final class PreferencesWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    let viewModel: PreferencesViewModel

    init(viewModel: PreferencesViewModel) {
        self.viewModel = viewModel
        super.init()
    }

    func show(selectingTab tab: PreferencesTab? = nil) {
        if let tab {
            viewModel.selectedTab = tab
        }
        if window == nil {
            let hosting = NSHostingController(rootView: PreferencesView(model: viewModel))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 660, height: 560),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "oh-my-agent-plane 偏好设置"
            win.isReleasedWhenClosed = false
            win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            win.contentViewController = hosting
            win.setContentSize(NSSize(width: 660, height: 560))
            win.center()
            win.delegate = self
            self.window = win
        } else if !viewModel.hasUnsavedChanges {
            viewModel.reloadFromDisk()
        }

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PreferencesView: View {
    @ObservedObject var model: PreferencesViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    switch model.selectedTab {
                    case .subscriptions:
                        subscriptionsTab
                    case .compute:
                        computeTab
                    case .schedule:
                        scheduleTab
                    case .system:
                        systemTab
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            footerActionBar
        }
        .frame(width: 660, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            ForEach(PreferencesTab.allCases) { tab in
                let isSelected = model.selectedTab == tab
                Button {
                    model.selectedTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(isSelected ? Color.accentColor.opacity(0.38) : Color.clear, lineWidth: 1)
                    )
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Tab 1: Subscriptions, Gates, Billing Anchors & Shared Monthly Pool

    private var subscriptionsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(
                title: "三端套餐限额门控与月订阅续期锚点",
                subtitle: "仅展示各套餐真实存在的限流窗口（auto 自动识别，或显式组合 5h / weekly / monthly）；续期日设 0 表示自动按本地账本推断。"
            ) {
                VStack(spacing: 10) {
                    providerGateRow(
                        agentName: "Kimi",
                        tint: Color(red: 0.07, green: 0.73, blue: 0.51),
                        enabled: $model.draft.enableKimiQuota,
                        windows: $model.draft.kimiQuotaWindows,
                        presets: [("Code+共享月", "5h,monthly"), ("5h+周限", "5h,weekly"), ("自动", "auto")],
                        anchorDay: $model.draft.kimiAnchorDay,
                        anchorTime: $model.draft.kimiAnchorTime
                    )
                    Divider()
                    providerGateRow(
                        agentName: "ChatGPT",
                        tint: Color(red: 0.55, green: 0.36, blue: 0.95),
                        enabled: $model.draft.enableChatGPTQuota,
                        windows: $model.draft.chatGPTQuotaWindows,
                        presets: [("自动", "auto"), ("仅7d周限", "weekly"), ("5h+7d周限", "5h,weekly")],
                        anchorDay: $model.draft.chatGPTAnchorDay,
                        anchorTime: $model.draft.chatGPTAnchorTime
                    )
                    Divider()
                    providerGateRow(
                        agentName: "Gemini",
                        tint: Color(red: 0.22, green: 0.53, blue: 0.96),
                        enabled: $model.draft.enableGeminiQuota,
                        windows: $model.draft.geminiQuotaWindows,
                        presets: [("自动", "auto"), ("5h+7d周限", "5h,weekly"), ("仅7d周限", "weekly")],
                        anchorDay: $model.draft.geminiAnchorDay,
                        anchorTime: $model.draft.geminiAnchorTime
                    )
                }
            }

            sectionCard(
                title: "Kimi 共享月池校准（Kimi APP + Kimi Code 共享月额度）",
                subtitle: "Kimi Code 本地接口仅实时返回 5h 窗口，不包含 Kimi APP 用量。填入网页端「总使用量 %」并一键记录基线后，后续本地 Kimi Code 增量消耗会自动累加扣减，跨续期日后自动失效归零。"
            ) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Toggle("启用本账期共享月池校准锚点", isOn: $model.draft.enableKimiSharedPoolCalibration)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12, weight: .medium))

                        Spacer()

                        Button("填入当前时刻与本账期 Code 已耗 CU") {
                            model.stampCurrentKimiCalibrationAnchor()
                        }
                        .controlSize(.small)
                    }

                    if model.draft.enableKimiSharedPoolCalibration {
                        HStack(spacing: 12) {
                            labeledField("网页总使用量 (%)", width: 130) {
                                TextField("如 61.04", text: $model.draft.kimiBaselineUsedPercent)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                            }

                            labeledField("记录时刻 (ISO-8601)", width: 250) {
                                TextField("2026-12-28T15:15:00+08:00", text: $model.draft.kimiBaselineRecordedAt)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: .monospaced))
                            }

                            labeledField("当时 Code 已耗 (CU)", width: 135) {
                                TextField("留空自动回推", text: $model.draft.kimiBaselineCLICU)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11.5, design: .monospaced))
                            }
                        }
                    }
                }
            }
        }
    }

    private func providerGateRow(
        agentName: String,
        tint: Color,
        enabled: Binding<Bool>,
        windows: Binding<String>,
        presets: [(String, String)],
        anchorDay: Binding<Int>,
        anchorTime: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                Toggle(agentName, isOn: enabled)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 92, alignment: .leading)

                Text("限额门控:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                TextField("auto", text: windows)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 105)

                HStack(spacing: 4) {
                    ForEach(presets, id: \.1) { item in
                        let active = windows.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == item.1
                        Button(item.0) {
                            windows.wrappedValue = item.1
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: active ? .semibold : .regular))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(active ? tint.opacity(0.16) : Color.primary.opacity(0.05))
                        )
                        .foregroundStyle(active ? tint : Color.secondary)
                    }
                }

                Spacer()
            }

            HStack(spacing: 8) {
                Spacer().frame(width: 108)
                Text("月订续期日:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Picker("", selection: anchorDay) {
                    Text("自动推断 (0)").tag(0)
                    ForEach(1...31, id: \.self) { d in
                        Text("每月 \(d) 日").tag(d)
                    }
                }
                .labelsHidden()
                .frame(width: 118)

                Text("续期时刻:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                TextField("00:00", text: anchorTime)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 72)

                Text("(HH:MM 本地时间)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                Spacer()
            }
        }
    }

    // MARK: - Tab 2: Normalized Equivalent Compute (CU) Calibration

    private var computeTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(
                title: "归一化等效算力容量标定 (1 CU = 10M 加权 Token)",
                subtitle: "加权公式：1.0 × 非缓存输入 + 0.1 × 缓存读取 + 4.0 × 输出。无对应限额的维度请留空（例如 ChatGPT Pro Lite 无 5h 与月限额，Kimi Moderato 无周限额）。"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("订阅端")
                            .frame(width: 74, alignment: .leading)
                        Text("套餐档位标签")
                            .frame(width: 132, alignment: .leading)
                        Text("5h 突发阀 (CU)")
                            .frame(width: 112, alignment: .leading)
                        Text("7d 周限额 (CU)")
                            .frame(width: 112, alignment: .leading)
                        Text("月限额 (CU)")
                            .frame(width: 112, alignment: .leading)
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                    Divider()

                    computeSpecRow(name: "Kimi", tint: Color(red: 0.07, green: 0.73, blue: 0.51), spec: $model.draft.kimiCompute, burstHint: "0.5", weekHint: "无(留空)", monthHint: "6.0")
                    computeSpecRow(name: "ChatGPT", tint: Color(red: 0.55, green: 0.36, blue: 0.95), spec: $model.draft.chatGPTCompute, burstHint: "无(留空)", weekHint: "29.2", monthHint: "无(留空)")
                    computeSpecRow(name: "Gemini", tint: Color(red: 0.22, green: 0.53, blue: 0.96), spec: $model.draft.geminiCompute, burstHint: "2.0", weekHint: "11.1", monthHint: "无(留空)")

                    Divider()

                    HStack {
                        Button("填入推荐标定默认值") {
                            model.resetComputeToDefaultPriors()
                        }
                        .controlSize(.small)

                        Button("在编辑器打开 compute-capacity.json") {
                            model.openCapacityFileInEditor()
                        }
                        .controlSize(.small)

                        Spacer()

                        Text("运行时亦会根据单周期实测消耗做自适应容量下界修正")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func computeSpecRow(
        name: String,
        tint: Color,
        spec: Binding<EditableAgentComputeDraft>,
        burstHint: String,
        weekHint: String,
        monthHint: String
    ) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 7.5, height: 7.5)
                Text(name).font(.system(size: 12, weight: .semibold))
            }
            .frame(width: 74, alignment: .leading)

            TextField("档位名", text: spec.tier)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .frame(width: 132)

            TextField(burstHint, text: spec.burst5hCU)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(width: 112)

            TextField(weekHint, text: spec.weeklyPoolCU)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(width: 112)

            TextField(monthHint, text: spec.monthlyCapCU)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(width: 112)
        }
    }

    // MARK: - Tab 3: Work Schedule & Thresholds

    private var scheduleTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(
                title: "工作日与活跃时段有效工时权重",
                subtitle: "配速水位线、预计撞墙时刻 (ETA) 与 7 日供需统筹均按有效工时积分计算（重叠时段自动合并）。"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("主力工作日:")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 82, alignment: .leading)

                        let labels = [(1, "周一"), (2, "周二"), (3, "周三"), (4, "周四"), (5, "周五"), (6, "周六"), (7, "周日")]
                        ForEach(labels, id: \.0) { day, text in
                            let selected = model.draft.workdays.contains(day)
                            Button(text) {
                                if selected {
                                    model.draft.workdays.remove(day)
                                } else {
                                    model.draft.workdays.insert(day)
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(selected ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 1)
                            )
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Text("活跃时段:")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 82, alignment: .leading)

                        TextField("09:30-12:30,14:00-19:00,20:30-23:00", text: $model.draft.workHours)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                    }

                    HStack(spacing: 18) {
                        labeledField("工作日间歇时段权重 (0.01~1.0)", width: 195) {
                            TextField("0.15", text: $model.draft.offHoursWeight)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        labeledField("非工作日折算权重 (0.01~1.0)", width: 195) {
                            TextField("0.25", text: $model.draft.nonWorkdayWeight)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                    }
                }
            }

            sectionCard(
                title: "供需预警与临期富余调度阈值",
                subtitle: "当长周期蓄水池充裕而 5h 阀低于预警线时归为「突发阀控速」；临近重置且剩余高于富余线时优先调度消耗防作废。"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        labeledField("5h阀预警剩余 (%)", width: 130) {
                            TextField("25", text: $model.draft.hourWarnRemainingPct)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                        labeledField("7d周限预警剩余 (%)", width: 130) {
                            TextField("15", text: $model.draft.weekWarnRemainingPct)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                        labeledField("月限预警剩余 (%)", width: 130) {
                            TextField("12", text: $model.draft.monthWarnRemainingPct)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                        labeledField("超配速比阈值 (x)", width: 130) {
                            TextField("1.25", text: $model.draft.paceOverburnRatio)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                    }

                    HStack(spacing: 14) {
                        labeledField("临期窗口剩余工时占比 (%)", width: 170) {
                            TextField("35", text: $model.draft.surplusNearResetPct)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                        labeledField("临期富余最低剩余额度 (%)", width: 170) {
                            TextField("45", text: $model.draft.surplusMinRemainingPct)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Egress, Polling, Privacy & Local Agent Paths

    private var systemTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(
                title: "出口合规国家、轮询周期与系统通知",
                subtitle: "顶栏中心几何图标与系统通知将根据预期出口国家判断合规性；状态通知仅在首次进入异常时触发，不重复刷屏。"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        labeledField("预期合规出口国家码 (空格分隔)", width: 220) {
                            TextField("JP SG", text: $model.draft.expectedCountriesText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("常用快捷切换")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                ForEach(["JP", "SG", "US", "TW", "KR", "GB", "DE"], id: \.self) { code in
                                    let currentSet = Set(PlaneConfigParser.splitWords(model.draft.expectedCountriesText).map { $0.uppercased() })
                                    let on = currentSet.contains(code)
                                    Button(code) {
                                        var next = currentSet
                                        if on && next.count > 1 { next.remove(code) } else { next.insert(code) }
                                        model.draft.expectedCountriesText = next.sorted().joined(separator: " ")
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10, weight: on ? .semibold : .regular, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(on ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
                                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                                }
                            }
                        }

                        Spacer()

                        labeledField("轮询间隔 (秒)", width: 105) {
                            TextField("300", text: $model.draft.refreshIntervalSeconds)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                    }

                    HStack(spacing: 18) {
                        Toggle("出口国家变更通知", isOn: $model.draft.notifyOnChange)
                        Toggle("出口偏离/受限通知", isOn: $model.draft.notifyOnUnexpected)
                        Toggle("配额撞墙预警通知", isOn: $model.draft.notifyOnQuotaRisk)
                        Toggle("落盘日志 IP 脱敏", isOn: $model.draft.maskLoggedIPs)
                    }
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                }
            }

            sectionCard(
                title: "零秘钥本机 CLI 与数据目录路径 ($HOME 相对化存储)",
                subtitle: "严格通过已登录官方 CLI 查询配额，只读聚合数值型 Token 计数器，绝不读取任何凭证文件或钥匙串。"
            ) {
                VStack(spacing: 7) {
                    pathInputRow(label: "kimi CLI", path: $model.draft.kimiBinPath, isDirectory: false)
                    pathInputRow(label: "codex CLI", path: $model.draft.codexBinPath, isDirectory: false)
                    pathInputRow(label: "agy CLI", path: $model.draft.agyBinPath, isDirectory: false)
                    Divider()
                    pathInputRow(label: "Kimi 目录", path: $model.draft.kimiHomePath, isDirectory: true)
                    pathInputRow(label: "Codex 目录", path: $model.draft.codexHomePath, isDirectory: true)
                    pathInputRow(label: "AGY 目录", path: $model.draft.geminiAgyHomePath, isDirectory: true)
                    pathInputRow(label: "DSH 目录", path: $model.draft.dshHomePath, isDirectory: true)
                    pathInputRow(label: "Trae 目录", path: $model.draft.traeHomePath, isDirectory: true)
                }
            }
        }
    }

    private func pathInputRow(label: String, path: Binding<String>, isDirectory: Bool) -> some View {
        let ok = model.pathExists(path.wrappedValue, expectExecutable: !isDirectory)
        return HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .leading)

            TextField("$HOME/...", text: path)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))

            Text(ok ? "✓ 就绪" : "未找到")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(ok ? Color.green : Color.secondary)
                .frame(width: 46, alignment: .center)

            Button("选择...") {
                if let chosen = model.browsePath(selectDirectories: isDirectory, currentRaw: path.wrappedValue) {
                    path.wrappedValue = chosen
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: - Shared Layout Components & Footer Bar

    private func sectionCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func labeledField<Content: View>(
        _ label: String,
        width: CGFloat,
        @ViewBuilder field: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            field()
        }
        .frame(width: width, alignment: .leading)
    }

    private var footerActionBar: some View {
        HStack(spacing: 10) {
            Button("打开 .conf 配置文件") {
                model.openConfigFileInEditor()
            }
            .controlSize(.regular)

            if let firstError = model.blockingErrors.first {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(firstError.message)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
                .font(.system(size: 11))
            } else if let msg = model.feedbackMessage {
                HStack(spacing: 4) {
                    Image(systemName: model.isFeedbackError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(model.isFeedbackError ? .red : .green)
                    Text(msg)
                        .foregroundStyle(model.isFeedbackError ? .red : .secondary)
                        .lineLimit(1)
                }
                .font(.system(size: 11))
            } else if let firstWarn = model.warnings.first {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.orange)
                    Text(firstWarn.message)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .font(.system(size: 10.5))
            }

            Spacer()

            Button("恢复未保存修改") {
                model.revertUnsaved()
            }
            .disabled(!model.hasUnsavedChanges)

            Button("保存并立即生效") {
                model.saveAndApply()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(!model.blockingErrors.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
