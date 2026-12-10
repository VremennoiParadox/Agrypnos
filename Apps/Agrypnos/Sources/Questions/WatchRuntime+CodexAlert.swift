import Foundation
#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    var codexHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json")
    }

    var codexAlertCaption: String {
        if let failure = codexSetupFailure { return failure }
        if preferences.codexAlertEnabled { return QuestionSetupChrome.codexTrustStatus }
        return "Codex: alerts off."
    }

    private func codexHasDestination() -> Bool {
        let secrets = readNotifSecrets()
        return !NotifIdlePostPolicy.destinations(
            discordBotToken: secrets.discordBotToken,
            discordChannelId: secrets.discordChannelId,
            telegramBotToken: secrets.telegramBotToken,
            telegramChatId: secrets.telegramChatId
        ).isEmpty
    }

    private func codexSetupFailed(_ text: String) -> Bool {
        codexSetupFailure = text
        notify(text)
        delegate?.watchRuntimeDidChange(self)
        return false
    }

    func enableCodexAlerts() -> Bool {
        guard codexHasDestination() else {
            return codexSetupFailed("Save a Telegram chat or Discord bot token and channel id first.")
        }
        do {
            guard let command = HookInstall.command(flag: CodexAlertHook.flag) else {
                return codexSetupFailed("Codex: " + HookInstall.moveFirst)
            }
            let url = codexHooksURLOverride ?? codexHooksURL
            let existing = (try? Data(contentsOf: url)) ?? Data()
            let merged = try CodexAlertHook.enable(hooksJSON: existing, command: command)
            try HookInstall.write(merged, to: url)
            engine.preferences.codexAlertEnabled = true
            codexSetupFailure = nil
            store.save(engine.preferences)
            syncCodexAlerts()
            delegate?.watchRuntimeDidChange(self)
            return true
        } catch {
            return codexSetupFailed("Codex: couldn't merge ~/.codex/hooks.json. Existing hooks were left as they were.")
        }
    }

    /// A moved or updated app leaves the saved hook path stale. Rewrite it only when it differs.
    func refreshCodexHookPath() {
        let url = codexHooksURLOverride ?? codexHooksURL
        guard preferences.codexAlertEnabled,
              let command = HookInstall.command(flag: CodexAlertHook.flag),
              let data = try? Data(contentsOf: url),
              let saved = CodexAlertHook.installedCommand(hooksJSON: data), saved != command,
              let merged = try? CodexAlertHook.enable(hooksJSON: data, command: command) else { return }
        try? HookInstall.write(merged, to: url)
    }

    func refreshInstalledHookPaths() {
        refreshClaudeHookPath()
        refreshCodexHookPath()
    }

    func disableCodexAlerts() {
        let url = codexHooksURLOverride ?? codexHooksURL
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let existing = try Data(contentsOf: url)
                let stripped = try CodexAlertHook.disable(hooksJSON: existing)
                try HookInstall.write(stripped, to: url)
            }
            stopCodexAlerts()
            engine.preferences.codexAlertEnabled = false
            codexSetupFailure = nil
            store.save(engine.preferences)
            delegate?.watchRuntimeDidChange(self)
        } catch {
            _ = codexSetupFailed("Codex: couldn't update ~/.codex/hooks.json. Existing hooks were left as they were.")
        }
    }

    func stopCodexAlerts() {
        codexAlertSource?.stop()
        codexAlertSource = nil
    }

    func syncCodexAlerts() {
        let want = !questionSourcesSuspended && !questionSourcesTerminated
            && preferences.codexAlertEnabled
            && codexHasDestination()
        if !want {
            stopCodexAlerts()
            return
        }
        if codexAlertSource != nil { return }
        let source = CodexAlertHookSource(
            socketURL: codexSocketURLOverride ?? CodexAlertHookProcess.defaultSocketURL(),
            receive: { [weak self] data in
                guard let self, let notice = CodexAlertHook.notice(data) else { return }
                guard self.engine.engaged else { return }   // like forwarded questions: only while Keep awake is on
                self.codexPostedSentences.append(notice)
                guard !self.codexSuppressNetwork else { return }
                Task { await self.postCodexAlert(notice) }
            })
        do { try source.start(); codexAlertSource = source }
        catch { codexSetupFailure = "Codex: couldn't listen for the waiting alert." }
    }

    func postCodexAlert(_ sentence: String) async {
        let secrets = readNotifSecrets()
        let channels = NotifIdlePostPolicy.destinations(
            discordBotToken: secrets.discordBotToken,
            discordChannelId: secrets.discordChannelId,
            telegramBotToken: secrets.telegramBotToken,
            telegramChatId: secrets.telegramChatId
        )
        var requests: [NotifOutboundRequest] = []
        if channels.contains(.discord),
           let token = secrets.discordBotToken,
           let channel = secrets.discordChannelId,
           // The agent wrote this text: no mentions or pings from it.
           let request = DiscordQuestionMessage.notice(sentence, botToken: token, channelID: channel) {
            requests.append(request)
        }
        if channels.contains(.telegram),
           let token = secrets.telegramBotToken,
           let chat = secrets.telegramChatId,
           let request = NotifOutboundRequestFactory.telegram(botToken: token, chatId: chat, text: sentence) {
            requests.append(request)
        }
        await QuestionNoticeSender.deliver(requests)
    }
}
