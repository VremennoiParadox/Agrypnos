import Foundation

public enum TelegramInboundIntent: Equatable, Sendable {
    case ignore
    case arm
    case disarm
    case status
    case help

    /// Shared Mac + Core decision. nil means do not call WatchEngine engage.
    public func shouldSetEngaged(currentlyEngaged: Bool) -> Bool? {
        switch self {
        case .arm:
            return currentlyEngaged ? nil : true
        case .disarm:
            return currentlyEngaged ? false : nil
        case .ignore, .status, .help:
            return nil
        }
    }
}

public enum TelegramInboundCommand: Equatable, Sendable {
    case arm
    case disarm
    case status
    case help

    /// `botUsername` from `getMe`: a command addressed to another bot (`/disarm@OtherBot`) is not ours.
    public static func parse(_ text: String, botUsername: String? = nil) -> TelegramInboundCommand? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") {
            trimmed.removeFirst()
        }
        if let at = trimmed.firstIndex(of: "@") {
            let addressee = trimmed[trimmed.index(after: at)...]
            if let botUsername, addressee.lowercased() != botUsername.lowercased() { return nil }
            trimmed = String(trimmed[..<at])
        }
        switch trimmed.lowercased() {
        case "arm": return .arm
        case "disarm": return .disarm
        case "status": return .status
        case "help": return .help
        default: return nil
        }
    }

    var intent: TelegramInboundIntent {
        switch self {
        case .arm: return .arm
        case .disarm: return .disarm
        case .status: return .status
        case .help: return .help
        }
    }
}

public struct TelegramInboundUpdate: Equatable, Sendable {
    public var updateId: Int64
    public var chatId: String
    public var text: String?
    public var callback: TelegramQuestionCallback?
    public var isCallback: Bool
    /// `message.from.id`. With a saved user id, only that person's commands run.
    public var senderId: String?

    public init(updateId: Int64, chatId: String, text: String?, callback: TelegramQuestionCallback? = nil,
                isCallback: Bool = false, senderId: String? = nil) {
        self.updateId = updateId
        self.chatId = chatId
        self.text = text
        self.callback = callback
        self.isCallback = isCallback || callback != nil
        self.senderId = senderId
    }
}

public enum TelegramInboundPolicy: Sendable {
    public static func shouldPoll(
        enabled: Bool,
        botToken: String?,
        chatId: String?
    ) -> Bool {
        enabled
            && NotifSecretsPayload.present(botToken) != nil
            && NotifSecretsPayload.present(chatId) != nil
    }

    public static func intent(
        enabled: Bool,
        botToken: String?,
        savedChatId: String?,
        savedUserId: String? = nil,
        botUsername: String? = nil,
        update: TelegramInboundUpdate
    ) -> TelegramInboundIntent {
        guard !update.isCallback, shouldPoll(enabled: enabled, botToken: botToken, chatId: savedChatId) else {
            return .ignore
        }
        guard chatMatches(saved: savedChatId, incoming: update.chatId),
              BotCommandSender.allowed(savedUserId: savedUserId, senderId: update.senderId) else {
            return .ignore
        }
        guard let text = update.text else { return .ignore }
        return TelegramInboundCommand.parse(text, botUsername: botUsername)?.intent ?? .ignore
    }

    public static func sameBot(fetchedToken: String?, currentToken: String?) -> Bool {
        NotifSecretsPayload.present(fetchedToken) != nil
            && NotifSecretsPayload.present(fetchedToken) == NotifSecretsPayload.present(currentToken)
    }

    static func chatMatches(saved: String?, incoming: String) -> Bool {
        guard let saved = NotifSecretsPayload.present(saved) else { return false }
        let incomingTrimmed = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        if saved == incomingTrimmed { return true }
        if let a = Int64(saved), let b = Int64(incomingTrimmed), a == b { return true }
        return false
    }
}

public enum TelegramInboundOffset: Sendable {
    public static func next(current: Int64, updates: [TelegramInboundUpdate]) -> Int64 {
        guard let maxId = updates.map(\.updateId).max() else { return current }
        return max(current, maxId + 1)
    }
}

