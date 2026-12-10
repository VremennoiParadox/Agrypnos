import XCTest
import AgrypnosCore
@testable import AgrypnosMac

/// Sleep panel wakes only a panel it put to sleep. A display macOS idled stays dark.
@MainActor
final class PanelWakeTests: XCTestCase {
    private func sleepPanelFixture() -> RuntimeFixture {
        let f = RuntimeFixture()
        f.runtime.engine.preferences.panelPowerMode = .displaySleep
        f.runtime.engine.preferences.notifEnabled = false
        return f
    }

    func testLidOpenWatchEndDoesNotWakeADisplayAgrypnosNeverSlept() {
        let f = sleepPanelFixture()
        f.lidClosed = false
        f.runtime.setEngaged(true)
        f.runtime.setEngaged(false)
        XCTAssertEqual(f.panelSleepRequests, 0)
        XCTAssertEqual(f.displayWakes, 0)
    }

    func testLidOpenAfterPanelSleepWakesItOnce() {
        let f = sleepPanelFixture()
        f.lidClosed = false
        f.runtime.setEngaged(true)
        f.lidClosed = true
        f.runtime.apply(f.runtime.engine.observeLid(closed: true, now: Date()))
        f.runtime.apply(f.runtime.engine.observeLid(closed: true, now: Date().addingTimeInterval(1)))
        XCTAssertEqual(f.panelSleepRequests, 1)
        f.lidClosed = false
        f.runtime.apply(f.runtime.engine.observeLid(closed: false, now: Date().addingTimeInterval(2)))
        XCTAssertEqual(f.displayWakes, 1)
        f.runtime.setEngaged(false)
        XCTAssertEqual(f.displayWakes, 1, "the panel is already awake; no second pulse")
    }
}
