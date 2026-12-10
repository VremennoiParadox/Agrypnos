import XCTest
@testable import AgrypnosCore

/// A saved preferences file with one field this build can't read keeps every other setting.
final class PreferencesDecodeResilienceTests: XCTestCase {
    private func savedJSON(_ edit: (inout [String: Any]) -> Void) throws -> Data {
        var prefs = UserPreferences.default
        prefs.batteryFloorPercent = 30
        prefs.panelPowerMode = .floor
        prefs.duration = .threeHours
        prefs.lastWatchEnd = LastWatchEnd(endedAt: Date(timeIntervalSince1970: 1_000), reason: .user)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any]
        )
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    func testUnknownDurationFromANewerBuildKeepsTheOtherSettings() throws {
        let data = try savedJSON { $0["duration"] = "someFutureMode" }
        let prefs = try JSONDecoder().decode(UserPreferences.self, from: data)
        XCTAssertEqual(prefs.batteryFloorPercent, 30)
        XCTAssertEqual(prefs.panelPowerMode, .floor)
        XCTAssertEqual(prefs.duration, UserPreferences.default.duration)
    }

    func testUnknownLastWatchEndReasonDropsOnlyThatEnd() throws {
        let data = try savedJSON { object in
            var end = object["lastWatchEnd"] as? [String: Any] ?? [:]
            end["reason"] = "someFutureReason"
            object["lastWatchEnd"] = end
        }
        let prefs = try JSONDecoder().decode(UserPreferences.self, from: data)
        XCTAssertNil(prefs.lastWatchEnd)
        XCTAssertEqual(prefs.duration, .threeHours)
        XCTAssertEqual(prefs.batteryFloorPercent, 30)
    }

    func testWrongTypeForARequiredFieldFallsBackForThatFieldOnly() throws {
        let data = try savedJSON { $0["batteryFloorPercent"] = "thirty" }
        let prefs = try JSONDecoder().decode(UserPreferences.self, from: data)
        XCTAssertEqual(prefs.batteryFloorPercent, UserPreferences.default.batteryFloorPercent)
        XCTAssertEqual(prefs.duration, .threeHours)
    }

    func testHugeLegacyBrightnessFractionDoesNotCrash() throws {
        let data = try savedJSON { object in
            object.removeValue(forKey: "brightnessFloorPercent")
            object["brightnessFloor"] = 1e300
        }
        let prefs = try JSONDecoder().decode(UserPreferences.self, from: data)
        XCTAssertEqual(prefs.brightnessFloorPercent, UserPreferences.brightnessFloorPercentRange.upperBound)
    }
}
