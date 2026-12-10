import XCTest
@testable import AgrypnosCore

/// A Telegram poll that keeps failing must say why instead of retrying silently with inbound shown on.
final class TelegramPollFailureTests: XCTestCase {
    func testBadTokenPausesWithAReason() {
        guard case .paused(let text) = TelegramPollFailure.classify(status: 401, body: nil) else { return XCTFail() }
        XCTAssertTrue(text.contains("token"))
        guard case .paused = TelegramPollFailure.classify(status: 404, body: nil) else { return XCTFail() }
    }

    func testAnotherReaderIsNamedButKeepsTrying() {
        guard case .conflict(let text) = TelegramPollFailure.classify(status: 409, body: nil) else { return XCTFail() }
        XCTAssertTrue(text.contains("webhook"))
    }

    func testRateLimitWaitsAsTold() {
        let body = Data(#"{"ok":false,"error_code":429,"parameters":{"retry_after":17}}"#.utf8)
        XCTAssertEqual(TelegramPollFailure.classify(status: 429, body: body), .rateLimited(seconds: 17))
        XCTAssertEqual(TelegramPollFailure.classify(status: nil, body: nil), .transient)
        XCTAssertEqual(TelegramPollFailure.classify(status: 502, body: nil), .transient)
    }
}