public enum TelegramInboundPoll: Sendable {
    public static let drainSeconds = 0
    public static let longPollSeconds = 25
    /// Telegram's most updates per call. A drain batch this full may have more behind it.
    public static let batchLimit = 100
}

/// `getUpdates` offset plus a one-shot backlog drain. Unseeded first poll acks without running commands.
public struct TelegramInboundCursor: Equatable, Sendable {
    public var offset: Int64
    public var seeded: Bool
    public var wakeMiss: Bool

    public static let unset = TelegramInboundCursor(offset: 0, seeded: false, wakeMiss: false)

    public init(offset: Int64, seeded: Bool, wakeMiss: Bool = false) {
        self.offset = max(0, offset)
        self.seeded = seeded
        self.wakeMiss = seeded ? false : wakeMiss
    }

    public var shouldApplyCommands: Bool { seeded }

    public var drain: TelegramInboundDrain {
        if seeded { return .live }
        return wakeMiss ? .wakeMiss : .leftover
    }

    /// Drain poll is timeout 0 so a live first command after start is not swallowed by a long-poll.
    public var pollTimeout: Int {
        seeded ? TelegramInboundPoll.longPollSeconds : TelegramInboundPoll.drainSeconds
    }

    /// Setup / quit / inbound off: keep the offset, skip leftover commands once, silent.
    public func startingSession() -> TelegramInboundCursor {
        TelegramInboundCursor(offset: offset, seeded: false, wakeMiss: false)
    }

    /// Cold start. A stored wake-miss stays wake-miss. Any other cursor is leftover.
    public func startingLaunch() -> TelegramInboundCursor {
        wakeMiss ? startingWakeMiss() : startingSession()
    }

    /// Sleep wake: drain queued commands without applying, then reply missed-while-asleep.
    public func startingWakeMiss() -> TelegramInboundCursor {
        TelegramInboundCursor(offset: offset, seeded: false, wakeMiss: true)
    }

    public func acknowledging(_ updates: [TelegramInboundUpdate]) -> TelegramInboundCursor {
        let next = TelegramInboundOffset.next(current: offset, updates: updates)
        if wakeMiss {
            return TelegramInboundCursor(offset: next, seeded: false, wakeMiss: true)
        }
        // A full drain batch: keep draining, or the queue past it would run live.
        let drainedAll = seeded || updates.count < TelegramInboundPoll.batchLimit
        return TelegramInboundCursor(offset: next, seeded: drainedAll, wakeMiss: false)
    }

    /// After the wake-miss drain has been acked, the next poll is live.
    public func promotedAfterWake() -> TelegramInboundCursor {
        TelegramInboundCursor(offset: offset, seeded: true, wakeMiss: false)
    }
}

public enum TelegramInboundGeneration: Sendable {
    public static func allowsApply(current: UInt64, captured: UInt64) -> Bool {
        current == captured
    }
}

public enum TelegramInboundCopy: Sendable {
    public static let keepOn = "Keep awake is on."
    public static let keepOff = "Keep awake is off."
    public static let armFailed = "Couldn't turn Keep awake on."
    public static let armNeedsGrant =
        "Couldn't turn Keep awake on. It needs the one-time lid-close grant. Turn Keep awake on once at the Mac to install it."
    public static let disarmFailed = "Couldn't confirm the wake hold cleared. The Mac may still be held awake."
    public static let commandsHelp = "Commands on your Telegram bot: arm, disarm, status."
    public static let missedWhileAsleep =
        "Missed while asleep. That command didn't run. Send it again if you still want it."
    public static let help = """
    /arm: turn Keep awake on.
    /disarm: turn Keep awake off. With the lid open the Mac stays awake. With the lid confirmed closed it also goes to sleep, even if Keep awake was already off.
    /status: what Agrypnos knows right now. Keep awake, How long, time left on a timer, lid, panel mode, agent activity in Agents mode, when Keep awake last turned off and why, live battery when known, and your safety settings.
    /help: this list.

    No reply usually means the Mac is asleep, or Agrypnos isn't polling. Commands sent in the meantime don't run when it wakes. You get "Missed while asleep." instead.
    """

