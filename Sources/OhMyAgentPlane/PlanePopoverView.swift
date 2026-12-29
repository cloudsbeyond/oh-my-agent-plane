import AgentPlaneCore
import AppKit
import SwiftUI

@MainActor
final class PlaneViewModel: ObservableObject {
    @Published var state = AgentPlaneState()
    @Published var isRefreshing = false
    @Published var launchAtLogin = false
    @Published var expectedCountries: Set<String>
    var previewScrollToEarliestHistory = false

    var onRefresh: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenTrace: (() -> Void)?
    var onOpenLogs: (() -> Void)?
    var onToggleLaunchAtLogin: (() -> Void)?
    var onQuit: (() -> Void)?

    init(expectedCountries: Set<String>, launchAtLogin: Bool) {
        self.expectedCountries = expectedCountries
        self.launchAtLogin = launchAtLogin
    }
}

private enum AgentPalette {
    static func color(for agent: AgentKind) -> Color {
        switch agent {
        case .gemini:
            return Color(red: 0.22, green: 0.53, blue: 0.96) // Sky-Cobalt
        case .chatgpt:
            return Color(red: 0.55, green: 0.36, blue: 0.95) // Indigo-Violet
        case .kimi:
            return Color(red: 0.07, green: 0.73, blue: 0.51) // Mint-Emerald
        }
    }
}

struct PlanePopoverView: View {
    @ObservedObject var model: PlaneViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 1/3: Multi-Agent Supply Gates, Normalized Compute & Monthly Billing Cycles
            AgentQuotasSectionView(plan: model.state.dispatchPlan)

            Divider()

            // 1/3: Visual Supply-Demand & 7-Day Compute Orchestration Deck
            ForecastPlanningSectionView(plan: model.state.dispatchPlan)

            Divider()

            // Compact 7-Agent Rolling Token Consumption Matrix & Constant-Geometry Scrollable History Trend
            TokenUsageSectionView(
                report: model.state.tokenUsage,
                unitName: model.state.dispatchPlan.unitName,
                previewScrollToEarliest: model.previewScrollToEarliestHistory
            )

            Divider()

            // <= 1/3: Compacted Egress & Regional Eligibility Matrix
            CompactEgressSectionView(
                state: model.state,
                expectedCountries: model.expectedCountries
            )

            Divider()

            // Footer Actions & Two-Row Glyph Legend
            FooterBarView(model: model)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .frame(width: 420)
    }
}

// MARK: - Section 1 (1/3): Multi-Agent Supply Gates & Monthly Billing Cycles

private struct AgentQuotasSectionView: View {
    let plan: DispatchPlan

    var body: some View {
        let forecasts = plan.agentForecasts
        let recommended = plan.recommendedPrimary
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("多 Agent 套餐限额与月订阅进度")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if plan.portfolioSevenDayDeliverableCU > 0.05 {
                    Text(String(
                        format: "5h并发 %.1f · 7d可供 %.1f %@",
                        plan.portfolioInstantBurstCU,
                        plan.portfolioSevenDayDeliverableCU,
                        plan.unitName
                    ))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.13))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
                }
            }

            if forecasts.isEmpty {
                Text("正在同步本机 Kimi / ChatGPT / Gemini 限额与供给...")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 6) {
                    ForEach(forecasts) { af in
                        AgentQuotaCardView(
                            forecast: af,
                            isRecommended: af.snapshot.agent == recommended
                        )
                    }
                }
            }
        }
    }
}

private struct AgentQuotaCardView: View {
    let forecast: AgentForecast
    let isRecommended: Bool

