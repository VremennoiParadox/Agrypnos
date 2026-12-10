import Foundation

public struct UserPreferences: Equatable, Sendable, Codable {
    public static let batteryFloorRange = 5...100
    /// Lid-close brightness floor as percent. Default 15%; clamp 1–40. Never 0% — that is not a sleep trick.
    public static let brightnessFloorPercentRange = 1...40
    public static let defaultBrightnessFloorPercent = 15
    /// Quiet seconds after last busy before Agents mode allows sleep. 3m–10m.
    public static let agentSettleGraceRange = 180...600
    public static let defaultAgentSettleGrace: TimeInterval = 300
    /// Lid-open brightness ramp, seconds.
    public static let lidOpenRampRange = 1...3
    /// Seconds of session-file mtime that still count as busy.
    /// Hidden flush window only — not a second settle. Think pauses belong on the visible idle wait.
    public static let defaultSessionFreshness: TimeInterval = 45
    public static let sessionFreshnessRange: ClosedRange<TimeInterval> = 15...120

    public var batteryFloorPercent: Int
    public var duration: DurationOption
    public var keyboardBacklightOff: Bool
    public var applyBrightnessFloor: Bool
    public var brightnessFloorPercent: Int
    public var agentSettleGrace: TimeInterval
    public var sessionFreshness: TimeInterval
    public var hotkey: HotkeyChord
    public var lidOpenRampSeconds: Int
    /// Power toggle. Default on. Off skips only the thermal auto-off path.
    public var thermalAutoOff: Bool
    /// Mutually exclusive panel mode. Default A (floor + ramp). B sleeps the panel only.
    public var panelPowerMode: PanelPowerMode
    /// Opt-in idle-after-wait POST. Default off. Secrets stay out of this blob.
    public var notifEnabled: Bool
    /// Telegram inbound commands on the same bot. Default off. Separate from outbound POST.
    public var telegramInboundEnabled: Bool
    /// Discord inbound commands on the user's bot. Default off. Separate from outbound POST and Telegram inbound.
    public var openCodePluginEnabled: Bool
    public var claudeQuestionHookEnabled: Bool
    public var codexAlertEnabled: Bool
    public var forwardAgentQuestions: Bool
    public var discordInboundEnabled: Bool
    /// Last time the watch ended, with why. Nil until a watch has ended on this Mac.
    public var lastWatchEnd: LastWatchEnd?
    /// Tools whose local busy signals count. Never empty. Default all current providers.
    public var includedAgentKinds: Set<AgentKind>
    /// Terminal session files count as busy only when on. Default off.
    public var countTerminalSessionsAsBusy: Bool
    /// Auto-on: Keep awake arms itself when selected tools look busy. Agents mode only. Default off.
    public var autoArmWhenBusy: Bool

    /// 0...1 unit the Mac brightness adapter writes. Derived from floor %.
    public var brightnessFloor: Double {
        Double(brightnessFloorPercent) / 100.0
    }

