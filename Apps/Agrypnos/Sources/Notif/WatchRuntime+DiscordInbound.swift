import AppKit
import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    func inboundNeedsLid() -> Bool {
        telegramInboundIsPolling() || discordInboundIsReceiving()
    }

    func discordInboundIsReceiving() -> Bool {
        guard engine.preferences.discordInboundEnabled else { return false }
        let secrets = readNotifSecrets()
        return DiscordInboundPolicy.shouldReceive(
            enabled: engine.preferences.discordInboundEnabled,
            botToken: secrets.discordBotToken,
            channelId: secrets.discordChannelId
        )
    }

    func beginDiscordInboundSession() {
        // A wake-miss stored by a run that ended asleep stays wake-miss, as Telegram's does.
        let cursor = store.loadDiscordInboundCursor()
        store.saveDiscordInboundCursor(cursor.wakeMiss ? cursor.startingWakeMiss() : cursor.startingSession())
    }

    func beginDiscordInboundWakeMissSession() {
        store.saveDiscordInboundCursor(store.loadDiscordInboundCursor().startingWakeMiss())
    }

    func discordInboundSnapshot() -> DiscordInboundSnapshot {
        let secrets = readNotifSecrets()
        return DiscordInboundSnapshot(
            enabled: engine.preferences.discordInboundEnabled,
            token: secrets.discordBotToken,
            channelId: secrets.discordChannelId,
            cursor: store.loadDiscordInboundCursor()
        )
    }

    func handleDiscordGatewayFrame(
        _ frame: DiscordGatewayFrame,
        generation: UInt64,
        socketToken: String?
    ) -> [DiscordGatewayEffect] {
        guard discordGateway.accepts(generation: generation) else { return [] }
        let secrets = readNotifSecrets()
        guard DiscordInboundPolicy.sameBot(
            fetchedToken: socketToken,
            currentToken: secrets.discordBotToken
        ) else { return [] }
        var session = DiscordGatewaySession(cursor: store.loadDiscordInboundCursor())
        let effects = session.handle(frame)
        store.saveDiscordInboundCursor(session.cursor)
        return effects
    }

    func registerDiscordBotCommands(applicationId: String?) {
        let secrets = readNotifSecrets()
        guard discordInboundIsReceiving(), let token = secrets.discordBotToken else { return }
        if let applicationId {
            discordApplicationId = applicationId
        }
        Task {
            var appId = applicationId
            if let request = DiscordInboundRequestFactory.currentApplication(botToken: token),
               let data = await TelegramInboundHTTP.fetch(request),
               let parsed = DiscordApplicationParser.id(from: data)
            {
                appId = parsed
            }
            if let appId {
                await MainActor.run { self.discordApplicationId = appId }
            }
            guard let appId,
                  let put = DiscordInboundRequestFactory.bulkOverwriteCommands(
                      botToken: token,
                      applicationId: appId
                  )
            else { return }
            await TelegramInboundHTTP.send(put)
        }
    }

    func applyDiscordQuestionInteraction(_ click: DiscordQuestionInteraction,
                                         generation: UInt64, socketToken: String?) {
        let drain = store.loadDiscordInboundCursor().drain
        let secrets = readNotifSecrets()
        guard DiscordInboundPolicy.sameBot(fetchedToken: socketToken, currentToken: secrets.discordBotToken) else { return }
        if let request = DiscordQuestionMessage.deferInteraction(interactionID: click.interactionID,
            token: click.interactionToken) {
            Task { _ = await TelegramInboundHTTP.exchangeQuestion(request) }
        }
        guard DiscordDeferredSlash.shouldApply(capturedDrain: drain,
            current: discordGateway.currentSlashEpoch, captured: generation) else { return }
        questionRelay.handleDiscord(click, drain: drain)
    }

    func applyDiscordInbound(
        _ update: DiscordInboundUpdate,
        generation: UInt64,
        socketToken: String?
    ) {
        let capturedDrain = store.loadDiscordInboundCursor().drain
        if update.source == .slash,
           let interactionId = update.interactionId,
           let interactionToken = update.interactionToken,
           let deferRequest = DiscordInboundRequestFactory.interactionDefer(
               interactionId: interactionId,
               interactionToken: interactionToken
           )
        {
            Task {
                await TelegramInboundHTTP.send(deferRequest)
                await MainActor.run {
                    if DiscordDeferredSlash.shouldApply(
                        capturedDrain: capturedDrain,
                        current: self.discordGateway.currentSlashEpoch,
                        captured: generation
                    ) {
                        self.finishDiscordInbound(
                            update,
                            slashDeferred: true,
                            socketToken: socketToken,
                            capturedDrain: capturedDrain
                        )
                    } else if DiscordDeferredSlash.shouldReplyMissedWhileAsleep(
                        capturedDrain: capturedDrain,
                        current: self.discordGateway.currentSlashEpoch,
                        captured: generation
                    ) {
                        self.sendDiscordInboundReply(
                            DiscordInboundCopy.missedWhileAsleep,
                            update: update,
                            token: readNotifSecrets().discordBotToken,
                            slashDeferred: true
                        )
                    } else {
                        self.finishDiscordInbound(
                            update,
                            slashDeferred: true,
                            socketToken: socketToken,
                            capturedDrain: capturedDrain
                        )
                    }
                }
            }
            return
        }
        finishDiscordInbound(
            update,
            slashDeferred: false,
            socketToken: socketToken,
            capturedDrain: capturedDrain
        )
    }

    func finishDiscordInbound(
        _ update: DiscordInboundUpdate,
        slashDeferred: Bool,
        socketToken: String?,
        capturedDrain: TelegramInboundDrain
    ) {
        let secrets = readNotifSecrets()
        guard DiscordInboundPolicy.sameBot(
            fetchedToken: socketToken,
            currentToken: secrets.discordBotToken
        ) else { return }
        let enabled = engine.preferences.discordInboundEnabled
        let intent = DiscordInboundPolicy.intent(
            enabled: enabled,
            botToken: secrets.discordBotToken,
            savedChannelId: secrets.discordChannelId,
            savedUserId: secrets.discordQuestionUserId,
            update: update
        )
        let effect = TelegramInboundDispatch.effect(drain: capturedDrain, intent: intent)
        let reply: String?
        switch effect {
        case .ignore:
            reply = DiscordInboundPolicy.slashIgnoreReply(source: update.source)
        case .missedWhileAsleep:
            reply = DiscordInboundCopy.missedWhileAsleep
        case .apply(.help):
            reply = DiscordInboundCopy.help
            case .apply(.status):
            pollLid()
            let now = Date()
            let agentsBusy = cachedAgentsBusy(now: now)
            let safety = liveStatusSafety()
            reply = DiscordInboundCopy.reply(
                intent: .status,
                status: engine.telegramWatchStatus(
                    now: now,
                    agentsBusy: agentsBusy,
                    lowPowerMode: safety.lowPowerMode,
                    safety: safety
                ),
                now: now
            )
        case .apply(.arm):
            reply = applyDiscordArm()
        case .apply(.disarm):
            reply = applyDiscordDisarm()
        case .apply(.ignore):
            reply = DiscordInboundPolicy.slashIgnoreReply(source: update.source)
        }
        if let reply {
            sendDiscordInboundReply(
                reply,
                update: update,
                token: secrets.discordBotToken,
                slashDeferred: slashDeferred
            )
        }
    }

    func applyDiscordArm() -> String {
        if TelegramInboundIntent.arm.shouldSetEngaged(currentlyEngaged: engine.engaged) == true {
            // Nobody is at the Mac for an admin prompt, and its modal would stall every bot reply.
            setEngaged(true, allowInstall: false)
        }
        return engine.engaged
            ? DiscordInboundCopy.armed(duration: engine.preferences.duration)
            : armNeedsGrant ? TelegramInboundCopy.armNeedsGrant : TelegramInboundCopy.armFailed
    }

    func applyDiscordDisarm() -> String {
        let wasEngaged = engine.engaged
        guard let sleepResult = disarmWatch() else { return TelegramInboundCopy.disarmFailed }
        return inboundDisarmReply(
            DiscordInboundCopy.disarmed(wasEngaged: wasEngaged, sleepRequested: disarmRequestedSleep(sleepResult)),
            sleepResult: sleepResult
        )
    }

    func sendDiscordInboundReply(
        _ text: String,
        update: DiscordInboundUpdate,
        token: String?,
        slashDeferred: Bool = false
    ) {
        if update.source == .slash,
           let interactionId = update.interactionId,
           let interactionToken = update.interactionToken
        {
            if slashDeferred {
                Task {
                    var appId = await MainActor.run { self.discordApplicationId }
                    if appId == nil, let token,
                       let request = DiscordInboundRequestFactory.currentApplication(botToken: token),
                       let data = await TelegramInboundHTTP.fetch(request)
                    {
                        appId = DiscordApplicationParser.id(from: data)
                        if let appId {
                            await MainActor.run { self.discordApplicationId = appId }
                        }
                    }
                    guard let appId,
                          let request = DiscordInboundRequestFactory.interactionEditOriginal(
                              applicationId: appId,
                              interactionToken: interactionToken,
                              content: text
                          )
                    else { return }
                    await TelegramInboundHTTP.send(request)
                }
                return
            }
            guard let request = DiscordInboundRequestFactory.interactionCallback(
                interactionId: interactionId,
                interactionToken: interactionToken,
                content: text
            ) else { return }
            Task { await TelegramInboundHTTP.send(request) }
            return
        }
        guard let token,
              let request = DiscordInboundRequestFactory.channelMessage(
                  botToken: token,
                  channelId: update.channelId,
                  content: text
              )
        else { return }
        Task { await TelegramInboundHTTP.send(request) }
    }
}