    var body: some View {
        let snap = forecast.snapshot
        let supply = forecast.supply
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle()
                    .fill(AgentPalette.color(for: snap.agent))
                    .frame(width: 7, height: 7)

                Text(snap.agent.displayName)
                    .font(.system(size: 12.5, weight: .semibold))

                if let plan = snap.planLabel, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Text(supply.computeSpec.scaleBadgeText(for: snap.windows, unitName: "CU"))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                Spacer()

                Text(forecast.regime.badgeText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(regimeColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(regimeColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            if forecast.windowForecasts.isEmpty {
                Text(snap.statusDetail ?? snap.status.statusText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if forecast.windowForecasts.count <= 2 {
                HStack(spacing: 8) {
                    ForEach(forecast.windowForecasts) { wf in
                        QuotaWindowGaugeView(windowForecast: wf)
                    }
                }
            } else {
                let topGates = forecast.windowForecasts.filter { $0.window.kind != .monthly }
                let monthlyGates = forecast.windowForecasts.filter { $0.window.kind == .monthly }
                VStack(spacing: 5) {
                    if !topGates.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(topGates) { wf in
                                QuotaWindowGaugeView(windowForecast: wf)
                            }
                        }
                    }
                    ForEach(monthlyGates) { wf in
                        QuotaWindowGaugeView(windowForecast: wf)
                    }
                }
            }

            MonthlySubscriptionBarView(
                agent: snap.agent,
                progress: supply.subscriptionProgress,
                unitName: "CU"
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.0)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(isRecommended ? 0.055 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isRecommended ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var regimeColor: Color {
        switch forecast.regime {
        case .blackout, .routeRestricted:
            return .red
        case .valveThrottled, .deficit:
            return .orange
        case .perishableSurplus:
            return .teal
        case .balanced:
            return .green
        }
    }
}

private struct QuotaWindowGaugeView: View {
    let windowForecast: WindowForecast

    var body: some View {
        let win = windowForecast.window
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 3) {
                Text(windowForecast.roleLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let resetAt = win.resetAt {
                    Text("↻\(ForecastEngine.formatResetShort(resetAt))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Text(String(format: "%.1fCU·%d%%", windowForecast.remainingCU, win.remainingPercentInt))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(barColor)
                    .lineLimit(1)
            }

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fillWidth = width * CGFloat(win.remainingFraction)
                let expectedX = min(max(width * CGFloat(windowForecast.expectedRemainingFraction), 1), width - 1)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.09))
                        .frame(height: 4.5)

                    Capsule()
                        .fill(barColor)
                        .frame(width: max(fillWidth, win.remainingFraction > 0.005 ? 3 : 0), height: 4.5)

                    Rectangle()
                        .fill(Color.primary.opacity(0.45))
                        .frame(width: 1.5, height: 6.5)
                        .offset(x: expectedX - 0.75)
                }
            }
            .frame(height: 6.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var barColor: Color {
        switch windowForecast.riskLevel {
        case .exhausted, .danger: return .red
        case .caution: return .orange
        case .surplus: return .teal
        case .healthy: return .green
        }
    }
}

private struct MonthlySubscriptionBarView: View {
    let agent: AgentKind
    let progress: MonthlySubscriptionProgress
    let unitName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("月订 \(progress.billingCycle.periodLabel()) · 时间\(progress.calendarElapsedPercentInt)%(工时\(progress.workHourElapsedPercentInt)%)")
                    .font(.system(size: 9.2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(String(
                    format: "%@已耗 %@ · %.1f%@",
                    agent.localLedgerTag,
                    TokenBucket.formatCompact(progress.consumedTokens.totalTokens),
                    progress.consumedCU,
                    unitName
                ))
                .font(.system(size: 9.4, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let timeW = width * CGFloat(progress.calendarElapsedFraction)
                let workX = min(max(width * CGFloat(progress.workHourElapsedFraction), 1), width - 1)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.07))
                        .frame(height: 3.5)

                    Capsule()
                        .fill(AgentPalette.color(for: agent).opacity(0.45))
                        .frame(width: max(timeW, progress.calendarElapsedFraction > 0.005 ? 2 : 0), height: 3.5)

                    Rectangle()
                        .fill(Color.primary.opacity(0.42))
                        .frame(width: 1.5, height: 5.5)
                        .offset(x: workX - 0.75)
                }
            }
            .frame(height: 5.5)
        }
        .padding(.top, 1)
    }
}

// MARK: - Section 2 (1/3): Interactive Compute Orchestration Visualization

private enum OrchestrationSelection: Equatable {
    case burstAgent(AgentKind)
    case timelineDay(String)
}

private struct ForecastPlanningSectionView: View {
    let plan: DispatchPlan
    @State private var hoveredSelection: OrchestrationSelection?
    @State private var pinnedSelection: OrchestrationSelection?

    private var activeSelection: OrchestrationSelection? {
        hoveredSelection ?? pinnedSelection
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Section Header + Color Legend
            HStack(spacing: 6) {
                Text("供需统筹与算力规划")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 7) {
                    legendDot(agent: .gemini)
                    legendDot(agent: .chatgpt)
                    legendDot(agent: .kimi)
                    HStack(spacing: 3) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.5))
                            .frame(width: 7, height: 1.5)
                        Text("需求线")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            // Visual 1: Instant Parallel Burst Allocation Bar
            InstantBurstAllocationBar(
                shares: plan.burstShares,
                totalBurstCU: plan.portfolioInstantBurstCU,
                unitName: plan.unitName,
                activeSelection: activeSelection,
                onHover: { sel in hoveredSelection = sel },
                onTap: { sel in
                    pinnedSelection = (pinnedSelection == sel) ? nil : sel
                }
            )

            // Visual 2: 7-Day Deliverable Supply vs Workday Demand & Refill Timeline
            if !plan.sevenDayTimeline.isEmpty {
                SevenDayComputeTimelineView(
                    points: plan.sevenDayTimeline,
                    unitName: plan.unitName,
                    activeSelection: activeSelection,
                    onHover: { sel in hoveredSelection = sel },
                    onTap: { sel in
                        pinnedSelection = (pinnedSelection == sel) ? nil : sel
                    }
                )
            }

            // Interactive 2-Line Inspector Readout (responds to hover/click, defaults to concise dispatch summary)
            InteractivePlanningReadoutStrip(
                plan: plan,
                selection: activeSelection,
                isPinned: pinnedSelection != nil,
                onClearPin: { pinnedSelection = nil }
            )
        }
    }

    private func legendDot(agent: AgentKind) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(AgentPalette.color(for: agent))
                .frame(width: 5.5, height: 5.5)
            Text(agent == .chatgpt ? "GPT" : agent.displayName)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
    }
}

private struct InstantBurstAllocationBar: View {
    let shares: [AgentComputeShare]
    let totalBurstCU: Double
    let unitName: String
    let activeSelection: OrchestrationSelection?
    let onHover: (OrchestrationSelection?) -> Void
    let onTap: (OrchestrationSelection) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(String(format: "5h并发 %.1f%@", totalBurstCU, unitName))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let activeShares = shares.filter { $0.shareOfInstantBurst > 0.005 }
                if activeShares.isEmpty {
                    Capsule()
                        .fill(Color.red.opacity(0.18))
                        .frame(height: 9)
                } else {
                    HStack(spacing: 1.5) {
                        ForEach(activeShares) { item in
                            let isSelected = activeSelection == .burstAgent(item.agent)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(AgentPalette.color(for: item.agent).opacity(isSelected ? 1.0 : 0.85))
                                .frame(width: max(6, (width - CGFloat(max(0, activeShares.count - 1)) * 1.5) * CGFloat(item.shareOfInstantBurst)), height: isSelected ? 10.5 : 8.5)
                                .contentShape(Rectangle())
                                .onHover { inside in
                                    onHover(inside ? .burstAgent(item.agent) : nil)
                                }
                                .onTapGesture {
                                    onTap(.burstAgent(item.agent))
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .frame(height: 11)

            // Quick offline/blackout badges on right for zero-burst agents
            HStack(spacing: 4) {
                ForEach(shares.filter { $0.instantBurstCU <= 0.005 }) { item in
                    let tag = item.agent == .chatgpt ? "GPT" : item.agent.shortTag
                    Text("\(tag):0")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.red.opacity(0.85))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.red.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .onHover { inside in
                            onHover(inside ? .burstAgent(item.agent) : nil)
                        }
                        .onTapGesture {
                            onTap(.burstAgent(item.agent))
                        }
                }
            }
        }
    }
}

private struct SevenDayComputeTimelineView: View {
    let points: [DailyComputePoint]
    let unitName: String
    let activeSelection: OrchestrationSelection?
    let onHover: (OrchestrationSelection?) -> Void
    let onTap: (OrchestrationSelection) -> Void

