import XCTest
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class KernelFailureTests: XCTestCase {
    func testAlreadyOffInboundDisarmReportsFailedClearWithoutSleeping() {
        let f = RuntimeFixture()
        f.kernelWriteSucceeds = false
        _ = f.runtime.engine.observeLid(closed: true, now: Date().addingTimeInterval(-1))
        _ = f.runtime.engine.observeLid(closed: true, now: Date())
        XCTAssertEqual(f.runtime.applyDiscordDisarm(), TelegramInboundCopy.disarmFailed)
        XCTAssertEqual(f.sleepRequests, 0)
        XCTAssertTrue(f.kernelHeld)
    }

    func testUnknownReadCannotReportDisarmSuccess() {
        let f = RuntimeFixture()
        f.kernelUnknown = true
        XCTAssertEqual(f.runtime.applyDiscordDisarm(), TelegramInboundCopy.disarmFailed)
        XCTAssertEqual(f.sleepRequests, 0)
    }

    func testFailedReassertionStopsPanelSleepAndEndsUnprotectedWatch() {
        let f = RuntimeFixture()
        f.runtime.engine.preferences.panelPowerMode = .displaySleep
        _ = f.runtime.engine.userSetEngaged(true, now: Date(), lidClosed: true)
        f.kernelHeld = false
        f.kernelWriteSucceeds = false
        f.runtime.apply([.assertSleepDisabled, .requestDisplaySleep])
        XCTAssertEqual(f.panelSleepRequests, 0)
        XCTAssertFalse(f.runtime.engaged)
        XCTAssertEqual(f.runtime.preferences.lastWatchEnd?.reason, .wakeHoldFailed)
        XCTAssertFalse(f.messages.isEmpty)
    }

    func testUnreadableHoldIsNotRewrittenAndWatchStays() {
        let f = RuntimeFixture()
        _ = f.runtime.engine.userSetEngaged(true, now: Date(), lidClosed: false)
        f.kernelUnknown = true
        var writes: [Bool] = []
        f.kernelWriteHook = { writes.append($0) }
        f.runtime.apply([.assertSleepDisabled])
        XCTAssertEqual(writes, [], "An unreadable pmset is not a cleared hold")
        XCTAssertTrue(f.kernelHeld)
        XCTAssertTrue(f.runtime.engine.engaged)
        XCTAssertNil(f.runtime.preferences.lastWatchEnd)
    }

    func testUnknownArmReadbackUndoesSetAndStaysArmedWhenClearUnconfirmed() {
        let f = RuntimeFixture()
        _ = f.runtime.engine.userSetEngaged(true, now: Date(), lidClosed: false)
        f.kernelHeld = false
        var writes: [Bool] = []
        f.kernelWriteHook = { writes.append($0); if $0 { f.kernelUnknown = true } }
        f.runtime.apply([.assertSleepDisabled])
        XCTAssertEqual(writes.first, true)
        XCTAssertTrue(writes.contains(false))
        XCTAssertTrue(f.runtime.engine.engaged)
        XCTAssertNil(f.runtime.preferences.lastWatchEnd)
    }

    func testUnknownLeftoverReconcileClearsWithoutAdopting() {
        let f = RuntimeFixture()
        XCTAssertFalse(f.runtime.engine.engaged)
        f.kernelHeld = true
        f.kernelUnknown = true
        f.runtime.store.wakeHoldOwned = true
        f.runtime.reconcileKernel(preferClearLeftover: true)
        XCTAssertFalse(f.runtime.engine.engaged)
        XCTAssertFalse(f.runtime.engine.leftoverAdopted)
        XCTAssertFalse(f.kernelHeld)
    }

    /// Nobody is at the Mac to answer an admin prompt, and the modal would stall every other bot reply.
    func testInboundArmNeverRunsTheGrantInstaller() {
        let fixture = RuntimeFixture()
        fixture.kernelHeld = false
        fixture.grantMissing = true
        fixture.runtime.applyTelegramArm(token: nil, chatId: nil)
        XCTAssertEqual(fixture.runtime.applyDiscordArm(), TelegramInboundCopy.armNeedsGrant)
        XCTAssertEqual(fixture.grantInstalls, 0)
        XCTAssertFalse(fixture.runtime.engaged)
        XCTAssertTrue(fixture.messages.contains(AgrypnosCopy.grantMissing))
        fixture.runtime.setEngaged(true)
        XCTAssertEqual(fixture.grantInstalls, 1)
    }

    /// Only a missing grant gets the grant sentence. Any other arm failure keeps the plain reply.
    func testInboundArmFailureWithTheGrantInPlaceKeepsThePlainReply() {
        let fixture = RuntimeFixture()
        fixture.kernelHeld = false
        fixture.kernelWriteSucceeds = false
        XCTAssertEqual(fixture.runtime.applyDiscordArm(), TelegramInboundCopy.armFailed)
        XCTAssertFalse(fixture.runtime.engaged)
    }
}

