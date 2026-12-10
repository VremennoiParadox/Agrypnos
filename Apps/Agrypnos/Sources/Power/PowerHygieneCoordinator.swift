import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

struct HygieneDevices {
    var canSetBrightness: () -> Bool = BrightnessFloorController.canSetBuiltIn
    var brightness: () -> Double? = BrightnessFloorController.current
    var setBrightness: (Double) -> Void = BrightnessFloorController.set
    var keyboard: () -> Double? = KeyboardBacklightController.current
    var setKeyboard: (Double) -> Void = KeyboardBacklightController.setBrightness
    var wakeDisplay: () -> Void = { ProcessRunner.runDetached("/usr/bin/caffeinate", ["-u", "-t", "1"]) }
}

struct HygieneEffects {
    var floor = false
    var keyboard = false
    /// Sleep panel ran `displaysleepnow`. Only then does a wake have anything of ours to undo.
    var displaySleep = false
}

enum PowerHygieneCoordinator {
    static var canSetBuiltInBrightness: Bool { BrightnessFloorController.canSetBuiltIn() }
    /// Keyboard or mouse input this recent means someone is at the Mac.
    static let userActiveSeconds: TimeInterval = 60

    @discardableResult
    static func apply(
        _ commands: [WatchCommand],
        preferences: UserPreferences,
        armed: Bool,
        lidCloseConfirmed: Bool,
        timerExpired: Bool = false,
        effects: inout HygieneEffects,
        savedBrightness: inout Double?,
        savedKeyboard: inout Double?,
        ramp: BrightnessRampController,
        devices: HygieneDevices = HygieneDevices(),
        presence: UserPresence = UserPresence(),
        readLid: () -> Bool?,
        runCommand: (String, [String]) -> (exit: Int32, out: String, err: String) = { ProcessRunner.run($0, $1) }
    ) -> HygieneApplyResult {
        var result = HygieneApplyResult()
        // Read before any `.wakeDisplay` below, which counts as user activity.
        let sinceInput = commands.contains(.requestSleep) ? presence.secondsSinceInput() : nil
        for command in commands {
            switch command {
            case .engage, .disengage, .assertSleepDisabled, .postIdleAfterWaitNotif, .postTimerExpiredNotif:
                break
            case .requestSleep:
                // Timer, safety, and agents sleep unless the lid is known open.
                // User-off still needs a closed read, so a nil sample does not sleep.
                let missingLidStillSleeps = timerExpired || commands.contains { command in
                    if case .disengage(let reason) = command {
                        return reason == .batteryFloor || reason == .thermal
                            || reason == .lowPowerMode || reason == .agentsSettled
                    }
                    return false
                }
                let lid = readLid()
                guard missingLidStillSleeps ? lid != false : lid == true else {
                    WatchDiagnostics.event("sleepnow skipped lid=\(String(describing: lid)) sleepsWhenLidUnknown=\(missingLidStillSleeps)")
                    break
                }
                // Automatic ends do not sleep a Mac in use: a desktop, or a closed laptop on an
                // external display. User off and `/disarm` asked for sleep, so they keep it.
                let automatic = commands.contains { command in
                    if case .disengage(let reason) = command { return reason != .user }
                    return false
                }
                if automatic, (sinceInput ?? .infinity) < userActiveSeconds,
                   lid == nil || presence.externalDisplayOnline() {
                    WatchDiagnostics.event("sleepnow skipped: Mac in use")
                    break
                }
                WatchDiagnostics.event("sleepnow running lid=\(String(describing: lid)) sleepsWhenLidUnknown=\(missingLidStillSleeps)")
                let exit = runCommand("/usr/bin/pmset", ["sleepnow"]).exit
                result.sleepnow = PmsetCommandOutcome.from(exit: exit)
            case .requestDisplaySleep:
                // Panel only. Never `sleepnow`. Never with a floor write.
                // An external display is the one in use; Sleep panel is for the closed built-in panel.
                guard PanelPowerMode.shouldSleepDisplay(armed: armed, lidCloseConfirmed: lidCloseConfirmed,
                                                         mode: preferences.panelPowerMode), readLid() == true,
                      !presence.externalDisplayOnline() else { break }
                let exit = runCommand("/usr/bin/pmset", ["displaysleepnow"]).exit
                result.displaysleepnow = PmsetCommandOutcome.from(exit: exit)
                if exit == 0 { effects.displaySleep = true }
            case .wakeDisplay:
                // A display macOS idled on its own stays dark; the pulse also counts as user activity.
                guard effects.displaySleep else { break }
                effects.displaySleep = false
                // Fire-and-forget user-activity pulse. Do not wait — `caffeinate -u -t 1`
                // would stall the menu extra and fight a following `sleepnow`.
                devices.wakeDisplay()
            case .applyBrightnessFloor:
                let lid = readLid()
                guard preferences.applyBrightnessFloor,
                      PanelPowerMode.shouldWriteFloor(armed: armed, lidCloseConfirmed: lidCloseConfirmed,
                                                       mode: preferences.panelPowerMode), lid == true else {
                    WatchDiagnostics.event("floor skipped armed=\(armed) confirmed=\(lidCloseConfirmed) lid=\(String(describing: lid)) mode=\(preferences.panelPowerMode)")
                    break
                }
                ramp.cancel()
                let canSet = devices.canSetBrightness()
                WatchDiagnostics.event("floor write canSet=\(canSet) saved=\(String(describing: savedBrightness)) current=\(String(describing: devices.brightness())) floor=\(preferences.brightnessFloor)")
                if canSet {
                    devices.setBrightness(preferences.brightnessFloor)
                    effects.floor = true
                }
            case .requestKeyboardBacklightOff:
                guard armed, lidCloseConfirmed, preferences.keyboardBacklightOff, readLid() == true else { break }
                // Without a readable level there is nothing to restore later, so do not turn it off.
                guard devices.keyboard() != nil else {
                    WatchDiagnostics.event("keyboard off skipped: level unreadable")
                    break
                }
                devices.setKeyboard(0)
                effects.keyboard = true
            case .rampBrightnessRestore:
                guard effects.floor, preferences.panelPowerMode.showsLidOpenRamp else {
                    WatchDiagnostics.event("ramp skipped floorApplied=\(effects.floor) mode=\(preferences.panelPowerMode)")
                    break
                }
                guard devices.canSetBrightness() else {
                    WatchDiagnostics.event("ramp skipped: built-in panel not settable")
                    break
                }
                guard let target = HygieneRestore.displayBrightnessToRestore(
                    captured: savedBrightness,
                    floor: preferences.brightnessFloor
                ) else {
                    WatchDiagnostics.event("ramp skipped: no captured brightness")
                    break
                }
                let current = devices.brightness()
                guard HygieneRestore.shouldRampBack(current: current, captured: target, floor: preferences.brightnessFloor) else {
                    // The floor is no longer in effect; a later disengage must not write the capture again.
                    effects.floor = false
                    WatchDiagnostics.event("ramp skipped: panel already at \(String(describing: current)), macOS restored it")
                    break
                }
                let from = current ?? target
                WatchDiagnostics.event("ramp start from=\(from) to=\(target) seconds=\(preferences.lidOpenRampSeconds)")
                ramp.start(
                    from: from,
                    to: target,
                    duration: HygieneRestore.lidOpenRampDuration(seconds: preferences.lidOpenRampSeconds),
                    setBrightness: devices.setBrightness
                )
            case .restoreKeyboardBacklight:
                restoreKeyboard(effects: &effects, captured: savedKeyboard, devices: devices)
            }
        }
        return result
    }