    private var maxChartCU: Double {
        let peakSupply = points.map(\.totalSupplyCU).max() ?? 1.0
        let peakDemand = points.map(\.demandTargetCU).max() ?? 1.0
        return max(max(peakSupply, peakDemand) * 1.16, 1.0)
    }

    var body: some View {
        let scaleMax = maxChartCU
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(points) { pt in
                let sel = OrchestrationSelection.timelineDay(pt.id)
                let isSelected = (activeSelection == sel)
                VStack(spacing: 3) {
                    // Event marker row (`↻` refill or renewal on this day)
                    ZStack {
                        if let firstEvt = pt.events.first {
                            HStack(spacing: 1.5) {
                                Text("↻")
                                    .font(.system(size: 9, weight: .bold))
                                if pt.events.count > 1 {
                                    Text("\(pt.events.count)")
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                }
                            }
                            .foregroundStyle(AgentPalette.color(for: firstEvt.agent))
                            .padding(.horizontal, 3.5)
                            .padding(.vertical, 0.5)
                            .background(AgentPalette.color(for: firstEvt.agent).opacity(0.14))
                            .clipShape(Capsule())
                        } else {
                            Color.clear
                        }
                    }
                    .frame(height: 13)

                    // Stacked supply bar + dashed workday/weekend demand target tick
                    GeometryReader { geo in
                        let h = max(geo.size.height, 1)
                        let w = max(geo.size.width, 1)
                        let gemH = h * CGFloat(pt.geminiCU / scaleMax)
                        let chatH = h * CGFloat(pt.chatGPTCU / scaleMax)
                        let kimiH = h * CGFloat(pt.kimiCU / scaleMax)
                        let demandY = h - min(h - 1, h * CGFloat(pt.demandTargetCU / scaleMax))

                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.primary.opacity(isSelected ? 0.09 : 0.035))
                                .frame(width: w, height: h)

                            VStack(spacing: 0) {
                                if pt.kimiCU > 0.01 {
                                    Rectangle()
                                        .fill(AgentPalette.color(for: .kimi))
                                        .frame(height: max(2, kimiH))
                                }
                                if pt.chatGPTCU > 0.01 {
                                    Rectangle()
                                        .fill(AgentPalette.color(for: .chatgpt))
                                        .frame(height: max(2, chatH))
                                }
                                if pt.geminiCU > 0.01 {
                                    Rectangle()
                                        .fill(AgentPalette.color(for: .gemini))
                                        .frame(height: max(2, gemH))
                                }
                            }
                            .frame(width: w * 0.68)
                            .clipShape(RoundedRectangle(cornerRadius: 3))

                            // Demand target reference marker for this day (workday high, weekend low)
                            Path { path in
                                path.move(to: CGPoint(x: 2, y: demandY))
                                path.addLine(to: CGPoint(x: w - 2, y: demandY))
                            }
                            .stroke(
                                pt.isDeficitDay ? Color.orange : Color.primary.opacity(0.55),
                                style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])
                            )
                        }
                    }
                    .frame(height: 40)

                    // Day axis label
                    Text(pt.shortDayLabel)
                        .font(.system(size: 9.5, weight: isSelected ? .bold : (pt.isWorkday ? .medium : .regular)))
                        .foregroundStyle(isSelected ? Color.accentColor : (pt.isWorkday ? Color.secondary : Color.secondary.opacity(0.55)))
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 2)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
                .onHover { inside in
                    onHover(inside ? sel : nil)
                }
                .onTapGesture {
                    onTap(sel)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.025)))
    }
}

private struct InteractivePlanningReadoutStrip: View {
    let plan: DispatchPlan
    let selection: OrchestrationSelection?
    let isPinned: Bool
    let onClearPin: () -> Void

