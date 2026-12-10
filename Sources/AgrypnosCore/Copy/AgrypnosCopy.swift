import Foundation

public enum AgrypnosCopy: Sendable {
    public static let appName = "Agrypnos"
    public static let keepWatch = "Keep awake"
    public static let durationLabel = "How long"
    public static let minutesLabel = "Minutes"
    public static let minutesPlaceholder = "33"
    public static let shortcutLabel = "Shortcut"
    public static let hotkeyRecording = "Listening…"
    public static let hotkeyRecordingHint = "Press a chord with two of ⌥ ⌘ ⌃. Esc cancels."
    public static let hotkeyNeedsTwoModifiers = "Use two of ⌥ ⌘ ⌃, so it can't take over another shortcut."
    public static let keyboardDark = "Keyboard backlight off"
    public static let brightnessFloor = "Brightness floor"
    public static let brightnessFloorHelp =
        "Dim panel: when the lid closes, brightness drops to this percent."
    public static let settleGrace = "Wait after agent signals stop"
    public static let settleGraceHelp =
        "How long to wait after local busy signals stop before Keep awake turns off. A quiet gap mid-run, with no file writes or CPU use, can look finished, so this wait keeps it from ending early. Agrypnos sees only local process and session activity, not what an agent is doing. A long model reply writes nothing until it ends, so raise this wait if Keep awake turns off mid-reply."
    public static let agentInclude = "Which tools count as busy."
    public static let countTerminalSessions = "Count terminal sessions as busy"
    public static let countTerminalSessionsHelp =
        "Some agents might launch terminals for tasks like testing. While the terminal is active and executing a command, the agent might go idle and wait for the terminal. This may turn Keep awake off. Turn this on if you want to prevent that."
    public static let autoArm = "Auto-on when tools look busy"
    public static let autoArmHelp =
        "Turns Keep awake on when selected tools look busy for 30 seconds with the lid open. Needs How long set to Agents, so it turns off when the wait after agent signals stop ends. Then it waits for the next run."
    public static let autoArmGrantMissing =
        "Auto-on couldn’t turn Keep awake on: the lid-close grant isn’t installed. Turn Keep awake on once by hand to install it."
    public static let lidOpenRamp = "Brightness return when lid opens"
    public static let lidOpenRampHelp =
        "How long brightness takes to come back when the lid opens."
    public static let batteryFloor = "Auto-off at low battery"
    public static let thermalAutoOff = "Thermal auto-off"
    public static let thermalAutoOffHelp =
        "Heat turns Keep awake off. With the lid closed it also sleeps the Mac."
    public static let launchAtLogin = "Launch at login"
    public static let quit = "Quit Agrypnos"
    public static let donate = "Donate"
    public static let donateHelp = "Opens GitHub Sponsors in your browser."
    public static let donateURL = URL(string: "https://github.com/sponsors/VremennoiParadox/")!
    public static let agentsHint =
        "Keep awake turns off when the wait after agent signals stop ends (battery / thermal still apply)."
    public static let timedHint =
        "When the timer ends, Keep awake turns off and Agrypnos sends the Mac to sleep unless the lid is open."
    public static let userOffSleepHint =
        "Turning Keep awake off with the lid confirmed closed sends the Mac to sleep. With the lid open it turns Keep awake off and does not sleep the Mac."
    // User-armed watches do not auto-off on Low Power Mode, so it is not listed here.
    public static let indefiniteHint =
        "Stays on until you turn it off (battery / thermal still apply)."

    public static func indefiniteHint(thermalAutoOff: Bool) -> String {
        if thermalAutoOff {
            return AgrypnosCopy.indefiniteHint
        }
        return "Stays on until you turn it off (battery still applies)."
    }

    public static func agentsHint(thermalAutoOff: Bool) -> String {
        if thermalAutoOff {
            return AgrypnosCopy.agentsHint
        }
        return "Keep awake turns off when the wait after agent signals stop ends (battery still applies)."
    }

    public static let captionOff = ""
    public static let grantNeeded = "The lid-close grant isn’t installed yet. macOS will ask once."
    /// After "Not now" or a failed install.
    public static let grantMissing = "Keep awake stays off: it needs the lid-close grant. Turn Keep awake on again to install it."
    public static let timerEnded = "Timer ended. Keep awake turned off."
    public static let batteryEnded = "Low battery. Keep awake turned off."
    public static let thermalEnded = "Thermal pressure. Keep awake turned off."
    public static let agentsEnded = "The wait after agent signals stop ended. Keep awake turned off."
    public static let lpmEnded = "Low Power Mode. Keep awake turned off."

    public static func captionPrepared(floor: Int, panelPowerMode: PanelPowerMode = .default) -> String {
        switch panelPowerMode {
        case .floor:
            return "Armed. Waiting for lid close — then brightness floor, keyboard backlight off. Auto-off at \(floor)% battery."
        case .displaySleep:
            return "Armed and waiting for the lid to close."
        }
    }

