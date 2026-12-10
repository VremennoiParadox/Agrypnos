import XCTest
@testable import AgrypnosCore

/// Captions say only what lid close will do with the Power switches as set.
final class LidEffectsCopyTests: XCTestCase {
    private func caption(_ mode: PanelPowerMode, lidClosed: Bool, keyboard: Bool, floor: Bool) -> String {
        AgrypnosCopy.watchCaption(engaged: true, leftover: false, floor: 15, lidClosed: lidClosed,
                                  panelPowerMode: mode, keyboardOff: keyboard, brightnessFloor: floor)
    }

    func testDimPanelCaptionsDropASwitchedOffEffect() {
        XCTAssertEqual(caption(.floor, lidClosed: false, keyboard: false, floor: true),
                       "Armed. Waiting for lid close — then brightness floor. Auto-off at 15% battery.")
        XCTAssertEqual(caption(.floor, lidClosed: true, keyboard: true, floor: false),
                       "Lid closed. Keyboard backlight off. Auto-off at 15% battery.")
        XCTAssertEqual(caption(.floor, lidClosed: true, keyboard: false, floor: false),
                       "Lid closed. Nothing changes on the panel or keyboard. Auto-off at 15% battery.")
    }

    func testSleepPanelCaptionDropsTheKeyboard() {
        XCTAssertFalse(caption(.displaySleep, lidClosed: true, keyboard: false, floor: true).contains("keyboard"))
        let tooltip = AgrypnosCopy.menuTooltip(engaged: true, leftover: false, onBattery: false, lidClosed: false,
                                               panelPowerMode: .floor, keyboardOff: false, brightnessFloor: true)
        XCTAssertFalse(tooltip.contains("keyboard"))
        XCTAssertTrue(tooltip.contains("brightness floor"))
    }

    func testBothSwitchesOnKeepsTheUsualCopy() {
        XCTAssertEqual(caption(.floor, lidClosed: true, keyboard: true, floor: true),
                       AgrypnosCopy.captionLidClosed(floor: 15, panelPowerMode: .floor))
    }
}
