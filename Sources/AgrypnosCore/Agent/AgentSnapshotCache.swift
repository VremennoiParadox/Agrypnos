import Foundation

/// Reuse the last Agents probe for `/status` and a late tick. One poll window.
public struct AgentSnapshotCache: Equatable, Sendable {
    public static let reuseWindow: TimeInterval = 5

    public var snapshot: AgentSnapshot?
    public var capturedAt: Date?
    public var included: Set<AgentKind>?
    /// Same persisted I3 key as `UserPreferences.countTerminalSessionsAsBusy`.
    public var countTerminalSessionsAsBusy: Bool?

    public init() {
        snapshot = nil
        capturedAt = nil
        included = nil
        countTerminalSessionsAsBusy = nil
    }

    public mutating func store(
        _ snapshot: AgentSnapshot,
        included: Set<AgentKind>,
        countTerminalSessionsAsBusy: Bool = false,
        at now: Date
    ) {
        self.snapshot = snapshot
        self.included = included
        self.countTerminalSessionsAsBusy = countTerminalSessionsAsBusy
        capturedAt = now
    }

    public func reusable(
        at now: Date,
        included: Set<AgentKind>,
        countTerminalSessionsAsBusy: Bool = false
    ) -> AgentSnapshot? {
        guard let snapshot, let capturedAt, let stored = self.included,
              let storedTerminals = self.countTerminalSessionsAsBusy
        else { return nil }
        guard stored == included else { return nil }
        guard storedTerminals == countTerminalSessionsAsBusy else { return nil }
        let age = now.timeIntervalSince(capturedAt)
        guard age >= 0, age < Self.reuseWindow else { return nil }
        return snapshot
    }

    /// Hot CPU processes at the last check, for the two-checks rule. Empty once that check is too old.
    public func cpuHotPIDs(at now: Date) -> Set<Int> {
        guard let snapshot, let capturedAt else { return [] }
        let age = now.timeIntervalSince(capturedAt)
        guard age >= 0, age <= AgentSettleTracker.maximumObservationGap else { return [] }
        return snapshot.cpuHotPIDs
    }

    public mutating func invalidate() {
        snapshot = nil
        capturedAt = nil
        included = nil
        countTerminalSessionsAsBusy = nil
    }
}
