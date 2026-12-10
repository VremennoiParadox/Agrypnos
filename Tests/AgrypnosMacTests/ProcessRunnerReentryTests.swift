import XCTest
@testable import AgrypnosMac

final class ProcessRunnerReentryTests: XCTestCase {
    /// A pmset that times out mid arm or disarm must not let polls and lid timers run inside the call.
    func testTimeoutDoesNotRunOtherMainThreadWorkMidCall() {
        var ranDuringCall = false
        DispatchQueue.main.async { ranDuringCall = true }
        let result = ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.2)
        XCTAssertEqual(result.exit, -2)
        XCTAssertFalse(ranDuringCall)
    }
}
