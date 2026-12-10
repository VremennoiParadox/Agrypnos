import XCTest
@testable import AgrypnosCore

final class HotkeyRecorderChromeTests: XCTestCase {
    func testIdleShowsLiveChordAndDoesNotClaimADeadBind() {
        let live = HotkeyRecorderChrome.make(
            liveChord: .defaultToggle,
            registered: true,
            isRecording: false,
            failedAttempt: nil
        )
        XCTAssertEqual(live.buttonTitle, "⌥⌘A")
        XCTAssertEqual(live.hint, "⌥⌘A toggles Keep awake")
        XCTAssertFalse(live.isRecording)

        let dead = HotkeyRecorderChrome.make(
            liveChord: .defaultToggle,
            registered: false,
            isRecording: false,
            failedAttempt: nil
        )
        XCTAssertEqual(dead.buttonTitle, "⌥⌘A")
        XCTAssertFalse(dead.hint.lowercased().contains("toggles keep awake"))
        XCTAssertTrue(dead.hint.lowercased().contains("not registered") || dead.hint.lowercased().contains("isn’t registered"))
    }

    func testFailedRemapKeepsLiveButtonAndShowsTheAttemptHonestly() {
        let attempted = HotkeyChord(keyCode: 1, option: true, command: true)
        let chrome = HotkeyRecorderChrome.make(
            liveChord: .defaultToggle,
            registered: true,
            isRecording: false,
            failedAttempt: attempted
        )
        XCTAssertEqual(chrome.buttonTitle, "⌥⌘A")
        XCTAssertTrue(chrome.hint.contains("⌥⌘S"))
        XCTAssertFalse(chrome.hint.lowercased().contains("toggles keep awake"))
        XCTAssertEqual(chrome.hint, AgrypnosCopy.hotkeyRemapFailed(attempted, kept: .defaultToggle))
        XCTAssertTrue(chrome.hint.contains("⌥⌘A still works"), "the previous chord was re-registered")
    }

    func testFailedPlanAlwaysRebindsPreviousAndUsesHotkeyHintRegisteredFalse() {
        let previous = HotkeyChord.defaultToggle
        let naked = HotkeyChord(keyCode: 0, option: false, command: false)
        let nakedPlan = HotkeyRemapPlan.make(
            attempted: naked,
            previous: previous,
            osRegistered: false
        )
        XCTAssertFalse(nakedPlan.persist)
        XCTAssertEqual(nakedPlan.chordToRegister, previous)
        XCTAssertEqual(nakedPlan.failedAttempt, naked)
        XCTAssertEqual(nakedPlan.hint, AgrypnosCopy.hotkeyNeedsTwoModifiers)

        let taken = HotkeyChord(keyCode: 1, option: true, command: true)
        let osFail = HotkeyRemapPlan.make(
            attempted: taken,
            previous: previous,
            osRegistered: false
        )
        XCTAssertFalse(osFail.persist)
        XCTAssertEqual(osFail.chordToRegister, previous)
        XCTAssertEqual(osFail.failedAttempt, taken)
        XCTAssertEqual(osFail.hint, AgrypnosCopy.hotkeyRemapFailed(taken, kept: previous))

        let ok = HotkeyRemapPlan.make(
            attempted: taken,
            previous: previous,
            osRegistered: true
        )
        XCTAssertTrue(ok.persist)
        XCTAssertEqual(ok.chordToRegister, taken)
        XCTAssertNil(ok.failedAttempt)
        XCTAssertNil(ok.hint)
    }

    func testRecordingCopyAsksForAChord() {
        let chrome = HotkeyRecorderChrome.make(
            liveChord: .defaultToggle,
            registered: true,
            isRecording: true,
            failedAttempt: HotkeyChord(keyCode: 1, option: true, command: true)
        )
        XCTAssertEqual(chrome.buttonTitle, AgrypnosCopy.hotkeyRecording)
        XCTAssertEqual(chrome.hint, AgrypnosCopy.hotkeyRecordingHint)
        XCTAssertTrue(chrome.isRecording)
        XCTAssertFalse(chrome.hint.lowercased().contains("toggles keep awake"))
        XCTAssertFalse(chrome.hint.lowercased().contains("watt"))
        XCTAssertFalse(chrome.hint.lowercased().contains("display asleep"))
    }

    func testCaptureBuildsAChordIgnoresModifiersAndCancelsOnEscape() {
        XCTAssertEqual(
            HotkeyCapture.from(keyCode: 0, option: true, command: true, shift: false, control: false),
            .chord(.defaultToggle)
        )
        XCTAssertEqual(
            HotkeyCapture.from(keyCode: 53, option: true, command: true, shift: false, control: false),
            .cancel
        )
        XCTAssertEqual(
            HotkeyCapture.from(keyCode: 55, option: false, command: true, shift: false, control: false),
            .ignore
        )
        if case .chord(let chord) = HotkeyCapture.from(
            keyCode: 1,
            option: true,
            command: true,
            shift: false,
            control: false
        ) {
            XCTAssertEqual(chord.display, "⌥⌘S")
            XCTAssertTrue(chord.isBindable)
        } else {
            XCTFail("expected a chord")
        }
        if case .chord(let naked) = HotkeyCapture.from(
            keyCode: 0,
            option: false,
            command: false,
            shift: false,
            control: false
        ) {
            XCTAssertFalse(naked.isBindable)
        } else {
            XCTFail("naked key should still capture so bind failure can be shown")
        }
        XCTAssertEqual(
            HotkeyCapture.from(keyCode: 57, option: false, command: false, shift: false, control: false),
            .ignore
        )
    }

    func testCapturedChordsDoNotDisplayQuestionMark() {
        for code in UInt32(0)...UInt32(127) {
            switch HotkeyCapture.from(
                keyCode: code,
                option: true,
                command: true,
                shift: false,
                control: false
            ) {
            case .ignore, .cancel:
                continue
            case .chord(let chord):
                XCTAssertFalse(
                    chord.display.contains("?"),
                    "keyCode \(code) displayed \(chord.display)"
                )
            }
        }
    }

    /// ⌘C, ⌘V, ⌘Q, or an ⌥-letter that types a character would take over Copy, Paste, Quit, or typing
    /// in every app. A new shortcut needs two of Option, Command, and Control.
    func testRecorderRefusesSingleModifierChordsThatStealShortcuts() {
        let copy = HotkeyChord(keyCode: 8, option: false, command: true)
        let optionL = HotkeyChord(keyCode: 37, option: true, command: false)
        for chord in [copy, optionL] {
            XCTAssertFalse(chord.isConflictSafe)
            let plan = HotkeyRemapPlan.make(attempted: chord, previous: .defaultToggle, osRegistered: true)
            XCTAssertFalse(plan.persist)
            XCTAssertEqual(plan.chordToRegister, .defaultToggle)
            XCTAssertEqual(plan.hint, AgrypnosCopy.hotkeyNeedsTwoModifiers)
        }
        XCTAssertTrue(HotkeyChord(keyCode: 40, option: false, command: true, control: true).isConflictSafe)
        XCTAssertTrue(HotkeyChord.defaultToggle.isConflictSafe)
    }

    /// A shortcut someone already saved keeps loading, even with one modifier.
    func testSavedSingleModifierShortcutStillLoads() {
        let saved = HotkeyChord(keyCode: 40, option: false, command: false, control: true)
        XCTAssertEqual(UserPreferences(hotkey: saved).hotkey, saved)
    }
}