    var body: some View {
        let lines = readoutLines
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: lines.icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(lines.tint)
                .padding(.top, 1.5)

            VStack(alignment: .leading, spacing: 2) {
                Text(lines.primary)
                    .font(.system(size: 10.8, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(lines.secondary)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            if isPinned {
                Button("取消锁定") { onClearPin() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(lines.tint.opacity(0.08))
        )
    }

    private var readoutLines: (icon: String, tint: Color, primary: String, secondary: String) {
        let u = plan.unitName
        switch selection {
        case .burstAgent(let agent):
            if let item = plan.burstShares.first(where: { $0.agent == agent }) {
                let pct = Int((item.shareOfInstantBurst * 100).rounded())
                let valveNote = item.hasHardBurstValve ? "" : "，无5h硬阀"
                let p = String(
                    format: "%@ 5h可调 %.2f %@（占当前总并发 %d%%%@）· %@",
                    agent.displayName,
                    item.instantBurstCU,
                    u,
                    pct,
                    valveNote,
                    item.reservoirDetailText
                )
                let s = "当前状态：\(item.regime.badgeText) · \(item.bottleneckLabel)"
                return ("gauge.with.dots.needle.67percent", AgentPalette.color(for: agent), p, s)
            }

        case .timelineDay(let dayId):
            if let pt = plan.sevenDayTimeline.first(where: { $0.id == dayId }) {
                let dayKind = pt.isWorkday ? "工作日" : "非工作日(低权重)"
                let diff = pt.totalSupplyCU - pt.demandTargetCU
                let diffStr = diff >= 0
                    ? String(format: "富余 +%.1f%@", diff, u)
                    : String(format: "缺口 %.1f%@", diff, u)
                let p = String(
                    format: "%@ %@（%@）· 预计可供 %.1f%@ vs 需求基准 %.1f%@（%@）",
                    pt.dateLabel,
                    pt.shortDayLabel,
                    dayKind,
                    pt.totalSupplyCU,
                    u,
                    pt.demandTargetCU,
                    u,
                    diffStr
                )
                let breakdown = String(
                    format: "分项 G:%.1f + GPT:%.1f + K:%.1f %@",
                    pt.geminiCU,
                    pt.chatGPTCU,
                    pt.kimiCU,
                    u
                )
                let evtStr = pt.events.map(\.label).joined(separator: " ｜ ")
                let s = evtStr.isEmpty ? breakdown : "\(breakdown) · ↻ \(evtStr)"
                return (
                    pt.isDeficitDay ? "exclamationmark.triangle.fill" : "calendar.badge.clock",
                    pt.isDeficitDay ? .orange : .accentColor,
                    p,
                    s
                )
            }

        case nil:
            break
        }

        // Default concise overview when nothing is hovered/pinned
        let nextEvent = plan.sevenDayTimeline.flatMap(\.events).first?.label
        let subLine: String = {
            if let firstAlert = plan.insights.first?.text {
                return firstAlert
            }
            if let emp = plan.empiricalWorkdayDemandCU {
                return String(
                    format: "近14d实测需求 %.1f%@/工日 vs 7d可持续供给 %.1f%@/工日 · %@",
                    emp,
                    u,
                    plan.sustainableDailySupplyCU,
                    u,
                    nextEvent ?? plan.workSlotText
                )
            }
            if let nextEvent {
                return "下一回血/续期节点：\(nextEvent) · \(plan.workSlotText)"
            }
            return String(format: "工日可持续预算 %.2f%@/日 · %@（悬停或点击上方柱图查看每日明细）", plan.dailyWorkdayBudgetCU, u, plan.workSlotText)
        }()
        return (
            plan.hasHighRiskAlert ? "arrow.triangle.branch" : "sparkles",
            plan.hasHighRiskAlert ? .orange : .accentColor,
            plan.headlineRecommendation,
            subLine
        )
    }
}

private enum TokenClientPalette {
    static func color(for client: TokenClientKind) -> Color {
        switch client {
        case .antigravity:
            return Color(red: 0.22, green: 0.53, blue: 0.96) // Sky-Cobalt
        case .codex:
            return Color(red: 0.55, green: 0.36, blue: 0.95) // Indigo-Violet
        case .dsh:
            return Color(red: 0.05, green: 0.60, blue: 0.58) // Cyan-Teal
        case .kimiCode:
            return Color(red: 0.07, green: 0.73, blue: 0.51) // Mint-Emerald
        case .trae:
            return Color(red: 0.92, green: 0.44, blue: 0.14) // Coral-Orange
        case .traeCN:
            return Color(red: 0.78, green: 0.35, blue: 0.58) // Rose-Slate
        case .doubaoWork:
            return Color(red: 0.32, green: 0.47, blue: 0.78) // Royal-Slate
        }
    }
}

// MARK: - Compact 7-Agent Rolling Token Matrix & Scrollable Full-History Trend

private struct TokenMatrixFocus: Equatable {
    let client: TokenClientKind? // nil = 合计 (all readable clients)
    let period: TokenPeriodKind
}

private struct TokenUsageSectionView: View {
    let report: TokenUsageReport
    let unitName: String
    var previewScrollToEarliest: Bool = false

    @State private var hoveredFocus: TokenMatrixFocus?
    @State private var pinnedFocus: TokenMatrixFocus?
    @State private var hoveredDayKey: String?
    @State private var pinnedDayKey: String?

    private var activeFocus: TokenMatrixFocus {
        hoveredFocus ?? pinnedFocus ?? TokenMatrixFocus(client: nil, period: .rolling30d)
    }

    private var activeDayKey: String? {
        hoveredDayKey ?? pinnedDayKey
    }

    private var isPinned: Bool {
        pinnedFocus != nil || pinnedDayKey != nil
    }

    private static let readableRowOrder: [TokenClientKind?] = [
        nil,
        .codex,
        .antigravity,
        .dsh,
        .kimiCode,
        .trae,
    ]
    private static let extraClients: [TokenClientKind] = [.traeCN, .doubaoWork]
    private static let dayPeriods: [TokenPeriodKind] = [.today, .yesterday]
    private static let rollingPeriods: [TokenPeriodKind] = [.rolling7d, .rolling30d]
    private static let cumulativePeriods: [TokenPeriodKind] = [.allTime]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Token 消耗统计（多端滚动与历史账本）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if isPinned {
                    Button("已锁定 · 清除") {
                        pinnedFocus = nil
                        pinnedDayKey = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                } else {
                    Text("悬停切换维度 · 双指左右滑动回溯")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }

            if report.periods.isEmpty {
                Text("正在汇总本机 7 端 Token 历史账本...")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 2) {
                    headerRow

                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 1)

                    ForEach(Array(Self.readableRowOrder.enumerated()), id: \.offset) { _, clientOpt in
                        matrixRow(client: clientOpt)
                    }

                    // Render Trae CN / DoubaoWork individually if plaintext ledger ever becomes available, else compact 1-line paired row
                    let readableExtras = Self.extraClients.filter { report.availability(for: $0).isReadable }
                    let unavailableExtras = Self.extraClients.filter { !report.availability(for: $0).isReadable }
                    ForEach(readableExtras) { c in
                        matrixRow(client: c)
                    }
                    if !unavailableExtras.isEmpty {
                        compactEncryptedClientsRow(unavailableExtras)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.03)))

                // Always mounted with constant geometry -> zero NSPopover window resize & zero hover flicker
                if !report.dailyTrend.isEmpty {
                    TokenHistoricalTrendDrawer(
                        report: report,
                        unitName: unitName,
                        focus: activeFocus,
                        activeDayKey: activeDayKey,
                        startAtEarliest: previewScrollToEarliest,
                        onHoverDay: { key in hoveredDayKey = key },
                        onTapDay: { key in
                            if pinnedDayKey == key {
                                pinnedDayKey = nil
                            } else {
                                pinnedDayKey = key
                                if pinnedFocus == nil {
                                    pinnedFocus = activeFocus
                                }
                            }
                        }
                    )
                }
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 4) {
            Text("Agent")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 78, alignment: .leading)

            periodHeaderGroup(Self.dayPeriods)
            verticalGroupHairline
            periodHeaderGroup(Self.rollingPeriods)
            verticalGroupHairline
            periodHeaderGroup(Self.cumulativePeriods)
        }
    }

