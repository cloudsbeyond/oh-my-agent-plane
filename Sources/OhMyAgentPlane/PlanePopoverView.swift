import AgentPlaneCore
import AppKit
import SwiftUI

@MainActor
final class PlaneViewModel: ObservableObject {
    @Published var state = AgentPlaneState()
    @Published var isRefreshing = false
    @Published var launchAtLogin = false
    let expectedCountries: Set<String>

    var onRefresh: (() -> Void)?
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
        VStack(alignment: .leading, spacing: 10) {
            // 1/3: Multi-Agent Supply Gates, Normalized Compute & Monthly Billing Cycles
            AgentQuotasSectionView(plan: model.state.dispatchPlan)

            Divider()

            // 1/3: Visual Supply-Demand & 7-Day Compute Orchestration Deck
            ForecastPlanningSectionView(plan: model.state.dispatchPlan)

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
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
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
                Text("多 Agent 算力供给与账期")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if plan.portfolioMonthlyTotalCU > 0.1 {
                    Text(String(
                        format: "月总余 %.1f / %.1f %@",
                        plan.portfolioMonthlyDeliverableCU,
                        plan.portfolioMonthlyTotalCU,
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
                Text("正在同步本机 Kimi / ChatGPT / Gemini 供给与账期...")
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
        let month = forecast.monthlySupply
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

                Text(String(format: "%.1fCU/周", month.computeSpec.weeklyPoolCU))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)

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
            } else {
                HStack(spacing: 8) {
                    ForEach(forecast.windowForecasts) { wf in
                        QuotaWindowGaugeView(windowForecast: wf)
                    }
                }
            }

            MonthlyCycleBarView(monthly: month, regime: forecast.regime)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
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
                if let resetAt = win.resetAt {
                    Text("↻\(ForecastEngine.formatResetShort(resetAt))")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 2)
                Text(String(format: "%.1fCU·%d%%", windowForecast.remainingCU, win.remainingPercentInt))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(barColor)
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

private struct MonthlyCycleBarView: View {
    let monthly: MonthlySupplySummary
    let regime: SupplyDemandRegime

    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 4) {
                Text("月账期 \(monthly.billingCycle.periodLabel())")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)

                Text("· 剩\(ForecastEngine.formatEffHours(monthly.remainingWorkHoursInCycle))工时")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)

                Spacer()

                if monthly.consumedPercentInt > 0 {
                    Text("已用\(monthly.consumedPercentInt)% ·")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Text(String(
                    format: "月余 %.1f/%.1fCU (%d%%)",
                    monthly.monthlyDeliverableCU,
                    monthly.monthlyTotalCU,
                    monthly.deliverablePercentInt
                ))
                .font(.system(size: 9.8, weight: .semibold, design: .monospaced))
                .foregroundStyle(supplyColor)
            }

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let delivW = width * CGFloat(monthly.deliverableRemainingFraction)
                let consW = width * CGFloat(monthly.consumedFraction)
                let expectedX = min(max(width * CGFloat(monthly.expectedRemainingWorkFraction), 1), width - 1)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.07))
                        .frame(height: 4)

                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(supplyColor.opacity(0.85))
                            .frame(width: max(delivW, monthly.deliverableRemainingFraction > 0.005 ? 2 : 0), height: 4)
                        Rectangle()
                            .fill(Color.primary.opacity(0.18))
                            .frame(width: max(0, min(consW, width - delivW)), height: 4)
                    }
                    .clipShape(Capsule())

                    Rectangle()
                        .fill(Color.primary.opacity(0.42))
                        .frame(width: 1.5, height: 6)
                        .offset(x: expectedX - 0.75)
                }
            }
            .frame(height: 6)
        }
        .padding(.top, 1)
    }

    private var supplyColor: Color {
        if monthly.deliverableRemainingFraction <= 0.05 { return .red }
        if regime == .deficit { return .orange }
        if regime == .perishableSurplus { return .teal }
        return .blue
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
            Text(String(format: "即刻并发 %.1f%@", totalBurstCU, unitName))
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
                    .frame(height: 50)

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
                let p = String(
                    format: "%@ 即刻并发 %.2f %@（占当前总并发 %d%%）· 月剩余可兑现 %.1f %@",
                    agent.displayName,
                    item.instantBurstCU,
                    u,
                    pct,
                    item.monthlyDeliverableCU,
                    u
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
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                    .disabled(model.isRefreshing)

                Button("Trace") { model.onOpenTrace?() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))

                Button("日志") { model.onOpenLogs?() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))

                Button(model.launchAtLogin ? "自启 ✓" : "自启") { model.onToggleLaunchAtLogin?() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))

                Button("退出") { model.onQuit?() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
