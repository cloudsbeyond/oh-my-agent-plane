import Foundation

public struct RecordedWindowPoint: Codable, Equatable, Sendable {
    public let agent: AgentKind
    public let windowId: String
    public let windowKind: QuotaWindowKind?
    public let timestamp: Date
    public let remainingFraction: Double
    public let resetAt: Date?

    public init(
        agent: AgentKind,
        windowId: String,
        windowKind: QuotaWindowKind? = nil,
        timestamp: Date,
        remainingFraction: Double,
        resetAt: Date?
    ) {
        self.agent = agent
        self.windowId = windowId
        self.windowKind = windowKind
        self.timestamp = timestamp
        self.remainingFraction = remainingFraction
        self.resetAt = resetAt
    }
}

public enum QuotaHistoryTracker {
    /// Updates rolling 6-hour observation points per reservoir window (`.weekly` and `.monthly` tracked independently),
    /// enriching snapshots with interval-accurate `BurnSample`s (`startTimestamp -> timestamp`) free of cross-window or sleep-wake spikes.
    public static func enrichAndRecord(
        snapshots: [AgentQuotaSnapshot],
        priorPoints: [RecordedWindowPoint],
        now: Date = Date()
    ) -> (
        enriched: [AgentQuotaSnapshot],
        updatedPoints: [RecordedWindowPoint]
    ) {
        let pointCutoff = now.addingTimeInterval(-6 * 3600)
        var retainedPoints = priorPoints.filter { $0.timestamp >= pointCutoff && $0.timestamp <= now }

        var enrichedSnapshots: [AgentQuotaSnapshot] = []
        for snap in snapshots {
            var newPointsForAgent: [RecordedWindowPoint] = []
            var intervalSamples: [BurnSample] = []

            for win in snap.windows where win.kind == .weekly || win.kind == .monthly {
                let currentPoint = RecordedWindowPoint(
                    agent: snap.agent,
                    windowId: win.id,
                    windowKind: win.kind,
                    timestamp: now,
                    remainingFraction: win.remainingFraction,
                    resetAt: win.resetAt
                )
                newPointsForAgent.append(currentPoint)

                let series = (retainedPoints.filter { $0.agent == snap.agent && $0.windowId == win.id } + [currentPoint])
                    .sorted { $0.timestamp < $1.timestamp }
                if series.count >= 2 {
                    for idx in 1..<series.count {
                        let prev = series[idx - 1]
                        let curr = series[idx]
                        guard curr.timestamp > prev.timestamp else { continue }
                        // Skip across window resets where resetAt shifted by > 2 hours
                        if let pr = prev.resetAt, let cr = curr.resetAt, abs(cr.timeIntervalSince(pr)) > 7200 {
                            continue
                        }
                        if curr.remainingFraction < prev.remainingFraction {
                            let drop = prev.remainingFraction - curr.remainingFraction
                            if drop > 0.0005 {
                                intervalSamples.append(BurnSample(
                                    startTimestamp: prev.timestamp,
                                    timestamp: curr.timestamp,
                                    dropFraction: drop,
                                    windowKind: win.kind
                                ))
                            }
                        }
                    }
                }
            }

            let mergedSamples = intervalSamples.isEmpty ? snap.recentDropSamples : intervalSamples
            retainedPoints.append(contentsOf: newPointsForAgent)
            enrichedSnapshots.append(AgentQuotaSnapshot(
                agent: snap.agent,
                planLabel: snap.planLabel,
                status: snap.status,
                windows: snap.windows,
                recentDropSamples: mergedSamples,
                billingCycle: snap.billingCycle,
                monthlyHistory: snap.monthlyHistory,
                statusDetail: snap.statusDetail,
                updatedAt: snap.updatedAt
            ))
        }

        return (enrichedSnapshots, retainedPoints)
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
