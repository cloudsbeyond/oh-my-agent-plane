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
        let sorted = segments.sorted { $0.startMinuteOfDay < $1.startMinuteOfDay }
        var merged: [WorkTimeSegment] = []
        for seg in sorted {
            if let last = merged.last, seg.startMinuteOfDay <= last.endMinuteOfDay {
                if let union = WorkTimeSegment(
                    startMinuteOfDay: last.startMinuteOfDay,
                    endMinuteOfDay: max(last.endMinuteOfDay, seg.endMinuteOfDay)
                ) {
                    merged[merged.count - 1] = union
                }
            } else {
                merged.append(seg)
            }
        }
        return merged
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

            let startMin = minuteOfDay(for: cursor)
            let endMin = calendar.isDate(sliceEnd, inSameDayAs: startOfDay) ? minuteOfDay(for: sliceEnd) : 1440.0
            let totalSliceMin = max(0.0, min(endMin - startMin, sliceEnd.timeIntervalSince(cursor) / 60.0))

            var activeMin = 0.0
            for seg in config.workSegments {
                let overlapStart = max(startMin, Double(seg.startMinuteOfDay))
                let overlapEnd = min(endMin, Double(seg.endMinuteOfDay))
                if overlapEnd > overlapStart {
                    activeMin += (overlapEnd - overlapStart)
                }
            }
            activeMin = min(activeMin, totalSliceMin)
            let offMin = max(0.0, totalSliceMin - activeMin)
            totalHours += ((activeMin * 1.0) + (offMin * config.offHoursWeight)) / 60.0 * dayScale
            cursor = sliceEnd
        }

        return totalHours
    }

    /// Unweighted wall-clock span overlapping active daytime hours (used strictly for physical burst-valve reset ceilings).
    public func physicalActiveWallHours(from start: Date, to end: Date) -> Double {
        guard end > start else { return 0.0 }
        var cursor = start
        var wallHours = 0.0
        while cursor < end {
            let startOfDay = calendar.startOfDay(for: cursor)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { break }
            let sliceEnd = min(end, nextDay)
            let startMin = minuteOfDay(for: cursor)
            let endMin = calendar.isDate(sliceEnd, inSameDayAs: startOfDay) ? minuteOfDay(for: sliceEnd) : 1440.0
            if let firstSeg = config.workSegments.first, let lastSeg = config.workSegments.last {
                // Physical span from first active block start to last active block end (e.g. 09:30..23:00 = 13.5h -> up to ~2.7 5h windows)
                let spanStart = max(startMin, Double(firstSeg.startMinuteOfDay))
                let spanEnd = min(endMin, Double(lastSeg.endMinuteOfDay))
                if spanEnd > spanStart {
                    wallHours += (spanEnd - spanStart) / 60.0
                }
            } else {
                wallHours += max(0.0, sliceEnd.timeIntervalSince(cursor) / 3600.0)
            }
            cursor = sliceEnd
        }
        return wallHours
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
        let comps = calendar.dateComponents([.hour, .minute, .second], from: date)
        let h = Double(comps.hour ?? 0)
        let m = Double(comps.minute ?? 0)
        let s = Double(comps.second ?? 0)
        return h * 60.0 + m + (s / 60.0)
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
    public let supply: AgentSupplySummary
    public let regime: SupplyDemandRegime
    public let overallRisk: QuotaRiskLevel
    /// Immediate burst + reservoir dispatch score.
    public let dispatchHeadroomScore: Double
    /// Perishable quota burn-down priority score (higher = expiring sooner with surplus).
    public let perishableBurnPriority: Double

    public init(
        snapshot: AgentQuotaSnapshot,
        windowForecasts: [WindowForecast],
        supply: AgentSupplySummary,
        regime: SupplyDemandRegime,
        overallRisk: QuotaRiskLevel,
        dispatchHeadroomScore: Double,
        perishableBurnPriority: Double = 0.0
    ) {
        self.snapshot = snapshot
        self.windowForecasts = windowForecasts
        self.supply = supply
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
    public let hasHardBurstValve: Bool
    public let reservoirDetailText: String
    public let sevenDayDeliverableCU: Double
    public let shareOfInstantBurst: Double
    public let regime: SupplyDemandRegime
    public let bottleneckLabel: String

    public init(
        agent: AgentKind,
        instantBurstCU: Double,
        hasHardBurstValve: Bool = true,
        reservoirDetailText: String,
        sevenDayDeliverableCU: Double,
        shareOfInstantBurst: Double,
        regime: SupplyDemandRegime,
        bottleneckLabel: String
    ) {
        self.agent = agent
        self.instantBurstCU = max(0, instantBurstCU)
        self.hasHardBurstValve = hasHardBurstValve
        self.reservoirDetailText = reservoirDetailText
        self.sevenDayDeliverableCU = max(0, sevenDayDeliverableCU)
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
    public let portfolioSevenDayDeliverableCU: Double
    public let dailyWorkdayBudgetCU: Double
    public let sustainableDailySupplyCU: Double
    public let empiricalWorkdayDemandCU: Double?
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
        portfolioSevenDayDeliverableCU: Double = 0.0,
        dailyWorkdayBudgetCU: Double = 0.0,
        sustainableDailySupplyCU: Double? = nil,
        empiricalWorkdayDemandCU: Double? = nil,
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
        self.portfolioSevenDayDeliverableCU = max(0, portfolioSevenDayDeliverableCU)
        self.dailyWorkdayBudgetCU = max(0, dailyWorkdayBudgetCU)
        self.sustainableDailySupplyCU = max(0, sustainableDailySupplyCU ?? dailyWorkdayBudgetCU)
        self.empiricalWorkdayDemandCU = empiricalWorkdayDemandCU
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
        tokenUsage: TokenUsageReport = .empty,
        now: Date = Date()
    ) -> DispatchPlan {
        let workCal = WorkScheduleCalendar(config: schedule)
        let forecasts = snapshots.map {
            evaluateAgent(
                $0,
                calendar: workCal,
                policy: policy,
                billingConfig: billingConfig,
                computeProfile: computeProfile,
                tokenUsage: tokenUsage,
                now: now
            )
        }
        let uName = computeProfile.unitName

        var insights: [PlanningInsight] = []

        // 1. Supply Blackout / Valve Throttle / Deficit Alerts
        for af in forecasts {
            if af.regime == .routeRestricted {
                let resNote = af.supply.reservoirBriefText(unitName: uName)
                insights.append(PlanningInsight(
                    id: "\(af.snapshot.agent.rawValue)-blocked",
                    kind: .wallAlert,
                    text: "\(af.snapshot.agent.displayName) CLI 出口受限（\(resNote)），需修复 googleapis 分流"
                ))
            }
            for wf in af.windowForecasts where wf.riskLevel >= .caution {
                insights.append(PlanningInsight(
                    id: "\(af.snapshot.agent.rawValue)-\(wf.window.id)-risk",
                    kind: .wallAlert,
                    text: wf.summaryNote
                ))
            }
        }

        // 2. Perishable Reservoir Surplus Hints
        for af in forecasts where !af.windowForecasts.isEmpty {
            if af.regime == .perishableSurplus,
               let surplusWin = af.windowForecasts.first(where: { $0.riskLevel == .surplus })
            {
                insights.append(PlanningInsight(
                    id: "\(af.snapshot.agent.rawValue)-\(surplusWin.window.id)-surplus",
                    kind: .surplusHint,
                    text: surplusWin.summaryNote
                ))
            }
        }

        // 3. Portfolio Equivalent Compute Totals & 7-Day Timeline
        let portfolioBurstCU = forecasts
            .filter { $0.snapshot.status.isHealthyOrUsable && $0.regime != .blackout && $0.regime != .routeRestricted }
            .reduce(0.0) { $0 + $1.supply.instantBurstDeliverableCU }

        let oneWorkdayEffHours: Double = {
            let activeMin = schedule.workSegments.reduce(0) { $0 + ($1.endMinuteOfDay - $1.startMinuteOfDay) }
            let offMin = max(0, 1440 - activeMin)
            return max((Double(activeMin) + Double(offMin) * schedule.offHoursWeight) / 60.0, 6.0)
        }()

        let timelineResult = buildSevenDayTimeline(
            forecasts: forecasts,
            calendar: workCal,
            oneWorkdayEffHours: oneWorkdayEffHours,
            tokenUsage: tokenUsage,
            unitName: uName,
            now: now
        )
        let timeline = timelineResult.points
        let portfolioSevenDayCU = timeline.reduce(0.0) { $0 + $1.totalSupplyCU }
        let dailyBudgetCU = timelineResult.dailyWorkdayBudgetCU
        let sustainableSupplyCU = timelineResult.sustainableWorkdaySupplyCU
        let empiricalDemandCU = timelineResult.empiricalWorkdayDemandCU

        let usable = forecasts
            .filter { $0.snapshot.status.isHealthyOrUsable && !$0.snapshot.windows.isEmpty && $0.dispatchHeadroomScore > 0.02 }
            .sorted { lhs, rhs in
                let lhsComposite = lhs.dispatchHeadroomScore + lhs.perishableBurnPriority * 0.5
                let rhsComposite = rhs.dispatchHeadroomScore + rhs.perishableBurnPriority * 0.5
                return lhsComposite > rhsComposite
            }

        let blocked = forecasts.filter { $0.regime == .routeRestricted }.map(\.snapshot.agent.displayName)
        let blackouts = forecasts.filter { $0.regime == .blackout }.map { af -> String in
            if let tight = af.windowForecasts.first(where: { $0.riskLevel == .exhausted }) {
                if let r = tight.window.resetAt {
                    let resetStr = formatResetShort(r, now: now, timeZone: schedule.timeZone)
                    if af.snapshot.agent == .kimi,
                       tight.window.kind == .hourly,
                       let sharedMonthly = af.snapshot.windows.first(where: { $0.kind == .monthly }),
                       sharedMonthly.remainingFraction > 0.05
                    {
                        return "Kimi Code 5h阀冷却(\(resetStr)恢复，APP共享月余\(sharedMonthly.remainingPercentInt)%)"
                    }
                    let action = (tight.window.kind == .hourly || tight.window.kind == .daily) ? "恢复" : "重置"
                    return "\(af.snapshot.agent.displayName) \(tight.roleLabel)断供(\(resetStr)\(action))"
                }
                return "\(af.snapshot.agent.displayName) \(tight.roleLabel)断供"
            }
            return "\(af.snapshot.agent.displayName) 已断供"
        }
        let throttled = forecasts.filter { $0.regime == .valveThrottled || $0.regime == .deficit }.map { af -> String in
            "\(af.snapshot.agent.displayName)(\(af.regime.badgeText))"
        }

        func headlineDesc(for af: AgentForecast) -> String {
            let name = af.snapshot.agent.displayName
            if af.supply.hasHardBurstValve {
                let burstStr = String(format: "%.1f%@", af.supply.instantBurstDeliverableCU, uName)
                return "\(name)（5h可调\(burstStr) / \(af.supply.reservoirBriefText(unitName: uName))）"
            }
            return "\(name)（\(af.supply.reservoirBriefText(unitName: uName))）"
        }

        let recommended = usable.first?.snapshot.agent
        let headline: String = {
            guard let best = usable.first else {
                if snapshots.isEmpty {
                    return "正在同步三端订阅限额与等效算力..."
                }
                return "各订阅当前无可用即时算力，请检查登录态与出口路由"
            }

            let bestDesc = headlineDesc(for: best)
            let notes = blackouts + throttled.filter { !$0.hasPrefix(best.snapshot.agent.displayName) } + blocked.map { "\($0) CLI受限" }

            if usable.count >= 2 {
                let second = usable[1]
                let secBurst = String(format: "%.1f%@", second.supply.instantBurstDeliverableCU, uName)
                let pairText = "主力 \(bestDesc)，辅配 \(second.snapshot.agent.displayName)（即刻\(secBurst)）"
                return notes.isEmpty ? pairText : "\(pairText)；\(notes.joined(separator: "，"))"
            }
            return notes.isEmpty ? "主力调度 \(bestDesc)" : "主力调度 \(bestDesc)；\(notes.joined(separator: "，"))"
        }()

        let burstShares: [AgentComputeShare] = forecasts.map { af in
            let availableBurst = (af.snapshot.status.isHealthyOrUsable && af.regime != .blackout && af.regime != .routeRestricted)
                ? af.supply.instantBurstDeliverableCU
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
            let agent7dCU = timeline.reduce(0.0) { $0 + $1.cu(for: af.snapshot.agent) }
            return AgentComputeShare(
                agent: af.snapshot.agent,
                instantBurstCU: availableBurst,
                hasHardBurstValve: af.supply.hasHardBurstValve,
                reservoirDetailText: af.supply.reservoirDetailText(unitName: uName),
                sevenDayDeliverableCU: agent7dCU,
                shareOfInstantBurst: share,
                regime: af.regime,
                bottleneckLabel: bottleneck
            )
        }

        return DispatchPlan(
            workSlotText: workCal.currentSlotDescription(at: now),
            unitName: uName,
            portfolioInstantBurstCU: portfolioBurstCU,
            portfolioSevenDayDeliverableCU: portfolioSevenDayCU,
            dailyWorkdayBudgetCU: dailyBudgetCU,
            sustainableDailySupplyCU: sustainableSupplyCU,
            empiricalWorkdayDemandCU: empiricalDemandCU,
            burstShares: burstShares,
            sevenDayTimeline: timeline,
            recommendedPrimary: recommended,
            headlineRecommendation: headline,
            insights: Array(insights.prefix(4)),
            agentForecasts: forecasts
        )
    }

    private struct RawTimelineSlice {
        let offset: Int
        let date: Date
        let shortDayLabel: String
        let dateLabel: String
        let isWorkday: Bool
        let sliceEffHours: Double
        let perAgentCU: [AgentKind: Double]
        let events: [ComputeTimelineEvent]

        var totalSupplyCU: Double {
            (perAgentCU[.kimi] ?? 0) + (perAgentCU[.chatgpt] ?? 0) + (perAgentCU[.gemini] ?? 0)
        }
    }

    private static func buildSevenDayTimeline(
        forecasts: [AgentForecast],
        calendar: WorkScheduleCalendar,
        oneWorkdayEffHours: Double,
        tokenUsage: TokenUsageReport,
        unitName: String,
        now: Date
    ) -> (
        points: [DailyComputePoint],
        dailyWorkdayBudgetCU: Double,
        sustainableWorkdaySupplyCU: Double,
        empiricalWorkdayDemandCU: Double?
    ) {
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

        let standardWeekEffHours = max(calendar.effectiveWorkHours(from: todayStart, to: todayStart.addingTimeInterval(7 * 86_400)), 10.0)
        let standardMonthEffHours = standardWeekEffHours * (30.4375 / 7.0)

        var rawSlices: [RawTimelineSlice] = []
        for offset in 0..<7 {
            guard let dayStart = cal.date(byAdding: .day, value: offset, to: todayStart),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)
            else { continue }

            let sliceStart = offset == 0 ? max(now, dayStart) : dayStart
            let sliceEffHours = calendar.effectiveWorkHours(from: sliceStart, to: dayEnd)

            var perAgentCU: [AgentKind: Double] = [.kimi: 0, .chatgpt: 0, .gemini: 0]
            var events: [ComputeTimelineEvent] = []

            for af in forecasts {
                let agent = af.snapshot.agent
                let spec = af.supply.computeSpec
                let weeklyWin = af.snapshot.windows.first { $0.kind == .weekly }
                let monthlyWin = af.snapshot.windows.first { $0.kind == .monthly }
                let burstWin = af.snapshot.windows.first { $0.kind == .hourly || $0.kind == .daily }

                guard af.snapshot.status.isHealthyOrUsable || af.regime == .blackout else {
                    continue
                }

                // Exact physical burst-valve daily throughput ceiling (wall-clock window duration, never shrunk below 1 window on weekends)
                let valveCeilingCU: Double? = burstWin.map { bWin in
                    let bCap = spec.capacityCU(for: bWin.kind)
                    let windowHours = max(1.0, bWin.durationSeconds / 3600.0)
                    let gateTag = bWin.kind == .daily ? "日限" : "\(bWin.label)阀"
                    if offset == 0 {
                        let bRem = bWin.remainingFraction * bCap
                        let postResetWallHours: Double
                        if let bReset = bWin.resetAt {
                            if bReset > sliceStart && bReset <= dayEnd {
                                if bWin.remainingFraction <= 0.005 || af.regime == .valveThrottled {
                                    events.append(ComputeTimelineEvent(
                                        id: "\(agent.rawValue)-5h-\(offset)",
                                        agent: agent,
                                        timestamp: bReset,
                                        label: String(format: "%@ %@ %@重置(%.1f%@)", timeFmt.string(from: bReset), agent.displayName, gateTag, bCap, unitName)
                                    ))
                                }
                                postResetWallHours = calendar.physicalActiveWallHours(from: max(sliceStart, bReset), to: dayEnd)
                            } else if bReset <= sliceStart {
                                postResetWallHours = max(windowHours, calendar.physicalActiveWallHours(from: sliceStart, to: dayEnd))
                            } else {
                                postResetWallHours = 0.0
                            }
                        } else {
                            postResetWallHours = calendar.physicalActiveWallHours(from: sliceStart, to: dayEnd) * 0.5
                        }
                        return bRem + (postResetWallHours / windowHours) * bCap
                    } else {
                        let dayWallHours = calendar.physicalActiveWallHours(from: sliceStart, to: dayEnd)
                        return max(1.0, dayWallHours / windowHours) * bCap
                    }
                }

                let weeklyAlloc: Double? = weeklyWin.map { wWin in
                    let wCap = spec.capacityCU(for: .weekly)
                    let wRem = wWin.remainingFraction * wCap
                    let singleDayCeiling = valveCeilingCU ?? (wCap * 0.55)
                    guard let wReset = wWin.resetAt else {
                        return wRem > 0.01 ? min(wCap * (sliceEffHours / standardWeekEffHours), singleDayCeiling) : 0.0
                    }
                    let remBeforeResetEff = max(calendar.effectiveWorkHours(from: now, to: max(now, wReset)), 0.5)
                    if dayEnd <= wReset {
                        guard wRem > 0.01 else { return 0.0 }
                        let allocated = wRem * (sliceEffHours / remBeforeResetEff)
                        return min(allocated, singleDayCeiling)
                    } else if sliceStart >= wReset {
                        return min(wCap * (sliceEffHours / standardWeekEffHours), singleDayCeiling)
                    } else {
                        let preEff = calendar.effectiveWorkHours(from: sliceStart, to: wReset)
                        let postEff = calendar.effectiveWorkHours(from: wReset, to: dayEnd)
                        var totalForDay = 0.0
                        if wRem > 0.01 {
                            totalForDay += wRem * (preEff / remBeforeResetEff)
                        }
                        totalForDay += wCap * (postEff / standardWeekEffHours)
                        events.append(ComputeTimelineEvent(
                            id: "\(agent.rawValue)-wk-\(offset)",
                            agent: agent,
                            timestamp: wReset,
                            label: String(format: "%@ %@ 周限重置 +%.1f%@", timeFmt.string(from: wReset), agent.displayName, wCap, unitName)
                        ))
                        return min(totalForDay, singleDayCeiling)
                    }
                }

                let monthlyAlloc: Double? = monthlyWin.map { mWin in
                    let mCap = spec.capacityCU(for: .monthly)
                    let mRem = mWin.remainingFraction * mCap
                    let dailyFallbackCap = mCap * 0.35
                    guard let mReset = mWin.resetAt else {
                        return mRem > 0.01 ? min(mCap * (sliceEffHours / standardMonthEffHours), dailyFallbackCap) : 0.0
                    }
                    let remBeforeResetEff = max(calendar.effectiveWorkHours(from: now, to: max(now, mReset)), 0.5)
                    if dayEnd <= mReset {
                        guard mRem > 0.01 else { return 0.0 }
                        return min(mRem * (sliceEffHours / remBeforeResetEff), dailyFallbackCap)
                    } else if sliceStart >= mReset {
                        return min(mCap * (sliceEffHours / standardMonthEffHours), dailyFallbackCap)
                    } else {
                        let preEff = calendar.effectiveWorkHours(from: sliceStart, to: mReset)
                        let postEff = calendar.effectiveWorkHours(from: mReset, to: dayEnd)
                        var totalForDay = 0.0
                        if mRem > 0.01 {
                            totalForDay += min(mRem * (preEff / remBeforeResetEff), dailyFallbackCap)
                        }
                        totalForDay += min(mCap * (postEff / standardMonthEffHours), dailyFallbackCap)
                        events.append(ComputeTimelineEvent(
                            id: "\(agent.rawValue)-mo-\(offset)",
                            agent: agent,
                            timestamp: mReset,
                            label: String(format: "%@ %@ 月限重置 +%.1f%@", timeFmt.string(from: mReset), agent.displayName, mCap, unitName)
                        ))
                        return totalForDay
                    }
                }

                let reservoirDayCU: Double = {
                    switch (weeklyAlloc, monthlyAlloc) {
                    case let (w?, m?):
                        return min(w, m)
                    case let (w?, nil):
                        return w
                    case let (nil, m?):
                        return m
                    case (nil, nil):
                        // Burst-only plan: on offset == 0 before reset, valveCeilingCU already gates pre-reset 0% + post-reset recovery;
                        // on offset > 0 (future days), short-window cooldown has recovered unless snapshot has zero windows (unauthenticated).
                        guard !af.snapshot.windows.isEmpty else { return 0.0 }
                        if offset == 0, af.regime == .blackout, let bReset = burstWin?.resetAt {
                            guard bReset < dayEnd else { return 0.0 }
                            let postEff = calendar.effectiveWorkHours(from: max(sliceStart, bReset), to: dayEnd)
                            return spec.normalizedWeeklyRateCU * (postEff / standardWeekEffHours)
                        }
                        return spec.normalizedWeeklyRateCU * (sliceEffHours / standardWeekEffHours)
                    }
                }()

                if let cap = valveCeilingCU {
                    perAgentCU[agent] = max(0.0, min(reservoirDayCU, cap))
                } else {
                    perAgentCU[agent] = max(0.0, reservoirDayCU)
                }
            }

            let wkIdx = max(1, min(7, cal.component(.weekday, from: dayStart))) - 1
            let shortLabel = offset == 0 ? "今" : "周\(weekdaySymbols[wkIdx])"
            rawSlices.append(RawTimelineSlice(
                offset: offset,
                date: dayStart,
                shortDayLabel: shortLabel,
                dateLabel: dateFmt.string(from: dayStart),
                isWorkday: calendar.isWorkday(dayStart),
                sliceEffHours: sliceEffHours,
                perAgentCU: perAgentCU,
                events: events.sorted { $0.timestamp < $1.timestamp }
            ))
        }

        let sevenDayTotalCU = rawSlices.reduce(0.0) { $0 + $1.totalSupplyCU }
        let totalEffHours = max(rawSlices.reduce(0.0) { $0 + $1.sliceEffHours }, 0.1)
        let sevenDayEffWorkdays = max(totalEffHours / max(oneWorkdayEffHours, 1.0), 1.0)
        let sustainableWorkdaySupplyCU = sevenDayTotalCU / sevenDayEffWorkdays

        let empiricalWorkdayDemandCU: Double? = computeEmpiricalWorkdayDemandCU(
            tokenUsage: tokenUsage,
            sustainableSupplyCU: sustainableWorkdaySupplyCU,
            oneWorkdayEffHours: oneWorkdayEffHours,
            calendar: calendar,
            now: now
        )
        let effectiveWorkdayDemandCU = empiricalWorkdayDemandCU ?? sustainableWorkdaySupplyCU

        let points = rawSlices.map { slice in
            let demandCU = (slice.sliceEffHours / max(oneWorkdayEffHours, 1.0)) * effectiveWorkdayDemandCU
            return DailyComputePoint(
                id: "day-\(slice.offset)",
                date: slice.date,
                shortDayLabel: slice.shortDayLabel,
                dateLabel: slice.dateLabel,
                isWorkday: slice.isWorkday,
                kimiCU: slice.perAgentCU[.kimi] ?? 0,
                chatGPTCU: slice.perAgentCU[.chatgpt] ?? 0,
                geminiCU: slice.perAgentCU[.gemini] ?? 0,
                demandTargetCU: demandCU,
                events: slice.events
            )
        }

        return (points, effectiveWorkdayDemandCU, sustainableWorkdaySupplyCU, empiricalWorkdayDemandCU)
    }

    /// Winsorized 14-day empirical workday demand (CU / workday) across the 3 subscription agents,
    /// trimming leading pre-history zero padding and weighting Today by actual elapsed effective work-hour fraction.
    private static func computeEmpiricalWorkdayDemandCU(
        tokenUsage: TokenUsageReport,
        sustainableSupplyCU: Double,
        oneWorkdayEffHours: Double,
        calendar: WorkScheduleCalendar,
        now: Date
    ) -> Double? {
        let subClients: [TokenClientKind] = [.codex, .antigravity, .kimiCode]
        guard let firstActiveIdx = tokenUsage.dailyTrend.firstIndex(where: { pt in
            subClients.contains { !pt.bucket(for: $0).isEmpty }
        }) else {
            return nil
        }

        let activeHistory = tokenUsage.dailyTrend[firstActiveIdx...]
        let recent = Array(activeHistory.suffix(14))
        guard !recent.isEmpty else { return nil }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.config.timeZone
        let todayStart = cal.startOfDay(for: now)
        let elapsedTodayEff = calendar.effectiveWorkHours(from: todayStart, to: max(todayStart, now))
        let todayElapsedFraction = min(max(elapsedTodayEff / max(oneWorkdayEffHours, 1.0), 0.0), 1.0)

        var weightedSamples: [(cu: Double, weight: Double, fullDayProjectedCU: Double)] = []
        for pt in recent {
            let totalCU = subClients.reduce(0.0) { $0 + pt.bucket(for: $1).equivalentCU }
            let baseDayWeight = calendar.isWorkday(pt.date) ? 1.0 : calendar.config.nonWorkdayWeight
            if cal.isDate(pt.date, inSameDayAs: todayStart) {
                // Skip barely-started Today (< 20% workday elapsed) unless significant tokens were already burned
                let effFrac = max(todayElapsedFraction, totalCU > 0.5 ? 0.25 : 0.0)
                guard effFrac >= 0.20 else { continue }
                let w = baseDayWeight * effFrac
                weightedSamples.append((totalCU, w, totalCU / max(effFrac, 0.20)))
            } else {
                weightedSamples.append((totalCU, baseDayWeight, totalCU))
            }
        }

        let activeFullDayCUs = weightedSamples.map(\.fullDayProjectedCU).filter { $0 > 0.05 }.sorted()
        guard activeFullDayCUs.count >= 2 else { return nil }

        let mid = activeFullDayCUs.count / 2
        let medianCU: Double = activeFullDayCUs.count % 2 == 0
            ? (activeFullDayCUs[mid - 1] + activeFullDayCUs[mid]) / 2.0
            : activeFullDayCUs[mid]
        let spikeCapPerUnitWeight = max(medianCU * 2.5, sustainableSupplyCU * 1.8)

        let totalCappedCU = weightedSamples.reduce(0.0) { sum, item in
            sum + min(item.cu, spikeCapPerUnitWeight * max(item.weight, 0.25))
        }
        let totalWorkdayWeight = weightedSamples.reduce(0.0) { $0 + $1.weight }
        guard totalWorkdayWeight >= 0.5 else { return nil }
        return totalCappedCU / totalWorkdayWeight
    }

    /// Runtime in-cycle capacity self-healing: lifts uncalibrated `tier_prior` fallback capacities strictly against
    /// verified upstream server `resetAt` & `usedFraction` (never overriding user-configured or empirically calibrated profiles).
    private static func refineComputeSpec(
        base: AgentComputeSpec,
        agent: AgentKind,
        rawServerWindows: [QuotaWindow],
        tokenUsage: TokenUsageReport,
        calendar: WorkScheduleCalendar,
        now: Date
    ) -> AgentComputeSpec {
        guard base.isHeuristicPrior, !tokenUsage.dailyTrend.isEmpty else { return base }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.config.timeZone
        let client = agent.tokenClientKind
        let nowDay = cal.startOfDay(for: now)

        func strictlyInCycleCU(for window: QuotaWindow) -> Double? {
            guard window.usedFraction >= 0.15, let resetAt = window.resetAt else { return nil }
            let cycleStart = resetAt.addingTimeInterval(-window.durationSeconds)
            let startDay = cal.startOfDay(for: cycleStart)
            // Include startDay only when cycle reset occurred before active morning work hours (<= 1.0 eff hour pre-reset)
            let preResetEffOnStartDay = cycleStart > startDay ? calendar.effectiveWorkHours(from: startDay, to: cycleStart) : 0.0
            let includeStartDay = (preResetEffOnStartDay <= 1.0)

            var sumCU = 0.0
            for pt in tokenUsage.dailyTrend {
                let d = cal.startOfDay(for: pt.date)
                guard d <= nowDay else { continue }
                if d > startDay || (d == startDay && includeStartDay) {
                    sumCU += pt.bucket(for: client).equivalentCU
                }
            }
            return sumCU >= 1.0 ? sumCU : nil
        }

        var effWeekly = base.weeklyPoolCU
        var effMonthly = base.monthlyCapCU
        var maxLiftRatio = 1.0

        if let wWin = rawServerWindows.first(where: { $0.kind == .weekly }),
           let inCycleCU = strictlyInCycleCU(for: wWin)
        {
            let prior = base.capacityCU(for: .weekly)
            let implied = inCycleCU / wWin.usedFraction
            if implied > prior * 1.35 {
                let lifted = (0.30 * prior + 0.70 * min(implied, prior * 8.0))
                let rounded = (lifted * 10.0).rounded() / 10.0
                effWeekly = max(prior, rounded)
                maxLiftRatio = max(maxLiftRatio, (effWeekly ?? prior) / prior)
            }
        }

        if let mWin = rawServerWindows.first(where: { $0.kind == .monthly }),
           mWin.resetAt != nil,
           let inCycleCU = strictlyInCycleCU(for: mWin)
        {
            let prior = base.capacityCU(for: .monthly)
            let implied = inCycleCU / mWin.usedFraction
            if implied > prior * 1.35 {
                let lifted = (0.30 * prior + 0.70 * min(implied, prior * 8.0))
                let rounded = (lifted * 10.0).rounded() / 10.0
                effMonthly = max(prior, rounded)
                maxLiftRatio = max(maxLiftRatio, (effMonthly ?? prior) / prior)
            }
        }

        let effBurst: Double? = base.burst5hCU.map { b in
            guard maxLiftRatio > 1.0 else { return b }
            return max(b, ((b * maxLiftRatio) * 10.0).rounded() / 10.0)
        }

        return AgentComputeSpec(
            tier: base.tier,
            burst5hCU: effBurst,
            weeklyPoolCU: effWeekly,
            monthlyCapCU: effMonthly
        )
    }

    private static func evaluateAgent(
        _ snapshot: AgentQuotaSnapshot,
        calendar: WorkScheduleCalendar,
        policy: ForecastPolicyConfig,
        billingConfig: BillingCycleConfig,
        computeProfile: ComputeCapacityProfile,
        tokenUsage: TokenUsageReport,
        now: Date
    ) -> AgentForecast {
        let configuredDay = billingConfig.configuredAnchor(for: snapshot.agent)
        let configuredMinute = billingConfig.configuredAnchorMinute(for: snapshot.agent)
        let baseSpec = computeProfile.spec(for: snapshot.agent, planLabel: snapshot.planLabel)

        // 1. Self-heal capacity strictly from raw server-reported windows BEFORE any local monthly estimation
        let computeSpec = refineComputeSpec(
            base: baseSpec,
            agent: snapshot.agent,
            rawServerWindows: snapshot.windows,
            tokenUsage: tokenUsage,
            calendar: calendar,
            now: now
        )

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.config.timeZone

        let resolvedBillingCycle: BillingCycleWindow? = {
            if (1...31).contains(configuredDay) {
                return BillingCycleResolver.resolve(
                    agent: snapshot.agent,
                    configuredAnchorDay: configuredDay,
                    configuredAnchorMinute: configuredMinute,
                    inferredAnchorDay: snapshot.monthlyHistory.inferredAnchorDay,
                    now: now,
                    timeZone: calendar.config.timeZone
                )
            }
            return snapshot.billingCycle
        }()

        // 2. Reconcile monthly windows using refined capacity, half-open [startDay, endDay) cycle burn,
        //    auto-baselined shared-pool calibration anchor, and non-blackout guard on local lower-bound estimates
        let reconciledWindows: [QuotaWindow] = snapshot.windows.map { win in
            guard win.kind == .monthly else { return win }
            let billingWindow = resolvedBillingCycle ?? BillingCycleResolver.resolve(
                agent: snapshot.agent,
                configuredAnchorDay: 0,
                configuredAnchorMinute: configuredMinute,
                inferredAnchorDay: snapshot.monthlyHistory.inferredAnchorDay,
                now: now,
                timeZone: calendar.config.timeZone
            )
            let startDay = cal.startOfDay(for: billingWindow.start)
            let endDay = cal.startOfDay(for: billingWindow.end)
            let nowDay = cal.startOfDay(for: min(max(now, billingWindow.start), billingWindow.end))

            func cycleBurnCU(through inclusiveEndDay: Date) -> Double {
                tokenUsage.dailyTrend.reduce(0.0) { sum, pt in
                    let d = cal.startOfDay(for: pt.date)
                    guard d >= startDay && (d < endDay || startDay == endDay) && d <= inclusiveEndDay else { return sum }
                    return sum + pt.bucket(for: snapshot.agent.tokenClientKind).equivalentCU
                }
            }

            let cycleCodeCU = cycleBurnCU(through: nowDay)
            let monthlyCap = max(computeSpec.capacityCU(for: .monthly), 0.1)
            // Pure local CLI burn is only a lower-bound estimate; cap at 99% so an uncalibrated prior never fabricates a 0% server blackout
            let pureLocalUsedFrac = min(0.99, cycleCodeCU / monthlyCap)

            var calibratedUsedFrac = 0.0
            if snapshot.agent == .kimi,
               let anchor = billingConfig.kimiMonthlyCalibration,
               anchor.recordedAt >= billingWindow.start,
               anchor.recordedAt < billingWindow.end,
               now >= anchor.recordedAt
            {
                let anchorDay = cal.startOfDay(for: anchor.recordedAt)
                let baselineCU = anchor.baselineCLICU ?? cycleBurnCU(through: anchorDay)
                let deltaCLICU = max(0.0, cycleCodeCU - baselineCU)
                let rawCalibrated = (anchor.usedPercent / 100.0) + (deltaCLICU / monthlyCap)
                // Only report 100% blackout if anchor itself was >= 99.5% or upstream confirmed 0%; otherwise cap delta projection at 99% (.danger)
                calibratedUsedFrac = anchor.usedPercent >= 99.5 ? min(1.0, rawCalibrated) : min(0.99, rawCalibrated)
            }

            let effectiveUsed = min(1.0, max(win.usedFraction, max(pureLocalUsedFrac, calibratedUsedFrac)))
            let resolvedReset: Date? = (configuredDay > 0) ? billingWindow.end : (win.resetAt ?? billingWindow.end)
            return QuotaWindow(
                id: win.id,
                kind: win.kind,
                label: win.label,
                durationSeconds: billingWindow.durationSeconds,
                remainingFraction: max(0.0, 1.0 - effectiveUsed),
                resetAt: resolvedReset,
                detailNote: win.detailNote,
                isHardLimit: win.isHardLimit
            )
        }

        let effectiveSnapshot = AgentQuotaSnapshot(
            agent: snapshot.agent,
            planLabel: snapshot.planLabel,
            status: snapshot.status,
            windows: reconciledWindows,
            recentDropSamples: snapshot.recentDropSamples,
            billingCycle: resolvedBillingCycle ?? snapshot.billingCycle,
            monthlyHistory: snapshot.monthlyHistory,
            statusDetail: snapshot.statusDetail,
            updatedAt: snapshot.updatedAt
        )

        let supply = SupplySynthesizer.synthesize(
            agent: effectiveSnapshot.agent,
            windows: effectiveSnapshot.windows,
            explicitBillingCycle: effectiveSnapshot.billingCycle,
            configuredAnchorDay: configuredDay,
            configuredAnchorMinute: configuredMinute,
            inferredAnchorDay: effectiveSnapshot.monthlyHistory.inferredAnchorDay,
            computeSpec: computeSpec,
            calendar: calendar,
            tokenUsage: tokenUsage,
            now: now
        )

        let isLocationBlocked: Bool = {
            if case .locationBlocked = effectiveSnapshot.status { return true }
            return false
        }()

        guard !effectiveSnapshot.windows.isEmpty, (effectiveSnapshot.status.isHealthyOrUsable || isLocationBlocked) else {
            let regime: SupplyDemandRegime = isLocationBlocked ? .routeRestricted : .blackout
            let blockedRisk: QuotaRiskLevel = isLocationBlocked ? .danger : .caution
            return AgentForecast(
                snapshot: effectiveSnapshot,
                windowForecasts: [],
                supply: supply,
                regime: regime,
                overallRisk: blockedRisk,
                dispatchHeadroomScore: 0.0
            )
        }

        let topology = supply.topology
        let sharedMonthlyWin = effectiveSnapshot.windows.first { $0.kind == .monthly }
        var wForecasts: [WindowForecast] = []
        for win in effectiveSnapshot.windows where win.isHardLimit {
            let role = windowRoleLabel(agent: effectiveSnapshot.agent, window: win, topology: topology)
            let capCU = computeSpec.capacityCU(for: win.kind)
            let empiricalBurn: Double? = (win.kind == .weekly || win.kind == .monthly)
                ? computeEmpiricalBurnPerEffectiveHour(
                    samples: effectiveSnapshot.recentDropSamples,
                    targetKind: win.kind,
                    calendar: calendar,
                    now: now
                )
                : nil
            let wf = evaluateWindow(
                agent: effectiveSnapshot.agent,
                window: win,
                roleLabel: role,
                capacityCU: capCU,
                unitName: computeProfile.unitName,
                empiricalWeeklyBurn: empiricalBurn,
                sharedMonthlyRemaining: sharedMonthlyWin?.remainingFraction,
                calendar: calendar,
                policy: policy,
                now: now
            )
            wForecasts.append(wf)
        }

        let computedRisk = wForecasts.map(\.riskLevel).max() ?? .healthy
        let overallRisk = isLocationBlocked ? max(computedRisk, .danger) : computedRisk

        let burstForecast = wForecasts.first { $0.window.kind == .hourly || $0.window.kind == .daily }
        let reservoirForecasts = wForecasts.filter { $0.window.kind == .weekly || $0.window.kind == .monthly }

        let regime: SupplyDemandRegime = {
            if isLocationBlocked {
                return .routeRestricted
            }
            if wForecasts.contains(where: { $0.riskLevel == .exhausted }) {
                return .blackout
            }
            let allReservoirsComfortable = reservoirForecasts.allSatisfy { rf in
                rf.window.remainingFraction > policy.warnFloor(for: rf.window.kind) * 1.5
                    && rf.window.remainingFraction >= rf.expectedRemainingFraction * 0.85
            }
            if let bf = burstForecast, bf.riskLevel >= .caution, allReservoirsComfortable {
                return .valveThrottled
            }
            if wForecasts.contains(where: { $0.riskLevel >= .caution }) {
                return .deficit
            }
            if reservoirForecasts.contains(where: { $0.riskLevel == .surplus }) {
                return .perishableSurplus
            }
            return .balanced
        }()

        let perishablePriority: Double = {
            guard regime == .perishableSurplus else { return 0.0 }
            return min(supply.primaryReservoirRemainingCU, supply.computeSpec.normalizedWeeklyRateCU) * 0.5
        }()

        // Compute-normalized headroom score: combines immediate burst CU capacity and sustainable reservoir CU/work-hour rate
        let headroomScore: Double = {
            if isLocationBlocked || regime == .blackout {
                return 0.0
            }
            let burstCU = supply.instantBurstDeliverableCU
            let sustainedRateCUPerHour = supply.primaryReservoirRemainingCU / max(supply.primaryReservoirRemainingWorkHours, 6.0)
            var score = burstCU * 0.85 + sustainedRateCUPerHour * 6.5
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
            snapshot: effectiveSnapshot,
            windowForecasts: wForecasts,
            supply: supply,
            regime: regime,
            overallRisk: overallRisk,
            dispatchHeadroomScore: headroomScore,
            perishableBurnPriority: perishablePriority
        )
    }

    private static func windowRoleLabel(agent: AgentKind, window: QuotaWindow, topology: SupplyTopology) -> String {
        if agent == .kimi && topology == .burstValveAndMonthlyCap {
            switch window.kind {
            case .hourly: return "Code \(window.label)阀"
            case .monthly: return "共享月限"
            default: break
            }
        }
        switch window.kind {
        case .hourly:
            return topology == .burstOnly ? "\(window.label)限额" : "\(window.label)突发阀"
        case .daily:
            return "日限额"
        case .weekly:
            return "7d周限"
        case .monthly:
            return "月限额"
        }
    }

    private static func evaluateWindow(
        agent: AgentKind,
        window: QuotaWindow,
        roleLabel: String,
        capacityCU: Double,
        unitName: String,
        empiricalWeeklyBurn: Double?,
        sharedMonthlyRemaining: Double? = nil,
        calendar: WorkScheduleCalendar,
        policy: ForecastPolicyConfig,
        now: Date
    ) -> WindowForecast {
        let hasKnownReset = (window.resetAt != nil)
        let resetAt = window.resetAt ?? now.addingTimeInterval(window.durationSeconds * 0.5)
        let clampedReset = max(resetAt, now.addingTimeInterval(60))
        let cycleStart = clampedReset.addingTimeInterval(-window.durationSeconds)
        let remCU = window.remainingFraction * capacityCU

        let elapsedEff = (hasKnownReset && cycleStart < now) ? calendar.effectiveWorkHours(from: cycleStart, to: now) : 0.0
        let remainingEff = calendar.effectiveWorkHours(from: now, to: clampedReset)
        let totalEff = max(elapsedEff + remainingEff, 0.05)

        let expectedUsed = hasKnownReset ? min(max(elapsedEff / totalEff, 0.0), 1.0) : window.usedFraction
        let expectedRemaining = 1.0 - expectedUsed
        let paceRatio = (hasKnownReset && expectedUsed >= 0.04) ? (window.usedFraction / expectedUsed) : 1.0

        if window.remainingFraction <= 0.005 {
            let resetText = formatResetShort(clampedReset, now: now, timeZone: calendar.config.timeZone)
            let note: String
            if agent == .kimi, window.kind == .hourly, let sharedRem = sharedMonthlyRemaining, sharedRem > 0.05 {
                let sharedPct = Int((sharedRem * 100.0).rounded())
                note = "Kimi Code 5h阀已满 · \(resetText)恢复（Kimi APP无5h限额，共享月限余 \(sharedPct)%）"
            } else {
                note = "\(agent.displayName) \(roleLabel)已断供 · \(resetText)重置（空窗有效工时 \(formatEffHours(remainingEff))）"
            }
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
                summaryNote: note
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
            switch window.kind {
            case .hourly, .daily:
                return true
            case .weekly:
                return window.usedFraction >= 0.20 && (window.usedFraction >= 0.35 || paceRatio >= policy.paceOverburnRatio)
            case .monthly:
                return window.usedFraction >= 0.15 && (window.usedFraction >= 0.35 || paceRatio >= policy.paceOverburnRatio)
            }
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
        targetKind: QuotaWindowKind,
        calendar: WorkScheduleCalendar,
        now: Date
    ) -> Double? {
        let cutoff = now.addingTimeInterval(-6 * 3600)
        let matching = samples.filter { sample in
            sample.windowKind == targetKind
                && sample.timestamp >= cutoff
                && sample.timestamp <= now
                && (sample.startTimestamp ?? sample.timestamp) <= sample.timestamp
        }.sorted { $0.timestamp < $1.timestamp }

        guard let first = matching.first else { return nil }
        // Require either an explicit observed interval start (`startTimestamp`) or >= 2 points
        guard first.startTimestamp != nil || matching.count >= 2 else { return nil }
        let rawStart = first.startTimestamp ?? min(first.timestamp, now.addingTimeInterval(-1800))
        let spanStart = max(cutoff, min(rawStart, now.addingTimeInterval(-900)))
        let effHours = calendar.effectiveWorkHours(from: spanStart, to: now)
        guard effHours >= 0.2 else { return nil }
        let totalDrop = matching.reduce(0.0) { $0 + $1.dropFraction }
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
            let defaultCap = ComputeCapacityProfile.defaultCalibrated.spec(for: agent, planLabel: nil).normalizedWeeklyRateCU
            guard let af = plan.agentForecasts.first(where: { $0.snapshot.agent == agent }) else {
                return MenuBarArcSpec(state: .inactive, capacityCU: defaultCap, fillFraction: 0.0)
            }
            let capCU = af.supply.computeSpec.normalizedWeeklyRateCU
            if !af.snapshot.status.isHealthyOrUsable && af.snapshot.windows.isEmpty {
                if case .locationBlocked = af.snapshot.status {
                    return MenuBarArcSpec(state: .exhausted, capacityCU: capCU, fillFraction: 0.0)
                }
                return MenuBarArcSpec(state: .inactive, capacityCU: capCU, fillFraction: 0.0)
            }

            let tightFraction = af.snapshot.tightestHardWindow?.remainingFraction ?? af.supply.primaryReservoirRemainingFraction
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
