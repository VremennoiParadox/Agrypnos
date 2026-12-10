import XCTest
@testable import AgrypnosCore

final class WatchTickProbeTests: XCTestCase {
    func testWatchOffSkipsSafetyAndAgentWalks() {
        let probe = WatchTickProbe.needed(engaged: false)
        XCTAssertEqual(probe, .none)
        XCTAssertFalse(probe.probesSafety)
        XCTAssertFalse(probe.probesAgents)
        XCTAssertFalse(probe.probesKernelHold)
    }

    func testArmedWalksLocalBusySignals() {
        let probe = WatchTickProbe.needed(engaged: true)
        XCTAssertEqual(probe, .safetyAndAgents)
        XCTAssertTrue(probe.probesAgents)
        XCTAssertTrue(probe.probesSafety)
    }

    func testLeftoverKernelReadIsSlowerThanTheFiveSecondTick() {
        XCTAssertEqual(WatchTickProbe.leftoverKernelIdleTicks, 12)
        XCTAssertGreaterThan(
            WatchTickProbe.leftoverKernelInterval,
            5
        )
    }

    func testLeftoverKernelReconcileSkipsWhileHoldingForIdlePost() {
        XCTAssertFalse(
            WatchTickProbe.leftoverReconcileDue(idleTicks: 11, holdingForIdlePost: false)
        )
        XCTAssertTrue(
            WatchTickProbe.leftoverReconcileDue(idleTicks: 12, holdingForIdlePost: false)
        )
        XCTAssertFalse(
            WatchTickProbe.leftoverReconcileDue(idleTicks: 12, holdingForIdlePost: true)
        )
        XCTAssertFalse(
            WatchTickProbe.leftoverReconcileDue(idleTicks: 99, holdingForIdlePost: true)
        )
    }
}