    public static func captionLidClosed(floor: Int, panelPowerMode: PanelPowerMode = .default) -> String {
        switch panelPowerMode {
        case .floor:
            return "Lid closed. Brightness floor + keyboard backlight off. Auto-off at \(floor)% battery."
        case .displaySleep:
            return "Lid closed. Panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake. Auto-off at \(floor)% battery."
        }
    }

    public static func hotkeyHint(_ chord: HotkeyChord, registered: Bool = true) -> String {
        if !chord.isBindable {
            return "That chord needs Option, Command, or Control."
        }
        if registered {
            return "\(chord.display) toggles Keep awake"
        }
        return "\(chord.display) is not registered. Use the menu bar."
    }

    /// A remap that failed: the previous chord was registered again and still works.
    public static func hotkeyRemapFailed(_ attempted: HotkeyChord, kept: HotkeyChord) -> String {
        "\(attempted.display) couldn't be set. \(kept.display) still works."
    }

    public static func durationHint(
        option: DurationOption,
        engaged: Bool,
        remainingSeconds: Int?,
        thermalAutoOff: Bool = true
    ) -> String {
        _ = remainingSeconds
        let mode: String
        switch option {
        case .untilAgentsSettle:
            mode = agentsHint(thermalAutoOff: thermalAutoOff)
        case .oneHour, .threeHours, .custom:
            mode = timedHint
        case .indefinite:
            mode = indefiniteHint(thermalAutoOff: thermalAutoOff)
        }
        if engaged, option.minutes != nil { return mode }
        return mode + " " + userOffSleepHint
    }

    public static func countdown(seconds: Int) -> String {
        let seconds = max(0, seconds)
        return "\(seconds / 3600):" + String(format: "%02d:%02d", (seconds / 60) % 60, seconds % 60)
    }

    public static func durationCountdown(option: DurationOption, engaged: Bool, remainingSeconds: Int?) -> String? {
        guard let minutes = option.minutes else { return nil }
        if !engaged {
            return "Timer \(minutes / 60):" + String(format: "%02d:00", minutes % 60)
        }
        guard let remainingSeconds else { return nil }
        return "Time left \(countdown(seconds: remainingSeconds))"
    }

    public static func notification(for reason: DisengageReason) -> String {
        switch reason {
        case .user: return "Keep awake turned off."
        case .timerExpired: return timerEnded
        case .batteryFloor: return batteryEnded
        case .thermal: return thermalEnded
        case .agentsSettled: return agentsEnded
        case .questionUnanswered: return "Keep awake turned off after an agent question went unanswered for 10 minutes."
        case .lowPowerMode: return lpmEnded
        case .wakeHoldFailed: return "Wake protection could not be verified. Keep awake turned off."
        }
    }

    public static let lastWatchEndNone = "Keep awake has not ended yet."

    public static func lastWatchEndReason(_ reason: DisengageReason) -> String {
        switch reason {
        case .user: return "you turned it off"
        case .timerExpired: return "the timer ended"
        case .batteryFloor: return "the battery was low"
        case .thermal: return "thermal pressure turned Keep awake off"
        case .agentsSettled: return "the wait after agent signals stop ended"
        case .questionUnanswered: return "a question went unanswered for 10 minutes"
        case .lowPowerMode: return "Low Power Mode was on"
        case .wakeHoldFailed: return "wake protection could not be verified"
        }
    }

    public static func lastWatchEndCaption(when: String, reason: DisengageReason) -> String {
        "Keep awake ended at \(when), because \(lastWatchEndReason(reason))."
    }

    public static func lastWatchEndClock(
        endedAt: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.timeStyle = .short
        formatter.dateStyle = calendar.isDate(endedAt, inSameDayAs: now) ? .none : .medium
        return formatter.string(from: endedAt)
    }

    public static func lastWatchEndCaption(
        event: LastWatchEnd?, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        guard let event else { return lastWatchEndNone }
        let when = lastWatchEndClock(endedAt: event.endedAt, now: now, calendar: calendar, locale: locale)
        return lastWatchEndCaption(when: when, reason: event.reason)
    }

    public static let leftoverNotify =
        "The wake hold was already on from before. Agrypnos took it over as Keep awake. Lid close still uses brightness floor + keyboard backlight off."
    public static let leftoverNotifySleepPanel =
        "The wake hold was already on from before. Agrypnos took it over as Keep awake. Lid close still sleeps the panel + keyboard backlight off. Keep awake still holds the Mac awake."

    public static func leftoverNotify(for panelPowerMode: PanelPowerMode) -> String {
        switch panelPowerMode {
        case .floor: return leftoverNotify
        case .displaySleep: return leftoverNotifySleepPanel
        }
    }