    private func periodHeaderGroup(_ kinds: [TokenPeriodKind]) -> some View {
        HStack(spacing: 2) {
            ForEach(kinds) { kind in
                let isColHighlighted = (hoveredFocus?.period == kind || pinnedFocus?.period == kind)
                Text(kind.shortLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isColHighlighted ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.vertical, 1)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            hoveredFocus = TokenMatrixFocus(client: pinnedFocus?.client, period: kind)
                        } else if hoveredFocus?.period == kind && hoveredFocus?.client == pinnedFocus?.client {
                            hoveredFocus = nil
                        }
                    }
                    .onTapGesture {
                        let target = TokenMatrixFocus(client: pinnedFocus?.client, period: kind)
                        pinnedFocus = (pinnedFocus == target) ? nil : target
                    }
            }
        }
    }

    private func matrixRow(client: TokenClientKind?) -> some View {
        let isTotal = (client == nil)
        let avail = client.map { report.availability(for: $0) } ?? .available
        let isRowSelected = activeFocus.client == client && (hoveredFocus != nil || pinnedFocus != nil)

        return HStack(spacing: 4) {
            HStack(spacing: 4.5) {
                if let client {
                    Circle()
                        .fill(TokenClientPalette.color(for: client).opacity(avail.isReadable ? 1.0 : 0.45))
                        .frame(width: 5.5, height: 5.5)
                    Text(client.displayName)
                        .font(.system(size: 10.2, weight: .medium))
                        .foregroundStyle(isRowSelected ? Color.accentColor : (avail.isReadable ? Color.primary : Color.secondary))
                        .lineLimit(1)
                } else {
                    Text("∑ 合计")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isRowSelected ? Color.accentColor : Color.primary)
                }
            }
            .frame(width: 78, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    hoveredFocus = TokenMatrixFocus(client: client, period: activeFocus.period)
                } else if hoveredFocus?.client == client {
                    hoveredFocus = nil
                }
            }
            .onTapGesture {
                let target = TokenMatrixFocus(client: client, period: activeFocus.period)
                pinnedFocus = (pinnedFocus == target) ? nil : target
            }

            if avail.isReadable {
                periodCellGroup(Self.dayPeriods, client: client, isTotal: isTotal)
                verticalGroupHairline
                periodCellGroup(Self.rollingPeriods, client: client, isTotal: isTotal)
                verticalGroupHairline
                periodCellGroup(Self.cumulativePeriods, client: client, isTotal: isTotal)
            } else {
                HStack(spacing: 4) {
                    Spacer()
                    Text(avail.compactBadge)
                        .font(.system(size: 9.2))
                        .foregroundStyle(isRowSelected ? Color.accentColor : Color.secondary.opacity(0.55))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.vertical, 1)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside {
                        hoveredFocus = TokenMatrixFocus(client: client, period: activeFocus.period)
                    } else if hoveredFocus?.client == client {
                        hoveredFocus = nil
                    }
                }
                .onTapGesture {
                    let target = TokenMatrixFocus(client: client, period: activeFocus.period)
                    pinnedFocus = (pinnedFocus == target) ? nil : target
                }
            }
        }
        .padding(.vertical, 1.0)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(isTotal ? Color.primary.opacity(0.035) : (isRowSelected ? Color.accentColor.opacity(0.07) : Color.clear))
        )
    }

    private func periodCellGroup(_ kinds: [TokenPeriodKind], client: TokenClientKind?, isTotal: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(kinds) { kind in
                let bucket = report.summary(for: kind)?.bucket(for: client) ?? .zero
                let cellFocus = TokenMatrixFocus(client: client, period: kind)
                let isCellSelected = (hoveredFocus == cellFocus || pinnedFocus == cellFocus)
                Text(TokenBucket.formatCompact(bucket.totalTokens))
                    .font(.system(size: 10, weight: isTotal ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(
                        isCellSelected
                            ? Color.accentColor
                            : (bucket.isEmpty ? Color.secondary.opacity(0.42) : (isTotal ? Color.primary : Color.secondary))
                    )
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.vertical, 1)
                    .padding(.horizontal, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isCellSelected ? Color.accentColor.opacity(0.13) : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            hoveredFocus = cellFocus
                        } else if hoveredFocus == cellFocus {
                            hoveredFocus = nil
                        }
                    }
                    .onTapGesture {
                        pinnedFocus = (pinnedFocus == cellFocus) ? nil : cellFocus
                    }
            }
        }
    }

    private func compactEncryptedClientsRow(_ clients: [TokenClientKind]) -> some View {
        HStack(spacing: 6) {
            ForEach(clients) { c in
                let isSelected = (activeFocus.client == c && (hoveredFocus != nil || pinnedFocus != nil))
                HStack(spacing: 3.5) {
                    Circle()
                        .fill(TokenClientPalette.color(for: c).opacity(0.5))
                        .frame(width: 5, height: 5)
                    Text(c.displayName)
                        .font(.system(size: 9.6, weight: .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside {
                        hoveredFocus = TokenMatrixFocus(client: c, period: activeFocus.period)
                    } else if hoveredFocus?.client == c {
                        hoveredFocus = nil
                    }
                }
                .onTapGesture {
                    let target = TokenMatrixFocus(client: c, period: activeFocus.period)
                    pinnedFocus = (pinnedFocus == target) ? nil : target
                }
            }

            Spacer()

            Text("本地库加密 / 无明文 Token 账本")
                .font(.system(size: 9.1))
                .foregroundStyle(Color.secondary.opacity(0.55))
                .lineLimit(1)
        }
        .padding(.top, 1.5)
    }

    private var verticalGroupHairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 13)
    }
}

/// Reference-type holder for AppKit scroll-wheel event monitor so attaching/detaching on hover triggers zero SwiftUI @State re-renders.
/// Strictly scoped to borderless `NSPopover` windows and auto-deactivates on `NSPopover.willCloseNotification` so standalone Preferences `ScrollView`s are never intercepted.
@MainActor
private final class ChartWheelMonitorController: ObservableObject {
    private var monitor: Any?
    private var closeObserver: NSObjectProtocol?
    var isActive = false
    var onDeltaDays: ((Double) -> Void)?