    public init(
        batteryFloorPercent: Int = 15,
        duration: DurationOption = .untilAgentsSettle,
        keyboardBacklightOff: Bool = true,
        applyBrightnessFloor: Bool = true,
        brightnessFloorPercent: Int = UserPreferences.defaultBrightnessFloorPercent,
        agentSettleGrace: TimeInterval = UserPreferences.defaultAgentSettleGrace,
        sessionFreshness: TimeInterval = UserPreferences.defaultSessionFreshness,
        hotkey: HotkeyChord = .defaultToggle,
        lidOpenRampSeconds: Int = 2,
        thermalAutoOff: Bool = true,
        panelPowerMode: PanelPowerMode = .default,
        notifEnabled: Bool = false,
        telegramInboundEnabled: Bool = false,
        discordInboundEnabled: Bool = false,
        forwardAgentQuestions: Bool = false,
        openCodePluginEnabled: Bool = false,
        claudeQuestionHookEnabled: Bool = false,
        codexAlertEnabled: Bool = false,
        lastWatchEnd: LastWatchEnd? = nil,
        includedAgentKinds: Set<AgentKind> = AgentIncludeChrome.defaultIncluded,
        countTerminalSessionsAsBusy: Bool = false,
        autoArmWhenBusy: Bool = false
    ) {
        self.batteryFloorPercent = Self.clampBatteryFloor(batteryFloorPercent)
        self.duration = duration
        self.keyboardBacklightOff = keyboardBacklightOff
        self.applyBrightnessFloor = applyBrightnessFloor
        self.brightnessFloorPercent = Self.clampBrightnessFloor(brightnessFloorPercent)
        self.agentSettleGrace = Self.clampAgentSettleGrace(agentSettleGrace)
        self.sessionFreshness = Self.clampSessionFreshness(sessionFreshness)
        self.hotkey = hotkey.isBindable ? hotkey : .defaultToggle
        self.lidOpenRampSeconds = Self.clampLidOpenRamp(lidOpenRampSeconds)
        self.thermalAutoOff = thermalAutoOff
        self.panelPowerMode = panelPowerMode
        self.notifEnabled = notifEnabled
        self.telegramInboundEnabled = telegramInboundEnabled
        self.discordInboundEnabled = discordInboundEnabled
        self.openCodePluginEnabled = openCodePluginEnabled
        self.claudeQuestionHookEnabled = claudeQuestionHookEnabled
        self.codexAlertEnabled = codexAlertEnabled
        self.forwardAgentQuestions = forwardAgentQuestions
        self.lastWatchEnd = lastWatchEnd
        self.includedAgentKinds = Self.clampIncludedAgentKinds(includedAgentKinds)
        self.countTerminalSessionsAsBusy = countTerminalSessionsAsBusy
        self.autoArmWhenBusy = autoArmWhenBusy
    }

    public static let `default` = UserPreferences()

    public static func clampBatteryFloor(_ percent: Int) -> Int {
        min(max(percent, batteryFloorRange.lowerBound), batteryFloorRange.upperBound)
    }

    public static func clampBrightnessFloor(_ percent: Int) -> Int {
        min(max(percent, brightnessFloorPercentRange.lowerBound), brightnessFloorPercentRange.upperBound)
    }

    public static func clampAgentSettleGrace(_ seconds: TimeInterval) -> TimeInterval {
        let lo = TimeInterval(agentSettleGraceRange.lowerBound)
        let hi = TimeInterval(agentSettleGraceRange.upperBound)
        guard seconds.isFinite else { return defaultAgentSettleGrace }
        return min(max(seconds, lo), hi)
    }

    public static func clampAgentSettleGrace(minutes: Int) -> TimeInterval {
        clampAgentSettleGrace(TimeInterval(minutes) * 60)
    }

    public static func clampLidOpenRamp(_ seconds: Int) -> Int {
        min(max(seconds, lidOpenRampRange.lowerBound), lidOpenRampRange.upperBound)
    }

    public static func clampIncludedAgentKinds(_ kinds: Set<AgentKind>) -> Set<AgentKind> {
        let known = Set(AgentKind.allCases.filter { kinds.contains($0) })
        return known.isEmpty ? AgentIncludeChrome.defaultIncluded : known
    }

    /// Reject an empty selection so the saved set is never empty.
    @discardableResult
    public mutating func applyIncludedAgentKinds(_ kinds: Set<AgentKind>) -> Bool {
        let next = Set(AgentKind.allCases.filter { kinds.contains($0) })
        guard !next.isEmpty else { return false }
        includedAgentKinds = next
        return true
    }

    /// A saved file without a readable mode predates Sleep panel being the default, so it keeps
    /// Dim panel. Only a new install (no saved file) starts on `PanelPowerMode.default`.
    static func decodePanelPowerMode(_ container: KeyedDecodingContainer<CodingKeys>) -> PanelPowerMode {
        guard let raw = try? container.decodeIfPresent(String.self, forKey: .panelPowerMode) else {
            return .floor
        }
        return PanelPowerMode(rawValue: raw) ?? .floor
    }

