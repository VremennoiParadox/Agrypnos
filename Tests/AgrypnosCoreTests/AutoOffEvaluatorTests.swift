import XCTest
@testable import AgrypnosCore

final class AutoOffEvaluatorTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 5_000)

    func testTimerExpiryEndsTheWatch() {
        let reason = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: now.addingTimeInterval(-1),
            safety: SafetyInputs(batteryPercent: 80, onBatteryDischarging: false, thermalSerious: false),
            batteryFloorPercent: 15,
            now: now
        )
        XCTAssertEqual(reason, .timerExpired)
    }

    func testBatteryFloorOnlyWhileDischarging() {
        let discharging = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: nil,
            safety: SafetyInputs(batteryPercent: 10, onBatteryDischarging: true, thermalSerious: false),
            batteryFloorPercent: 15
        )
        XCTAssertEqual(discharging, .batteryFloor)

        let onAC = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: nil,
            safety: SafetyInputs(batteryPercent: 10, onBatteryDischarging: false, thermalSerious: false),
            batteryFloorPercent: 15
        )
        XCTAssertNil(onAC)
    }

    func testThermalAlwaysWins() {
        let reason = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: nil,
            safety: SafetyInputs(batteryPercent: 90, onBatteryDischarging: false, thermalSerious: true),
            batteryFloorPercent: 15,
            thermalAutoOff: true
        )
        XCTAssertEqual(reason, .thermal)
    }

    func testThermalSeriousWithAutoOffOffDoesNotDisengage() {
        let reason = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: nil,
            safety: SafetyInputs(batteryPercent: 90, onBatteryDischarging: false, thermalSerious: true),
            batteryFloorPercent: 15,
            thermalAutoOff: false
        )
        XCTAssertNil(reason)
    }

    func testBatteryTimerAndLPMStillApplyWhenThermalAutoOffIsOff() {
        let battery = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: nil,
            safety: SafetyInputs(batteryPercent: 10, onBatteryDischarging: true, thermalSerious: true),
            batteryFloorPercent: 15,
            thermalAutoOff: false
        )
        XCTAssertEqual(battery, .batteryFloor)

        let timer = AutoOffEvaluator.reason(
            engaged: true,
            timerEnd: now.addingTimeInterval(-1),
            safety: SafetyInputs(batteryPercent: 90, onBatteryDischarging: false, thermalSerious: true),
            batteryFloorPercent: 15,
            thermalAutoOff: false,
            now: now
        )
        XCTAssertEqual(timer, .timerExpired)
    }

    func testIdleEngineNeverAutoOffs() {
        XCTAssertNil(
            AutoOffEvaluator.reason(
                engaged: false,
                timerEnd: now,
                safety: SafetyInputs(batteryPercent: 1, onBatteryDischarging: true, thermalSerious: true),
                batteryFloorPercent: 15
            )
        )
    }
}
