import Foundation

/// Why a `getUpdates` poll failed, and what the poller does about it.
public enum TelegramPollFailure: Equatable, Sendable {
    /// Fails the same way until the token changes. Say why once and stop polling.
    case paused(String)
    /// Another reader holds the bot's updates. Say why once and keep trying.
    case conflict(String)
    case rateLimited(seconds: Int)
    case transient

    public static func classify(status: Int?, body: Data?) -> TelegramPollFailure {
        switch status {
        case 401, 404:
            return .paused("Telegram rejected the bot token. Check it in Notif → Telegram. Telegram inbound is paused until it changes.")
        case 409:
            return .conflict("Another app is reading this Telegram bot's updates, or a webhook is set on it. Agrypnos can't receive commands until that stops.")
        case 429:
            let parameters = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["parameters"]
            let seconds = (parameters as? [String: Any])?["retry_after"] as? Int
            return .rateLimited(seconds: max(seconds ?? 5, 1))
        default:
            return .transient
        }
    }
}
