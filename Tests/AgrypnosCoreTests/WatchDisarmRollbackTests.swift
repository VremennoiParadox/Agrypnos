import XCTest
@testable import AgrypnosCore

final class WatchDisarmRollbackTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 10_000)

    func testRollbackUsesLidFromDisengageNotTheZeroedEngineFlag() {
        var prefs = UserPreferences.default
        prefs.applyBrightnessFloor = true
        prefs.keyboardBacklightOff = true
        prefs.panelPowerMode = .floor
        var engine = WatchEngine(preferences: prefs)
        _ = engine.userSetEngaged(true, now: t0, lidClosed: true)
        XCTAssertTrue(engine.lidCloseConfirmed)

        let commands = engine.userSetEngaged(false, now: t0.addingTimeInterval(1), lidClosed: true)
        XCTAssertTrue(commands.contains(.requestSleep))
        XCTAssertFalse(engine.lidClosed)
        XCTAssertFalse(engine.lidCloseConfirmed)

        // Runtime used to pass engine.lidClosed after reset (false). Rollback must ignore that.
        let rollback = engine.rollbackDisarmFailure(now: t0.addingTimeInterval(2), lidClosed: false)
        XCTAssertTrue(engine.engaged)
        XCTAssertTrue(engine.lidCloseConfirmed)
        XCTAssertTrue(rollback.contains(.engage))
        XCTAssertTrue(rollback.contains(.applyBrightnessFloor))
        XCTAssertTrue(rollback.contains(.requestKeyboardBacklightOff))
        XCTAssertTrue(rollback.contains(.assertSleepDisabled))
    }

    func testRollbackWithOpenLidDoesNotReissueClosedHygiene() {
        var engine = WatchEngine(preferences: .default)
        _ = engine.userSetEngaged(true, now: t0, lidClosed: false)
        _ = engine.userSetEngaged(false, now: t0.addingTimeInterval(1), lidClosed: false)
        let rollback = engine.rollbackDisarmFailure(now: t0.addingTimeInterval(2), lidClosed: false)
        XCTAssertTrue(engine.engaged)
        XCTAssertFalse(engine.lidCloseConfirmed)
        XCTAssertFalse(rollback.contains(.applyBrightnessFloor))
        XCTAssertFalse(rollback.contains(.requestDisplaySleep))
    }

    func testLeftoverRollbackKeepsNonUserForcedSessionSoLPMStillEndsWatch() {
        var engine = WatchEngine(preferences: .default)
        _ = engine.adoptLeftoverKernel(now: t0)
        XCTAssertFalse(engine.userForcedThisSession)
        XCTAssertTrue(engine.leftoverAdopted)
        let lpm = SafetyInputs(
            batteryPercent: 50,
            onBatteryDischarging: true,
            thermalSerious: false,
            lowPowerMode: true
        )
        XCTAssertEqual(
            engine.tick(now: t0.addingTimeInterval(1), safety: lpm, agents: AgentSnapshot(reports: [])),
            [.disengage(.lowPowerMode)]
        )
        _ = engine.rollbackDisarmFailure(now: t0.addingTimeInterval(2), lidClosed: false)
        XCTAssertTrue(engine.engaged)
        XCTAssertFalse(engine.userForcedThisSession)
        XCTAssertTrue(engine.leftoverAdopted)
        XCTAssertEqual(
            engine.tick(now: t0.addingTimeInterval(3), safety: lpm, agents: AgentSnapshot(reports: [])),
            [.disengage(.lowPowerMode)]
        )
    }

    private let safe = SafetyInputs(batteryPercent: 80, onBatteryDischarging: false,
                                    thermalSerious: false, lowPowerMode: false)

    private func agents(busy: Bool) -> AgentSnapshot {
        AgentSnapshot(reports: [AgentReport(kind: .claudeCode, processRunning: true, cpuBusy: busy,
                                            recentSessionWrite: false, isBusy: busy)])
    }

    /// Ticks every 5 s with idle agents until the watch ends. Nil when it never ends.
    private func ticksUntilEnd(_ engine: inout WatchEngine, from start: Date, limit: TimeInterval) -> DisengageReason? {
        var now = start
        while now.timeIntervalSince(start) < limit {
            now += 5
            for case .disengage(let reason) in engine.tick(now: now, safety: safe, agents: agents(busy: false)) {
                return reason
            }
        }
        return nil
    }

    func testAgentsWatchEndsAgainAfterAFailedClearRollsBack() {
        var prefs = UserPreferences.default
        prefs.duration = .untilAgentsSettle
        var engine = WatchEngine(preferences: prefs)
        _ = engine.userSetEngaged(true, now: t0)
        _ = engine.tick(now: t0, safety: safe, agents: agents(busy: true))
        XCTAssertEqual(ticksUntilEnd(&engine, from: t0, limit: 3600), .agentsSettled)

        _ = engine.rollbackDisarmFailure(now: t0.addingTimeInterval(400))
        XCTAssertTrue(engine.settle.sawBusy, "busy seen this arm survives the rollback")
        XCTAssertEqual(ticksUntilEnd(&engine, from: t0.addingTimeInterval(400), limit: 3600), .agentsSettled)
    }

    func testRolledBackAutoOnWatchStillEndsQuietly() {
        var prefs = UserPreferences.default
        prefs.duration = .untilAgentsSettle
        prefs.autoArmWhenBusy = true
        var engine = WatchEngine(preferences: prefs)
        _ = engine.autoArm(now: t0)
        XCTAssertEqual(ticksUntilEnd(&engine, from: t0, limit: 3600), .agentsSettled)
        _ = engine.rollbackDisarmFailure(now: t0.addingTimeInterval(400))
        XCTAssertTrue(engine.autoArmed)
        XCTAssertEqual(ticksUntilEnd(&engine, from: t0.addingTimeInterval(400), limit: 3600), .agentsSettled)
        XCTAssertTrue(engine.lastEndQuiet)
    }
}
