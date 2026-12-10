import XCTest
import AgrypnosCore
@testable import AgrypnosMac

/// The Gateway stays down from sleep until wake, so a dark-wake reconnect can't mark the
/// session live and run commands sent while the Mac slept.
@MainActor
final class DiscordSleepHoldTests: XCTestCase {
    func testSyncWhileAsleepDoesNotReconnect() {
        let fixture = RuntimeFixture()
        fixture.notifSecrets = NotifSecrets(discordBotToken: "token", discordChannelId: "42")
        fixture.runtime.engine.preferences.discordInboundEnabled = true
        fixture.runtime.discordGateway.runtime = fixture.runtime
        XCTAssertTrue(fixture.runtime.discordInboundIsReceiving())

        fixture.runtime.noteMacWillSleep()
        XCTAssertFalse(fixture.runtime.discordGateway.isReceiving)
        fixture.runtime.discordGateway.sync()
        XCTAssertFalse(fixture.runtime.discordGateway.isReceiving, "no connection until wake")
        XCTAssertEqual(fixture.runtime.store.loadDiscordInboundCursor().drain, .wakeMiss)
    }

    func testColdStartKeepsAStoredWakeMiss() {
        let fixture = RuntimeFixture()
        fixture.runtime.store.saveDiscordInboundCursor(DiscordInboundCursor.unset.startingWakeMiss())
        fixture.runtime.beginDiscordInboundSession()
        XCTAssertEqual(fixture.runtime.store.loadDiscordInboundCursor().drain, .wakeMiss)
    }
}