    init() {
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSPopover.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setActive(false)
            }
        }
    }

    func setActive(_ active: Bool) {
        isActive = active
        if active {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isActive else { return event }
                // Never intercept scroll wheel events belonging to titled windows (such as PreferencesWindow)
                guard let win = event.window, !win.styleMask.contains(.titled) else {
                    return event
                }
                let primaryDelta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
                    ? event.scrollingDeltaX
                    : event.scrollingDeltaY
                let scaled = event.hasPreciseScrollingDeltas ? (primaryDelta / 10.0) : (primaryDelta * 2.5)
                if abs(scaled) > 0.01 {
                    self.onDeltaDays?(Double(scaled))
                }
                return nil
            }
        } else if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}

private struct TokenHistoricalTrendDrawer: View {
    let report: TokenUsageReport
    let unitName: String
    let focus: TokenMatrixFocus
    let activeDayKey: String?
    var startAtEarliest: Bool = false
    let onHoverDay: (String?) -> Void
    let onTapDay: (String) -> Void

    private static let visibleWindowSize = 32
    private static let stackOrder: [TokenClientKind] = [
        .trae,
        .kimiCode,
        .dsh,
        .antigravity,
        .codex,
    ]

    /// Days offset backward from Today (`0` = latest 32 days ending Today; `maxOffset` = earliest 32 days).
    @State private var offsetFromToday: Double?
    @State private var dragStartOffset: Double?
    @StateObject private var wheelController = ChartWheelMonitorController()

    private var maxOffset: Int {
        max(0, report.dailyTrend.count - Self.visibleWindowSize)
    }

    private var effectiveOffset: Int {
        if let current = offsetFromToday {
            return min(max(Int(current.rounded()), 0), maxOffset)
        }
        return startAtEarliest ? maxOffset : 0
    }

    private var visibleRange: Range<Int> {
        let total = report.dailyTrend.count
        guard total > 0 else { return 0..<0 }
        let endExclusive = max(1, total - effectiveOffset)
        let start = max(0, endExclusive - Self.visibleWindowSize)
        return start..<endExclusive
    }

    private var visiblePoints: ArraySlice<DailyTokenPoint> {
        report.dailyTrend[visibleRange]
    }

    private var periodSummary: TokenPeriodSummary? {
        report.summary(for: focus.period)
    }

    private var maxDailyTokens: Double {
        let globalPeak = report.dailyTrend
            .map { Double($0.bucket(for: focus.client).totalTokens) }
            .max() ?? 1.0
        let windowPeak = visiblePoints
            .map { Double($0.bucket(for: focus.client).totalTokens) }
            .max() ?? 0.0
        return max(windowPeak, max(globalPeak * 0.08, 1.0))
    }

    private func dampedFraction(_ tokens: Int64, maxTokens: Double) -> Double {
        guard tokens > 0, maxTokens > 0 else { return 0.0 }
        let ratio = min(max(Double(tokens) / maxTokens, 0.0), 1.0)
        return pow(ratio, 0.55)
    }

    var body: some View {
        let scaleMax = maxDailyTokens
        let activeSummary = periodSummary
        let totalDays = report.dailyTrend.count
        let slice = Array(visiblePoints)
        let winFirst = slice.first.map { "\($0.yearMonthLabel)/\(String($0.dateLabel.suffix(2)))" } ?? "--"
        let winLast = slice.last?.dateLabel ?? "--"

        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                // Non-truncating Navigation Header
                HStack(spacing: 5) {
                    Text("视窗 \(winFirst)→\(winLast)（全史\(totalDays)天）")
                        .font(.system(size: 9.2, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    HStack(spacing: 4) {
                        navButton("⏮ 首日", disabled: effectiveOffset >= maxOffset) {
                            offsetFromToday = Double(maxOffset)
                        }
                        navButton("◀ -14d", disabled: effectiveOffset >= maxOffset) {
                            offsetFromToday = Double(min(maxOffset, effectiveOffset + 14))
                        }
                        navButton("+14d ▶", disabled: effectiveOffset <= 0) {
                            offsetFromToday = Double(max(0, effectiveOffset - 14))
                        }
                        navButton("今日 ⏭", disabled: effectiveOffset <= 0) {
                            offsetFromToday = 0
                        }
                    }
                }

                // Pure-SwiftUI 32-Bar Sliding Viewport: decoupled bar row + axis row so all 32 bars share 100% equal width
                VStack(spacing: 2) {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(slice) { pt in
                            dayBarColumn(
                                point: pt,
                                scaleMax: scaleMax,
                                activeSummary: activeSummary
                            )
                        }
                    }
                    .frame(maxWidth: .infinity)

                    axisTickRow(slice: slice)
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    wheelController.onDeltaDays = { deltaDays in
                        let base = offsetFromToday ?? Double(effectiveOffset)
                        offsetFromToday = min(max(base + deltaDays, 0.0), Double(maxOffset))
                    }
                    wheelController.setActive(inside)
                }
                .onDisappear {
                    wheelController.setActive(false)
                }
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            if dragStartOffset == nil {
                                dragStartOffset = Double(effectiveOffset)
                            }
                            let deltaDays = Double(value.translation.width / 10.5)
                            let base = dragStartOffset ?? Double(effectiveOffset)
                            offsetFromToday = min(max(base + deltaDays, 0.0), Double(maxOffset))
                        }
                        .onEnded { _ in
                            dragStartOffset = nil
                        }
                )

