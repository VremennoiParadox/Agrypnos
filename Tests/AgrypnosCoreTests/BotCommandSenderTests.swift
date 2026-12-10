import XCTest
@testable import AgrypnosCore

/// Human decision 2026-12-10: with a saved user id, only that person's bot commands run.
final class BotCommandSenderTests: XCTestCase {
    private func telegram(_ sender: String?) -> TelegramInboundUpdate {
        TelegramInboundUpdate(updateId: 1, chatId: "-100", text: "/disarm", senderId: sender)
    }

    func testTelegramCommandNeedsTheSavedUserWhenOneIsSaved() {
        func intent(_ sender: String?, saved: String?) -> TelegramInboundIntent {
            TelegramInboundPolicy.intent(enabled: true, botToken: "t", savedChatId: "-100",
                                         savedUserId: saved, update: telegram(sender))
        }
        XCTAssertEqual(intent("7", saved: "7"), .disarm)
        XCTAssertEqual(intent("8", saved: "7"), .ignore)
        XCTAssertEqual(intent(nil, saved: "7"), .ignore)
        XCTAssertEqual(intent("8", saved: nil), .disarm, "no saved user id: the chat rule alone, as before")
    }

    func testTelegramParserReadsTheSender() {
        let json = Data(#"{"ok":true,"result":[{"update_id":5,"message":{"chat":{"id":-100},"from":{"id":7},"text":"/status"}}]}"#.utf8)
        XCTAssertEqual(TelegramGetUpdatesParser.parse(json).first?.senderId, "7")
    }

    func testDiscordCommandNeedsTheSavedUserWhenOneIsSaved() {
        let update = DiscordInboundUpdate(channelId: "42", text: "/disarm", senderId: "8")
        XCTAssertEqual(DiscordInboundPolicy.intent(enabled: true, botToken: "t", savedChannelId: "42",
                                                   savedUserId: "7", update: update), .ignore)
        XCTAssertEqual(DiscordInboundPolicy.intent(enabled: true, botToken: "t", savedChannelId: "42",
                                                   savedUserId: "8", update: update), .disarm)
        XCTAssertEqual(DiscordInboundPolicy.intent(enabled: true, botToken: "t", savedChannelId: "42",
                                                   savedUserId: nil, update: update), .disarm)
    }

    func testDiscordParserReadsMessageAuthorAndSlashUser() {
        let message = DiscordGatewayParser.messageUpdate(["channel_id": "42", "content": "/status", "author": ["id": "7"]])
        XCTAssertEqual(message?.senderId, "7")
        let slash = DiscordGatewayParser.slashUpdate(["type": 2, "channel_id": "42", "id": "1", "token": "x",
                                                     "data": ["name": "status"], "member": ["user": ["id": "9"]]])
        XCTAssertEqual(slash?.senderId, "9")
        let dm = DiscordGatewayParser.slashUpdate(["type": 2, "channel_id": "42", "id": "1", "token": "x",
                                                  "data": ["name": "status"], "user": ["id": "10"]])
        XCTAssertEqual(dm?.senderId, "10")
    }

    /// In a group, a command addressed to another bot (`/disarm@OtherBot`) is not for Agrypnos.
    func testTelegramCommandForAnotherBotIsIgnored() {
        XCTAssertNil(TelegramInboundCommand.parse("/disarm@OtherBot", botUsername: "MyAgrypnosBot"))
        XCTAssertEqual(TelegramInboundCommand.parse("/disarm@myagrypnosbot", botUsername: "MyAgrypnosBot"), .disarm)
        XCTAssertEqual(TelegramInboundCommand.parse("/disarm", botUsername: "MyAgrypnosBot"), .disarm)
        XCTAssertEqual(TelegramInboundCommand.parse("/disarm@OtherBot", botUsername: nil), .disarm, "name not known yet")
    }

    func testGetMeUsernameIsRead() {
        let data = Data(#"{"ok":true,"result":{"id":1,"is_bot":true,"username":"MyAgrypnosBot"}}"#.utf8)
        XCTAssertEqual(TelegramGetUpdatesParser.botUsername(data), "MyAgrypnosBot")
        XCTAssertNotNil(NotifOutboundRequestFactory.telegramGetMe(botToken: "123:abc"))
    }
}
