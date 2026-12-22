import XCTest
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class RuntimeFixture {
    var lidClosed = true
    var lidUnknown = false
    var postReasons: [DisengageReason?] = []
    var postWillSleep: [Bool] = []
    var discordBodies: [String] = []
    var notifSecrets = NotifSecrets()
    var kernelHeld = true
    var kernelWriteHook: ((Bool) -> Void)?
    var kernelUnknown = false
    var kernelWriteSucceeds = true
    /// `sudo pmset disablesleep 1` applied, but was cut off at its timeout.
    var kernelSetTimesOut = false
    var grantMissing = false
    var grantInstalls = 0
    var sleepRequests = 0
    var sleepExit: Int32 = 0
    var panelSleepRequests = 0
    var displayWakes = 0
    var secondsSinceInput: TimeInterval?
    var externalDisplay = false
    var messages: [String] = []
    var postContinuation: CheckedContinuation<Void, Never>?
    var questionUptime: TimeInterval = 0
    var questionNotices: [String] = []
    var questionNoticeContinuation: CheckedContinuation<Void, Never>?
    var runtime: WatchRuntime!
    let defaults: UserDefaults
    private let suite = TestDefaults("agrypnos-test-")

    init() {
        defaults = suite.defaults
        runtime = WatchRuntime(
            store: PreferencesStore(defaults: defaults),
            readLid: { [unowned self] in self.lidUnknown ? nil : self.lidClosed },
            readKernel: { [unowned self] in self.kernelUnknown ? .unknown : (self.kernelHeld ? .held : .clear) },
            setKernel: { [unowned self] held in
                if self.grantMissing { return .grantMissing }
                if self.kernelSetTimesOut, held { self.kernelHeld = true; return .failed("timed out") }
                guard self.kernelWriteSucceeds else { return .failed("fixture failure") }
                self.kernelHeld = held; self.kernelWriteHook?(held); return .ok },
            runCommand: { [unowned self] _, args in
                if args == ["sleepnow"] { self.sleepRequests += 1 }
                if args == ["displaysleepnow"] { self.panelSleepRequests += 1 }
                let exit: Int32 = args == ["sleepnow"] ? self.sleepExit : 0
                return (exit, "", "")
            },
            postIdle: { [unowned self] _, reason, willSleep in
                self.postReasons.append(reason)
                self.postWillSleep.append(willSleep)
                if let body = DiscordBotOutbound.body(reason: reason, willSleep: willSleep) {
                    self.discordBodies.append(body)
                }
                await withCheckedContinuation { self.postContinuation = $0 }
            },
            notify: { [unowned self] in self.messages.append($0) },
            postQuestionNotice: { [unowned self] message in
                self.questionNotices.append(message)
                await withCheckedContinuation { self.questionNoticeContinuation = $0 }
            },
            readNotifSecrets: { [unowned self] in self.notifSecrets }
        )
        runtime.questionUptime = { [unowned self] in self.questionUptime }
        runtime.installGrant = { [unowned self] in self.grantInstalls += 1; return false }
        runtime.userPresence = UserPresence(secondsSinceInput: { [unowned self] in self.secondsSinceInput },
                                            externalDisplayOnline: { [unowned self] in self.externalDisplay })
        runtime.hygieneDevices = HygieneDevices(canSetBrightness: { true }, brightness: { nil },
            setBrightness: { _ in }, keyboard: { nil }, setKeyboard: { _ in },
            wakeDisplay: { [unowned self] in self.displayWakes += 1 })
        runtime.engine.preferences.notifEnabled = true
        runtime.engine.preferences.keyboardBacklightOff = false
        runtime.engine.preferences.applyBrightnessFloor = false
    }

    func beginQuestionWatch() {
        runtime.engine.preferences.duration = .untilAgentsSettle
        let start = Date(timeIntervalSince1970: 0)
        _ = runtime.engine.userSetEngaged(true, now: start, lidClosed: false)
        _ = runtime.engine.observeLid(closed: true, now: start)
        _ = runtime.engine.observeLid(closed: true, now: start.addingTimeInterval(1))
    }

    func waitForQuestionNotice() async {
        for _ in 0..<100 where questionNoticeContinuation == nil { await Task.yield() }
        XCTAssertNotNil(questionNoticeContinuation)
    }

    func completeQuestionNotice() {
        questionNoticeContinuation?.resume()
        questionNoticeContinuation = nil
    }

    func beginClosedLidSettle() {
        runtime.engine.preferences.duration = .untilAgentsSettle
        let start = Date()
        _ = runtime.engine.userSetEngaged(true, now: start, lidClosed: false)
        _ = runtime.engine.observeLid(closed: true, now: start)
        _ = runtime.engine.observeLid(closed: true, now: start.addingTimeInterval(1))
        let busy = AgentSnapshot(reports: [AgentReport(kind: .cursor, processRunning: true, cpuBusy: false,
                                                    recentSessionWrite: true, isBusy: true)])
        let safe = SafetyInputs(batteryPercent: 90, onBatteryDischarging: false,
                                thermalSerious: false)
        runtime.finishPollTick(now: start, safety: safe, agents: busy, kernel: true, observeAgents: true)
        for seconds in stride(from: 5, through: 305, by: 5) {
            runtime.finishPollTick(now: start.addingTimeInterval(Double(seconds)), safety: safe,
                                   agents: AgentSnapshot(reports: []), kernel: true, observeAgents: true)
        }
        XCTAssertTrue(runtime.engine.holdingForIdlePost)
    }

    func waitForPost() async {
        for _ in 0..<100 where postContinuation == nil { await Task.yield() }
        XCTAssertNotNil(postContinuation)
    }

    func completePost() {
        postContinuation?.resume()
        postContinuation = nil
    }

    func waitForCompletion() async {
        await runtime.idlePostTask?.value
        await runtime.questionSleepTask?.value
        for _ in 0..<100 { await Task.yield() }
    }
}
