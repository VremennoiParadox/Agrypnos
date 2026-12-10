import XCTest
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class TelegramInboundWakeMissRuntimeTests: XCTestCase {
    private func fixture() -> RuntimeFixture {
        let fixture = RuntimeFixture()
        fixture.notifSecrets = NotifSecrets(
            telegramBotToken: "123:token",
            telegramChatId: "99"
        )
        fixture.runtime.inboundPoller.runtime = fixture.runtime
        fixture.runtime.engine.preferences.telegramInboundEnabled = true
        return fixture
    }

    func testLiveFinishStillArms() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(TelegramInboundCursor(offset: 40, seeded: true))
        XCTAssertFalse(fixture.runtime.engine.engaged)

        fixture.runtime.finishTelegramInboundPoll(
            generation: 0,
            fetchedToken: "123:token",
            cursor: TelegramInboundCursor(offset: 40, seeded: true),
            updates: [TelegramInboundUpdate(updateId: 41, chatId: "99", text: "/arm")]
        )

        XCTAssertTrue(fixture.runtime.engine.engaged)
        let saved = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertTrue(saved.seeded)
        XCTAssertFalse(saved.wakeMiss)
        XCTAssertEqual(saved.offset, 42)
        XCTAssertEqual(saved.drain, .live)
    }

    func testWillSleepBumpsGenerationSoInFlightFinishDoesNotSeedOrEngage() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(TelegramInboundCursor(offset: 40, seeded: true))
        _ = fixture.runtime.engine.userSetEngaged(true, now: Date(), lidClosed: false)
        XCTAssertTrue(fixture.runtime.engine.engaged)
        XCTAssertTrue(fixture.runtime.inboundPoller.accepts(generation: 0))

        fixture.runtime.noteMacWillSleep()
        fixture.runtime.finishTelegramInboundPoll(
            generation: 0,
            fetchedToken: "123:token",
            cursor: TelegramInboundCursor(offset: 40, seeded: true),
            updates: [TelegramInboundUpdate(updateId: 41, chatId: "99", text: "/disarm")]
        )

        XCTAssertFalse(fixture.runtime.inboundPoller.accepts(generation: 0))
        XCTAssertTrue(fixture.runtime.engine.engaged)
        XCTAssertEqual(fixture.sleepRequests, 0)
        let saved = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertFalse(saved.seeded)
        XCTAssertTrue(saved.wakeMiss)
        XCTAssertEqual(saved.offset, 40)
    }

    func testSleepHoldDoesNotStartLeftoverDrain() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(TelegramInboundCursor(offset: 40, seeded: true))
        fixture.runtime.noteMacWillSleep()
        defer { fixture.runtime.inboundPoller.stop() }

        fixture.runtime.inboundPoller.sync()

        let saved = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertFalse(saved.seeded)
        XCTAssertTrue(saved.wakeMiss)
        XCTAssertEqual(saved.offset, 40)
        XCTAssertEqual(saved.drain, .wakeMiss)
    }

    func testStoredWakeMissFinishDoesNotSaveFetchedLiveAckOrArm() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(
            TelegramInboundCursor(offset: 40, seeded: false, wakeMiss: true)
        )

        fixture.runtime.finishTelegramInboundPoll(
            generation: 0,
            fetchedToken: "123:token",
            cursor: TelegramInboundCursor(offset: 40, seeded: true),
            updates: [TelegramInboundUpdate(updateId: 41, chatId: "99", text: "/arm")]
        )

        XCTAssertFalse(fixture.runtime.engine.engaged)
        let saved = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertFalse(saved.seeded)
        XCTAssertTrue(saved.wakeMiss)
        XCTAssertEqual(saved.offset, 42)
        XCTAssertEqual(saved.drain, .wakeMiss)
    }

    func testPostWakeDrainPromotesWithoutApplying() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(
            TelegramInboundCursor(offset: 40, seeded: false, wakeMiss: true)
        )
        fixture.runtime.inboundPoller.armPostWakePromotion()

        fixture.runtime.finishTelegramInboundPoll(
            generation: 0,
            fetchedToken: "123:token",
            cursor: TelegramInboundCursor(offset: 40, seeded: false, wakeMiss: true),
            updates: [TelegramInboundUpdate(updateId: 41, chatId: "99", text: "/arm")]
        )

        XCTAssertFalse(fixture.runtime.engine.engaged)
        let saved = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertTrue(saved.seeded)
        XCTAssertFalse(saved.wakeMiss)
        XCTAssertEqual(saved.offset, 42)
        XCTAssertEqual(saved.drain, .live)
    }

    /// The app died while the Mac slept, so no wake promoted the stored wake-miss. A cold start
    /// drains once, then goes live. It must not answer "Missed while asleep" to everything after.
    func testColdStartWithStoredWakeMissGoesLiveAfterOneDrain() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(
            TelegramInboundCursor(offset: 40, seeded: false, wakeMiss: true)
        )
        fixture.runtime.beginTelegramInboundPollSession()
        let drained = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertEqual(drained.drain, .wakeMiss)

        fixture.runtime.finishTelegramInboundPoll(
            generation: 0, fetchedToken: "123:token", cursor: drained,
            updates: [TelegramInboundUpdate(updateId: 41, chatId: "99", text: "/arm")]
        )
        XCTAssertFalse(fixture.runtime.engine.engaged)
        let live = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertEqual(live.drain, .live)
        XCTAssertEqual(live.offset, 42)

        fixture.runtime.finishTelegramInboundPoll(
            generation: 0, fetchedToken: "123:token", cursor: live,
            updates: [TelegramInboundUpdate(updateId: 42, chatId: "99", text: "/arm")]
        )
        XCTAssertTrue(fixture.runtime.engine.engaged)
    }

    /// Telegram returns at most 100 updates per call. A full drain batch may have more behind it,
    /// so the next poll must still drain. Otherwise update 141 would run live on wake.
    func testFullWakeMissBatchKeepsDrainingUntilAShortBatch() {
        let fixture = fixture()
        fixture.runtime.store.saveTelegramInboundCursor(
            TelegramInboundCursor(offset: 40, seeded: false, wakeMiss: true)
        )
        fixture.runtime.inboundPoller.armPostWakePromotion()
        let full = (40..<140).map { TelegramInboundUpdate(updateId: Int64($0), chatId: "1", text: "spam") }
        let drained = fixture.runtime.store.loadTelegramInboundCursor()
        fixture.runtime.finishTelegramInboundPoll(generation: 0, fetchedToken: "123:token", cursor: drained, updates: full)
        let still = fixture.runtime.store.loadTelegramInboundCursor()
        XCTAssertEqual(still.drain, .wakeMiss)
        XCTAssertEqual(still.offset, 140)

        fixture.runtime.finishTelegramInboundPoll(
            generation: 0, fetchedToken: "123:token", cursor: still,
            updates: [TelegramInboundUpdate(updateId: 140, chatId: "99", text: "/arm")]
        )
        XCTAssertFalse(fixture.runtime.engine.engaged, "a command sent while asleep never runs")
        XCTAssertEqual(fixture.runtime.store.loadTelegramInboundCursor().drain, .live)
    }

    func testFullLeftoverBatchKeepsDraining() {
        let full = (0..<TelegramInboundPoll.batchLimit).map { TelegramInboundUpdate(updateId: Int64($0), chatId: "1", text: "x") }
        let acked = TelegramInboundCursor(offset: 0, seeded: false).acknowledging(full)
        XCTAssertEqual(acked.drain, .leftover)
        XCTAssertEqual(acked.offset, Int64(TelegramInboundPoll.batchLimit))
        XCTAssertEqual(acked.acknowledging([]).drain, .live)
    }
}