    public static func armed(duration: DurationOption) -> String {
        "Keep awake is on. How long is \(duration.segmentTitle)."
    }

    /// `sleepRequested` is true only when the lid was confirmed closed and the Mac was asked to sleep.
    public static func disarmed(wasEngaged: Bool, sleepRequested: Bool) -> String {
        let first = wasEngaged ? keepOff : "Keep awake was already off."
        let lid = sleepRequested
            ? "The lid is confirmed closed, so Agrypnos is asking the Mac to sleep."
            : "The lid isn't confirmed closed, so the Mac stays awake."
        return first + " " + lid
    }

    public static func status(
        _ snapshot: TelegramWatchStatus,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String {
        TelegramWatchStatusCopy.reply(snapshot, now: now, calendar: calendar, locale: locale)
    }

    public static func reply(
        intent: TelegramInboundIntent,
        engaged: Bool,
        duration: DurationOption
    ) -> String? {
        switch intent {
        case .ignore, .status: return nil
        case .arm: return armed(duration: duration)
        case .disarm: return disarmed(wasEngaged: engaged, sleepRequested: false)
        case .help: return help
        }
    }

    public static func reply(
        intent: TelegramInboundIntent,
        status snapshot: TelegramWatchStatus,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String? {
        switch intent {
        case .ignore: return nil
        case .arm: return armed(duration: snapshot.duration)
        case .disarm: return disarmed(wasEngaged: snapshot.engaged, sleepRequested: false)
        case .status: return status(snapshot, now: now, calendar: calendar, locale: locale)
        case .help: return help
        }
    }
}

public enum TelegramGetUpdatesParser: Sendable {
    public static func accepted(_ data: Data) -> Bool {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["ok"] as? Bool == true
        else {
            return false
        }
        return true
    }

    /// `getMe`'s `result.username`.
    public static func botUsername(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["ok"] as? Bool == true else { return nil }
        return NotifSecretsPayload.present((object["result"] as? [String: Any])?["username"] as? String)
    }

    public static func parse(_ data: Data) -> [TelegramInboundUpdate] {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["ok"] as? Bool == true,
            let result = object["result"] as? [Any]
        else {
            return []
        }
        return result.compactMap(update(from:))
    }

    static func update(from raw: Any) -> TelegramInboundUpdate? {
        guard let object = raw as? [String: Any] else { return nil }
        guard let updateId = int64(object["update_id"]) else { return nil }
        let isCallback = object.keys.contains("callback_query")
        let callback = TelegramQuestionCallback.parse(object["callback_query"])
        let message = object["message"] as? [String: Any]
        let chat = message?["chat"] as? [String: Any]
        let chatId = chatId(from: chat?["id"]) ?? ""
        return TelegramInboundUpdate(
            updateId: updateId,
            chatId: chatId,
            text: message?["text"] as? String,
            callback: callback, isCallback: isCallback,
            senderId: self.chatId(from: (message?["from"] as? [String: Any])?["id"])
        )
    }

    static func chatId(from value: Any?) -> String? {
        if let string = value as? String {
            return NotifSecretsPayload.present(string)
        }
        if let n = int64(value) {
            return String(n)
        }
        return nil
    }

    static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let i as Int64: return i
        case let i as Int: return Int64(i)
        case let i as UInt64 where i <= UInt64(Int64.max): return Int64(i)
        case let n as NSNumber: return n.int64Value
        case let d as Double where d.rounded() == d: return Int64(d)
        case let s as String: return Int64(s)
        default: return nil
        }
    }
}

/// Human decision 2026-12-10: with a saved Telegram or Discord user id, only that person's commands run.
/// Without one, the saved chat or channel alone decides, as before.
public enum BotCommandSender: Sendable {
    public static func allowed(savedUserId: String?, senderId: String?) -> Bool {
        guard let saved = NotifSecretsPayload.present(savedUserId) else { return true }
        return senderId?.trimmingCharacters(in: .whitespacesAndNewlines) == saved
    }
}