                // Interactive Full-History Scrubber Bar (shows current 32-day viewport position across all 220+ days)
                if maxOffset > 0 {
                    fullHistoryScrubber(totalDays: totalDays)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 5)
            .padding(.bottom, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.025)))

            // Strict constant-height 2-line Detail Readout Strip (prevents any vertical layout shift on hover)
            let info = detailReadout
            VStack(alignment: .leading, spacing: 1.5) {
                Text(info.primary)
                    .font(.system(size: 10.0, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(info.secondary)
                    .font(.system(size: 9.4))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .frame(maxWidth: .infinity, minHeight: 33, maxHeight: 33, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(info.tint.opacity(0.08)))
        }
    }

    private func fullHistoryScrubber(totalDays: Int) -> some View {
        let earliestLabel = report.dailyTrend.first.map { $0.yearMonthLabel } ?? ""
        let latestLabel = report.dailyTrend.last.map { $0.dateLabel } ?? ""
        return HStack(spacing: 5) {
            Text(earliestLabel)
                .font(.system(size: 8.2, design: .monospaced))
                .foregroundStyle(.tertiary)

            GeometryReader { geo in
                let trackW = max(geo.size.width, 1)
                let thumbRatio = min(max(CGFloat(Self.visibleWindowSize) / CGFloat(max(totalDays, 1)), 0.10), 1.0)
                let thumbW = max(18, trackW * thumbRatio)
                let movableW = max(trackW - thumbW, 0)
                // progress = 0 at earliest (left), 1 at Today (right)
                let progress = maxOffset > 0 ? CGFloat(maxOffset - effectiveOffset) / CGFloat(maxOffset) : 1.0
                let thumbX = movableW * progress

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 5)

                    Capsule()
                        .fill(Color.accentColor.opacity(0.55))
                        .frame(width: thumbW, height: 5)
                        .offset(x: thumbX)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let clampedX = min(max(val.location.x - thumbW / 2, 0), max(movableW, 1))
                            let frac = movableW > 0 ? (clampedX / movableW) : 1.0
                            offsetFromToday = Double(maxOffset) * Double(1.0 - frac)
                        }
                )
            }
            .frame(height: 6)

            Text(latestLabel)
                .font(.system(size: 8.2, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 1)
    }

    private func navButton(_ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
            .disabled(disabled)
            .font(.system(size: 8.6, weight: .medium, design: .monospaced))
            .foregroundStyle(disabled ? Color.secondary.opacity(0.35) : Color.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 3.5).fill(Color.primary.opacity(disabled ? 0.025 : 0.06)))
    }

    private func axisTickRow(slice: [DailyTokenPoint]) -> some View {
        let n = slice.count
        let indices: [Int] = {
            guard n > 1 else { return n == 1 ? [0] : [] }
            let raw = [0, n / 4, n / 2, (3 * n) / 4, n - 1]
            var uniq: [Int] = []
            for idx in raw where !uniq.contains(idx) {
                uniq.append(idx)
            }
            return uniq
        }()
        let globalLastID = report.dailyTrend.last?.id
        return HStack(spacing: 0) {
            ForEach(Array(indices.enumerated()), id: \.element) { pos, idx in
                let pt = slice[idx]
                let label = (pt.id == globalLastID) ? "今日 \(pt.dateLabel)" : pt.dateLabel
                Text(label)
                    .font(.system(size: 8.3, design: .monospaced))
                    .foregroundStyle(Color.secondary.opacity(0.72))
                    .lineLimit(1)
                if pos < indices.count - 1 {
                    Spacer(minLength: 4)
                }
            }
        }
        .frame(height: 11)
    }

    private func dayBarColumn(
        point pt: DailyTokenPoint,
        scaleMax: Double,
        activeSummary: TokenPeriodSummary?
    ) -> some View {
        let inPeriod: Bool = {
            guard let s = activeSummary else { return true }
            return pt.id >= s.startDateKey && pt.id <= s.endDateKey
        }()
        let isDayHovered = (activeDayKey == pt.id)
        let barOpacity: Double = isDayHovered ? 1.0 : (inPeriod ? 0.90 : 0.30)
        let dayBucket = pt.bucket(for: focus.client)
        let totalFrac = dampedFraction(dayBucket.totalTokens, maxTokens: scaleMax)
        let maxBarHeight: CGFloat = 34.0
        let totalBarH = dayBucket.totalTokens > 0 ? max(2.5, maxBarHeight * CGFloat(totalFrac)) : 0

        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        isDayHovered
                            ? Color.accentColor.opacity(0.18)
                            : (pt.isFirstOfMonth
                                ? Color.accentColor.opacity(0.09)
                                : (inPeriod ? Color.primary.opacity(0.045) : Color.primary.opacity(0.02)))
                    )
                    .frame(width: w, height: maxBarHeight)

                if totalBarH > 0 {
                    if let singleClient = focus.client {
                        RoundedRectangle(cornerRadius: 1.8)
                            .fill(TokenClientPalette.color(for: singleClient).opacity(barOpacity))
                            .frame(width: w * 0.80, height: totalBarH)
                    } else {
                        let dayTot = max(Double(pt.total.totalTokens), 1.0)
                        VStack(spacing: 0) {
                            ForEach(Self.stackOrder) { client in
                                let cTok = pt.bucket(for: client).totalTokens
                                if cTok > 0 {
                                    let segH = totalBarH * CGFloat(Double(cTok) / dayTot)
                                    Rectangle()
                                        .fill(TokenClientPalette.color(for: client).opacity(barOpacity))
                                        .frame(height: max(1.2, segH))
                                }
                            }
                        }
                        .frame(width: w * 0.80, height: totalBarH)
                        .clipShape(RoundedRectangle(cornerRadius: 1.8))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: maxBarHeight)
        .contentShape(Rectangle())
        .onHover { inside in
            onHoverDay(inside ? pt.id : nil)
        }
        .onTapGesture {
            onTapDay(pt.id)
        }
    }

    private var detailReadout: (tint: Color, primary: String, secondary: String) {
        if let client = focus.client {
            let avail = report.availability(for: client)
            if !avail.isReadable {
                return (
                    TokenClientPalette.color(for: client),
                    "\(client.displayName) · 暂无法读取明文 Token 历史账本",
                    avail.detailReason
                )
            }
        }

        let scopeName = focus.client?.displayName ?? "多端合计"
        let tint = focus.client.map { TokenClientPalette.color(for: $0) } ?? Color.accentColor

        if let dayKey = activeDayKey,
           let pt = report.dailyTrend.first(where: { $0.id == dayKey })
        {
            let b = pt.bucket(for: focus.client)
            let p = String(
                format: "%@ %@ · %@ %@ Token（≈%.1f%@）",
                pt.id,
                pt.weekdayLabel,
                scopeName,
                TokenBucket.formatCompact(b.totalTokens),
                b.equivalentCU,
                unitName
            )
            let s: String = {
                if focus.client == nil {
                    let parts = [TokenClientKind.codex, .antigravity, .dsh, .kimiCode, .trae].compactMap { c -> String? in
                        let v = pt.bucket(for: c).totalTokens
                        guard v > 0 else { return nil }
                        return "\(c.shortTag):\(TokenBucket.formatCompact(v))"
                    }
                    let split = parts.isEmpty ? "当日无消耗" : parts.joined(separator: " · ")
                    return "\(split) ｜ 入:\(TokenBucket.formatCompact(b.uncachedInputTokens)) 缓:\(TokenBucket.formatCompact(b.cachedInputTokens)) 出:\(TokenBucket.formatCompact(b.outputTokens))"
                }
                return "构成：非缓存输入 \(TokenBucket.formatCompact(b.uncachedInputTokens)) · 缓存读取 \(TokenBucket.formatCompact(b.cachedInputTokens)) · 输出 \(TokenBucket.formatCompact(b.outputTokens))"
            }()
            return (tint, p, s)
        }

        if let sum = periodSummary {
            let b = sum.bucket(for: focus.client)
            let avgPerDay = b.totalTokens / Int64(max(1, sum.dayCount))
            let avgText = sum.dayCount > 1 ? " · 日均\(TokenBucket.formatCompact(avgPerDay))" : ""
            let p = String(
                format: "%@ · %@ %@：%@ Token（≈%.1f%@%@）",
                scopeName,
                sum.period.fullLabel,
                sum.rangeLabel,
                TokenBucket.formatCompact(b.totalTokens),
                b.equivalentCU,
                unitName,
                avgText
            )
            let s = "构成：非缓存输入 \(TokenBucket.formatCompact(b.uncachedInputTokens)) · 缓存读取 \(TokenBucket.formatCompact(b.cachedInputTokens)) · 输出 \(TokenBucket.formatCompact(b.outputTokens))"
            return (tint, p, s)
        }

        return (tint, "\(scopeName) 历史每日趋势", "双指左右滑动、拖拽进度条或点 ◀▶ 回溯历史，悬停/点击单日柱查看明细")
    }
}