    public static let notifEnabled = "Watch-end POST"
    public static let notifEnabledHelp =
        "Message your Telegram bot when the timer ends, and when the wait after agent signals stop ends. Message your Discord bot for those, and when Agrypnos asks the Mac to sleep. Off by default."
    public static let notifDiscord = "Discord"
    public static let notifDiscordHelp =
        "Messages this channel when Watch-end POST is on, including when Agrypnos asks the Mac to sleep. Commands: /arm, /disarm, /status, /help, when Discord inbound is on. Needs your bot token + channel id. Details in Setup instructions."
    public static let notifTelegramToken = "Telegram bot token"
    public static let notifTelegramChatId = "Telegram chat id"
    public static let notifTelegramUserId = "Telegram user id"
    /// Visible caption beside a user id field. The card title names the bot; VoiceOver keeps the long name.
    public static let notifUserIdShort = "User id"
    public static let notifTelegram = "Telegram"
    public static let notifTelegramTokenShort = "Token"
    public static let notifTelegramChatShort = "Chat id"
    public static let notifTelegramUserPlaceholder = "your user id"
    public static let notifTelegramTokenPlaceholder = "paste bot token"
    public static let notifTelegramChatPlaceholder = "from getUpdates"
    public static let notifTelegramHelp =
        "Message your Telegram bot. Needs token; chat id from getUpdates. Commands need Telegram inbound on: /arm, /disarm, /status, /help."
    public static let notifTelegramInbound = "Telegram inbound"
    public static let notifTelegramInboundHelp =
        "Commands on your Telegram bot: /arm, /disarm, /status, /help. Details in Setup instructions."
    public static let notifDiscordInbound = "Discord inbound"
    public static let notifDiscordInboundHelp =
        "Commands on your Discord bot: /arm, /disarm, /status, /help. Needs your bot token + channel id. Details in Setup instructions."
    public static let notifDiscordInboundTokenShort = "Token"
    public static let notifDiscordInboundChannelShort = "Channel"
    public static let notifDiscordInboundToken = "Discord bot token"
    public static let notifDiscordInboundChannelId = "Discord channel id"
    public static let notifDiscordUserId = "Discord user id"
    public static let notifDiscordUserPlaceholder = "your user id"
    public static let notifDiscordInboundTokenPlaceholder = "paste bot token"
    public static let notifDiscordInboundChannelPlaceholder = "channel id"
    public static let notifDiscordInboundTokenInvalid =
        "That is not a Discord bot token. Nothing was saved."
    public static let notifDiscordInboundChannelInvalid =
        "That is not a Discord channel id. Nothing was saved."
    public static let notifClear = "Clear secrets"
    public static func revealAccess(label: String, revealed: Bool) -> String {
        "\(revealed ? "Hide" : "Show") \(label)"
    }
    public static let notifSaveFailed = "Couldn't save that secret."
    public static let notifDiscordPostFailed = "Couldn't message your Discord bot."
    public static let notifTelegramPostFailed = "Couldn't message your Telegram bot."
    public static let notifTelegramChatInvalid =
        "That is not a Telegram chat id. Nothing was saved."
    public static let notifTelegramUserInvalid =
        "That is not a Telegram user id. Nothing was saved."
    public static let notifDiscordUserInvalid =
        "That is not a Discord user id. Nothing was saved."
    public static let notifTelegramTokenInvalid =
        "That is not a Telegram bot token. Nothing was saved."
    public static let notifSetup = "Setup instructions…"
    public static let notifIdleBody =
        "Agrypnos: the wait after agent signals stop ended."
    public static let statusItemArmed = "Armed."
    public static let statusItemAgents = "Agents."
    public static let menuTooltipOff = "Agrypnos: Keep awake is off."
    public static let menuTooltipOn =
        "Agrypnos: armed. Waiting for lid close — then brightness floor + keyboard backlight off."
    public static let menuTooltipArmed =
        "Agrypnos: armed. Waiting for lid close — then brightness floor + keyboard backlight off. On battery."
    public static let menuTooltipLidClosed =
        "Agrypnos: lid closed. Brightness floor + keyboard backlight off."
    public static let menuTooltipLeftover =
        "Agrypnos: took over a leftover wake hold. Waiting for lid close — then brightness floor + keyboard backlight off."
    public static let menuTooltipLeftoverLidClosed =
        "Agrypnos: took over a leftover wake hold. Lid closed. Brightness floor + keyboard backlight off."
    public static let menuTooltipOnSleepPanel =
        "Agrypnos: armed. Waiting for lid close — then the panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake."
    public static let menuTooltipArmedSleepPanel =
        "Agrypnos: armed. Waiting for lid close — then the panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake. On battery."
    public static let menuTooltipLidClosedSleepPanel =
        "Agrypnos: lid closed. Panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake."
    public static let menuTooltipLeftoverSleepPanel =
        "Agrypnos: took over a leftover wake hold. Waiting for lid close — then the panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake."
    public static let menuTooltipLeftoverLidClosedSleepPanel =
        "Agrypnos: took over a leftover wake hold. Lid closed. Panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake."