    static func restoreBrightness(
        effects: inout HygieneEffects, captured: Double?,
        ramp: BrightnessRampController, devices: HygieneDevices
    ) {
        ramp.cancel()
        if effects.floor, devices.canSetBrightness(), let captured {
            devices.setBrightness(captured)
        }
        effects.floor = false
    }

    static func restoreKeyboard(effects: inout HygieneEffects, captured: Double?, devices: HygieneDevices) {
        if effects.keyboard, let captured { devices.setKeyboard(captured) }
        effects.keyboard = false
    }

    /// After a closed-lid `sleepnow`: put the capture back once the Mac is awake with the lid open.
    /// Ramp only while the panel is still at the floor. The panel can still be waking and drop early
    /// writes, so check again shortly after.
    static func restoreAfterWake(
        effects: inout HygieneEffects,
        savedBrightness: inout Double?,
        savedKeyboard: inout Double?,
        preferences: UserPreferences,
        ramp: BrightnessRampController,
        devices: HygieneDevices
    ) {
        if effects.floor, devices.canSetBrightness(), let captured = savedBrightness {
            let current = devices.brightness()
            if HygieneRestore.shouldRampBack(current: current, captured: captured, floor: preferences.brightnessFloor) {
                WatchDiagnostics.event("wake restore from=\(String(describing: current)) to=\(captured)")
                ramp.start(
                    from: current ?? captured,
                    to: captured,
                    duration: HygieneRestore.lidOpenRampDuration(seconds: preferences.lidOpenRampSeconds),
                    setBrightness: devices.setBrightness
                )
                for delay in [1.5, 3.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        // The ramp is still moving: a jump to the capture now would flash the panel.
                        if !ramp.isRunning, let now = devices.brightness(),
                           HygieneRestore.shouldRampBack(current: now, captured: captured, floor: preferences.brightnessFloor) {
                            WatchDiagnostics.event("wake restore retry now=\(now) to=\(captured)")
                            devices.setBrightness(captured)
                        }
                    }
                }
            } else {
                WatchDiagnostics.event("wake restore skipped: panel already at \(String(describing: current))")
            }
        }
        effects.floor = false
        restoreKeyboard(effects: &effects, captured: savedKeyboard, devices: devices)
        savedBrightness = nil
        savedKeyboard = nil
    }

    static func restoreAfterDisengage(
        effects: inout HygieneEffects,
        savedBrightness: inout Double?,
        savedKeyboard: inout Double?,
        ramp: BrightnessRampController,
        devices: HygieneDevices = HygieneDevices()
    ) {
        restoreBrightness(effects: &effects, captured: savedBrightness, ramp: ramp, devices: devices)
        restoreKeyboard(effects: &effects, captured: savedKeyboard, devices: devices)
        savedBrightness = nil
        savedKeyboard = nil
    }
}
