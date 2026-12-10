import XCTest
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class QuestionTimeoutRuntimeTests: XCTestCase {
    private let safe = SafetyInputs(batteryPercent: 90, onBatteryDischarging: false, thermalSerious: false, lowPowerMode: false)
    private let key = QuestionKey(provider: .cursor, instanceID: "app", sessionID: "test", requestID: "q")

    func testVerifiedReleasePrecedesNoticeAndClosedLidSleep() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertFalse(fixture.runtime.engine.engaged)
        XCTAssertFalse(fixture.kernelHeld)
        XCTAssertEqual(fixture.runtime.engine.preferences.lastWatchEnd?.reason, .questionUnanswered)
        XCTAssertEqual(fixture.runtime.engine.preferences.duration, .untilAgentsSettle)
        XCTAssertEqual(fixture.sleepRequests, 0)
        await fixture.waitForQuestionNotice()
        XCTAssertTrue(fixture.questionNotices.contains { $0.contains("Keep awake turned off") })
        XCTAssertFalse(fixture.messages.contains { $0.contains("wait after agent signals stop") })
        fixture.completeQuestionNotice()
        await fixture.waitForCompletion()
        XCTAssertEqual(fixture.sleepRequests, 1)
    }

    func testFailedKernelReleaseRollsBackAndDoesNotSendSuccessCopy() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.kernelWriteSucceeds = false
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertTrue(fixture.runtime.engine.engaged)
        XCTAssertTrue(fixture.kernelHeld)
        XCTAssertNil(fixture.runtime.engine.preferences.lastWatchEnd)
        XCTAssertEqual(fixture.sleepRequests, 0)
        await fixture.waitForQuestionNotice()
        XCTAssertTrue(fixture.questionNotices.contains { $0.contains("couldn't turn Keep awake off") })
        XCTAssertFalse(fixture.questionNotices.contains { $0.contains("Keep awake turned off") })
        fixture.completeQuestionNotice()
        XCTAssertTrue(fixture.runtime.engine.engaged)
        XCTAssertEqual(fixture.sleepRequests, 0)
    }

    func testBusyAndUnknownTimeoutPreserveWatch() async {
        for positive in [true, false] {
            let fixture = RuntimeFixture()
            fixture.beginQuestionWatch()
            fixture.runtime.questionRelayDidChange(.observed(key, 600))
            fixture.questionUptime = 600
            fixture.runtime.questionRelayDidChange(.expired(key))
            let busy = AgentSnapshot(reports: [AgentReport(kind: .codex, processRunning: true,
                cpuBusy: false, recentSessionWrite: true, isBusy: true)])
            fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
                agents: positive ? busy : AgentSnapshot(reports: []), kernel: true, observeAgents: positive)
            XCTAssertTrue(fixture.runtime.engine.engaged)
            XCTAssertTrue(fixture.kernelHeld)
            XCTAssertEqual(fixture.sleepRequests, 0)
            await fixture.waitForQuestionNotice()
            XCTAssertTrue(fixture.questionNotices.first?.contains("Keep awake stays on") == true)
            fixture.completeQuestionNotice()
        }
    }

    /// Every other poll tick only starts a probe. Those ticks must not restart the quiet wait,
    /// or a question that timed out while agents looked busy keeps Keep awake on for good.
    func testDeferredTimeoutEndsAfterTheQuietWaitAcrossProbeTicks() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        let busy = AgentSnapshot(reports: [AgentReport(kind: .codex, processRunning: true,
            cpuBusy: false, recentSessionWrite: true, isBusy: true)])
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: busy, kernel: true, observeAgents: true)
        await fixture.waitForQuestionNotice()
        fixture.completeQuestionNotice()
        XCTAssertTrue(fixture.runtime.engine.engaged)
        for step in 1...80 where fixture.runtime.engine.engaged {
            fixture.questionUptime = 600 + Double(step) * 5
            let probeOnly = step % 2 == 1
            fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: fixture.questionUptime), safety: safe,
                agents: AgentSnapshot(reports: []), kernel: true, observeAgents: !probeOnly, probePending: probeOnly)
        }
        XCTAssertFalse(fixture.runtime.engine.engaged)
        XCTAssertEqual(fixture.runtime.engine.preferences.lastWatchEnd?.reason, .questionUnanswered)
        await fixture.waitForQuestionNotice()
        fixture.completeQuestionNotice()
        await fixture.waitForCompletion()
    }

    func testRearmDuringMessageCancelsOldSleepAndLidOpeningSkipsSleep() async {
        for rearm in [true, false] {
            let fixture = RuntimeFixture()
            fixture.beginQuestionWatch()
            fixture.runtime.questionRelayDidChange(.observed(key, 600))
            fixture.questionUptime = 600
            fixture.runtime.questionRelayDidChange(.expired(key))
            fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
                agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
            XCTAssertFalse(fixture.runtime.engine.engaged)
            await fixture.waitForQuestionNotice()
            if rearm { _ = fixture.runtime.setEngaged(true) }
            else { fixture.lidClosed = false }
            fixture.completeQuestionNotice()
            await fixture.waitForCompletion()
            XCTAssertEqual(fixture.sleepRequests, 0)
            XCTAssertEqual(fixture.runtime.engine.engaged, rearm)
        }
    }

    func testLidOpeningDuringFinalConfirmationSkipsSleep() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertFalse(fixture.runtime.engine.engaged)
        await fixture.waitForQuestionNotice()
        XCTAssertTrue(fixture.questionNotices.contains { $0.contains("Keep awake turned off") })
        fixture.lidClosed = false
        fixture.completeQuestionNotice()
        await fixture.waitForCompletion()
        XCTAssertEqual(fixture.sleepRequests, 0)
        XCTAssertFalse(fixture.runtime.engine.engaged)
    }

    func testWallClockJumpDoesNotExpireMonotonicQuestion() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 599
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 999_999_999), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertTrue(fixture.runtime.engine.engaged)
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 1), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertFalse(fixture.runtime.engine.engaged)
        XCTAssertEqual(fixture.runtime.engine.preferences.lastWatchEnd?.reason, .questionUnanswered)
        await fixture.waitForQuestionNotice()
        fixture.completeQuestionNotice()
        await fixture.waitForCompletion()
        XCTAssertEqual(fixture.sleepRequests, 1)
    }

    func testObservedWhileOffDoesNotProtectLaterArm() {
        let fixture = RuntimeFixture()
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.beginQuestionWatch()
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertTrue(fixture.runtime.engine.engaged)
        XCTAssertTrue(fixture.questionNotices.isEmpty)
    }

    func testSafetyAutoOffDoesNotClaimWatchRemainsOn() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        let unsafe = SafetyInputs(batteryPercent: 1, onBatteryDischarging: true,
            thermalSerious: false, lowPowerMode: false)
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: unsafe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: false)
        await fixture.waitForCompletion()
        XCTAssertFalse(fixture.runtime.engine.engaged)
        XCTAssertFalse(fixture.questionNotices.contains { $0.contains("Keep awake stays on") })
    }

    func testDelayedNativeExpiryIsClearedBeforeTenMinuteWatchDecision() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        let runtime = fixture.runtime!
        var localReturns = 0
        runtime.questionRelay = QuestionRelayCoordinator(settings: {
            QuestionRelaySettings(enabled: true, includedKinds: [.cursor],
                telegram: TelegramQuestionDestination(token: "fixture", chatID: "9", userID: "42"), watchArmed: true)
        }, transport: { _ in QuestionHTTPResponse(statusCode: nil, body: Data()) },
           uptime: { [unowned fixture] in fixture.questionUptime },
           onChange: { [weak runtime] event in runtime?.questionRelayDidChange(event) })
        let batch = QuestionBatch(key: key, questions: [AgentQuestion(id: "q", prompt: "Choose?",
            options: [QuestionOption(id: "a", label: "A")])],
            receivedUptime: 0, deadlineUptime: 30)
        XCTAssertTrue(runtime.questionRelay.receive(batch, submit: { _ in .unconfirmed },
            returnLocal: { localReturns += 1 }))
        XCTAssertEqual(runtime.questionDeadlines[key], 600)
        fixture.questionUptime = 600 // Simulates the native-expiry task being delayed.
        runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        await fixture.waitForCompletion()
        XCTAssertTrue(runtime.engine.engaged)
        XCTAssertNil(runtime.engine.preferences.lastWatchEnd)
        XCTAssertTrue(runtime.questionDeadlines.isEmpty)
        XCTAssertEqual(localReturns, 1)
        XCTAssertTrue(fixture.questionNotices.isEmpty)
    }

    func testOpenLidUnansweredNoticeDoesNotSleep() async {
        let fixture = RuntimeFixture()
        fixture.lidClosed = false
        fixture.runtime.engine.preferences.duration = .untilAgentsSettle
        _ = fixture.runtime.engine.userSetEngaged(true, now: Date(timeIntervalSince1970: 0), lidClosed: false)
        fixture.runtime.questionRelayDidChange(.observed(key, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(key))
        fixture.runtime.finishPollTick(now: Date(timeIntervalSince1970: 600), safety: safe,
            agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        XCTAssertFalse(fixture.runtime.engine.engaged)
        XCTAssertEqual(fixture.runtime.engine.preferences.duration, .untilAgentsSettle)
        await fixture.waitForQuestionNotice()
        XCTAssertTrue(fixture.questionNotices.contains { $0.contains("Keep awake turned off") })
        XCTAssertFalse(fixture.questionNotices.contains { $0.contains("Asking the Mac to sleep") })
        fixture.completeQuestionNotice()
        await fixture.waitForCompletion()
        XCTAssertEqual(fixture.sleepRequests, 0)
    }

    func testRuntimeHandsClaudeQuestionBackOnlyAfterInputThatFollowedIt() async {
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        let runtime = fixture.runtime!
        var localReturns = 0
        runtime.questionRelay = QuestionRelayCoordinator(settings: {
            QuestionRelaySettings(enabled: true, includedKinds: [.claudeCode],
                telegram: TelegramQuestionDestination(token: "fixture", chatID: "9", userID: "42"), watchArmed: true)
        }, transport: { request in
            let sent = #"{"ok":true,"result":{"message_id":18,"chat":{"id":9}}}"#
            return QuestionHTTPResponse(statusCode: 200, body: Data((request.url.path.hasSuffix("/sendMessage") ? sent : #"{"ok":true}"#).utf8))
        }, uptime: { [unowned fixture] in fixture.questionUptime },
           onChange: { [weak runtime] event in runtime?.questionRelayDidChange(event) })
        let claude = QuestionKey(provider: .claudeCode, instanceID: "/p", sessionID: "s", requestID: "t")
        fixture.questionUptime = 100
        XCTAssertTrue(runtime.questionRelay.receive(QuestionBatch(key: claude, questions: [AgentQuestion(id: "q",
            prompt: "Choose?", options: [QuestionOption(id: "a", label: "A")])], receivedUptime: 100, deadlineUptime: 700),
            submit: { _ in .unconfirmed }, returnLocal: { localReturns += 1 }))
        fixture.questionUptime = 104
        fixture.secondsSinceInput = 30
        runtime.returnClaudeQuestionsIfMacInUse()
        await fixture.waitForCompletion()
        XCTAssertEqual(localReturns, 0)
        fixture.secondsSinceInput = 1
        runtime.returnClaudeQuestionsIfMacInUse()
        await fixture.waitForCompletion()
        XCTAssertEqual(localReturns, 1)
        XCTAssertTrue(runtime.questionDeadlines.isEmpty)
        XCTAssertTrue(runtime.engine.engaged)
    }

    /// Claude Code says nothing when its prompt is answered at the Mac. Input after the question ran
    /// out on the bot means someone is there, so it must not end Keep awake as unanswered.
    func testMacInputAfterAnExpiredClaudeQuestionClearsTheUnansweredEnd() {
        let claude = QuestionKey(provider: .claudeCode, instanceID: "c", sessionID: "s", requestID: "r")
        let fixture = RuntimeFixture()
        fixture.beginQuestionWatch()
        fixture.runtime.questionRelayDidChange(.observed(claude, 600))
        fixture.questionUptime = 600
        fixture.runtime.questionRelayDidChange(.expired(claude))
        XCTAssertTrue(fixture.runtime.questionUnansweredKeys.contains(claude))

        fixture.questionUptime = 640
        fixture.secondsSinceInput = 10
        fixture.runtime.returnClaudeQuestionsIfMacInUse()
        XCTAssertFalse(fixture.runtime.questionUnansweredKeys.contains(claude))
    }
}
