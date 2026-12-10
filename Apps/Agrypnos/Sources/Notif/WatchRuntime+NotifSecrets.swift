import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    func notifSecrets() -> NotifSecrets {
        readNotifSecrets()
    }

    @discardableResult
    func setNotifTelegramBotToken(_ value: String?) -> Bool {
        guard NotifSecretsPayload.present(value) != readNotifSecrets().telegramBotToken else { return true }
        questionRelay.invalidateAll()
        store.resetTelegramInboundCursor()
        inboundPoller.invalidate()
        telegramBotUsername = nil
        let saved = NotifSecretsStore.setTelegramBotToken(value)
        inboundPoller.sync()
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        return saved
    }

    @discardableResult
    func setNotifTelegramChatId(_ value: String?) -> Bool {
        guard NotifSecretsPayload.present(value) != readNotifSecrets().telegramChatId else { return true }
        questionRelay.invalidateAll()
        let saved = NotifSecretsStore.setTelegramChatId(value)
        inboundPoller.sync()
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        return saved
    }

    @discardableResult
    func setNotifDiscordBotToken(_ value: String?) -> Bool {
        guard NotifSecretsPayload.present(value) != readNotifSecrets().discordBotToken else { return true }
        questionRelay.invalidateAll()
        store.resetDiscordInboundCursor()
        discordGateway.invalidate()
        let saved = NotifSecretsStore.setDiscordBotToken(value)
        discordGateway.sync()
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        return saved
    }

    @discardableResult
    func setNotifDiscordChannelId(_ value: String?) -> Bool {
        guard NotifSecretsPayload.present(value) != readNotifSecrets().discordChannelId else { return true }
        questionRelay.invalidateAll()
        let saved = NotifSecretsStore.setDiscordChannelId(value)
        discordGateway.sync()
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        return saved
    }

    @discardableResult
    func setNotifTelegramQuestionUserId(_ value: String?) -> Bool {
        guard NotifSecretsPayload.present(value) != readNotifSecrets().telegramQuestionUserId else { return true }
        questionRelay.invalidateAll()
        let saved = NotifSecretsStore.setTelegramQuestionUserId(value)
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        return saved
    }

    @discardableResult
    func setNotifDiscordQuestionUserId(_ value: String?) -> Bool {
        guard NotifSecretsPayload.present(value) != readNotifSecrets().discordQuestionUserId else { return true }
        questionRelay.invalidateAll()
        let saved = NotifSecretsStore.setDiscordQuestionUserId(value)
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        return saved
    }

    func clearNotifSecrets() {
        questionRelay.invalidateAll()
        store.resetTelegramInboundCursor()
        store.resetDiscordInboundCursor()
        inboundPoller.invalidate()
        discordGateway.invalidate()
        NotifSecretsStore.clear()
        clearQuestionWatch()
        dropQuestionForwardingWithoutBot()
        inboundPoller.sync()
        discordGateway.sync()
    }
}
