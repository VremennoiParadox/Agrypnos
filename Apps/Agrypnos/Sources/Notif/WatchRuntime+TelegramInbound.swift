import AppKit
import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    func telegramInboundIsPolling() -> Bool {
        guard engine.preferences.telegramInboundEnabled else { return false }
        let secrets = readNotifSecrets()
        return TelegramInboundPolicy.shouldPoll(
            enabled: engine.preferences.telegramInboundEnabled,
            botToken: secrets.telegramBotToken,
            chatId: secrets.telegramChatId
        )
    }

    func beginTelegramInboundPollSession() {
        let cursor = store.loadTelegramInboundCursor().startingLaunch()
        store.saveTelegramInboundCursor(cursor)
        // The run that stored this wake-miss ended before a wake could promote it. Go live after one drain.
        if cursor.wakeMiss { inboundPoller.armPostWakePromotion() }
    }

    func beginTelegramInboundWakeMissSession() {
        store.saveTelegramInboundCursor(store.loadTelegramInboundCursor().startingWakeMiss())
    }

    func noteMacWillSleep() {
        inboundPoller.stopForSleep()
        WatchDiagnostics.event("lifecycle willSleep")
        invalidateAgentProbe()
        questionSourcesSuspended = true
        clearQuestionWatch()
        if telegramInboundIsPolling() {
            store.saveTelegramInboundCursor(store.loadTelegramInboundCursor().startingWakeMiss())
        }
        if discordInboundIsReceiving() {
            store.saveDiscordInboundCursor(store.loadDiscordInboundCursor().startingWakeMiss())
        }
        discordGateway.stopForSleep()
    }

    func noteMacDidWake() {
        WatchDiagnostics.event("lifecycle didWake")
        restoreHygieneAfterWake()
        invalidateAgentProbe()
        inboundPoller.restartForWakeMiss()
        discordGateway.restartForWakeMiss()
        questionSourcesSuspended = false
        syncQuestionSources()
        poll()
    }

    func telegramInboundPollSnapshot() -> TelegramInboundPollSnapshot {
        let secrets = readNotifSecrets()
        return TelegramInboundPollSnapshot(
            enabled: engine.preferences.telegramInboundEnabled,
            token: secrets.telegramBotToken,
            chatId: secrets.telegramChatId,
            cursor: store.loadTelegramInboundCursor()
        )
    }

    func registerTelegramBotCommands() {
        let secrets = readNotifSecrets()
        guard telegramInboundIsPolling(), let token = secrets.telegramBotToken else { return }
        guard let request = NotifOutboundRequestFactory.telegramSetMyCommands(botToken: token) else { return }
        Task { await TelegramInboundHTTP.send(request) }
        guard let getMe = NotifOutboundRequestFactory.telegramGetMe(botToken: token) else { return }
        Task { [weak self] in
            let response = await TelegramInboundHTTP.exchangeQuestion(getMe)
            if let name = TelegramGetUpdatesParser.botUsername(response.body),
               self?.readNotifSecrets().telegramBotToken == token { self?.telegramBotUsername = name }
        }
    }

    func finishTelegramInboundPoll(
        generation: UInt64,
        fetchedToken: String?,
        cursor: TelegramInboundCursor,
        updates: [TelegramInboundUpdate]
    ) {
        guard inboundPoller.accepts(generation: generation) else { return }
        let secrets = readNotifSecrets()
        guard TelegramInboundPolicy.sameBot(
            fetchedToken: fetchedToken,
            currentToken: secrets.telegramBotToken
        ) else { return }
        let stored = store.loadTelegramInboundCursor()
        let drain = TelegramInboundDrain.effective(stored: stored, fetched: cursor)
        applyTelegramUpdates(updates, drain: drain)
        let basis = stored.wakeMiss
            ? TelegramInboundCursor(offset: cursor.offset, seeded: false, wakeMiss: true)
            : cursor
        let acked = basis.acknowledging(updates)
        if acked.wakeMiss, updates.count < TelegramInboundPoll.batchLimit, inboundPoller.takePostWakePromotion() {
            store.saveTelegramInboundCursor(acked.promotedAfterWake())
        } else {
            store.saveTelegramInboundCursor(acked)
        }
    }

    func applyTelegramUpdates(_ updates: [TelegramInboundUpdate], drain: TelegramInboundDrain) {
        let secrets = readNotifSecrets()
        let enabled = engine.preferences.telegramInboundEnabled
        for update in updates {
            if update.isCallback {
                if let callback = update.callback { questionRelay.handleTelegram(callback, drain: drain) }
                continue
            }
            let intent = TelegramInboundPolicy.intent(
                enabled: enabled,
                botToken: secrets.telegramBotToken,
                savedChatId: secrets.telegramChatId,
                savedUserId: secrets.telegramQuestionUserId,
                botUsername: telegramBotUsername,
                update: update
            )
            switch TelegramInboundDispatch.effect(drain: drain, intent: intent) {
            case .ignore:
                continue
            case .missedWhileAsleep:
                sendTelegramInboundReply(
                    TelegramInboundCopy.missedWhileAsleep,
                    token: secrets.telegramBotToken,
                    chatId: secrets.telegramChatId
                )
            case .apply(.help):
                sendTelegramInboundReply(
                    TelegramInboundCopy.help,
                    token: secrets.telegramBotToken,
                    chatId: secrets.telegramChatId
                )
            case .apply(.status):
                pollLid()
                let now = Date()
                let agentsBusy = cachedAgentsBusy(now: now)
                let safety = liveStatusSafety()
                sendTelegramInboundReply(
                    TelegramInboundCopy.status(
                        engine.telegramWatchStatus(
                            now: now,
                            agentsBusy: agentsBusy,
                            lowPowerMode: safety.lowPowerMode,
                            safety: safety
                        ),
                        now: now
                    ),
                    token: secrets.telegramBotToken,
                    chatId: secrets.telegramChatId
                )
            case .apply(.arm):
                applyTelegramArm(
                    token: secrets.telegramBotToken,
                    chatId: secrets.telegramChatId
                )
            case .apply(.disarm):
                applyTelegramDisarm(
                    token: secrets.telegramBotToken,
                    chatId: secrets.telegramChatId
                )
            case .apply(.ignore):
                continue
            }
        }
    }

    func applyTelegramArm(token: String?, chatId: String?) {
        if TelegramInboundIntent.arm.shouldSetEngaged(currentlyEngaged: engine.engaged) == true {
            // Nobody is at the Mac for an admin prompt, and its modal would stall every bot reply.
            setEngaged(true, allowInstall: false)
        }
        let text = engine.engaged
            ? TelegramInboundCopy.armed(duration: engine.preferences.duration)
            : armNeedsGrant ? TelegramInboundCopy.armNeedsGrant : TelegramInboundCopy.armFailed
        sendTelegramInboundReply(text, token: token, chatId: chatId)
    }

    func applyTelegramDisarm(token: String?, chatId: String?) {
        let wasEngaged = engine.engaged
        guard let sleepResult = disarmWatch() else {
            sendTelegramInboundReply(TelegramInboundCopy.disarmFailed, token: token, chatId: chatId)
            return
        }
        sendTelegramInboundReply(
            inboundDisarmReply(
                TelegramInboundCopy.disarmed(wasEngaged: wasEngaged, sleepRequested: disarmRequestedSleep(sleepResult)),
                sleepResult: sleepResult
            ),
            token: token,
            chatId: chatId
        )
    }

    func sendTelegramInboundReply(_ text: String, token: String?, chatId: String?) {
        guard
            let token,
            let chatId,
            let request = NotifOutboundRequestFactory.telegram(
                botToken: token,
                chatId: chatId,
                text: text
            )
        else { return }
        Task { await TelegramInboundHTTP.send(request) }
    }
}
