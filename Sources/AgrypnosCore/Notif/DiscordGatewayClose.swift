import Foundation

/// Gateway close codes that fail the same way on every retry. Others reconnect as before.
public enum DiscordGatewayClose: Sendable {
    public static func fatalMessage(code: Int) -> String? {
        switch code {
        case 4004:
            return "Discord rejected the bot token. Check it in Notif → Discord. Discord inbound is paused until it changes."
        case 4013, 4014:
            return "Discord refused the bot's intents. Turn on Message Content Intent for your bot in the Discord Developer Portal, then turn Discord inbound off and on."
        case 4010, 4011, 4012:
            return "Discord closed the connection (code \(code)). Discord inbound is paused until its settings change."
        default:
            return nil
        }
    }
}