    public static func clampSessionFreshness(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return defaultSessionFreshness }
        // ponytail: 300…1800 was a hidden 15m settle and blocked sleep after agents stopped.
        if seconds > sessionFreshnessRange.upperBound { return defaultSessionFreshness }
        let lo = sessionFreshnessRange.lowerBound
        let hi = sessionFreshnessRange.upperBound
        return min(max(seconds, lo), hi)
    }

    /// Persist a remap only when the chord is safe to bind. Registration success is a Mac concern.
    @discardableResult
    public mutating func applyHotkeyRemap(_ chord: HotkeyChord) -> Bool {
        guard chord.isBindable else { return false }
        hotkey = chord
        return true
    }

    enum CodingKeys: String, CodingKey {
        case batteryFloorPercent
        case duration
        case keyboardBacklightOff
        case applyBrightnessFloor
        case brightnessFloor
        case brightnessFloorPercent
        case agentSettleGrace
        case sessionFreshness
        case hotkey
        case lidOpenRampSeconds
        case thermalAutoOff
        case panelPowerMode
        case notifEnabled
        case telegramInboundEnabled
        case discordInboundEnabled
        case openCodePluginEnabled
        case claudeQuestionHookEnabled
        case codexAlertEnabled
        case forwardAgentQuestions
        case lastWatchEnd
        case includedAgentKinds
        case countTerminalSessionsAsBusy
        case autoArmWhenBusy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // One field this build can't read (a newer build's value, a hand edit) falls back alone.
        func value<T: Decodable>(_ key: CodingKeys) -> T? { (try? container.decodeIfPresent(T.self, forKey: key)) ?? nil }
        let fallback = UserPreferences.default
        let brightnessPercent: Int
        if let percent: Int = value(.brightnessFloorPercent) {
            brightnessPercent = percent
        } else if let fraction: Double = value(.brightnessFloor), fraction.isFinite {
            brightnessPercent = Int((min(max(fraction, 0), 1) * 100).rounded())
        } else {
            brightnessPercent = Self.defaultBrightnessFloorPercent
        }
        self.init(
            batteryFloorPercent: value(.batteryFloorPercent) ?? fallback.batteryFloorPercent,
            duration: value(.duration) ?? fallback.duration,
            keyboardBacklightOff: value(.keyboardBacklightOff) ?? fallback.keyboardBacklightOff,
            applyBrightnessFloor: value(.applyBrightnessFloor) ?? fallback.applyBrightnessFloor,
            brightnessFloorPercent: brightnessPercent,
            agentSettleGrace: value(.agentSettleGrace) ?? Self.defaultAgentSettleGrace,
            sessionFreshness: value(.sessionFreshness) ?? fallback.sessionFreshness,
            hotkey: value(.hotkey) ?? .defaultToggle,
            lidOpenRampSeconds: value(.lidOpenRampSeconds) ?? 2,
            thermalAutoOff: value(.thermalAutoOff) ?? true,
            panelPowerMode: Self.decodePanelPowerMode(container),
            notifEnabled: value(.notifEnabled) ?? false,
            telegramInboundEnabled: value(.telegramInboundEnabled) ?? false,
            discordInboundEnabled: value(.discordInboundEnabled) ?? false,
            forwardAgentQuestions: value(.forwardAgentQuestions) ?? false,
            openCodePluginEnabled: value(.openCodePluginEnabled) ?? false,
            claudeQuestionHookEnabled: value(.claudeQuestionHookEnabled) ?? false,
            codexAlertEnabled: value(.codexAlertEnabled) ?? false,
            lastWatchEnd: value(.lastWatchEnd),
            includedAgentKinds: (try? AgentIncludeFlags.decode(from: container)) ?? AgentIncludeChrome.defaultIncluded,
            countTerminalSessionsAsBusy: value(.countTerminalSessionsAsBusy) ?? false,
            autoArmWhenBusy: value(.autoArmWhenBusy) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(batteryFloorPercent, forKey: .batteryFloorPercent)
        try container.encode(duration, forKey: .duration)
        try container.encode(keyboardBacklightOff, forKey: .keyboardBacklightOff)
        try container.encode(applyBrightnessFloor, forKey: .applyBrightnessFloor)
        try container.encode(brightnessFloor, forKey: .brightnessFloor)
        try container.encode(brightnessFloorPercent, forKey: .brightnessFloorPercent)
        try container.encode(agentSettleGrace, forKey: .agentSettleGrace)
        try container.encode(sessionFreshness, forKey: .sessionFreshness)
        try container.encode(hotkey, forKey: .hotkey)
        try container.encode(lidOpenRampSeconds, forKey: .lidOpenRampSeconds)
        try container.encode(thermalAutoOff, forKey: .thermalAutoOff)
        try container.encode(panelPowerMode.rawValue, forKey: .panelPowerMode)
        try container.encode(notifEnabled, forKey: .notifEnabled)
        try container.encode(telegramInboundEnabled, forKey: .telegramInboundEnabled)
        try container.encode(discordInboundEnabled, forKey: .discordInboundEnabled)
        try container.encode(openCodePluginEnabled, forKey: .openCodePluginEnabled)
        try container.encode(claudeQuestionHookEnabled, forKey: .claudeQuestionHookEnabled)
        try container.encode(codexAlertEnabled, forKey: .codexAlertEnabled)
        try container.encode(forwardAgentQuestions, forKey: .forwardAgentQuestions)
        try container.encodeIfPresent(lastWatchEnd, forKey: .lastWatchEnd)
        try container.encode(AgentIncludeFlags(includedAgentKinds), forKey: .includedAgentKinds)
        try container.encode(countTerminalSessionsAsBusy, forKey: .countTerminalSessionsAsBusy)
        try container.encode(autoArmWhenBusy, forKey: .autoArmWhenBusy)
    }
}

