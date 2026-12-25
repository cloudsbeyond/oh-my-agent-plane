import Foundation

public struct RecordedWindowPoint: Codable, Equatable, Sendable {
    public let agent: AgentKind
    public let windowId: String
    public let timestamp: Date
    public let remainingFraction: Double
    public let resetAt: Date?

    public init(agent: AgentKind, windowId: String, timestamp: Date, remainingFraction: Double, resetAt: Date?) {
        self.agent = agent
        self.windowId = windowId
        self.timestamp = timestamp
        self.remainingFraction = remainingFraction
        self.resetAt = resetAt
    }
}

public struct PersistedWeeklyCycleEntry: Codable, Equatable, Sendable {
    public let agent: AgentKind
    public let resetBucket: Int
    public let resetAt: Date
    public let peakUsedFraction: Double

    public init(agent: AgentKind, resetBucket: Int, resetAt: Date, peakUsedFraction: Double) {
        self.agent = agent
        self.resetBucket = resetBucket
        self.resetAt = resetAt
        self.peakUsedFraction = min(max(peakUsedFraction, 0.0), 1.0)
    }
}

public enum QuotaHistoryTracker {
    /// Updates rolling 6-hour observation points + monthly weekly-cycle peak ledger, enriching snapshots
    /// with empirical burn samples and persisted monthly settled consumption.
    public static func enrichAndRecord(
        snapshots: [AgentQuotaSnapshot],
        priorPoints: [RecordedWindowPoint],
        priorCycles: [PersistedWeeklyCycleEntry] = [],
        now: Date = Date()
    ) -> (
        enriched: [AgentQuotaSnapshot],
        updatedPoints: [RecordedWindowPoint],
        updatedCycles: [PersistedWeeklyCycleEntry]
    ) {
        let pointCutoff = now.addingTimeInterval(-6 * 3600)
        var retainedPoints = priorPoints.filter { $0.timestamp >= pointCutoff && $0.timestamp <= now }

        let cycleCutoff = now.addingTimeInterval(-40 * 86_400)
        var cycleMap: [String: PersistedWeeklyCycleEntry] = [:]
        for entry in priorCycles where entry.resetAt >= cycleCutoff {
            cycleMap["\(entry.agent.rawValue):\(entry.resetBucket)"] = entry
        }

        var enrichedSnapshots: [AgentQuotaSnapshot] = []
        for snap in snapshots {
            var newPointsForAgent: [RecordedWindowPoint] = []
            var activeBucket: Int?

            for win in snap.windows where win.kind == .weekly {
                newPointsForAgent.append(RecordedWindowPoint(
                    agent: snap.agent,
                    windowId: win.id,
                    timestamp: now,
                    remainingFraction: win.remainingFraction,
                    resetAt: win.resetAt
                ))
                if let rDate = win.resetAt {
                    let bucket = Int((rDate.timeIntervalSince1970 / 7200.0).rounded())
                    activeBucket = bucket
                    let key = "\(snap.agent.rawValue):\(bucket)"
                    let peak = max(cycleMap[key]?.peakUsedFraction ?? 0.0, win.usedFraction)
                    cycleMap[key] = PersistedWeeklyCycleEntry(
                        agent: snap.agent,
                        resetBucket: bucket,
                        resetAt: rDate,
                        peakUsedFraction: peak
                    )
                }
            }

            var mergedSamples = snap.recentDropSamples
            if mergedSamples.isEmpty,
               let weekly = snap.windows.first(where: { $0.kind == .weekly })
            {
                let series = (retainedPoints.filter { $0.agent == snap.agent && $0.windowId == weekly.id } + newPointsForAgent)
                    .sorted { $0.timestamp < $1.timestamp }
                if series.count >= 2 {
                    for idx in 1..<series.count {
                        let prev = series[idx - 1]
                        let curr = series[idx]
                        if curr.remainingFraction < prev.remainingFraction {
                            let drop = prev.remainingFraction - curr.remainingFraction
                            if drop > 0.0005 {
                                mergedSamples.append(BurnSample(timestamp: curr.timestamp, dropFraction: drop))
                            }
                        }
                    }
                }
            }

            // Merge persisted completed weekly cycles inside active billingCycle if native history didn't already supply higher figures
            var mergedHistory = snap.monthlyHistory
            if let billing = snap.billingCycle {
                var persistedConsumed = 0.0
                var persistedExpired = 0.0
                for entry in cycleMap.values where entry.agent == snap.agent {
                    if let activeBucket, abs(entry.resetBucket - activeBucket) <= 1 {
                        continue
                    }
                    if entry.resetAt > billing.start && entry.resetAt <= now {
                        persistedConsumed += entry.peakUsedFraction
                        persistedExpired += max(0.0, 1.0 - entry.peakUsedFraction)
                    }
                }
                if persistedConsumed > mergedHistory.settledWeeklyPoolsConsumed {
                    mergedHistory = ObservedMonthlyHistory(
                        inferredAnchorDay: mergedHistory.inferredAnchorDay,
                        settledWeeklyPoolsConsumed: persistedConsumed,
                        settledWeeklyPoolsExpired: max(mergedHistory.settledWeeklyPoolsExpired, persistedExpired),
                        activeDaysInCycle: mergedHistory.activeDaysInCycle
                    )
                }
            }

            retainedPoints.append(contentsOf: newPointsForAgent)
            enrichedSnapshots.append(AgentQuotaSnapshot(
                agent: snap.agent,
                planLabel: snap.planLabel,
                status: snap.status,
                windows: snap.windows,
                recentDropSamples: mergedSamples,
                billingCycle: snap.billingCycle,
                monthlyHistory: mergedHistory,
                statusDetail: snap.statusDetail,
                updatedAt: snap.updatedAt
            ))
        }

        return (enrichedSnapshots, retainedPoints, Array(cycleMap.values))
    }
}

public struct PersistedAlertSnapshot: Codable, Equatable, Sendable {
    public let egress: EgressSnapshot
    public let riskyWindowKeys: Set<String>

    public init(egress: EgressSnapshot, riskyWindowKeys: Set<String> = []) {
        self.egress = egress
        self.riskyWindowKeys = riskyWindowKeys
    }
}
