import Foundation

public struct WorkTimeSegment: Equatable, Sendable {
    public let startMinuteOfDay: Int
    public let endMinuteOfDay: Int

    public init?(startMinuteOfDay: Int, endMinuteOfDay: Int) {
        guard startMinuteOfDay >= 0, endMinuteOfDay <= 1440, startMinuteOfDay < endMinuteOfDay else {
            return nil
        }
        self.startMinuteOfDay = startMinuteOfDay
        self.endMinuteOfDay = endMinuteOfDay
    }

    public static func parseList(_ raw: String) -> [WorkTimeSegment] {
        var segments: [WorkTimeSegment] = []
        for token in raw.split(separator: ",") {
            let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-", maxSplits: 1)
            guard parts.count == 2,
                  let start = parseHHMM(String(parts[0])),
                  let end = parseHHMM(String(parts[1])),
                  let seg = WorkTimeSegment(startMinuteOfDay: start, endMinuteOfDay: end)
            else { continue }
            segments.append(seg)
        }
        return segments.sorted { $0.startMinuteOfDay < $1.startMinuteOfDay }
    }

    private static func parseHHMM(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "24:00" { return 1440 }
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]),
              let m = Int(parts[1]),
              h >= 0, h <= 23, m >= 0, m <= 59
        else { return nil }
        return h * 60 + m
    }
}

public struct WorkScheduleConfig: Equatable, Sendable {
    public let workdays: Set<Int>
    public let workSegments: [WorkTimeSegment]
    public let offHoursWeight: Double
    public let nonWorkdayWeight: Double
    public let timeZone: TimeZone

    public init(
        workdays: Set<Int> = [1, 2, 3, 4, 5],
        workSegments: [WorkTimeSegment] = WorkTimeSegment.parseList("09:30-12:30,14:00-19:00,20:30-23:00"),
        offHoursWeight: Double = 0.15,
        nonWorkdayWeight: Double = 0.25,
        timeZone: TimeZone = .current
    ) {
        self.workdays = workdays.isEmpty ? [1, 2, 3, 4, 5] : workdays
        self.workSegments = workSegments.isEmpty
            ? WorkTimeSegment.parseList("09:30-12:30,14:00-19:00,20:30-23:00")
            : workSegments
        self.offHoursWeight = min(max(offHoursWeight, 0.01), 1.0)
        self.nonWorkdayWeight = min(max(nonWorkdayWeight, 0.01), 1.0)
        self.timeZone = timeZone
    }

    public static func fromConfigValues(_ values: [String: String], timeZone: TimeZone = .current) -> WorkScheduleConfig {
        let rawDays = PlaneConfigParser.splitWords(values["WORKDAYS"] ?? "1 2 3 4 5")
            .compactMap { Int($0) }
            .filter { (1...7).contains($0) }
        let segments = WorkTimeSegment.parseList(values["WORK_HOURS"] ?? "09:30-12:30,14:00-19:00,20:30-23:00")
        let offWeight = PlaneConfigParser.doubleValue(values["OFF_HOURS_WEIGHT"], default: 0.15, min: 0.01, max: 1.0)
        let nonWorkWeight = PlaneConfigParser.doubleValue(values["NON_WORKDAY_WEIGHT"], default: 0.25, min: 0.01, max: 1.0)
        return WorkScheduleConfig(
            workdays: Set(rawDays),
            workSegments: segments,
            offHoursWeight: offWeight,
            nonWorkdayWeight: nonWorkWeight,
            timeZone: timeZone
        )
    }
}

public struct WorkScheduleCalendar: Sendable {
    public let config: WorkScheduleConfig
    private var calendar: Calendar

    public init(config: WorkScheduleConfig = WorkScheduleConfig()) {
        self.config = config
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = config.timeZone
        self.calendar = cal
    }

    public func isWorkday(_ date: Date) -> Bool {
        config.workdays.contains(isoWeekday(for: date))
    }

    public func isActiveWorkWindow(_ date: Date) -> Bool {
        guard isWorkday(date) else { return false }
        let minute = minuteOfDay(for: date)
        return config.workSegments.contains { minute >= Double($0.startMinuteOfDay) && minute < Double($0.endMinuteOfDay) }
    }

    public func currentSlotDescription(at date: Date) -> String {
        let minute = minuteOfDay(for: date)
        if isWorkday(date) {
            if let seg = config.workSegments.first(where: { minute >= Double($0.startMinuteOfDay) && minute < Double($0.endMinuteOfDay) }) {
                return "工作时段 \(formatMinute(seg.startMinuteOfDay))-\(formatMinute(seg.endMinuteOfDay))"
            }
            if let nextSeg = config.workSegments.first(where: { Double($0.startMinuteOfDay) > minute }) {
                return "间歇时段 · 下段 \(formatMinute(nextSeg.startMinuteOfDay))"
            }
            return "工作日晚间低权重时段"
        }
        return "非工作日 · 权重 \(Int((config.nonWorkdayWeight * 100).rounded()))%"
    }

    public func effectiveWorkHours(from start: Date, to end: Date) -> Double {
        guard end > start else { return 0.0 }
        var cursor = start
        var totalHours = 0.0

        while cursor < end {
            let startOfDay = calendar.startOfDay(for: cursor)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
                break
            }
            let sliceEnd = min(end, nextDay)
            let dayScale = isWorkday(startOfDay) ? 1.0 : config.nonWorkdayWeight

            let startMin = cursor.timeIntervalSince(startOfDay) / 60.0
            let endMin = sliceEnd.timeIntervalSince(startOfDay) / 60.0
            let totalSliceMin = max(0.0, endMin - startMin)

            var activeMin = 0.0
            for seg in config.workSegments {
                let overlapStart = max(startMin, Double(seg.startMinuteOfDay))
                let overlapEnd = min(endMin, Double(seg.endMinuteOfDay))
                if overlapEnd > overlapStart {
                    activeMin += (overlapEnd - overlapStart)
                }
            }
            let offMin = max(0.0, totalSliceMin - activeMin)
            totalHours += ((activeMin * 1.0) + (offMin * config.offHoursWeight)) / 60.0 * dayScale
            cursor = sliceEnd
        }