@MainActor
final class GrantPromptReentryTests: XCTestCase {
    /// The grant alert runs a modal loop that still handles the hotkey. A second press must not stack
    /// a second alert or admin prompt on the first.
    func testHotkeyDuringTheGrantPromptDoesNotOpenASecondOne() {
        let fixture = RuntimeFixture()
        fixture.grantMissing = true
        var installs = 0
        fixture.runtime.installGrant = { [unowned fixture] in
            installs += 1
            fixture.runtime.setEngaged(true)
            return false
        }
        fixture.runtime.setEngaged(true)
        XCTAssertEqual(installs, 1)
        XCTAssertFalse(fixture.runtime.engine.engaged)
    }
}

/// Human decision 2026-12-10: Agrypnos clears only a wake hold it set itself.
@MainActor
final class WakeHoldOwnershipTests: XCTestCase {
    func testAHoldAgrypnosDidNotSetIsLeftAlone() {
        let f = RuntimeFixture()
        f.kernelHeld = true
        f.runtime.reconcileKernel(preferClearLeftover: true)
        XCTAssertTrue(f.kernelHeld, "someone's own pmset disablesleep 1 stays")
        XCTAssertFalse(f.runtime.engine.engaged)
    }

    func testItsOwnLeftoverIsStillCleared() {
        let f = RuntimeFixture()
        f.kernelHeld = true
        f.runtime.store.wakeHoldOwned = true
        f.runtime.reconcileKernel(preferClearLeftover: true)
        XCTAssertFalse(f.kernelHeld)
        XCTAssertFalse(f.runtime.store.wakeHoldOwned)
    }

    func testArmingRecordsOwnershipAndTurningOffReleasesIt() {
        let f = RuntimeFixture()
        f.lidClosed = false
        f.runtime.setEngaged(true)
        XCTAssertTrue(f.runtime.store.wakeHoldOwned)
        f.runtime.setEngaged(false)
        XCTAssertFalse(f.runtime.store.wakeHoldOwned)
    }

    /// `sudo pmset` can time out after it already set the hold. A failed arm must not leave it on.
    func testArmThatReportsFailureAfterSettingTheHoldClearsIt() {
        let f = RuntimeFixture()
        f.kernelHeld = false
        f.kernelSetTimesOut = true
        f.runtime.setEngaged(true)
        XCTAssertFalse(f.runtime.engaged)
        XCTAssertFalse(f.kernelHeld)
    }

    func testFailedArmLeavesAHoldThatWasAlreadyOn() {
        let f = RuntimeFixture()
        f.kernelHeld = true
        f.kernelSetTimesOut = true
        f.runtime.setEngaged(true)
        XCTAssertFalse(f.runtime.engaged)
        XCTAssertTrue(f.kernelHeld, "someone's own pmset disablesleep 1 stays")
    }
}
