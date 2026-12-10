import XCTest
@testable import AgrypnosCore

/// Some Gateway close codes never succeed on retry. Agrypnos says why once and stops reconnecting.
final class DiscordGatewayCloseTests: XCTestCase {
    func testFatalCodesExplainThemselves() {
        XCTAssertTrue(DiscordGatewayClose.fatalMessage(code: 4004)?.contains("token") == true)
        XCTAssertTrue(DiscordGatewayClose.fatalMessage(code: 4014)?.contains("Message Content") == true)
        XCTAssertNotNil(DiscordGatewayClose.fatalMessage(code: 4012))
    }

    func testOrdinaryClosesStillReconnect() {
        for code in [1000, 1001, 1006, 4000, 4007, 4009] {
            XCTAssertNil(DiscordGatewayClose.fatalMessage(code: code), "code \(code)")
        }
    }
}