// MARK: - Section 3 (<= 1/3): Compact Egress & Eligibility Matrix

private struct CompactEgressSectionView: View {
    let state: AgentPlaneState
    let expectedCountries: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("出口与地区可用性")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("预期 \(expectedCountries.sorted().joined(separator: "/"))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            VStack(spacing: 4) {
                egressRow(
                    label: "Public",
                    country: state.publicInfo?.shortCountryDisplay ?? "--",
                    detail: [state.publicInfo?.city, state.publicInfo?.ip].compactMap { $0 }.joined(separator: " · "),
                    badge: state.publicProvider?.replacingOccurrences(of: "-json", with: "") ?? "--",
                    badgeColor: state.publicError == nil ? .secondary : .red,
                    error: state.publicError
                )

                let chatCountry = state.chatGPTTrace?.country
                let chatExpected = EgressAlertPolicy.isCountryExpected(chatCountry, expectedCountries: expectedCountries)
                let chatEdgeInfo = [
                    state.chatGPTTrace?.colo ?? state.chatGPTAPIColo,
                    state.chatGPTTrace?.ip,
                ].compactMap { $0 }.joined(separator: " · ")

                egressRow(
                    label: "ChatGPT",
                    country: state.chatGPTTrace?.shortCountryDisplay ?? "--",
                    detail: chatEdgeInfo.isEmpty ? "--" : chatEdgeInfo,
                    badge: chatCountry == nil ? "--" : (chatExpected ? "合规" : "偏离"),
                    badgeColor: chatCountry == nil ? .secondary : (chatExpected ? .green : .orange),
                    error: state.chatGPTTraceError
                )

                let gemCountry = state.geminiEdge?.country
                let gemExpected = gemCountry.map { EgressAlertPolicy.isCountryExpected($0, expectedCountries: expectedCountries) } ?? true
                let gemBlocked = state.geminiEdge?.eligibility.isBlocked ?? false
                let gemDetail = [
                    state.geminiEdge?.edgeServer,
                    state.geminiEdge?.ip,
                ].compactMap { $0 }.joined(separator: " · ")

                egressRow(
                    label: "Gemini",
                    country: state.geminiEdge?.shortCountryDisplay ?? "--",
                    detail: gemDetail.isEmpty ? "--" : gemDetail,
                    badge: gemBlocked
                        ? "CLI受限"
                        : (!gemExpected ? "偏离" : (state.geminiEdge?.eligibility.badgeText ?? "--")),
                    badgeColor: gemBlocked ? .orange : (!gemExpected ? .orange : .green),
                    error: state.geminiEdgeError
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.03)))
        }
    }

    private func egressRow(
        label: String,
        country: String,
        detail: String,
        badge: String,
        badgeColor: Color,
        error: String?
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)

            Text(country)
                .font(.system(size: 11.5, weight: .medium))
                .frame(width: 52, alignment: .leading)

            Text((error != nil && detail.isEmpty) ? (error ?? "--") : (detail.isEmpty ? "--" : detail))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle((error != nil && detail.isEmpty) ? Color.red : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(badge)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(badgeColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

// MARK: - Compact Footer Controls & Two-Row Legend

private struct FooterBarView: View {
    @ObservedObject var model: PlaneViewModel

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text("顶栏外环（↖Kimi · ↗Gemini · ↓ChatGPT）：槽宽 = 算力规模，亮弧 = 剩余算力")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("顶栏中心：● 出口合规可用  ·  ◆ 分流不一致 / CLI受限  ·  ▲ 出口偏离或异常")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text(model.isRefreshing ? "同步中..." : "更新 \(Self.timeFormatter.string(from: model.state.timestamp))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)

                Spacer()

                Button("刷新") { model.onRefresh?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .disabled(model.isRefreshing)

                Button("设置") { model.onOpenSettings?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))

                Button("Trace") { model.onOpenTrace?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))

                Button("日志") { model.onOpenLogs?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))

                Button(model.launchAtLogin ? "自启 ✓" : "自启") { model.onToggleLaunchAtLogin?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))

                Button("退出") { model.onQuit?() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