        return totalHours
    }

    public func dateByAdvancingEffectiveHours(from start: Date, effectiveHours targetEffectiveHours: Double, maxDate: Date) -> Date? {
        guard targetEffectiveHours > 0 else { return start }
        let maxAvailable = effectiveWorkHours(from: start, to: maxDate)
        guard maxAvailable >= targetEffectiveHours else {
            return nil
        }

        var low = start.timeIntervalSince1970
        var high = maxDate.timeIntervalSince1970
        for _ in 0..<24 {
            let mid = (low + high) / 2.0
            let accumulated = effectiveWorkHours(from: start, to: Date(timeIntervalSince1970: mid))
            if accumulated < targetEffectiveHours {
                low = mid
            } else {
                high = mid
            }
        }
        return Date(timeIntervalSince1970: (low + high) / 2.0)
    }

    private func isoWeekday(for date: Date) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 7 : (weekday - 1)
    }

    private func minuteOfDay(for date: Date) -> Double {
        let startOfDay = calendar.startOfDay(for: date)
        return date.timeIntervalSince(startOfDay) / 60.0
    }

    private func formatMinute(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

// MARK: - Forecast & Supply-Consumption Policy

public struct ForecastPolicyConfig: Equatable, Sendable {
    public let hourWindowWarnRemaining: Double
    public let weekWindowWarnRemaining: Double
    public let monthWindowWarnRemaining: Double
    public let paceOverburnRatio: Double
    public let surplusNearResetFraction: Double
    public let surplusMinRemaining: Double

    public init(
        hourWindowWarnRemaining: Double = 0.25,
        weekWindowWarnRemaining: Double = 0.15,
        monthWindowWarnRemaining: Double = 0.12,
        paceOverburnRatio: Double = 1.25,
        surplusNearResetFraction: Double = 0.35,
        surplusMinRemaining: Double = 0.45
    ) {
        self.hourWindowWarnRemaining = hourWindowWarnRemaining
        self.weekWindowWarnRemaining = weekWindowWarnRemaining
        self.monthWindowWarnRemaining = monthWindowWarnRemaining
        self.paceOverburnRatio = paceOverburnRatio
        self.surplusNearResetFraction = surplusNearResetFraction
        self.surplusMinRemaining = surplusMinRemaining
    }

    public static func fromConfigValues(_ values: [String: String]) -> ForecastPolicyConfig {
        ForecastPolicyConfig(
            hourWindowWarnRemaining: PlaneConfigParser.doubleValue(values["HOUR_WINDOW_WARN_REMAINING"], default: 0.25, min: 0.02, max: 0.8),
            weekWindowWarnRemaining: PlaneConfigParser.doubleValue(values["WEEK_WINDOW_WARN_REMAINING"], default: 0.15, min: 0.02, max: 0.8),
            monthWindowWarnRemaining: PlaneConfigParser.doubleValue(values["MONTH_WINDOW_WARN_REMAINING"], default: 0.12, min: 0.02, max: 0.8),
            paceOverburnRatio: PlaneConfigParser.doubleValue(values["PACE_OVERBURN_RATIO"], default: 1.25, min: 1.05, max: 3.0),
            surplusNearResetFraction: PlaneConfigParser.doubleValue(values["SURPLUS_NEAR_RESET_FRACTION"], default: 0.35, min: 0.05, max: 0.8),
            surplusMinRemaining: PlaneConfigParser.doubleValue(values["SURPLUS_MIN_REMAINING"], default: 0.45, min: 0.15, max: 0.95)
        )
    }

    public func warnFloor(for kind: QuotaWindowKind) -> Double {
        switch kind {
        case .hourly, .daily: return hourWindowWarnRemaining
        case .weekly: return weekWindowWarnRemaining
        case .monthly: return monthWindowWarnRemaining
        }
    }
}

public enum QuotaRiskLevel: Int, Comparable, Codable, Equatable, Sendable {
    case surplus = 0
    case healthy = 1
    case caution = 2
    case danger = 3
    case exhausted = 4

    public static func < (lhs: QuotaRiskLevel, rhs: QuotaRiskLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct WindowForecast: Equatable, Sendable, Identifiable {
    public var id: String { window.id }
    public let agent: AgentKind
    public let window: QuotaWindow
    public let roleLabel: String
    public let remainingCU: Double
    public let capacityCU: Double
    public let expectedRemainingFraction: Double
    public let remainingEffectiveWorkHours: Double
    public let totalEffectiveWorkHours: Double
    public let paceRatio: Double
    public let projectedExhaustionAt: Date?
    public let riskLevel: QuotaRiskLevel
    public let summaryNote: String

    public init(
        agent: AgentKind,
        window: QuotaWindow,
        roleLabel: String,
        remainingCU: Double,
        capacityCU: Double,
        expectedRemainingFraction: Double,
        remainingEffectiveWorkHours: Double,
        totalEffectiveWorkHours: Double,
        paceRatio: Double,
        projectedExhaustionAt: Date?,
        riskLevel: QuotaRiskLevel,
        summaryNote: String
    ) {
        self.agent = agent
        self.window = window
        self.roleLabel = roleLabel
        self.remainingCU = max(0, remainingCU)
        self.capacityCU = max(0.05, capacityCU)
        self.expectedRemainingFraction = expectedRemainingFraction
        self.remainingEffectiveWorkHours = remainingEffectiveWorkHours
        self.totalEffectiveWorkHours = totalEffectiveWorkHours
        self.paceRatio = paceRatio
        self.projectedExhaustionAt = projectedExhaustionAt
        self.riskLevel = riskLevel
        self.summaryNote = summaryNote
    }

    public var willHitWallBeforeReset: Bool {
        projectedExhaustionAt != nil
    }
}

public struct AgentForecast: Equatable, Sendable, Identifiable {
    public var id: String { snapshot.id }
    public let snapshot: AgentQuotaSnapshot
    public let windowForecasts: [WindowForecast]
    public let monthlySupply: MonthlySupplySummary
    public let regime: SupplyDemandRegime
    public let overallRisk: QuotaRiskLevel
    /// Immediate burst + reservoir dispatch score.
    public let dispatchHeadroomScore: Double
    /// Perishable quota burn-down priority score (higher = expiring sooner with surplus).
    public let perishableBurnPriority: Double

    public init(
        snapshot: AgentQuotaSnapshot,
        windowForecasts: [WindowForecast],
        monthlySupply: MonthlySupplySummary,
        regime: SupplyDemandRegime,
        overallRisk: QuotaRiskLevel,
        dispatchHeadroomScore: Double,
        perishableBurnPriority: Double = 0.0
    ) {
        self.snapshot = snapshot
        self.windowForecasts = windowForecasts
        self.monthlySupply = monthlySupply
        self.regime = regime
        self.overallRisk = overallRisk
        self.dispatchHeadroomScore = dispatchHeadroomScore
        self.perishableBurnPriority = perishableBurnPriority
    }
}

public struct PlanningInsight: Equatable, Sendable, Identifiable {
    public enum Kind: String, Equatable, Sendable {
        case wallAlert
        case dispatchAdvice
        case surplusHint
    }

    public let id: String
    public let kind: Kind
    public let text: String

    public init(id: String, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

public struct AgentComputeShare: Equatable, Sendable, Identifiable {
    public var id: String { agent.rawValue }
    public let agent: AgentKind
    public let instantBurstCU: Double
    public let monthlyDeliverableCU: Double
    public let shareOfInstantBurst: Double
    public let regime: SupplyDemandRegime
    public let bottleneckLabel: String

    public init(
        agent: AgentKind,
        instantBurstCU: Double,
        monthlyDeliverableCU: Double,
        shareOfInstantBurst: Double,
        regime: SupplyDemandRegime,
        bottleneckLabel: String
    ) {
        self.agent = agent
        self.instantBurstCU = max(0, instantBurstCU)
        self.monthlyDeliverableCU = max(0, monthlyDeliverableCU)
        self.shareOfInstantBurst = min(max(shareOfInstantBurst, 0), 1)
        self.regime = regime
        self.bottleneckLabel = bottleneckLabel
    }
}

public struct ComputeTimelineEvent: Equatable, Sendable, Identifiable {
    public let id: String
    public let agent: AgentKind
    public let timestamp: Date
    public let label: String

    public init(id: String, agent: AgentKind, timestamp: Date, label: String) {
        self.id = id
        self.agent = agent
        self.timestamp = timestamp
        self.label = label
    }
}

public struct DailyComputePoint: Equatable, Sendable, Identifiable {
    public let id: String
    public let date: Date
    public let shortDayLabel: String
    public let dateLabel: String
    public let isWorkday: Bool
    public let kimiCU: Double
    public let chatGPTCU: Double
    public let geminiCU: Double
    public let demandTargetCU: Double
    public let events: [ComputeTimelineEvent]

    public init(
        id: String,
        date: Date,
        shortDayLabel: String,
        dateLabel: String,
        isWorkday: Bool,
        kimiCU: Double,
        chatGPTCU: Double,
        geminiCU: Double,
        demandTargetCU: Double,
        events: [ComputeTimelineEvent]
    ) {
        self.id = id
        self.date = date
        self.shortDayLabel = shortDayLabel
        self.dateLabel = dateLabel
        self.isWorkday = isWorkday
        self.kimiCU = max(0, kimiCU)
        self.chatGPTCU = max(0, chatGPTCU)
        self.geminiCU = max(0, geminiCU)
        self.demandTargetCU = max(0, demandTargetCU)
        self.events = events
    }

    public var totalSupplyCU: Double {
        kimiCU + chatGPTCU + geminiCU
    }

    public var isDeficitDay: Bool {
        demandTargetCU > 0.05 && totalSupplyCU + 0.05 < demandTargetCU
    }

    public func cu(for agent: AgentKind) -> Double {
        switch agent {
        case .kimi: return kimiCU
        case .chatgpt: return chatGPTCU
        case .gemini: return geminiCU
        }
    }
}

public struct DispatchPlan: Equatable, Sendable {
    public let workSlotText: String
    public let unitName: String
    public let portfolioInstantBurstCU: Double
    public let portfolioMonthlyDeliverableCU: Double
    public let portfolioMonthlyTotalCU: Double
    public let dailyWorkdayBudgetCU: Double
    public let burstShares: [AgentComputeShare]
    public let sevenDayTimeline: [DailyComputePoint]
    public let recommendedPrimary: AgentKind?
    public let headlineRecommendation: String
    public let insights: [PlanningInsight]
    public let agentForecasts: [AgentForecast]

    public init(
        workSlotText: String,
        unitName: String = "CU",
        portfolioInstantBurstCU: Double = 0.0,
        portfolioMonthlyDeliverableCU: Double = 0.0,
        portfolioMonthlyTotalCU: Double = 0.0,
        dailyWorkdayBudgetCU: Double = 0.0,
        burstShares: [AgentComputeShare] = [],
        sevenDayTimeline: [DailyComputePoint] = [],
        recommendedPrimary: AgentKind?,
        headlineRecommendation: String,
        insights: [PlanningInsight],
        agentForecasts: [AgentForecast]
    ) {
        self.workSlotText = workSlotText
        self.unitName = unitName
        self.portfolioInstantBurstCU = max(0, portfolioInstantBurstCU)
        self.portfolioMonthlyDeliverableCU = max(0, portfolioMonthlyDeliverableCU)
        self.portfolioMonthlyTotalCU = max(0, portfolioMonthlyTotalCU)
        self.dailyWorkdayBudgetCU = max(0, dailyWorkdayBudgetCU)
        self.burstShares = burstShares
        self.sevenDayTimeline = sevenDayTimeline
        self.recommendedPrimary = recommendedPrimary
        self.headlineRecommendation = headlineRecommendation
        self.insights = insights
        self.agentForecasts = agentForecasts
    }

    public var hasHighRiskAlert: Bool {
        agentForecasts.contains { $0.overallRisk >= .danger }
    }
}

public enum ForecastEngine {
    public static func evaluate(
        snapshots: [AgentQuotaSnapshot],
        schedule: WorkScheduleConfig,
        policy: ForecastPolicyConfig,
        billingConfig: BillingCycleConfig = BillingCycleConfig(),
        computeProfile: ComputeCapacityProfile = .defaultCalibrated,
        now: Date = Date()
    ) -> DispatchPlan {
        let workCal = WorkScheduleCalendar(config: schedule)
        let forecasts = snapshots.map {
            evaluateAgent($0, calendar: workCal, policy: policy, billingConfig: billingConfig, computeProfile: computeProfile, now: now)
        }
        let uName = computeProfile.unitName

        var insights: [PlanningInsight] = []

        // 1. Supply Blackout / Valve Throttle / Deficit Alerts
        for af in forecasts {
            if af.regime == .routeRestricted {
                let monthNote = String(format: "月余%.1f%@", af.monthlySupply.monthlyDeliverableCU, uName)
                insights.append(PlanningInsight(
                    id: "\(af.snapshot.agent.rawValue)-blocked",
                    kind: .wallAlert,
                    text: "\(af.snapshot.agent.displayName) CLI 出口受限（\(monthNote)），需修复 googleapis 分流"
                ))
            }
            for wf in af.windowForecasts where wf.riskLevel >= .caution {
                insights.append(PlanningInsight(
                    id: "\(af.snapshot.agent.rawValue)-\(wf.window.id)-risk",
                    kind: .wallAlert,
                    text: wf.summaryNote
                ))
            }
            if af.regime == .deficit,
               !af.windowForecasts.contains(where: { $0.riskLevel >= .caution })
            {
                let endStr = formatResetShort(af.monthlySupply.billingCycle.end, now: now, timeZone: schedule.timeZone)
                insights.append(PlanningInsight(
                    id: "\(af.snapshot.agent.rawValue)-month-deficit",
                    kind: .wallAlert,
                    text: String(
                        format: "%@ 月账期（→%@）可兑现仅 %.1f%@（%d%%），低于剩余工时占比",
                        af.snapshot.agent.displayName,
                        endStr,
                        af.monthlySupply.monthlyDeliverableCU,
                        uName,
                        af.monthlySupply.deliverablePercentInt
                    )
                ))
            }
        }

        // 2. Perishable Weekly / Billing-Cycle Surplus Hints
        for af in forecasts where !af.windowForecasts.isEmpty {
            if af.regime == .perishableSurplus {
                if let surplusWin = af.windowForecasts.first(where: { $0.riskLevel == .surplus }) {
                    insights.append(PlanningInsight(
                        id: "\(af.snapshot.agent.rawValue)-\(surplusWin.window.id)-surplus",
                        kind: .surplusHint,
                        text: surplusWin.summaryNote
                    ))
                } else {
                    let endStr = formatResetShort(af.monthlySupply.billingCycle.end, now: now, timeZone: schedule.timeZone)
                    insights.append(PlanningInsight(
                        id: "\(af.snapshot.agent.rawValue)-billing-surplus",
                        kind: .surplusHint,
                        text: String(
                            format: "%@ 临近账期切换（%@）当周仍余 %.1f%@，优先消纳防过期作废",
                            af.snapshot.agent.displayName,
                            endStr,
                            af.monthlySupply.weeklyRemainingCU,
                            uName
                        )
                    ))
                }
            }
        }

        // 3. Portfolio Equivalent Compute Totals & Compute-Weighted Dispatch
        let portfolioBurstCU = forecasts
            .filter { $0.snapshot.status.isHealthyOrUsable && $0.regime != .blackout && $0.regime != .routeRestricted }
            .reduce(0.0) { $0 + $1.monthlySupply.instantBurstDeliverableCU }
        let portfolioMonthDelivCU = forecasts.reduce(0.0) { $0 + $1.monthlySupply.monthlyDeliverableCU }
        let portfolioMonthTotalCU = forecasts.reduce(0.0) { $0 + $1.monthlySupply.monthlyTotalCU }

        // Estimate one active workday's effective work-hours (~10.5h + offHours ~ 12.5 eff hours)
        let oneWorkdayEffHours: Double = {
            let activeMin = schedule.workSegments.reduce(0) { $0 + ($1.endMinuteOfDay - $1.startMinuteOfDay) }
            let offMin = max(0, 1440 - activeMin)
            return max((Double(activeMin) + Double(offMin) * schedule.offHoursWeight) / 60.0, 6.0)
        }()
        let dailyBudgetCU = forecasts.reduce(0.0) { acc, af in
            let remWorkdays = max(af.monthlySupply.remainingWorkHoursInCycle / oneWorkdayEffHours, 0.5)
            return acc + (af.monthlySupply.monthlyDeliverableCU / remWorkdays)
        }

        let usable = forecasts
            .filter { $0.snapshot.status.isHealthyOrUsable && !$0.snapshot.windows.isEmpty && $0.dispatchHeadroomScore > 0.02 }
            .sorted { lhs, rhs in
                let lhsComposite = lhs.dispatchHeadroomScore + lhs.perishableBurnPriority * 0.5
                let rhsComposite = rhs.dispatchHeadroomScore + rhs.perishableBurnPriority * 0.5
                return lhsComposite > rhsComposite
            }

        let blocked = forecasts.filter { $0.regime == .routeRestricted }.map(\.snapshot.agent.displayName)
        let blackouts = forecasts.filter { $0.regime == .blackout }.map { af -> String in
            let mCU = af.monthlySupply.monthlyDeliverableCU
            return mCU >= 1.0
                ? String(format: "%@ 周池断供(月余%.1f%@待重置回血)", af.snapshot.agent.displayName, mCU, uName)
                : "\(af.snapshot.agent.displayName) 已断供"
        }
        let throttled = forecasts.filter { $0.regime == .valveThrottled || $0.regime == .deficit }.map { af -> String in
            "\(af.snapshot.agent.displayName)(\(af.regime.badgeText))"
        }

        let recommended = usable.first?.snapshot.agent
        let headline: String = {
            guard let best = usable.first else {
                if snapshots.isEmpty {
                    return "正在同步三端订阅等效算力与月度账期..."
                }
                return "各订阅当前无可用即时算力，请检查登录态与出口路由"
            }

            let bestBurst = String(format: "%.1f%@", best.monthlySupply.instantBurstDeliverableCU, uName)
            let bestMonth = String(format: "%.1f%@", best.monthlySupply.monthlyDeliverableCU, uName)
            let bestDesc = "\(best.snapshot.agent.displayName)（即刻\(bestBurst) / 月余\(bestMonth)）"

            let notes = blackouts + throttled.filter { !$0.hasPrefix(best.snapshot.agent.displayName) } + blocked.map { "\($0) CLI受限" }

            if usable.count >= 2 {
                let second = usable[1]
                let secBurst = String(format: "%.1f%@", second.monthlySupply.instantBurstDeliverableCU, uName)
                let pairText = "主力 \(bestDesc)，辅配 \(second.snapshot.agent.displayName)（即刻\(secBurst)）"
                return notes.isEmpty ? pairText : "\(pairText)；\(notes.joined(separator: "，"))"
            }
            return notes.isEmpty ? "主力调度 \(bestDesc)" : "主力调度 \(bestDesc)；\(notes.joined(separator: "，"))"
        }()

        let burstShares: [AgentComputeShare] = forecasts.map { af in
            let availableBurst = (af.snapshot.status.isHealthyOrUsable && af.regime != .blackout && af.regime != .routeRestricted)
                ? af.monthlySupply.instantBurstDeliverableCU
                : 0.0
            let share = portfolioBurstCU > 0.01 ? (availableBurst / portfolioBurstCU) : 0.0
            let bottleneck: String = {
                if af.regime == .routeRestricted { return "CLI出口受限" }
                if af.regime == .blackout {
                    if let r = af.snapshot.tightestHardWindow?.resetAt {
                        return "断供至 \(formatResetShort(r, now: now, timeZone: schedule.timeZone))"
                    }
                    return "断供冷却"
                }
                if let tight = af.windowForecasts.min(by: { $0.remainingCU < $1.remainingCU }) {
                    return "受限于\(tight.roleLabel) \(tight.window.remainingPercentInt)%"
                }
                return af.regime.badgeText
            }()
            return AgentComputeShare(
                agent: af.snapshot.agent,
                instantBurstCU: availableBurst,
                monthlyDeliverableCU: af.monthlySupply.monthlyDeliverableCU,
                shareOfInstantBurst: share,
                regime: af.regime,
                bottleneckLabel: bottleneck
            )
        }

        let timeline = buildSevenDayTimeline(
            forecasts: forecasts,
            calendar: workCal,
            oneWorkdayEffHours: oneWorkdayEffHours,
            dailyWorkdayBudgetCU: dailyBudgetCU,
            unitName: uName,
            now: now
        )

        return DispatchPlan(
            workSlotText: workCal.currentSlotDescription(at: now),
            unitName: uName,
            portfolioInstantBurstCU: portfolioBurstCU,
            portfolioMonthlyDeliverableCU: portfolioMonthDelivCU,
            portfolioMonthlyTotalCU: portfolioMonthTotalCU,
            dailyWorkdayBudgetCU: dailyBudgetCU,
            burstShares: burstShares,
            sevenDayTimeline: timeline,
            recommendedPrimary: recommended,
            headlineRecommendation: headline,
            insights: Array(insights.prefix(4)),
            agentForecasts: forecasts
        )
    }

    private static func buildSevenDayTimeline(
        forecasts: [AgentForecast],
        calendar: WorkScheduleCalendar,
        oneWorkdayEffHours: Double,
        dailyWorkdayBudgetCU: Double,
        unitName: String,
        now: Date
    ) -> [DailyComputePoint] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.config.timeZone
        let todayStart = cal.startOfDay(for: now)

        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]
        let dateFmt = DateFormatter()
        dateFmt.timeZone = calendar.config.timeZone
        dateFmt.dateFormat = "MM/dd"
        let timeFmt = DateFormatter()
        timeFmt.timeZone = calendar.config.timeZone
        timeFmt.dateFormat = "HH:mm"

        // Standard 7-day effective work-hours denominator for post-reset weekly pool distribution
        let standardWeekEffHours = max(calendar.effectiveWorkHours(from: todayStart, to: todayStart.addingTimeInterval(7 * 86_400)), 10.0)

        var points: [DailyComputePoint] = []
        for offset in 0..<7 {
            guard let dayStart = cal.date(byAdding: .day, value: offset, to: todayStart),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)
            else { continue }

            let sliceStart = offset == 0 ? max(now, dayStart) : dayStart
            let sliceEffHours = calendar.effectiveWorkHours(from: sliceStart, to: dayEnd)
            let demandCU = (sliceEffHours / max(oneWorkdayEffHours, 1.0)) * dailyWorkdayBudgetCU

            var perAgentCU: [AgentKind: Double] = [.kimi: 0, .chatgpt: 0, .gemini: 0]
            var events: [ComputeTimelineEvent] = []

            for af in forecasts {
                let agent = af.snapshot.agent
                let spec = af.monthlySupply.computeSpec
                let weeklyWin = af.snapshot.windows.first { $0.kind == .weekly }
                let burst5hWin = af.snapshot.windows.first { $0.kind == .hourly }

                // Record 5h burst reset event on day 0 if currently throttled
                if offset == 0,
                   af.regime == .valveThrottled,
                   let bReset = burst5hWin?.resetAt,
                   bReset > sliceStart && bReset <= dayEnd,
                   let bCap = spec.burst5hCU
                {
                    events.append(ComputeTimelineEvent(
                        id: "\(agent.rawValue)-5h-\(offset)",
                        agent: agent,
                        timestamp: bReset,
                        label: String(format: "%@ %@ 5h阀重置(%.1f%@)", timeFmt.string(from: bReset), agent.displayName, bCap, unitName)
                    ))
                }

                // Record monthly billing renewal event if inside [dayStart, dayEnd)
                let billingEnd = af.monthlySupply.billingCycle.end
                if billingEnd > sliceStart && billingEnd <= dayEnd {
                    events.append(ComputeTimelineEvent(
                        id: "\(agent.rawValue)-bill-\(offset)",
                        agent: agent,
                        timestamp: billingEnd,
                        label: "\(agent.displayName) 月账期续期"
                    ))
                }

                guard af.snapshot.status.isHealthyOrUsable || af.regime == .blackout else {
                    continue
                }

                if let wWin = weeklyWin, let wReset = wWin.resetAt {
                    let remBeforeResetEff = max(calendar.effectiveWorkHours(from: now, to: max(now, wReset)), 0.5)

                    if dayEnd <= wReset {
                        // Entire day slice is BEFORE weekly reset
                        if af.regime != .blackout && af.monthlySupply.weeklyRemainingCU > 0.01 {
                            let allocated = af.monthlySupply.weeklyRemainingCU * (sliceEffHours / remBeforeResetEff)
                            perAgentCU[agent] = min(allocated, spec.weeklyPoolCU * 0.45)
                        }
                    } else if sliceStart >= wReset {
                        // Entire day slice is AFTER weekly reset -> fresh weekly pool active!
                        let allocated = spec.weeklyPoolCU * (sliceEffHours / standardWeekEffHours)
                        perAgentCU[agent] = allocated
                    } else {
                        // Weekly reset occurs DURING this day!
                        let preEff = calendar.effectiveWorkHours(from: sliceStart, to: wReset)
                        let postEff = calendar.effectiveWorkHours(from: wReset, to: dayEnd)
                        var totalForDay = 0.0
                        if af.regime != .blackout && af.monthlySupply.weeklyRemainingCU > 0.01 {
                            totalForDay += af.monthlySupply.weeklyRemainingCU * (preEff / remBeforeResetEff)
                        }
                        totalForDay += spec.weeklyPoolCU * (postEff / standardWeekEffHours)
                        perAgentCU[agent] = totalForDay

                        events.append(ComputeTimelineEvent(
                            id: "\(agent.rawValue)-wk-\(offset)",
                            agent: agent,
                            timestamp: wReset,
                            label: String(format: "%@ %@ 周池回血 +%.1f%@", timeFmt.string(from: wReset), agent.displayName, spec.weeklyPoolCU, unitName)
                        ))
                    }
                } else if af.regime != .blackout {
                    perAgentCU[agent] = spec.weeklyPoolCU * (sliceEffHours / standardWeekEffHours)
                }
            }

            let wkIdx = max(1, min(7, cal.component(.weekday, from: dayStart))) - 1
            let shortLabel = offset == 0 ? "今" : "周\(weekdaySymbols[wkIdx])"
            points.append(DailyComputePoint(
                id: "day-\(offset)",
                date: dayStart,
                shortDayLabel: shortLabel,
                dateLabel: dateFmt.string(from: dayStart),
                isWorkday: calendar.isWorkday(dayStart),
                kimiCU: perAgentCU[.kimi] ?? 0,
                chatGPTCU: perAgentCU[.chatgpt] ?? 0,
                geminiCU: perAgentCU[.gemini] ?? 0,
                demandTargetCU: demandCU,
                events: events.sorted { $0.timestamp < $1.timestamp }
            ))
        }

        return points
    }

    private static func evaluateAgent(
        _ snapshot: AgentQuotaSnapshot,
        calendar: WorkScheduleCalendar,
        policy: ForecastPolicyConfig,
        billingConfig: BillingCycleConfig,
        computeProfile: ComputeCapacityProfile,
        now: Date
    ) -> AgentForecast {
        let billing = snapshot.billingCycle ?? BillingCycleResolver.resolve(
            agent: snapshot.agent,
            configuredAnchorDay: billingConfig.configuredAnchor(for: snapshot.agent),
            inferredAnchorDay: snapshot.monthlyHistory.inferredAnchorDay,
            now: now,
            timeZone: calendar.config.timeZone
        )
        let computeSpec = computeProfile.spec(for: snapshot.agent, planLabel: snapshot.planLabel)

        let monthlySupply = MonthlySupplySynthesizer.synthesize(
            windows: snapshot.windows,
            billingCycle: billing,
            history: snapshot.monthlyHistory,
            computeSpec: computeSpec,
            calendar: calendar,
            now: now
        )

        let isLocationBlocked: Bool = {
            if case .locationBlocked = snapshot.status { return true }
            return false
        }()

        guard !snapshot.windows.isEmpty, (snapshot.status.isHealthyOrUsable || isLocationBlocked) else {
            let regime: SupplyDemandRegime = isLocationBlocked ? .routeRestricted : .blackout
            let blockedRisk: QuotaRiskLevel = isLocationBlocked ? .danger : .caution
            return AgentForecast(
                snapshot: snapshot,
                windowForecasts: [],
                monthlySupply: monthlySupply,
                regime: regime,
                overallRisk: blockedRisk,
                dispatchHeadroomScore: 0.0
            )
        }

        let topology = monthlySupply.topology
        let empiricalWeeklyBurn = computeEmpiricalBurnPerEffectiveHour(
            samples: snapshot.recentDropSamples,
            calendar: calendar,
            now: now
        )

        var wForecasts: [WindowForecast] = []
        for win in snapshot.windows where win.isHardLimit {
            let role = windowRoleLabel(window: win, topology: topology)
            let capCU = windowCapacityCU(window: win, spec: computeSpec, monthlyTotalCU: monthlySupply.monthlyTotalCU)
            let wf = evaluateWindow(
                agent: snapshot.agent,
                window: win,
                roleLabel: role,
                capacityCU: capCU,
                unitName: computeProfile.unitName,
                empiricalWeeklyBurn: win.kind == .weekly ? empiricalWeeklyBurn : nil,
                calendar: calendar,
                policy: policy,
                now: now
            )
            wForecasts.append(wf)
        }

        let computedRisk = wForecasts.map(\.riskLevel).max() ?? .healthy
        let overallRisk = isLocationBlocked ? max(computedRisk, .danger) : computedRisk

        let burstForecast = wForecasts.first { $0.window.kind == .hourly || $0.window.kind == .daily }
        let reservoirForecast = wForecasts.first { $0.window.kind == .weekly || $0.window.kind == .monthly }

        let nearBillingRenewal = (monthlySupply.remainingWorkHoursInCycle / monthlySupply.totalWorkHoursInCycle) <= 0.15
        let activeReservoirHigh = (reservoirForecast?.window.remainingFraction ?? 0) >= policy.surplusMinRemaining

        let regime: SupplyDemandRegime = {
            if isLocationBlocked {
                return .routeRestricted
            }
            if wForecasts.contains(where: { $0.riskLevel == .exhausted }) {
                return .blackout
            }
            let reservoirComfortable: Bool = {
                guard let rf = reservoirForecast else { return true }
                return rf.window.remainingFraction > policy.warnFloor(for: rf.window.kind) * 1.5
                    && rf.window.remainingFraction >= rf.expectedRemainingFraction * 0.85
            }()
            if let bf = burstForecast, bf.riskLevel >= .caution, reservoirComfortable {
                return .valveThrottled
            }
            if wForecasts.contains(where: { $0.riskLevel >= .caution })
                || monthlySupply.deliverableRemainingFraction < monthlySupply.expectedRemainingWorkFraction * 0.68
            {
                return .deficit
            }
            if wForecasts.contains(where: { $0.riskLevel == .surplus }) || (nearBillingRenewal && activeReservoirHigh) {
                return .perishableSurplus
            }
            return .balanced
        }()

        let perishablePriority: Double = {
            guard regime == .perishableSurplus else { return 0.0 }
            return monthlySupply.weeklyRemainingCU * 0.5
        }()

        // Compute-normalized headroom score: combines immediate burst CU capacity and sustainable monthly CU/work-hour rate
        let headroomScore: Double = {
            if isLocationBlocked || regime == .blackout {
                return 0.0
            }
            let burstCU = monthlySupply.instantBurstDeliverableCU
            let monthlyRateCUPerHour = monthlySupply.monthlyDeliverableCU / max(monthlySupply.remainingWorkHoursInCycle, 2.0)
            var score = burstCU * 0.85 + monthlyRateCUPerHour * 6.5
            if regime == .valveThrottled {
                score *= 0.62
            } else if regime == .deficit {
                score *= 0.50
            } else if regime == .perishableSurplus {
                score *= 1.25
            }
            return score
        }()

        return AgentForecast(
            snapshot: snapshot,
            windowForecasts: wForecasts,
            monthlySupply: monthlySupply,
            regime: regime,
            overallRisk: overallRisk,
            dispatchHeadroomScore: headroomScore,
            perishableBurnPriority: perishablePriority
        )
    }

    private static func windowCapacityCU(window: QuotaWindow, spec: AgentComputeSpec, monthlyTotalCU: Double) -> Double {
        switch window.kind {
        case .hourly:
            return spec.burst5hCU ?? max(0.5, spec.weeklyPoolCU * 0.25)
        case .daily:
            return max(0.8, spec.weeklyPoolCU * 0.35)
        case .weekly:
            return spec.weeklyPoolCU
        case .monthly:
            return spec.monthlyCapCU ?? monthlyTotalCU
        }
    }

    private static func windowRoleLabel(window: QuotaWindow, topology: SupplyTopology) -> String {
        switch window.kind {
        case .hourly:
            return topology == .burstOnly ? "\(window.label)限流" : "\(window.label)突发阀"
        case .daily:
            return "日限流阀"
        case .weekly:
            return "7d周池"
        case .monthly:
            return "月硬顶"
        }
    }

    private static func evaluateWindow(
        agent: AgentKind,
        window: QuotaWindow,
        roleLabel: String,
        capacityCU: Double,
        unitName: String,
        empiricalWeeklyBurn: Double?,
        calendar: WorkScheduleCalendar,
        policy: ForecastPolicyConfig,
        now: Date
    ) -> WindowForecast {
        let resetAt = window.resetAt ?? now.addingTimeInterval(window.durationSeconds * 0.5)
        let clampedReset = max(resetAt, now.addingTimeInterval(60))
        let cycleStart = clampedReset.addingTimeInterval(-window.durationSeconds)
        let remCU = window.remainingFraction * capacityCU

        let elapsedEff = cycleStart < now ? calendar.effectiveWorkHours(from: cycleStart, to: now) : 0.0
        let remainingEff = calendar.effectiveWorkHours(from: now, to: clampedReset)
        let totalEff = max(elapsedEff + remainingEff, 0.05)

        let expectedUsed = min(max(elapsedEff / totalEff, 0.0), 1.0)
        let expectedRemaining = 1.0 - expectedUsed
        let paceRatio = expectedUsed >= 0.04 ? (window.usedFraction / expectedUsed) : 1.0

        if window.remainingFraction <= 0.005 {
            let resetText = formatResetShort(clampedReset, now: now, timeZone: calendar.config.timeZone)
            return WindowForecast(
                agent: agent,
                window: window,
                roleLabel: roleLabel,
                remainingCU: 0.0,
                capacityCU: capacityCU,
                expectedRemainingFraction: expectedRemaining,
                remainingEffectiveWorkHours: remainingEff,
                totalEffectiveWorkHours: totalEff,
                paceRatio: max(paceRatio, 2.0),
                projectedExhaustionAt: now,
                riskLevel: .exhausted,
                summaryNote: "\(agent.displayName) \(roleLabel)已断供 · \(resetText)重置（空窗有效工时 \(formatEffHours(remainingEff))）"
            )
        }

        let cycleBurnPerEffHour: Double? = (elapsedEff >= 0.25 && window.usedFraction >= 0.05)
            ? (window.usedFraction / elapsedEff)
            : nil
        let blendedBurn: Double? = {
            switch (cycleBurnPerEffHour, empiricalWeeklyBurn) {
            case let (c?, e?): return 0.45 * c + 0.55 * e
            case let (c?, nil): return c
            case let (nil, e?): return e
            case (nil, nil): return nil
            }
        }()

        var projectedExhaustion: Date?
        let eligibleForBurnProjection: Bool = {
            if window.kind == .hourly || window.kind == .daily {
                return true
            }
            return window.usedFraction >= 0.25 || paceRatio >= policy.paceOverburnRatio
        }()

        if eligibleForBurnProjection, let burn = blendedBurn, burn > 0.0001 {
            let effHoursUntilZero = window.remainingFraction / burn
            if effHoursUntilZero < remainingEff * 0.92 {
                projectedExhaustion = calendar.dateByAdvancingEffectiveHours(
                    from: now,
                    effectiveHours: effHoursUntilZero,
                    maxDate: clampedReset
                )
            }
        }

        let warnFloor = policy.warnFloor(for: window.kind)
        let remainingShare = remainingEff / totalEff
        let cuText = String(format: "%.1f%@", remCU, unitName)

        if let eta = projectedExhaustion {
            let etaStr = formatResetShort(eta, now: now, timeZone: calendar.config.timeZone)
            let resetStr = formatResetShort(clampedReset, now: now, timeZone: calendar.config.timeZone)
            let level: QuotaRiskLevel = (window.remainingFraction <= warnFloor || paceRatio >= policy.paceOverburnRatio * 1.15) ? .danger : .caution
            return WindowForecast(
                agent: agent,
                window: window,
                roleLabel: roleLabel,
                remainingCU: remCU,
                capacityCU: capacityCU,
                expectedRemainingFraction: expectedRemaining,
                remainingEffectiveWorkHours: remainingEff,
                totalEffectiveWorkHours: totalEff,
                paceRatio: paceRatio,
                projectedExhaustionAt: eta,
                riskLevel: level,
                summaryNote: "\(agent.displayName) \(roleLabel)余 \(cuText)（\(window.remainingPercentInt)%）· 预计 \(etaStr) 耗尽（早于 \(resetStr) 重置）"
            )
        }

        if window.remainingFraction <= warnFloor {
            let resetStr = formatResetShort(clampedReset, now: now, timeZone: calendar.config.timeZone)
            return WindowForecast(
                agent: agent,
                window: window,
                roleLabel: roleLabel,
                remainingCU: remCU,
                capacityCU: capacityCU,
                expectedRemainingFraction: expectedRemaining,
                remainingEffectiveWorkHours: remainingEff,
                totalEffectiveWorkHours: totalEff,
                paceRatio: paceRatio,
                projectedExhaustionAt: nil,
                riskLevel: .caution,
                summaryNote: "\(agent.displayName) \(roleLabel)仅余 \(cuText)（\(window.remainingPercentInt)%）· 距 \(resetStr) 重置还有 \(formatEffHours(remainingEff)) 工时"
            )
        }

        if window.kind != .hourly,
           remainingShare <= policy.surplusNearResetFraction,
           window.remainingFraction >= policy.surplusMinRemaining
        {
            let resetStr = formatResetShort(clampedReset, now: now, timeZone: calendar.config.timeZone)
            return WindowForecast(
                agent: agent,
                window: window,
                roleLabel: roleLabel,
                remainingCU: remCU,
                capacityCU: capacityCU,
                expectedRemainingFraction: expectedRemaining,
                remainingEffectiveWorkHours: remainingEff,
                totalEffectiveWorkHours: totalEff,
                paceRatio: paceRatio,
                projectedExhaustionAt: nil,
                riskLevel: .surplus,
                summaryNote: "\(agent.displayName) \(roleLabel)余 \(cuText)（\(resetStr)重置，仅剩 \(formatEffHours(remainingEff)) 工时）· 临期富余防作废"
            )
        }

        return WindowForecast(
            agent: agent,
            window: window,
            roleLabel: roleLabel,
            remainingCU: remCU,
            capacityCU: capacityCU,
            expectedRemainingFraction: expectedRemaining,
            remainingEffectiveWorkHours: remainingEff,
            totalEffectiveWorkHours: totalEff,
            paceRatio: paceRatio,
            projectedExhaustionAt: nil,
            riskLevel: .healthy,
            summaryNote: "\(agent.displayName) \(roleLabel)供需正常"
        )
    }

    private static func computeEmpiricalBurnPerEffectiveHour(
        samples: [BurnSample],
        calendar: WorkScheduleCalendar,
        now: Date
    ) -> Double? {
        let cutoff = now.addingTimeInterval(-6 * 3600)
        let recent = samples.filter { $0.timestamp >= cutoff && $0.timestamp <= now }
            .sorted { $0.timestamp < $1.timestamp }
        guard recent.count >= 2, let first = recent.first else { return nil }
        let spanStart = min(first.timestamp, now.addingTimeInterval(-1800))
        let effHours = calendar.effectiveWorkHours(from: spanStart, to: now)
        guard effHours >= 0.2 else { return nil }
        let totalDrop = recent.reduce(0.0) { $0 + $1.dropFraction }
        guard totalDrop > 0 else { return nil }
        return totalDrop / effHours
    }

    public static func formatResetShort(_ date: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let diff = date.timeIntervalSince(now)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        if cal.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: date)
        }
        if diff < 6 * 86_400 {
            formatter.dateFormat = "MM/dd HH:mm"
            return formatter.string(from: date)
        }
        formatter.dateFormat = "MM/dd"
        return formatter.string(from: date)
    }

    public static func formatEffHours(_ hours: Double) -> String {
        if hours < 1.0 {
            return "\(max(1, Int((hours * 60).rounded())))m"
        }
        return String(format: "%.1fh", hours)
    }
}

