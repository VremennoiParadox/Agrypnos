import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

final class PreferencesStore {
    static let key = "agrypnos.preferences.v1"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> UserPreferences {
        guard let data = defaults.data(forKey: Self.key) else { return .default }
        return (try? JSONDecoder().decode(UserPreferences.self, from: data)) ?? .default
    }

    func save(_ preferences: UserPreferences) {
        if let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: Self.key)
        }
    }

    static let wakeHoldOwnedKey = "agrypnos.wakeHold.owned"

    /// Agrypnos set the current `disablesleep` hold. A hold without this mark belongs to someone else
    /// (the user's own pmset, another tool, another account's Agrypnos) and is left alone.
    var wakeHoldOwned: Bool {
        get { defaults.bool(forKey: Self.wakeHoldOwnedKey) }
        set { defaults.set(newValue, forKey: Self.wakeHoldOwnedKey) }
    }

    static let telegramInboundOffsetKey = "agrypnos.telegramInbound.offset"
    static let telegramInboundSeededKey = "agrypnos.telegramInbound.seeded"
    static let telegramInboundWakeMissKey = "agrypnos.telegramInbound.wakeMiss"

    func loadTelegramInboundCursor() -> TelegramInboundCursor {
        TelegramInboundCursor(
            offset: Int64(defaults.integer(forKey: Self.telegramInboundOffsetKey)),
            seeded: defaults.bool(forKey: Self.telegramInboundSeededKey),
            wakeMiss: defaults.bool(forKey: Self.telegramInboundWakeMissKey)
        )
    }

    func saveTelegramInboundCursor(_ cursor: TelegramInboundCursor) {
        defaults.set(cursor.offset, forKey: Self.telegramInboundOffsetKey)
        defaults.set(cursor.seeded, forKey: Self.telegramInboundSeededKey)
        defaults.set(cursor.wakeMiss, forKey: Self.telegramInboundWakeMissKey)
    }

    func resetTelegramInboundCursor() {
        defaults.removeObject(forKey: Self.telegramInboundOffsetKey)
        defaults.removeObject(forKey: Self.telegramInboundSeededKey)
        defaults.removeObject(forKey: Self.telegramInboundWakeMissKey)
    }

    static let discordInboundCursorKey = "agrypnos.discordInbound.cursor"

    func loadDiscordInboundCursor() -> DiscordInboundCursor {
        DiscordInboundCursorCodec.decode(defaults.data(forKey: Self.discordInboundCursorKey))
    }

    func saveDiscordInboundCursor(_ cursor: DiscordInboundCursor) {
        defaults.set(DiscordInboundCursorCodec.encode(cursor), forKey: Self.discordInboundCursorKey)
    }

    func resetDiscordInboundCursor() {
        defaults.removeObject(forKey: Self.discordInboundCursorKey)
    }
}
