import XCTest
@testable import AgrypnosCore

/// Carbon key codes are positions. On AZERTY the key at code 0 types Q, so the label must say Q.
final class HotkeyLayoutLabelTests: XCTestCase {
    override func tearDown() {
        HotkeyChord.layoutLabel = { _ in nil }
    }

    func testLabelFollowsTheCurrentLayout() {
        HotkeyChord.layoutLabel = { $0 == 0 ? "Q" : nil }
        XCTAssertEqual(HotkeyChord.defaultToggle.display, "⌥⌘Q")
        XCTAssertEqual(HotkeyChord(keyCode: 36, option: true, command: true).display, "⌥⌘Return")
    }

    func testUSTableWithoutALayout() {
        XCTAssertEqual(HotkeyChord.defaultToggle.display, "⌥⌘A")
    }
}