// MARK: - Single-Icon Menu Bar Geometric Glyph Builder

public enum MenuBarGlyphBuilder {
    public static func build(
        publicCountry: String?,
        chatGPTCountry: String?,
        geminiEdge: GeminiEdgeTrace?,
        expectedCountries: Set<String>,
        plan: DispatchPlan
    ) -> MenuBarGlyphSpec {
        let coreShape: MenuBarCoreShape = {
            let chatCode = chatGPTCountry?.uppercased()
            let gemCode = geminiEdge?.country?.uppercased()
            let pubCode = publicCountry?.uppercased()

            if chatCode == nil && gemCode == nil && pubCode == nil {
                return .dotLoading
            }
            let chatUnexpected = chatCode.map { !expectedCountries.contains($0) } ?? false
            let gemUnexpected = gemCode.map { !expectedCountries.contains($0) } ?? false
            if chatUnexpected || gemUnexpected {
                return .triangleAlert
            }
            if let geminiEdge, case .unreachable = geminiEdge.eligibility {
                return .triangleAlert
            }
            let gemRouteBlocked = (geminiEdge?.eligibility.isBlocked == true)
            let splitTunnelMismatch = (chatCode != nil && gemCode != nil && chatCode != gemCode)
            if gemRouteBlocked || splitTunnelMismatch {
                return .diamondDegraded
            }
            return .circleHealthy
        }()

        func arcSpec(for agent: AgentKind) -> MenuBarArcSpec {
            let defaultCap = ComputeCapacityProfile.defaultCalibrated.spec(for: agent, planLabel: nil).weeklyPoolCU
            guard let af = plan.agentForecasts.first(where: { $0.snapshot.agent == agent }) else {
                return MenuBarArcSpec(state: .inactive, capacityCU: defaultCap, fillFraction: 0.0)
            }
            let capCU = af.monthlySupply.computeSpec.weeklyPoolCU
            if !af.snapshot.status.isHealthyOrUsable && af.snapshot.windows.isEmpty {
                if case .locationBlocked = af.snapshot.status {
                    return MenuBarArcSpec(state: .exhausted, capacityCU: capCU, fillFraction: 0.0)
                }
                return MenuBarArcSpec(state: .inactive, capacityCU: capCU, fillFraction: 0.0)
            }

            let tightFraction = af.snapshot.tightestHardWindow?.remainingFraction ?? af.monthlySupply.deliverableRemainingFraction
            switch af.regime {
            case .perishableSurplus:
                return MenuBarArcSpec(state: .abundant, capacityCU: capCU, fillFraction: tightFraction)
            case .balanced:
                let st: MenuBarArcState = tightFraction >= 0.75 ? .abundant : .balanced
                return MenuBarArcSpec(state: st, capacityCU: capCU, fillFraction: tightFraction)
            case .valveThrottled, .deficit:
                return MenuBarArcSpec(state: .throttled, capacityCU: capCU, fillFraction: tightFraction)
            case .blackout, .routeRestricted:
                return MenuBarArcSpec(state: .exhausted, capacityCU: capCU, fillFraction: 0.0)
            }
        }

        return MenuBarGlyphSpec(
            kimiArc: arcSpec(for: .kimi),
            geminiArc: arcSpec(for: .gemini),
            chatGPTArc: arcSpec(for: .chatgpt),
            coreShape: coreShape
        )
    }
}
