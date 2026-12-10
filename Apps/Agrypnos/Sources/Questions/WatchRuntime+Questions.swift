import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    func makeQuestionRelay() -> QuestionRelayCoordinator {
        QuestionRelayCoordinator(settings: { [weak self] in
            self?.questionRelaySettings() ?? QuestionRelaySettings(enabled: false, includedKinds: [], telegram: nil, discord: nil, watchArmed: false)
        }, transport: questionTransport, uptime: { [weak self] in self?.questionUptime() ?? 0 }, onChange: { [weak self] event in
            self?.questionRelayDidChange(event)
        })
    }

    func questionRelaySettings() -> QuestionRelaySettings {
        let secrets = readNotifSecrets()
        let telegram: TelegramQuestionDestination?
        if engine.preferences.telegramInboundEnabled,
           let token = secrets.telegramBotToken,
           let chatID = secrets.telegramChatId,
           let userID = secrets.telegramQuestionUserId {
            telegram = TelegramQuestionDestination(token: token, chatID: chatID, userID: userID)
        } else { telegram = nil }
        let discord: DiscordQuestionDestination?
        if engine.preferences.discordInboundEnabled,
           let token = secrets.discordBotToken,
           let channelID = secrets.discordChannelId,
           let userID = secrets.discordQuestionUserId {
            discord = DiscordQuestionDestination(token: token, channelID: channelID, userID: userID)
        } else { discord = nil }
        return QuestionRelaySettings(enabled: engine.preferences.forwardAgentQuestions,
            includedKinds: engine.preferences.includedAgentKinds, telegram: telegram, discord: discord,
            watchArmed: engine.engaged)
    }

    var questionBotReady: Bool {
        let relay = questionRelaySettings()
        return relay.telegram?.isComplete == true || relay.discord?.isComplete == true
    }

    func setForwardAgentQuestions(_ on: Bool) {
        if on, !questionBotReady { return }
        guard on != engine.preferences.forwardAgentQuestions else { return }
        engine.preferences.forwardAgentQuestions = on
        clearQuestionWatch()
        store.save(engine.preferences)
        questionRelay.refreshSettings()
        syncQuestionSources()
        delegate?.watchRuntimeDidChange(self)
    }

    func dropQuestionForwardingWithoutBot() {
        guard preferences.forwardAgentQuestions, !questionBotReady else { return }
        setForwardAgentQuestions(false)
    }
}

extension WatchRuntime {
    func questionRelayDidChange(_ event: QuestionRelayEvent) {
        switch event {
        case let .observed(key, deadline):
            if engine.engaged, questionUptime() < deadline { questionDeadlines[key] = deadline }
        case let .cleared(key):
            questionDeadlines.removeValue(forKey: key)
            questionNewlyExpired.remove(key)
            questionUnansweredKeys.remove(key)
            questionCleared.insert(key)
        case let .expired(key):
            guard questionDeadlines.removeValue(forKey: key) != nil else { return }
            questionNewlyExpired.insert(key)
            questionUnansweredKeys.insert(key)
            questionExpiredAt = questionUptime()
        }
        if !evaluatingQuestionTick, ownsWakeHold, engine.engaged { poll() }
    }

    func questionWaitDecision(agents: AgentSnapshot, observeAgents: Bool,
                              probePending: Bool = false) -> (QuestionWaitDecision, [String]) {
        guard engine.engaged else { return (.normal, []) }
        if !questionDeadlines.isEmpty {
            // Resolve shorter native lifetimes before the ten-minute watch decision.
            evaluatingQuestionTick = true
            questionRelay.expireDueQuestions()
            evaluatingQuestionTick = false
        }
        // No probe result on this tick; one follows. Keep holding and let it decide. Recording the
        // tick as "could not be checked" would restart the quiet wait every other poll, and it never ends.
        if probePending {
            if !questionUnansweredKeys.isEmpty { return (.deferTimeout, []) }
            return (questionDeadlines.isEmpty ? .normal : .hold, [])
        }
        let decision = questionWaitPolicy.observe(pendingDeadlines: questionDeadlines,
            newlyExpired: questionNewlyExpired, cleared: questionCleared,
            now: questionUptime(),
            busy: observeAgents ? agents.anyBusy(included: engine.preferences.includedAgentKinds) : nil,
            grace: engine.preferences.agentSettleGrace)
        questionNewlyExpired.removeAll()
        questionCleared.removeAll()
        var notices: [String] = []
        for timeout in decision.timeouts where decision.action != .endUnanswered {
            let text: String
            switch timeout.reason {
            case .busy:
                text = "Question unanswered for 10 minutes; Keep awake stays on because local busy signals are present."
            case .unknown:
                text = "Question unanswered for 10 minutes; Keep awake stays on because agent activity could not be checked."
            case .anotherQuestion:
                text = "Question unanswered for 10 minutes; Keep awake stays on while another question awaits an answer."
            case .idle:
                continue
            }
            let context = "\n\(timeout.key.provider.displayName) · session \(timeout.key.sessionID.prefix(80))"
            notices.append(text + context)
        }
        return (decision, notices)
    }

    /// Claude Code shows nothing while its question waits on the bot. Keyboard or mouse input after the
    /// question arrived means someone is at the Mac, so hand it back to Claude to answer there.
    func returnClaudeQuestionsIfMacInUse() {
        guard engine.engaged, let sinceInput = userPresence.secondsSinceInput() else { return }
        let inputAt = questionUptime() - sinceInput
        questionRelay.returnToMac(provider: .claudeCode, arrivedBefore: inputAt)
        // Claude Code says nothing when its prompt is answered at the Mac. Input after the question ran
        // out on the bot means someone is there, so it is not an unanswered question.
        guard let expiredAt = questionExpiredAt, inputAt > expiredAt else { return }
        // Same as `.cleared`, without the nested poll that event starts (this runs inside `poll`).
        for key in questionUnansweredKeys where key.provider == .claudeCode {
            questionUnansweredKeys.remove(key)
            questionNewlyExpired.remove(key)
            questionCleared.insert(key)
        }
    }

    /// A question the bot can't show stays on the Mac. Say so on the bot, so nobody waits on it there.
    func noticeUnforwardableQuestion(from provider: AgentKind) {
        guard engine.engaged, preferences.forwardAgentQuestions, preferences.includedAgentKinds.contains(provider),
              questionBotReady else { return }
        let text = "A \(provider.displayName) question was too long or had too many options for the bot, so it stayed on your Mac."
        Task { await attemptQuestionNotice(text) }
    }

    func cancelQuestionSleep() {
        questionSleepGeneration &+= 1
        questionSleepTask?.cancel()
        questionSleepTask = nil
    }

    func clearQuestionWatch() {
        cancelQuestionSleep()
        questionRelay.invalidateAll()
        questionWaitPolicy.reset()
        questionDeadlines.removeAll()
        questionNewlyExpired.removeAll()
        questionUnansweredKeys.removeAll()
        questionCleared.removeAll()
        questionReleaseFailureReported = false
        stopQuestionSources()
        syncQuestionSources()
    }

    func resetQuestionWatchForNewArm() {
        clearQuestionWatch()
    }

    func attemptQuestionNotice(_ text: String) async {
        await withCheckedContinuation { continuation in
            let gate = QuestionNoticeGate(continuation)
            gate.sending = Task { [postQuestionNotice] in
                await postQuestionNotice(text)
                gate.finish()
            }
            gate.timeout = Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                gate.finish()
            }
        }
    }
}
