import XCTest
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class QuitHygieneTests: XCTestCase {
    private func armedClosed(_ f: RuntimeFixture) {
        f.runtime.ownsWakeHold = true
        f.lidClosed = true
        f.kernelHeld = true
        f.runtime.engine.preferences.notifEnabled = false
        f.runtime.engine.preferences.duration = .indefinite
        let start = Date()
        _ = f.runtime.engine.userSetEngaged(true, now: start, lidClosed: false)
        _ = f.runtime.engine.observeLid(closed: true, now: start)
        _ = f.runtime.engine.observeLid(closed: true, now: start.addingTimeInterval(LidCloseConfirm.pulseInterval))
        XCTAssertTrue(f.runtime.engine.lidCloseConfirmed)
    }

    /// Restart, logout, or shutdown quits apps too. A sleep request then would stall it until the lid opens.
    func testPowerOffQuitClearsTheHoldWithoutSleeping() {
        let f = RuntimeFixture()
        armedClosed(f)
        f.runtime.systemPoweringOff = true
        f.runtime.prepareForTermination()
        XCTAssertEqual(f.sleepRequests, 0)
        XCTAssertFalse(f.kernelHeld)
    }

    /// Nothing runs at wake after a quit, so the floor and keyboard come back before the Mac sleeps.
    func testQuitWithTheLidClosedRestoresBeforeSleeping() {
        let f = RuntimeFixture()
        var panel = 0.8
        var writes: [Double] = []
        f.runtime.hygieneDevices = HygieneDevices(canSetBrightness: { true }, brightness: { panel },
            setBrightness: { panel = $0; writes.append($0) }, keyboard: { nil }, setKeyboard: { _ in }, wakeDisplay: {})
        f.runtime.engine.preferences.panelPowerMode = .floor
        f.runtime.engine.preferences.applyBrightnessFloor = true
        f.runtime.recaptureOpenLidHygiene()
        armedClosed(f)
        f.runtime.apply([.applyBrightnessFloor])
        XCTAssertNotEqual(panel, 0.8)

        f.runtime.prepareForTermination()
        XCTAssertEqual(f.sleepRequests, 1)
        XCTAssertEqual(panel, 0.8)
        XCTAssertFalse(f.runtime.wakeRestorePending)
    }

    /// `pmset -g` has no SleepDisabled line on a Mac where it was never set, and a new user has no grant yet.
    func testFirstQuitOnACleanMacDoesNotWarnAboutAHoldThatNeverExisted() {
        let f = RuntimeFixture()
        f.runtime.ownsWakeHold = true
        f.kernelUnknown = true
        f.grantMissing = true
        f.runtime.prepareForTermination()
        XCTAssertEqual(f.messages, [])
    }

    func testQuitStillClearsItsOwnHoldWhenPmsetIsUnreadable() {
        let f = RuntimeFixture()
        f.runtime.ownsWakeHold = true
        f.runtime.store.wakeHoldOwned = true
        f.kernelUnknown = true
        f.runtime.prepareForTermination()
        XCTAssertFalse(f.kernelHeld)
    }
}