public enum BatteryFloorChrome: Sendable {
    public static var minPercent: Int { UserPreferences.batteryFloorRange.lowerBound }
    public static var maxPercent: Int { UserPreferences.batteryFloorRange.upperBound }
    public static var minLabel: String { "\(minPercent)%" }
    public static var maxLabel: String { "\(maxPercent)%" }
}

public enum BrightnessFloorPercentChrome: Sendable {
    public static var minPercent: Int { UserPreferences.brightnessFloorPercentRange.lowerBound }
    public static var maxPercent: Int { UserPreferences.brightnessFloorPercentRange.upperBound }
    public static var minLabel: String { "\(minPercent)%" }
    public static var maxLabel: String { "\(maxPercent)%" }
}

public enum AgentSettleGraceChrome: Sendable {
    public static var minSeconds: Int { UserPreferences.agentSettleGraceRange.lowerBound }
    public static var maxSeconds: Int { UserPreferences.agentSettleGraceRange.upperBound }
    public static var minLabel: String { valueLabel(seconds: TimeInterval(minSeconds)) }
    public static var maxLabel: String { valueLabel(seconds: TimeInterval(maxSeconds)) }

    public static func valueLabel(seconds: TimeInterval) -> String {
        let clamped = Int(UserPreferences.clampAgentSettleGrace(seconds).rounded())
        if clamped < 60 { return "\(clamped)s" }
        let minutes = clamped / 60
        let remainder = clamped % 60
        if remainder == 0 { return "\(minutes)m" }
        return "\(minutes)m \(remainder)s"
    }

    public static func seconds(sliderValue: Double) -> TimeInterval {
        UserPreferences.clampAgentSettleGrace(sliderValue.rounded())
    }
}

public enum LidOpenRampChrome: Sendable {
    public static let titles = ["1s", "2s", "3s"]
    public static var options: [Int] { Array(UserPreferences.lidOpenRampRange) }

    public static func selectedSegment(seconds: Int) -> Int {
        let clamped = UserPreferences.clampLidOpenRamp(seconds)
        return options.firstIndex(of: clamped) ?? 1
    }

    public static func seconds(selectingSegment index: Int) -> Int? {
        guard options.indices.contains(index) else { return nil }
        return options[index]
    }
}