    public static func statusItemTitle(_ state: StatusItemState) -> String {
        switch state {
        case .off: return ""
        case .armed: return statusItemArmed
        case .agents: return statusItemAgents
        }
    }

    public static func leftoverCaption(
        floor: Int,
        lidClosed: Bool = false,
        panelPowerMode: PanelPowerMode = .default
    ) -> String {
        switch panelPowerMode {
        case .floor:
            if lidClosed {
                return "Leftover wake hold. Lid closed. Brightness floor, keyboard backlight off. Auto-off at \(floor)% battery."
            }
            return "Leftover wake hold. Lid close — then brightness floor, keyboard backlight off. Auto-off at \(floor)% battery."
        case .displaySleep:
            if lidClosed {
                return "Leftover wake hold. Lid closed. Panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake. Auto-off at \(floor)% battery."
            }
            return "Leftover wake hold. Lid close — then the panel sleeps + keyboard backlight off. Keep awake still holds the Mac awake."
        }
    }

    public static func watchCaption(
        engaged: Bool,
        leftover: Bool,
        floor: Int,
        lidClosed: Bool,
        panelPowerMode: PanelPowerMode = .default,
        autoArmed: Bool = false,
        keyboardOff: Bool = true,
        brightnessFloor: Bool = true
    ) -> String {
        if !engaged { return captionOff }
        let lid = { honoringSwitches($0, keyboardOff: keyboardOff, brightnessFloor: brightnessFloor) }
        if leftover { return lid(leftoverCaption(floor: floor, lidClosed: lidClosed, panelPowerMode: panelPowerMode)) }
        if lidClosed { return lid(captionLidClosed(floor: floor, panelPowerMode: panelPowerMode)) }
        // Only the lid-open caption: that is the one someone reads in the popover.
        let prepared = lid(captionPrepared(floor: floor, panelPowerMode: panelPowerMode))
        return autoArmed ? "Turned on by Auto-on. " + prepared : prepared
    }

    /// The lid captions assume both Power switches are on. Say only what lid close will do.
    static func honoringSwitches(_ text: String, keyboardOff: Bool, brightnessFloor: Bool) -> String {
        if keyboardOff && brightnessFloor { return text }
        var result = text
        for floorWords in ["brightness floor", "Brightness floor"] {
            let capital = floorWords.hasPrefix("B")
            let kept = switch (brightnessFloor, keyboardOff) {
            case (true, _): floorWords
            case (false, true): capital ? "Keyboard backlight off" : "keyboard backlight off"
            case (false, false): capital ? "Nothing changes on the panel or keyboard" : "nothing changes on the panel or keyboard"
            }
            for separator in [", ", " + "] {
                result = result.replacingOccurrences(of: floorWords + separator + "keyboard backlight off", with: kept)
            }
        }
        // Sleep panel: "the panel sleeps + keyboard backlight off".
        return keyboardOff ? result : result.replacingOccurrences(of: " + keyboard backlight off", with: "")
    }

    public static func menuTooltip(
        engaged: Bool,
        leftover: Bool,
        onBattery: Bool,
        lidClosed: Bool,
        panelPowerMode: PanelPowerMode = .default,
        keyboardOff: Bool = true,
        brightnessFloor: Bool = true
    ) -> String {
        if !engaged { return menuTooltipOff }
        return honoringSwitches(menuTooltipText(leftover: leftover, onBattery: onBattery, lidClosed: lidClosed,
            panelPowerMode: panelPowerMode), keyboardOff: keyboardOff, brightnessFloor: brightnessFloor)
    }

    private static func menuTooltipText(
        leftover: Bool, onBattery: Bool, lidClosed: Bool, panelPowerMode: PanelPowerMode
    ) -> String {
        switch panelPowerMode {
        case .floor:
            if leftover {
                return lidClosed ? menuTooltipLeftoverLidClosed : menuTooltipLeftover
            }
            if lidClosed { return menuTooltipLidClosed }
            return onBattery ? menuTooltipArmed : menuTooltipOn
        case .displaySleep:
            if leftover {
                return lidClosed ? menuTooltipLeftoverLidClosedSleepPanel : menuTooltipLeftoverSleepPanel
            }
            if lidClosed { return menuTooltipLidClosedSleepPanel }
            return onBattery ? menuTooltipArmedSleepPanel : menuTooltipOnSleepPanel
        }
    }
}
